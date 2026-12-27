import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:just_audio/just_audio.dart';

import '../../data/models/song.dart';

/// Converts a local filesystem path or platform content URI (e.g. Android
/// MediaStore `content://` video URIs) into a [Uri] for `AudioSource.uri`.
Uri audioUriForPath(String filePath) {
  if (filePath.startsWith('content://') ||
      filePath.startsWith('http://') ||
      filePath.startsWith('https://')) {
    return Uri.parse(filePath);
  }
  return Uri.file(filePath);
}

/// How the queue repeats once playback reaches its natural end.
///
/// Mirrors just_audio's own [LoopMode] for the gapless engine; the crossfade
/// engine implements the same semantics itself since it doesn't use
/// just_audio's playlist/loop machinery (see [AudioPlayerService._peekNextIndex]).
enum RepeatMode { off, one, all }

/// The crossfade actually usable for a track lasting [trackLength], given the
/// user's [configured] setting.
///
/// Capped at a third of the track, for two reasons.
///
/// A track no longer than the configured fade cannot fade for longer than it
/// plays: the ramp trigger fires at `trackLength - fade`, which for such a
/// track is at or before zero, so it never fires. Nothing else advances the
/// queue while crossfade is on, so playback would simply stop dead at the end
/// of that track.
///
/// And because the incoming track starts from zero and plays for the whole
/// ramp, it becomes the active track already `fade` in. Without a cap,
/// anything shorter than twice the fade would immediately begin fading out
/// again, draining the queue several times faster than real time.
Duration effectiveCrossfadeFor(Duration configured, Duration trackLength) {
  if (trackLength <= Duration.zero) return Duration.zero;
  final third = Duration(microseconds: trackLength.inMicroseconds ~/ 3);
  return configured < third ? configured : third;
}

/// The overlap to use when moving from a track of [currentLength] into one of
/// [nextLength].
///
/// Both tracks get a say, because the overlap is time the incoming track
/// spends playing before it becomes the active one. Capping against the
/// outgoing track alone lets a long track fade into a short one for longer
/// than the short one can afford: the incoming track arrives already most of
/// the way through itself, is immediately past its own ramp point, and fades
/// straight out again into the track after it. That chain is what makes a
/// short track sound like it was skipped.
///
/// A zero or unknown [nextLength] falls back to the outgoing track's cap
/// rather than to no crossfade — an unknown duration is not a short track.
Duration crossfadeBetween(
  Duration configured,
  Duration currentLength,
  Duration nextLength,
) {
  final forCurrent = effectiveCrossfadeFor(configured, currentLength);
  if (nextLength <= Duration.zero) return forCurrent;
  final forNext = effectiveCrossfadeFor(configured, nextLength);
  return forCurrent < forNext ? forCurrent : forNext;
}

/// Whether [error] came from Android's audio effects (the equalizer or the
/// loudness enhancer) rather than from the track being loaded.
bool isAudioEffectFailure(PlatformException error) =>
    '$error'.contains('audiofx');

/// Whether a `completed` event should move the queue on.
///
/// [fromActivePlayer] is the load-bearing one. The crossfade engine runs two
/// players, and the one being faded *out* reaches its natural end at almost
/// exactly the moment the swap completes. By then the queue position has
/// already advanced to the incoming track, so treating that stale completion
/// as "the current track finished" advances a second time and lands on the
/// track *after* the one that just faded in.
/// Whether another track should be auto-skipped after a playback error.
///
/// An error on the active track skips forward, but the track it lands on can
/// fail too — a folder that has moved, an SD card pulled out, a run of files
/// the device cannot decode. Unbounded, that recurses through the whole queue
/// as fast as the engine can load, which presents as a player that has
/// stopped responding rather than as an error.
bool shouldKeepSkippingAfterError(int consecutiveSkips, {int limit = 5}) {
  return consecutiveSkips < limit;
}

bool shouldAdvanceOnCompletion({
  required bool crossfadeEnabled,
  required bool rampInProgress,
  required bool fromActivePlayer,
}) {
  return crossfadeEnabled && !rampInProgress && fromActivePlayer;
}

/// Thin wrapper around the underlying audio engine ([AudioPlayer]).
///
/// Keeps `just_audio` out of the feature/application layer so the engine
/// can be swapped later without touching playback controllers.
///
/// Runs one of two internal engines depending on the crossfade setting:
///  * **Gapless engine** (crossfade off) — a single `AudioPlayer` driving
///    just_audio's own gapless playlist (`setAudioSources`/`seekToNext`/
///    `shuffle`). Proven, sample-accurate, left untouched.
///  * **Crossfade engine** (crossfade on) — two `AudioPlayer`s ping-ponging:
///    while the active one nears the end of its track, the standby one is
///    started on the next track at volume 0 and the two are cross-faded in
///    real time, so both tracks are genuinely audible during the overlap
///    (SRS F-1.4). just_audio can't overlap two sources on a single engine,
///    hence the second player. A manual skip (`seekToNext`/`seekToPrevious`)
///    always swaps instantly — only the natural end-of-track transition
///    fades.
/// Both engines feed the same public broadcast streams, so
/// [PlaybackController] and the UI never need to know which is active.
class AudioPlayerService {
  AudioPlayerService({
    AudioPlayer? player,
    AudioPlayer Function()? fadePlayerFactory,
    // ignore: prefer_initializing_formals
  }) : _fadePlayerFactory = fadePlayerFactory {
    _gaplessPlayer = player ?? _createEqualizedPlayer();
    _gaplessErrorSubscription = _gaplessPlayer.errorStream.listen(
      _onGaplessError,
    );
    _bindGaplessForwarding();
  }

  // -- Gapless engine -------------------------------------------------
  late final AudioPlayer _gaplessPlayer;
  late final StreamSubscription<PlayerException> _gaplessErrorSubscription;

  // -- Crossfade engine (lazily created only while crossfade is on) ---
  final AudioPlayer Function()? _fadePlayerFactory;
  AudioPlayer? _fadeA;
  AudioPlayer? _fadeB;
  StreamSubscription<PlayerException>? _fadeAErrorSubscription;
  StreamSubscription<PlayerException>? _fadeBErrorSubscription;
  bool _fadeActiveIsA = true;
  bool _fadeRampInProgress = false;

  /// Monotonically incremented whenever a crossfade ramp is started, cancelled,
  /// or invalidated by a skip/seek/engine-switch, so stale async continuations
  /// from an old ramp can never clobber newer playback state.
  int _rampGeneration = 0;

  /// Whether playback should be running once the track change in progress has
  /// loaded, or null when none is. The outgoing player is paused for the
  /// change, so asking it whether music is playing gives the wrong answer to a
  /// second skip that arrives before the first has finished.
  bool? _swapPlayIntent;

  bool get _crossfadeShouldPlay =>
      _swapPlayIntent ?? _activeFadePlayer?.playing ?? false;

  /// Serializes live switches between the gapless and crossfade engines so rapid
  /// settings updates cannot interleave.
  Future<void> _engineSwitchChain = Future<void>.value();

  /// Tracks skipped back-to-back because they failed, reset as soon as
  /// anything actually plays. Bounds the error-skip recursion below.
  int _consecutiveErrorSkips = 0;
  bool _errorSkipsResetForCurrentTrack = false;
  Timer? _fadeRampTimer;

  /// Index (into [_queue]) loaded into the current standby fade player, or
  /// `null` if nothing is preloaded there yet. Used to attribute a fade
  /// player's playback error to the right song.
  int? _standbyIndex;

  AudioPlayer? get _activeFadePlayer => _fadeActiveIsA ? _fadeA : _fadeB;
  AudioPlayer? get _standbyFadePlayer => _fadeActiveIsA ? _fadeB : _fadeA;

  // -- Shared queue/order state (crossfade engine only; the gapless
  // engine delegates queue/shuffle navigation straight to just_audio). --
  List<Song> _queue = [];
  int _currentIndex = 0;
  List<int> _order = [];
  int _orderPos = 0;
  bool _shuffleEnabled = false;

  bool _crossfadeEnabled = false;
  Duration _crossfadeDuration = const Duration(seconds: 3);
  RepeatMode _repeatMode = RepeatMode.off;
  double _speed = 1.0;
  double _pitch = 1.0;
  bool _skipSilenceEnabled = false;
  double _loudnessGainDb = 0.0;

  // -- Equalizer & Loudness (keyed by player so disposed fade players are
  // cleaned up rather than retained indefinitely). --
  final Map<
    AudioPlayer,
    ({AndroidEqualizer equalizer, AndroidLoudnessEnhancer loudness})
  >
  _playerEffects = {};
  List<double>? _lastEqualizerBandGains;

  // -- Public streams, fed by whichever engine/player is currently active.
  final _positionController = StreamController<Duration>.broadcast();
  final _durationController = StreamController<Duration?>.broadcast();
  final _playingController = StreamController<bool>.broadcast();
  final _currentIndexController = StreamController<int?>.broadcast();
  final _processingStateController =
      StreamController<ProcessingState>.broadcast();
  final _errorIndexController = StreamController<int>.broadcast();

  /// Android audio session of whichever player is currently producing sound.
  ///
  /// Followed rather than captured once because the crossfade engine hands
  /// off between two players, each with its own session — the visualizer has
  /// to re-attach to the one actually playing.
  final _sessionIdController = StreamController<int?>.broadcast();
  int? _lastSessionId;

  void _emitSessionId(int? sessionId) {
    _lastSessionId = sessionId;
    if (!_sessionIdController.isClosed) {
      _sessionIdController.add(sessionId);
    }
  }

  StreamSubscription<Duration>? _fwdPosition;
  StreamSubscription<Duration?>? _fwdDuration;
  StreamSubscription<bool>? _fwdPlaying;
  StreamSubscription<int?>? _fwdCurrentIndex;
  StreamSubscription<ProcessingState>? _fwdProcessingState;
  StreamSubscription<int?>? _fwdSessionId;

  Stream<Duration> get positionStream => _positionController.stream;
  Stream<Duration?> get durationStream => _durationController.stream;
  Stream<bool> get playingStream => _playingController.stream;
  Stream<int?> get currentIndexStream => _currentIndexController.stream;
  Stream<ProcessingState> get processingStateStream =>
      _processingStateController.stream;

  /// Emits the Android audio session ID of the active player, or `null` off
  /// Android and before one is assigned. Drives the real-audio visualizer.
  ///
  /// Replays the latest known session ID to each new subscriber so listeners
  /// attaching after `AudioPlayerService` construction (such as UI providers)
  /// don't miss the gapless player's initial session ID emission.
  Stream<int?> get androidAudioSessionIdStream =>
      Stream<int?>.multi((controller) {
        controller.add(_lastSessionId);
        final sub = _sessionIdController.stream.listen(
          controller.add,
          onError: controller.addError,
          onDone: controller.close,
        );
        controller.onCancel = sub.cancel;
      });

  /// Emits the queue index of a track that failed to play (SRS F-5.3), e.g.
  /// because its file was deleted.
  Stream<int> get playbackErrorIndexStream => _errorIndexController.stream;

  bool get isShuffleModeEnabled =>
      _crossfadeEnabled ? _shuffleEnabled : _gaplessPlayer.shuffleModeEnabled;

  AudioPlayer _createEqualizedPlayer() {
    if (!Platform.isAndroid) return AudioPlayer();
    final equalizer = AndroidEqualizer();
    final loudnessEnhancer = AndroidLoudnessEnhancer();
    final player = AudioPlayer(
      audioPipeline: AudioPipeline(
        androidAudioEffects: [equalizer, loudnessEnhancer],
      ),
    );
    _playerEffects[player] = (equalizer: equalizer, loudness: loudnessEnhancer);
    return player;
  }

  /// Applies any configured equalizer / loudness state to [player] once it has
  /// an audio source attached (calling `equalizer.parameters` on an idle player
  /// that has never loaded media would otherwise hang indefinitely).
  Future<void> _syncEffectsForPlayer(AudioPlayer player) async {
    final effects = _playerEffects[player];
    if (effects == null) return;
    final gains = _lastEqualizerBandGains;
    if (gains != null && gains.isNotEmpty) {
      await _applyBandGainsTo(effects.equalizer, gains);
    } else {
      try {
        await effects.equalizer.setEnabled(false);
      } catch (_) {}
    }
    if (_loudnessGainDb > 0) {
      await _applyLoudnessTo(effects.loudness, _loudnessGainDb);
    }
  }

  void _onGaplessError(PlayerException error) {
    final index = error.index ?? _gaplessPlayer.currentIndex;
    if (index != null) _errorIndexController.add(index);
    _consecutiveErrorSkips++;
    if (!shouldKeepSkippingAfterError(_consecutiveErrorSkips)) {
      unawaited(pause());
      return;
    }
    unawaited(seekToNext().catchError((Object _) {}));
  }

  void _onFadeError(bool isPlayerA, PlayerException error) {
    final isActive = isPlayerA == _fadeActiveIsA;
    if (!isActive) {
      // Standby preload failures during `setAudioSource` happen before
      // `_standbyIndex` is assigned and are handled (including reporting and
      // retrying the next track) by `_beginCrossfadeRamp`'s catch block.
      final failedNext = _standbyIndex;
      if (failedNext == null) return;
      _errorIndexController.add(failedNext);
      if (_fadeRampInProgress) {
        _cancelRamp();
        final failedPos = _order.indexOf(failedNext);
        if (failedPos >= 0) _orderPos = failedPos;
        _consecutiveErrorSkips++;
      }
      return;
    }

    _errorIndexController.add(_currentIndex);
    _consecutiveErrorSkips++;
    if (!shouldKeepSkippingAfterError(_consecutiveErrorSkips)) {
      // Stop rather than race on through the rest of the queue. The user
      // gets a paused player they can act on instead of a dead-looking one.
      unawaited(pause());
      return;
    }
    unawaited(seekToNext().catchError((Object _) {}));
  }

  void _cancelForwarding() {
    _fwdPosition?.cancel();
    _fwdDuration?.cancel();
    _fwdPlaying?.cancel();
    _fwdCurrentIndex?.cancel();
    _fwdProcessingState?.cancel();
    _fwdSessionId?.cancel();
  }

  void _bindGaplessForwarding() {
    _cancelForwarding();
    _fwdPosition = _gaplessPlayer.positionStream.listen((position) {
      if (position > const Duration(seconds: 1) &&
          !_errorSkipsResetForCurrentTrack) {
        _consecutiveErrorSkips = 0;
        _errorSkipsResetForCurrentTrack = true;
      }
      _positionController.add(position);
    });
    _fwdDuration = _gaplessPlayer.durationStream.listen(
      _durationController.add,
    );
    _fwdPlaying = _gaplessPlayer.playingStream.listen(_playingController.add);
    _fwdCurrentIndex = _gaplessPlayer.currentIndexStream.listen((index) {
      // Mirrored into [_currentIndex] (not just forwarded) because the
      // queue-mutation helpers need to know where playback currently is in
      // order to keep pointing at the same song after a move or removal —
      // and in gapless mode just_audio, not this class, advances the track.
      // It also lets a live switch to the crossfade engine resume from the
      // track actually playing rather than the one the queue was loaded at.
      if (index != null) {
        if (index != _currentIndex) _errorSkipsResetForCurrentTrack = false;
        _currentIndex = index;
      }
      _currentIndexController.add(index);
    });
    _fwdProcessingState = _gaplessPlayer.playerStateStream
        .map((state) => state.processingState)
        .listen(_processingStateController.add);
    _emitSessionId(_gaplessPlayer.androidAudioSessionId);
    _fwdSessionId = _gaplessPlayer.androidAudioSessionIdStream.listen(
      _emitSessionId,
    );
  }

  void _bindCrossfadeActiveForwarding() {
    _cancelForwarding();
    final active = _activeFadePlayer!;
    _fwdPosition = active.positionStream.listen((position) {
      // Proof that a track is really playing, which is what makes the
      // error-skip budget above a run of *consecutive* failures rather than a
      // lifetime total. Guarded by [_errorSkipsResetForCurrentTrack] so an
      // outgoing track already past 1s doesn't wipe out preload error counts.
      if (position > const Duration(seconds: 1) &&
          !_errorSkipsResetForCurrentTrack) {
        _consecutiveErrorSkips = 0;
        _errorSkipsResetForCurrentTrack = true;
      }
      _positionController.add(position);
      _maybeStartCrossfadeRamp(position, active.duration);
    });
    _fwdDuration = active.durationStream.listen(_durationController.add);
    // Mid track change the outgoing player is paused but the music isn't, so
    // report what is about to happen. Otherwise the pause button flips to
    // play, and pressing it does the opposite of what was meant.
    _fwdPlaying = active.playingStream.listen(
      (playing) => _playingController.add(_swapPlayIntent ?? playing),
    );
    _fwdProcessingState = active.playerStateStream
        .map((state) => state.processingState)
        .listen((state) {
          _processingStateController.add(state);
          if (state == ProcessingState.completed) {
            _onCrossfadeTrackCompleted(active);
          }
        });
    _emitSessionId(active.androidAudioSessionId);
    _fwdSessionId = active.androidAudioSessionIdStream.listen(_emitSessionId);
    // currentIndexStream is driven manually (_currentIndexController.add)
    // in crossfade mode — there's no single playlist to report it from.
  }

  /// Loads [queue] into the engine as a playlist and starts playback at
  /// [initialIndex]. Playback itself is started separately via [play].
  Future<void> loadQueue(List<Song> queue, {int initialIndex = 0}) async {
    _rampGeneration++;
    _swapPlayIntent = null;
    _queue = List<Song>.of(queue);
    _consecutiveErrorSkips = 0;
    _errorSkipsResetForCurrentTrack = false;
    if (_queue.isEmpty) {
      _currentIndex = 0;
      _order = [];
      _orderPos = 0;
      if (_crossfadeEnabled) {
        if (_fadeRampInProgress) _cancelRamp();
        await _activeFadePlayer?.pause();
      } else {
        await _gaplessPlayer.pause();
        await _gaplessPlayer.setAudioSources(const []);
      }
      _currentIndexController.add(null);
      return;
    }
    final clampedIndex = initialIndex.clamp(0, _queue.length - 1);
    _currentIndex = clampedIndex;
    _rebuildOrder();
    if (_crossfadeEnabled) {
      await _startCrossfadeEngineAt(clampedIndex, position: Duration.zero);
    } else {
      await _gaplessPlayer.setAudioSources([
        for (final song in _queue)
          AudioSource.uri(audioUriForPath(song.filePath)),
      ], initialIndex: clampedIndex);
      unawaited(_syncEffectsForPlayer(_gaplessPlayer));
    }
  }

  Future<void> play() async {
    if (_crossfadeEnabled) {
      if (_swapPlayIntent != null) {
        _swapPlayIntent = true;
        _playingController.add(true);
        return;
      }
      await _activeFadePlayer?.play();
      if (_fadeRampInProgress) await _standbyFadePlayer?.play();
    } else {
      await _gaplessPlayer.play();
    }
  }

  Future<void> pause() async {
    if (_crossfadeEnabled) {
      if (_swapPlayIntent != null) {
        _swapPlayIntent = false;
        _playingController.add(false);
      }
      await _activeFadePlayer?.pause();
      if (_fadeRampInProgress) await _standbyFadePlayer?.pause();
    } else {
      await _gaplessPlayer.pause();
    }
  }

  /// Jumps directly to [index] in the current queue (Queue screen "play
  /// now"). Unlike [seekToNext]/[seekToPrevious], this ignores [_repeatMode]
  /// — it's an explicit user pick, not a natural end-of-queue transition.
  Future<void> jumpTo(int index) async {
    if (index < 0 || index >= _queue.length) return;
    if (_crossfadeEnabled) {
      await _hardSwapTo(index);
    } else {
      await _gaplessPlayer.seek(Duration.zero, index: index);
    }
  }

  /// Inserts [songs] into the active queue at [index] without interrupting
  /// the currently playing track. When [playNext] is true, the inserted tracks
  /// are placed immediately after the current position in [_order] even when
  /// shuffle is enabled.
  Future<void> insertQueueItems(
    int index,
    List<Song> songs, {
    bool playNext = false,
  }) async {
    if (songs.isEmpty) return;
    if (_queue.isEmpty) {
      await loadQueue(songs, initialIndex: 0);
      return;
    }

    final targetIndex = index.clamp(0, _queue.length);
    final oldCurrentIndex = _currentIndex.clamp(0, _queue.length - 1);
    _queue = [..._queue]..insertAll(targetIndex, songs);
    _currentIndex = targetIndex <= oldCurrentIndex
        ? oldCurrentIndex + songs.length
        : oldCurrentIndex;

    if (_order.isEmpty) {
      _rebuildOrder();
    } else {
      final shiftedOrder = [
        for (final idx in _order) idx >= targetIndex ? idx + songs.length : idx,
      ];
      final currentOrderPos = shiftedOrder.indexOf(_currentIndex);
      final insertOrderPos = playNext && currentOrderPos >= 0
          ? currentOrderPos + 1
          : shiftedOrder.length;
      final newIndices = [
        for (var i = 0; i < songs.length; i++) targetIndex + i,
      ];
      shiftedOrder.insertAll(insertOrderPos, newIndices);
      _order = shiftedOrder;
      _orderPos = _order.indexOf(_currentIndex);
    }

    if (_crossfadeEnabled) {
      if (_fadeRampInProgress) _cancelRamp();
      _currentIndexController.add(_currentIndex);
      return;
    }

    await _gaplessPlayer.insertAudioSources(targetIndex, [
      for (final song in songs) AudioSource.uri(audioUriForPath(song.filePath)),
    ]);
  }

  static int _movedIndex(int current, int oldIndex, int newIndex) {
    if (oldIndex == current) return newIndex;
    if (oldIndex < current && newIndex >= current) return current - 1;
    if (oldIndex > current && newIndex <= current) return current + 1;
    return current;
  }

  /// Moves the queue item at [oldIndex] to [newIndex] (Queue screen reorder).
  Future<void> moveQueueItem(int oldIndex, int newIndex) async {
    if (oldIndex == newIndex) return;
    if (oldIndex < 0 || oldIndex >= _queue.length) return;
    if (newIndex < 0 || newIndex >= _queue.length) return;
    final current = _currentIndex.clamp(0, _queue.length - 1);
    final item = _queue.removeAt(oldIndex);
    _queue.insert(newIndex, item);
    _currentIndex = _movedIndex(current, oldIndex, newIndex);
    _rebuildOrder();
    if (!_crossfadeEnabled) {
      await _gaplessPlayer.moveAudioSource(oldIndex, newIndex);
      return;
    }
    if (_fadeRampInProgress) _cancelRamp();
    _currentIndexController.add(_currentIndex);
  }

  /// Removes the queue item at [index] (Queue screen remove). If it's the
  /// track currently playing, advances to whatever now sits at that
  /// position (or stops if the queue is now empty).
  Future<void> removeQueueItem(int index) async {
    if (index < 0 || index >= _queue.length) return;
    if (!_crossfadeEnabled) {
      final removingCurrent = index == _currentIndex;
      _queue.removeAt(index);
      if (_queue.isEmpty) {
        _currentIndex = 0;
        _order = [];
        _orderPos = 0;
        await _gaplessPlayer.removeAudioSourceAt(index);
        await _gaplessPlayer.pause();
        _currentIndexController.add(null);
        return;
      } else if (removingCurrent) {
        _currentIndex = index.clamp(0, _queue.length - 1);
        _rebuildOrder();
      } else {
        if (index < _currentIndex) _currentIndex--;
        _currentIndex = _currentIndex.clamp(0, _queue.length - 1);
        _rebuildOrder();
      }
      await _gaplessPlayer.removeAudioSourceAt(index);
      return;
    }
    if (_fadeRampInProgress) _cancelRamp();
    final removingCurrent = index == _currentIndex;
    _queue.removeAt(index);

    if (_queue.isEmpty) {
      await _activeFadePlayer?.pause();
      _currentIndex = 0;
      _order = [];
      _orderPos = 0;
      _currentIndexController.add(null);
      return;
    }

    if (removingCurrent) {
      final wasPlaying = _crossfadeShouldPlay;
      final newIndex = index.clamp(0, _queue.length - 1);
      await _startCrossfadeEngineAt(newIndex, position: Duration.zero);
      _currentIndex = newIndex;
      _rebuildOrder();
      if (wasPlaying) await _activeFadePlayer!.play();
      _currentIndexController.add(_currentIndex);
    } else {
      if (index < _currentIndex) _currentIndex--;
      _currentIndex = _currentIndex.clamp(0, _queue.length - 1);
      _rebuildOrder();
      _currentIndexController.add(_currentIndex);
    }
  }

  /// Replaces the queue's order wholesale (Queue screen sort) while the
  /// current track keeps playing from its current position. [newQueue] must
  /// be a permutation of the existing queue.
  Future<void> setQueueOrder(List<Song> newQueue) async {
    if (_queue.isEmpty || newQueue.length != _queue.length) return;
    final clampedCurrent = _currentIndex.clamp(0, _queue.length - 1);
    final currentSong = _queue[clampedCurrent];
    var currentOccurrence = 0;
    for (var i = 0; i < clampedCurrent; i++) {
      if (_queue[i] == currentSong) currentOccurrence++;
    }

    int findTrackedCurrent(List<Song> list) {
      var seen = 0;
      for (var i = 0; i < list.length; i++) {
        if (list[i] == currentSong) {
          if (seen == currentOccurrence) return i;
          seen++;
        }
      }
      final fallback = list.indexOf(currentSong);
      return fallback < 0 ? 0 : fallback;
    }

    if (_crossfadeEnabled) {
      if (_fadeRampInProgress) _cancelRamp();
      _queue = List<Song>.of(newQueue);
      _currentIndex = findTrackedCurrent(_queue);
      _rebuildOrder();
      _currentIndexController.add(_currentIndex);
      return;
    }
    var trackedCurrent = clampedCurrent;
    // Gapless: applied as successive moves — just_audio has no atomic
    // reorder, and rebuilding the playlist would interrupt playback.
    for (var target = 0; target < newQueue.length; target++) {
      final from = _queue.indexOf(newQueue[target], target);
      if (from < 0 || from == target) continue;
      final song = _queue.removeAt(from);
      _queue.insert(target, song);
      trackedCurrent = _movedIndex(trackedCurrent, from, target);
      await _gaplessPlayer.moveAudioSource(from, target);
    }
    _currentIndex = trackedCurrent.clamp(0, _queue.length - 1);
    _rebuildOrder();
  }

  Future<void> seekToNext() async {
    if (!_crossfadeEnabled) {
      await _gaplessPlayer.seekToNext();
      return;
    }
    var nextPos = _orderPos + 1;
    if (nextPos >= _order.length) {
      if (_repeatMode != RepeatMode.all || _order.isEmpty) return;
      nextPos = 0;
    }
    await _hardSwapTo(_order[nextPos], orderPos: nextPos);
  }

  Future<void> seekToPrevious() async {
    if (!_crossfadeEnabled) {
      await _gaplessPlayer.seekToPrevious();
      return;
    }
    var prevPos = _orderPos - 1;
    if (prevPos < 0) {
      if (_repeatMode != RepeatMode.all || _order.isEmpty) return;
      prevPos = _order.length - 1;
    }
    await _hardSwapTo(_order[prevPos], orderPos: prevPos);
  }

  Future<void> seek(Duration position) async {
    if (_crossfadeEnabled) {
      if (_fadeRampInProgress) _cancelRamp();
      await _activeFadePlayer?.seek(position);
    } else {
      await _gaplessPlayer.seek(position);
    }
  }

  /// Jumps straight to [index] in the queue, for the Queue screen's
  /// tap-to-play.
  Future<void> skipToIndex(int index) async {
    if (index < 0 || index >= _queue.length) return;
    if (_crossfadeEnabled) {
      await _hardSwapTo(index);
    } else {
      await _gaplessPlayer.seek(Duration.zero, index: index);
    }
  }

  Future<void> setShuffleModeEnabled(bool enabled) async {
    _shuffleEnabled = enabled;
    if (_crossfadeEnabled) {
      _rebuildOrder();
    } else {
      await _gaplessPlayer.setShuffleModeEnabled(enabled);
      if (enabled) await _gaplessPlayer.shuffle();
    }
  }

  /// Rebuilds the crossfade engine's play order from [_queue], keeping the
  /// currently-playing song in place and shuffling the rest when shuffle is
  /// on (mirrors just_audio's own `.shuffle()` behavior, which the gapless
  /// engine relies on directly).
  void _rebuildOrder() {
    _order = List<int>.generate(_queue.length, (i) => i);
    if (_shuffleEnabled && _order.isNotEmpty) {
      _order.remove(_currentIndex);
      _order.shuffle();
      _order.insert(0, _currentIndex);
    }
    _orderPos = _order.indexOf(_currentIndex);
  }

  /// The index the crossfade engine should fade into next at the *natural*
  /// end of the current track — as opposed to a manual [seekToNext], which
  /// always advances along [_order] regardless of [_repeatMode]. Repeat-one
  /// returns the current index (fades into a fresh play of the same track);
  /// repeat-all wraps back to the start of [_order] instead of stopping.
  int? _peekNextIndex() {
    if (_repeatMode == RepeatMode.one) return _currentIndex;
    final nextPos = _orderPos + 1;
    if (nextPos >= _order.length) {
      if (_repeatMode == RepeatMode.all && _order.isNotEmpty) return _order[0];
      return null;
    }
    return _order[nextPos];
  }

  /// Applies [mode] to future track transitions. Takes effect immediately
  /// for the gapless engine (delegates straight to just_audio's own
  /// [LoopMode]); the crossfade engine reads [_repeatMode] lazily at the
  /// next transition (see [_peekNextIndex]).
  Future<void> setRepeatMode(RepeatMode mode) async {
    _repeatMode = mode;
    if (!_crossfadeEnabled) {
      await _gaplessPlayer.setLoopMode(_toLoopMode(mode));
    }
  }

  LoopMode _toLoopMode(RepeatMode mode) => switch (mode) {
    RepeatMode.off => LoopMode.off,
    RepeatMode.one => LoopMode.one,
    RepeatMode.all => LoopMode.all,
  };

  /// Applies [speed] (1.0 = normal) to whichever player(s) are currently
  /// producing sound, and to any crossfade player created afterward (see
  /// [_ensureFadePlayers]).
  Future<void> setSpeed(double speed) async {
    _speed = speed;
    await Future.wait([
      _gaplessPlayer.setSpeed(speed),
      if (_fadeA != null) _fadeA!.setSpeed(speed),
      if (_fadeB != null) _fadeB!.setSpeed(speed),
    ]);
  }

  /// Applies independent [pitch] (1.0 = normal) to whichever player(s) are
  /// currently producing sound, and to any crossfade player created afterward.
  Future<void> setPitch(double pitch) async {
    _pitch = pitch;
    await Future.wait([
      _gaplessPlayer.setPitch(pitch),
      if (_fadeA != null) _fadeA!.setPitch(pitch),
      if (_fadeB != null) _fadeB!.setPitch(pitch),
    ]);
  }

  /// Toggles automatic silence skipping across active and crossfade players.
  Future<void> setSkipSilenceEnabled(bool enabled) async {
    _skipSilenceEnabled = enabled;
    await Future.wait([
      _gaplessPlayer.setSkipSilenceEnabled(enabled),
      if (_fadeA != null) _fadeA!.setSkipSilenceEnabled(enabled),
      if (_fadeB != null) _fadeB!.setSkipSilenceEnabled(enabled),
    ]);
  }

  /// Applies preamp loudness boost [gainDb] (0.0 to 15.0 dB) via
  /// `AndroidLoudnessEnhancer` on Android.
  Future<void> setLoudnessGainDb(double gainDb) async {
    _loudnessGainDb = gainDb.clamp(0.0, 15.0);
    await Future.wait([
      for (final entry in _playerEffects.entries)
        if (entry.key.processingState != ProcessingState.idle)
          _applyLoudnessTo(entry.value.loudness, _loudnessGainDb),
    ]);
  }

  Future<void> _applyLoudnessTo(
    AndroidLoudnessEnhancer enhancer,
    double gainDb,
  ) async {
    try {
      await enhancer.setEnabled(gainDb > 0);
      await enhancer.setTargetGain(gainDb);
    } catch (_) {
      // Platform audio-effect errors are non-fatal; playback continues.
    }
  }

  /// Configures the real overlapping crossfade (SRS F-1.4): when enabled,
  /// the outgoing and incoming tracks are both audible during the final
  /// [duration] seconds of the outgoing track, one fading down while the
  /// other fades up. Switches the underlying engine live if playback is
  /// already in progress.
  ///
  /// Calls are serialized through [_engineSwitchChain] so rapid toggles or
  /// settings stream updates cannot interleave.
  Future<void> setCrossfadeSettings({
    required bool enabled,
    required Duration duration,
  }) {
    final future = _engineSwitchChain.then(
      (_) => _applyCrossfadeSettings(enabled: enabled, duration: duration),
    );
    _engineSwitchChain = future.catchError((Object _) {});
    return future;
  }

  Future<void> _applyCrossfadeSettings({
    required bool enabled,
    required Duration duration,
  }) async {
    _crossfadeDuration = duration;
    if (enabled == _crossfadeEnabled) return;
    if (enabled) {
      await _switchToCrossfadeEngine();
    } else {
      await _switchToGaplessEngine();
    }
    _crossfadeEnabled = enabled;
  }

  Future<void> _switchToCrossfadeEngine() async {
    _rampGeneration++;
    if (_queue.isEmpty) {
      _currentIndex = 0;
      _order = [];
      _orderPos = 0;
      return;
    }
    _currentIndex = _currentIndex.clamp(0, _queue.length - 1);
    _rebuildOrder();
    final position = _gaplessPlayer.position;
    final wasPlaying = _gaplessPlayer.playing;
    await _gaplessPlayer.pause();
    await _startCrossfadeEngineAt(_currentIndex, position: position);
    if (wasPlaying) await _activeFadePlayer!.play();
  }

  Future<void> _switchToGaplessEngine() async {
    _rampGeneration++;
    if (_fadeRampInProgress) _cancelRamp();
    if (_queue.isEmpty) {
      await _disposeFadePlayers();
      return;
    }
    final active = _activeFadePlayer;
    final position = active?.position ?? Duration.zero;
    final wasPlaying = _crossfadeShouldPlay;
    await active?.pause();
    await _gaplessPlayer.setAudioSources([
      for (final song in _queue)
        AudioSource.uri(audioUriForPath(song.filePath)),
    ], initialIndex: _currentIndex);
    unawaited(_syncEffectsForPlayer(_gaplessPlayer));
    await _gaplessPlayer.seek(position);
    await _gaplessPlayer.setShuffleModeEnabled(_shuffleEnabled);
    if (_shuffleEnabled) await _gaplessPlayer.shuffle();
    await _gaplessPlayer.setLoopMode(_toLoopMode(_repeatMode));
    await _gaplessPlayer.setSpeed(_speed);
    if (_pitch != 1.0) await _gaplessPlayer.setPitch(_pitch);
    if (_skipSilenceEnabled) {
      await _gaplessPlayer.setSkipSilenceEnabled(_skipSilenceEnabled);
    }
    _bindGaplessForwarding();
    if (wasPlaying) await _gaplessPlayer.play();
    await _disposeFadePlayers();
  }

  Future<void> _startCrossfadeEngineAt(
    int index, {
    required Duration position,
  }) async {
    _ensureFadePlayers();
    final generation = ++_rampGeneration;
    _swapPlayIntent = null;
    _fadeRampTimer?.cancel();
    _fadeRampTimer = null;
    _fadeRampInProgress = false;
    _fadeActiveIsA = true;
    _currentIndex = index;
    _errorSkipsResetForCurrentTrack = false;
    _standbyIndex = null;
    await _fadeB!.pause();
    await _fadeB!.setVolume(1);
    await _loadFadePlayer(
      _queue[index].filePath,
      isPlayerA: true,
      stillWanted: () => generation == _rampGeneration,
    );
    unawaited(_syncEffectsForPlayer(_fadeA!));
    await _fadeA!.seek(position);
    await _fadeA!.setVolume(1);
    _bindCrossfadeActiveForwarding();
  }

  void _ensureFadePlayers() {
    final create = _fadePlayerFactory ?? _createEqualizedPlayer;
    if (_fadeA == null) _attachFadePlayer(create(), isPlayerA: true);
    if (_fadeB == null) _attachFadePlayer(create(), isPlayerA: false);
  }

  void _attachFadePlayer(AudioPlayer player, {required bool isPlayerA}) {
    unawaited(player.setSpeed(_speed));
    if (_pitch != 1.0) unawaited(player.setPitch(_pitch));
    if (_skipSilenceEnabled) {
      unawaited(player.setSkipSilenceEnabled(_skipSilenceEnabled));
    }
    final errors = player.errorStream.listen((e) => _onFadeError(isPlayerA, e));
    if (isPlayerA) {
      _fadeA = player;
      _fadeAErrorSubscription = errors;
    } else {
      _fadeB = player;
      _fadeBErrorSubscription = errors;
    }
  }

  /// Loads [filePath] into one of the crossfade players and returns the player
  /// holding it.
  ///
  /// Android can refuse to create a player's equalizer, and just_audio reports
  /// that as the *track* failing to load — for every track that player is
  /// given from then on. The effect is the broken part, not the file, so the
  /// player is swapped for a fresh one and the same track tried again, the
  /// last time without effects. [stillWanted] stops that when something newer
  /// has taken over meanwhile.
  Future<AudioPlayer> _loadFadePlayer(
    String filePath, {
    required bool isPlayerA,
    required bool Function() stillWanted,
  }) async {
    final source = AudioSource.uri(audioUriForPath(filePath));
    for (final withEffects in [true, false]) {
      final player = (isPlayerA ? _fadeA : _fadeB)!;
      try {
        await player.setAudioSource(source);
        return player;
      } on PlatformException catch (e) {
        if (!isAudioEffectFailure(e)) rethrow;
        // Replaced even when no longer wanted: the next track would fail in it
        // too. A skip that overlapped this one may have replaced it already.
        if (identical(player, isPlayerA ? _fadeA : _fadeB)) {
          _replaceFadePlayer(
            player,
            isPlayerA: isPlayerA,
            withEffects: withEffects,
          );
        }
        if (!stillWanted()) rethrow;
      }
    }
    final player = (isPlayerA ? _fadeA : _fadeB)!;
    await player.setAudioSource(source);
    return player;
  }

  /// Deliberately synchronous, so an overlapping skip never sees the player
  /// half replaced.
  void _replaceFadePlayer(
    AudioPlayer player, {
    required bool isPlayerA,
    required bool withEffects,
  }) {
    final errors = isPlayerA
        ? _fadeAErrorSubscription
        : _fadeBErrorSubscription;
    unawaited(errors?.cancel());
    _playerEffects.remove(player);
    unawaited(player.dispose().catchError((Object _) {}));
    final create =
        _fadePlayerFactory ??
        (withEffects ? _createEqualizedPlayer : AudioPlayer.new);
    _attachFadePlayer(create(), isPlayerA: isPlayerA);
  }

  Future<void> _disposeFadePlayers() async {
    _rampGeneration++;
    _swapPlayIntent = null;
    _fadeRampTimer?.cancel();
    _fadeRampTimer = null;
    _fadeRampInProgress = false;
    _standbyIndex = null;
    await _fadeAErrorSubscription?.cancel();
    await _fadeBErrorSubscription?.cancel();
    _fadeAErrorSubscription = null;
    _fadeBErrorSubscription = null;
    final oldA = _fadeA;
    final oldB = _fadeB;
    _fadeA = null;
    _fadeB = null;
    if (oldA != null) {
      _playerEffects.remove(oldA);
      await oldA.dispose();
    }
    if (oldB != null) {
      _playerEffects.remove(oldB);
      await oldB.dispose();
    }
  }

  void _maybeStartCrossfadeRamp(Duration position, Duration? duration) {
    final active = _activeFadePlayer;
    if (active == null || !active.playing) return;
    if (_fadeRampInProgress) return;
    if (!shouldKeepSkippingAfterError(_consecutiveErrorSkips)) return;
    if (duration == null || duration <= Duration.zero) return;
    final nextIndex = _peekNextIndex();
    if (nextIndex == null) return;
    final fade = crossfadeBetween(
      _crossfadeDuration,
      duration,
      _queue[nextIndex].duration,
    );
    if (position < duration - fade) return;
    unawaited(_beginCrossfadeRamp(nextIndex, fade));
  }

  /// Advances when a track reaches its end without a ramp having started.
  ///
  /// The position-driven trigger above is the normal path, but it can be
  /// missed — a stalled position stream, a track whose reported duration
  /// turns out to be wrong. In crossfade mode nothing else moves the queue
  /// on, so without this the engine would sit silent on a finished track.
  void _onCrossfadeTrackCompleted(AudioPlayer source) {
    if (!shouldAdvanceOnCompletion(
      crossfadeEnabled: _crossfadeEnabled,
      rampInProgress: _fadeRampInProgress,
      // The outgoing player finishes a moment after the swap has already
      // moved the queue on, so its completion is the tail of the transition,
      // not the end of the track now playing.
      fromActivePlayer: identical(source, _activeFadePlayer),
    )) {
      return;
    }
    final nextIndex = _peekNextIndex();
    // Genuinely the end of the queue: stopping is correct.
    if (nextIndex == null) return;
    unawaited(_hardSwapTo(nextIndex, playWhenReady: true));
  }

  Future<void> _beginCrossfadeRamp(int nextIndex, Duration fade) async {
    final generation = ++_rampGeneration;
    _fadeRampInProgress = true;
    final active = _activeFadePlayer!;
    late final AudioPlayer standby;
    _standbyIndex = null;

    // Loading the next file is the one step here that can fail outright — a
    // file deleted or unplugged since the scan, or a codec the device won't
    // take. It has to be caught: this runs unawaited, so a thrown error would
    // otherwise be swallowed with `_fadeRampInProgress` left true forever,
    // which silently disables the automatic advance *and* every control that
    // checks it. That is a wedged player, not a skipped track.
    try {
      standby = await _loadFadePlayer(
        _queue[nextIndex].filePath,
        isPlayerA: !_fadeActiveIsA,
        stillWanted: () => generation == _rampGeneration,
      );
      if (generation != _rampGeneration) return;
      unawaited(_syncEffectsForPlayer(standby));
      _standbyIndex = nextIndex;
      await standby.seek(Duration.zero);
      if (generation != _rampGeneration) return;
      await standby.setVolume(0);
      if (generation != _rampGeneration) return;
      if (active.playing) {
        unawaited(standby.play());
      }
    } catch (_) {
      if (generation != _rampGeneration) return;
      _cancelRamp();
      _errorIndexController.add(nextIndex);
      // Advance `_orderPos` past the broken track while keeping the current
      // song playing, then immediately try preloading the following track in
      // the queue so the crossfade still happens without cutting off the
      // active song or retrying the same broken index.
      final failedPos = _order.indexOf(nextIndex);
      if (failedPos >= 0) _orderPos = failedPos;
      _consecutiveErrorSkips++;
      if (shouldKeepSkippingAfterError(_consecutiveErrorSkips)) {
        final replacementIndex = _peekNextIndex();
        if (replacementIndex != null && replacementIndex != nextIndex) {
          final duration = active.duration;
          final nextFade = duration != null && duration > Duration.zero
              ? crossfadeBetween(
                  _crossfadeDuration,
                  duration,
                  _queue[replacementIndex].duration,
                )
              : fade;
          await _beginCrossfadeRamp(replacementIndex, nextFade);
        }
      }
      return;
    }

    // Scale wall-clock ramp duration inversely by playback speed so the fade
    // finishes in sync with the outgoing track at any speed, and only advance
    // the ramp while playback is actually running.
    final effectiveRampMs = fade.inMilliseconds / (_speed > 0 ? _speed : 1.0);
    var elapsedMs = 0.0;
    var lastTick = DateTime.now();
    _fadeRampTimer = Timer.periodic(const Duration(milliseconds: 50), (timer) {
      if (generation != _rampGeneration || !_fadeRampInProgress) {
        timer.cancel();
        return;
      }
      final now = DateTime.now();
      final dtMs = now.difference(lastTick).inMilliseconds.toDouble();
      lastTick = now;
      if (!active.playing) return;
      elapsedMs += dtMs;
      // A zero-length fade (a track too short to ramp over) swaps on the
      // first tick rather than dividing by zero.
      final t = effectiveRampMs <= 0
          ? 1.0
          : (elapsedMs / effectiveRampMs).clamp(0.0, 1.0);
      active.setVolume(1 - t);
      standby.setVolume(t);
      if (t >= 1.0) {
        timer.cancel();
        unawaited(_completeCrossfadeSwap(nextIndex, generation));
      }
    });
  }

  Future<void> _completeCrossfadeSwap(int nextIndex, int generation) async {
    if (generation != _rampGeneration) return;
    final oldActive = _activeFadePlayer;
    if (oldActive == null) return;
    _fadeActiveIsA = !_fadeActiveIsA;
    _currentIndex = nextIndex;
    _errorSkipsResetForCurrentTrack = false;
    // Not simply `_orderPos++`: repeat-one fades into the same index (order
    // position doesn't move) and repeat-all can wrap back to `_order[0]`, so
    // the new position has to be looked up rather than assumed to be next.
    final newOrderPos = _order.indexOf(nextIndex);
    if (newOrderPos >= 0) _orderPos = newOrderPos;
    _standbyIndex = null;
    _fadeRampInProgress = false;
    await oldActive.pause();
    await oldActive.setVolume(1);
    await oldActive.seek(Duration.zero);
    if (generation != _rampGeneration) return;
    _bindCrossfadeActiveForwarding();
    _currentIndexController.add(_currentIndex);
  }

  /// Cancels an in-progress crossfade ramp (e.g. the user seeked or skipped
  /// mid-fade), resetting the standby player back to idle.
  void _cancelRamp() {
    _rampGeneration++;
    _fadeRampTimer?.cancel();
    _fadeRampTimer = null;
    _fadeRampInProgress = false;
    _standbyIndex = null;
    final standby = _standbyFadePlayer;
    standby?.pause();
    standby?.seek(Duration.zero);
    standby?.setVolume(1);
    _activeFadePlayer?.setVolume(1);
  }

  /// Immediately swaps to [index] (manual skip) — no fade, unlike the
  /// automatic end-of-track crossfade.
  Future<void> _hardSwapTo(
    int index, {
    int? orderPos,
    bool? playWhenReady,
  }) async {
    if (_fadeRampInProgress) {
      _cancelRamp();
    }
    final generation = ++_rampGeneration;
    final oldActive = _activeFadePlayer;
    if (oldActive == null || _standbyFadePlayer == null) return;
    if (index < 0 || index >= _queue.length) return;
    _swapPlayIntent = playWhenReady ?? _crossfadeShouldPlay;
    _currentIndex = index;
    final resolvedOrderPos = orderPos ?? _order.indexOf(index);
    if (resolvedOrderPos >= 0) _orderPos = resolvedOrderPos;
    await oldActive.pause();
    if (generation != _rampGeneration) return;
    final AudioPlayer standby;
    try {
      standby = await _loadFadePlayer(
        _queue[index].filePath,
        isPlayerA: !_fadeActiveIsA,
        stillWanted: () => generation == _rampGeneration,
      );
      if (generation != _rampGeneration) return;
      await standby.setVolume(1);
      if (generation != _rampGeneration) return;
      unawaited(_syncEffectsForPlayer(standby));
      await standby.seek(Duration.zero);
      if (generation != _rampGeneration) return;
    } catch (_) {
      if (generation != _rampGeneration) return;
      _errorIndexController.add(index);
      _consecutiveErrorSkips++;
      if (!shouldKeepSkippingAfterError(_consecutiveErrorSkips)) {
        _abandonSwap();
        return;
      }
      await _skipToNextAfterError(playWhenReady: _crossfadeShouldPlay);
      return;
    }
    _errorSkipsResetForCurrentTrack = false;
    await oldActive.setVolume(1);
    await oldActive.seek(Duration.zero);
    if (generation != _rampGeneration) return;
    // Read only now: a pause or play during the load has updated it.
    final shouldPlay = _crossfadeShouldPlay;
    _swapPlayIntent = null;
    if (shouldPlay) unawaited(standby.play());
    _fadeActiveIsA = !_fadeActiveIsA;
    _standbyIndex = null;
    _bindCrossfadeActiveForwarding();
    _currentIndexController.add(_currentIndex);
  }

  /// Gives up on a track change, leaving whatever the active player is doing.
  void _abandonSwap() {
    _swapPlayIntent = null;
    _playingController.add(_activeFadePlayer?.playing ?? false);
    _currentIndexController.add(_currentIndex);
  }

  Future<void> _skipToNextAfterError({required bool playWhenReady}) async {
    var nextPos = _orderPos + 1;
    if (nextPos >= _order.length) {
      if (_repeatMode != RepeatMode.all || _order.isEmpty) {
        _abandonSwap();
        return;
      }
      nextPos = 0;
    }
    await _hardSwapTo(
      _order[nextPos],
      orderPos: nextPos,
      playWhenReady: playWhenReady,
    );
  }

  /// Whether a real equalizer is available (Android only — SRS 2.3).
  bool get hasEqualizer => _playerEffects.isNotEmpty;

  /// Applies [bandGains] (in dB) to every underlying initialized player's
  /// equalizer — idle standby players pick up [_lastEqualizerBandGains] as
  /// soon as they load a source (avoiding a hang on `equalizer.parameters`).
  /// If a device exposes a different number of bands than `bandGains.length`
  /// (band count/frequencies are device-specific and only known at
  /// runtime), each device band samples the nearest entry in [bandGains].
  /// No-ops if no equalizer is available (SRS F-1.6).
  Future<void> applyEqualizerBandGains(List<double> bandGains) async {
    _lastEqualizerBandGains = List<double>.of(bandGains);
    if (bandGains.isEmpty) return;
    await Future.wait([
      for (final entry in _playerEffects.entries)
        if (entry.key.processingState != ProcessingState.idle)
          _applyBandGainsTo(entry.value.equalizer, bandGains),
    ]);
  }

  Future<void> _applyBandGainsTo(
    AndroidEqualizer equalizer,
    List<double> bandGains,
  ) async {
    try {
      await equalizer.setEnabled(true);
      final parameters = await equalizer.parameters;
      for (final band in parameters.bands) {
        final t = parameters.bands.length <= 1
            ? 0.0
            : band.index / (parameters.bands.length - 1);
        final sourceIndex = (t * (bandGains.length - 1)).round();
        await band.setGain(
          bandGains[sourceIndex].clamp(
            parameters.minDecibels,
            parameters.maxDecibels,
          ),
        );
      }
    } catch (_) {
      // Platform audio-effect errors are non-fatal; playback continues.
    }
  }

  Future<void> disableEqualizer() async {
    _lastEqualizerBandGains = null;
    await Future.wait([
      for (final entry in _playerEffects.entries)
        if (entry.key.processingState != ProcessingState.idle)
          entry.value.equalizer.setEnabled(false).catchError((Object _) {}),
    ]);
  }

  Future<void> dispose() async {
    _rampGeneration++;
    _fadeRampTimer?.cancel();
    _cancelForwarding();
    await _gaplessErrorSubscription.cancel();
    await _fadeAErrorSubscription?.cancel();
    await _fadeBErrorSubscription?.cancel();
    await _errorIndexController.close();
    await _positionController.close();
    await _durationController.close();
    await _playingController.close();
    await _currentIndexController.close();
    await _processingStateController.close();
    await _sessionIdController.close();
    _playerEffects.clear();
    await _gaplessPlayer.dispose();
    await _fadeA?.dispose();
    await _fadeB?.dispose();
  }
}
