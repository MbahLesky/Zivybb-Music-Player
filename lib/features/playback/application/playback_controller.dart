import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/services/audio_player_service.dart';
import '../../../data/models/song.dart';
import '../../../data/repositories/playback_session_repository.dart';
import '../../../data/repositories/song_repository.dart';
import '../../settings/application/equalizer_controller.dart';
import '../../settings/application/settings_controller.dart';

final audioPlayerServiceProvider = Provider<AudioPlayerService>((ref) {
  final service = AudioPlayerService();
  ref.onDispose(service.dispose);
  return service;
});

/// How long a preview clip plays before auto-advancing (SRS F-4.1).
const previewClipDuration = Duration(seconds: 30);

/// How the Queue screen can sort the play queue.
enum QueueSort { title, artist, duration }

const _unset = Object();

/// Snapshot of the current playback queue and transport state.
class PlaybackState {
  const PlaybackState({
    this.queue = const [],
    this.currentIndex,
    this.isPlaying = false,
    this.position = Duration.zero,
    this.duration = Duration.zero,
    this.shuffleEnabled = false,
    this.previewModeEnabled = false,
    this.repeatMode = RepeatMode.off,
    this.speed = 1.0,
    this.pitch = 1.0,
    this.skipSilenceEnabled = false,
    this.loudnessGainDb = 0.0,
    this.sourcePlaylistId,
  });

  final List<Song> queue;
  final int? currentIndex;
  final bool isPlaying;
  final Duration position;
  final Duration duration;
  final bool shuffleEnabled;
  final bool previewModeEnabled;
  final RepeatMode repeatMode;
  final double speed;
  final double pitch;
  final bool skipSilenceEnabled;
  final double loudnessGainDb;

  /// The playlist this queue was played from, if any — lets the Now Playing
  /// screen's "more" menu offer "Remove from playlist" only when it makes
  /// sense. Cleared whenever a new queue starts from somewhere else (e.g.
  /// "shuffle all" from the library).
  final String? sourcePlaylistId;

  Song? get currentSong {
    final index = currentIndex;
    if (index == null || index < 0 || index >= queue.length) {
      return null;
    }
    return queue[index];
  }

  /// Pass [sourcePlaylistId] to change it, including to `null`. Omit it to
  /// leave it untouched.
  PlaybackState copyWith({
    List<Song>? queue,
    Object? currentIndex = _unset,
    bool? isPlaying,
    Duration? position,
    Duration? duration,
    bool? shuffleEnabled,
    bool? previewModeEnabled,
    RepeatMode? repeatMode,
    double? speed,
    double? pitch,
    bool? skipSilenceEnabled,
    double? loudnessGainDb,
    Object? sourcePlaylistId = _unset,
  }) {
    return PlaybackState(
      queue: queue ?? this.queue,
      currentIndex: identical(currentIndex, _unset)
          ? this.currentIndex
          : currentIndex as int?,
      isPlaying: isPlaying ?? this.isPlaying,
      position: position ?? this.position,
      duration: duration ?? this.duration,
      shuffleEnabled: shuffleEnabled ?? this.shuffleEnabled,
      previewModeEnabled: previewModeEnabled ?? this.previewModeEnabled,
      repeatMode: repeatMode ?? this.repeatMode,
      speed: speed ?? this.speed,
      pitch: pitch ?? this.pitch,
      skipSilenceEnabled: skipSilenceEnabled ?? this.skipSilenceEnabled,
      loudnessGainDb: loudnessGainDb ?? this.loudnessGainDb,
      sourcePlaylistId: identical(sourcePlaylistId, _unset)
          ? this.sourcePlaylistId
          : sourcePlaylistId as String?,
    );
  }
}

/// Drives the audio engine and exposes transport state to the UI.
class PlaybackController extends Notifier<PlaybackState> {
  late final AudioPlayerService _player;

  /// Guards against repeatedly calling `seekToNext` while position keeps
  /// reporting past [previewClipDuration] during the async gap before the
  /// track actually changes.
  bool _previewSkipPending = false;

  /// Tracks which song was most recently counted as played so paused session
  /// restores and queue reorders/removals don't inflate `playCount`.
  String? _lastRecordedSongId;

  /// Rate-limits session writes. Position updates arrive many times a
  /// second; persisting each one would hammer the database for no benefit,
  /// so the saved position is at most this stale.
  Timer? _sessionSaveTimer;
  static const _sessionSaveInterval = Duration(seconds: 5);

  @override
  PlaybackState build() {
    _player = ref.read(audioPlayerServiceProvider);

    final subscriptions = <StreamSubscription<void>>[
      _player.positionStream.listen(_onPosition),
      _player.durationStream.listen(
        (duration) =>
            state = state.copyWith(duration: duration ?? Duration.zero),
      ),
      _player.playingStream.listen((isPlaying) {
        final wasPlaying = state.isPlaying;
        state = state.copyWith(isPlaying: isPlaying);
        if (isPlaying && !wasPlaying) {
          _recordCurrentSongIfNeeded();
        }
      }),
      _player.currentIndexStream.listen((index) {
        if (index != null) {
          _previewSkipPending = false;
          state = state.copyWith(currentIndex: index);
          if (state.isPlaying) {
            _recordCurrentSongIfNeeded();
          }
        } else if (state.queue.isEmpty) {
          _lastRecordedSongId = null;
          state = state.copyWith(
            currentIndex: null,
            isPlaying: false,
            position: Duration.zero,
            duration: Duration.zero,
          );
        }
      }),
      _player.playbackErrorIndexStream.listen(_onPlaybackError),
    ];
    ref.onDispose(() {
      for (final subscription in subscriptions) {
        subscription.cancel();
      }
      _sessionSaveTimer?.cancel();
    });

    // Keep the engine's crossfade config in sync with the persisted setting.
    ref.listen(
      settingsStreamProvider.select(
        (s) => s.value == null
            ? null
            : (s.value!.crossfadeEnabled, s.value!.crossfadeDuration),
      ),
      (previous, next) {
        if (next != null) {
          _player.setCrossfadeSettings(enabled: next.$1, duration: next.$2);
        }
      },
      fireImmediately: true,
    );

    // Keep the device equalizer in sync with the selected preset.
    ref.listen(effectiveEqualizerBandGainsProvider, (previous, next) {
      if (next != null) {
        _player.applyEqualizerBandGains(next);
      } else {
        _player.disableEqualizer();
      }
    }, fireImmediately: true);

    return const PlaybackState();
  }

  void _recordCurrentSongIfNeeded() {
    final song = state.currentSong;
    if (song == null || song.id == _lastRecordedSongId) return;
    _lastRecordedSongId = song.id;
    unawaited(ref.read(songRepositoryProvider).recordPlayed(song.id));
  }

  void _onPosition(Duration position) {
    state = state.copyWith(position: position);
    _scheduleSessionSave();
    if (state.previewModeEnabled &&
        !_previewSkipPending &&
        position >= previewClipDuration) {
      _previewSkipPending = true;
      _player.seekToNext();
    }
  }

  /// Persists the session at most once per [_sessionSaveInterval].
  void _scheduleSessionSave() {
    if (_sessionSaveTimer?.isActive ?? false) return;
    _sessionSaveTimer = Timer(_sessionSaveInterval, saveSession);
  }

  /// Writes the current queue and transport settings so the next launch can
  /// resume them. Safe to call at any time; a no-op for an empty queue.
  Future<void> saveSession() async {
    final current = state;
    if (current.queue.isEmpty) return;
    await ref
        .read(playbackSessionRepositoryProvider)
        .save(
          PlaybackSession(
            songIds: [for (final song in current.queue) song.id],
            currentIndex: current.currentIndex ?? 0,
            position: current.position,
            shuffleEnabled: current.shuffleEnabled,
            repeatMode: current.repeatMode,
            speed: current.speed,
            sourcePlaylistId: current.sourcePlaylistId,
          ),
        );
  }

  /// Reloads the last session's queue, paused and seeked to where it left
  /// off, and reapplies shuffle/repeat/speed.
  ///
  /// Never starts playback — the user opened the app, they did not press
  /// play. Songs that have since left the library are dropped, and the
  /// resume point follows the song that was playing rather than its old
  /// index, so removals don't land the user on an unrelated track.
  Future<void> restoreSession() async {
    if (state.queue.isNotEmpty) return;

    final session = await ref.read(playbackSessionRepositoryProvider).load();
    if (session == null || session.songIds.isEmpty) return;

    final library = await ref.read(songRepositoryProvider).allSongs();
    final byId = {for (final song in library) song.id: song};
    final queue = [
      for (final id in session.songIds)
        if (byId[id] != null) byId[id]!,
    ];
    if (queue.isEmpty) return;

    final resumeSongId = session.currentSongId;
    final resumeIndex = resumeSongId == null
        ? 0
        : queue.indexWhere((song) => song.id == resumeSongId);
    final index = resumeIndex < 0 ? 0 : resumeIndex;

    state = state.copyWith(
      queue: List<Song>.unmodifiable(queue),
      currentIndex: index,
      shuffleEnabled: session.shuffleEnabled,
      repeatMode: session.repeatMode,
      speed: session.speed,
      position: session.position,
      sourcePlaylistId: session.sourcePlaylistId,
    );

    await _player.loadQueue(queue, initialIndex: index);
    await _player.setRepeatMode(session.repeatMode);
    await _player.setSpeed(session.speed);
    if (session.shuffleEnabled) {
      await _player.setShuffleModeEnabled(true);
    }
    // Only meaningful once the source is loaded, hence last.
    if (session.position > Duration.zero) {
      await _player.seek(session.position);
    }
  }

  /// Marks the failed track missing (SRS F-5.3). Skipping past a failed active
  /// track is handled by [AudioPlayerService] itself so crossfade and gapless
  /// engines share the same bounded retry budget without double-skipping.
  Future<void> _onPlaybackError(int index) async {
    if (index >= 0 && index < state.queue.length) {
      final song = state.queue[index];
      await ref.read(songRepositoryProvider).setMissing(song.id, true);
    }
  }

  /// Loads [queue] into the engine and starts playback at [startIndex].
  /// Pass [sourcePlaylistId] when playing from within a specific playlist
  /// so the Now Playing screen can offer "Remove from playlist"; omit it
  /// (or pass `null`) for queues with no such context, which also clears
  /// any previous one.
  Future<void> playQueue(
    List<Song> queue, {
    required int startIndex,
    String? sourcePlaylistId,
  }) async {
    if (queue.isEmpty) return;
    final copiedQueue = List<Song>.unmodifiable(queue);
    final clampedStart = startIndex.clamp(0, copiedQueue.length - 1);
    _previewSkipPending = false;
    _lastRecordedSongId = null;
    state = state.copyWith(
      queue: copiedQueue,
      currentIndex: clampedStart,
      position: Duration.zero,
      sourcePlaylistId: sourcePlaylistId,
    );
    await _player.loadQueue(copiedQueue, initialIndex: clampedStart);
    await _player.play();
    unawaited(saveSession());
  }

  /// Inserts [songs] immediately after the currently playing track (or starts
  /// playing them right away if the queue is currently empty).
  Future<void> playNext(List<Song> songs) async {
    if (songs.isEmpty) return;
    if (state.queue.isEmpty) {
      await playQueue(songs, startIndex: 0);
      return;
    }
    final insertIndex = ((state.currentIndex ?? -1) + 1).clamp(
      0,
      state.queue.length,
    );
    final newQueue = List<Song>.unmodifiable(
      [...state.queue]..insertAll(insertIndex, songs),
    );
    final currentIdx = state.currentIndex;
    final adjustedIndex = currentIdx != null && insertIndex <= currentIdx
        ? currentIdx + songs.length
        : currentIdx;
    state = state.copyWith(queue: newQueue, currentIndex: adjustedIndex);
    await _player.insertQueueItems(insertIndex, songs, playNext: true);
    unawaited(saveSession());
  }

  /// Single-song convenience wrapper for [playNext].
  Future<void> playNextSong(Song song) => playNext([song]);

  /// Appends [songs] to the end of the active playback queue (or starts
  /// playing them right away if the queue is currently empty).
  Future<void> addToQueue(List<Song> songs) async {
    if (songs.isEmpty) return;
    if (state.queue.isEmpty) {
      await playQueue(songs, startIndex: 0);
      return;
    }
    final insertIndex = state.queue.length;
    final newQueue = List<Song>.unmodifiable([...state.queue, ...songs]);
    state = state.copyWith(queue: newQueue);
    await _player.insertQueueItems(insertIndex, songs);
    unawaited(saveSession());
  }

  /// Single-song convenience wrapper for [addToQueue].
  Future<void> addSongToQueue(Song song) => addToQueue([song]);

  /// Shuffles [queue] and plays it from the start, enabling shuffle mode
  /// if it isn't already on. Backs the home screen's "shuffle all" action
  /// and the folder/playlist shuffle headers (which pass
  /// [sourcePlaylistId] so "Remove from playlist" stays available).
  Future<void> shuffleAndPlay(
    List<Song> queue, {
    String? sourcePlaylistId,
  }) async {
    if (queue.isEmpty) return;
    final shuffled = List<Song>.of(queue)..shuffle();
    await playQueue(
      shuffled,
      startIndex: 0,
      sourcePlaylistId: sourcePlaylistId,
    );
    // Enable shuffle after loading so the chosen first track stays at the
    // front rather than being re-shuffled before playback starts.
    if (!state.shuffleEnabled) {
      await toggleShuffle();
    }
  }

  /// Jumps to [index] in the current queue (Queue screen tap-to-play).
  Future<void> skipToIndex(int index) async {
    if (index < 0 || index >= state.queue.length) return;
    _lastRecordedSongId = null;
    state = state.copyWith(currentIndex: index);
    await _player.skipToIndex(index);
    unawaited(saveSession());
  }

  Future<void> togglePlayPause() => state.isPlaying ? pause() : play();

  Future<void> play() => _player.play();

  Future<void> pause() => _player.pause();

  Future<void> next() => _player.seekToNext();

  Future<void> previous() => _player.seekToPrevious();

  Future<void> seek(Duration position) => _player.seek(position);

  /// Seeks [offset] forward (or backward when negative) from the current
  /// position, clamped to the track bounds (Now Playing's seek-step
  /// buttons).
  Future<void> seekBy(Duration offset) async {
    var target = state.position + offset;
    if (target < Duration.zero) target = Duration.zero;
    if (state.duration > Duration.zero && target > state.duration) {
      target = state.duration;
    }
    await _player.seek(target);
  }

  Future<void> toggleShuffle() => setShuffleModeEnabled(!state.shuffleEnabled);

  Future<void> setShuffleModeEnabled(bool enabled) async {
    if (enabled == state.shuffleEnabled) return;
    await _player.setShuffleModeEnabled(enabled);
    state = state.copyWith(shuffleEnabled: enabled);
    unawaited(saveSession());
  }

  void togglePreviewMode() {
    state = state.copyWith(previewModeEnabled: !state.previewModeEnabled);
  }

  /// Cycles Off -> Repeat all -> Repeat one -> Off, for a single tap-to-cycle
  /// repeat button.
  Future<void> cycleRepeatMode() {
    final next = switch (state.repeatMode) {
      RepeatMode.off => RepeatMode.all,
      RepeatMode.all => RepeatMode.one,
      RepeatMode.one => RepeatMode.off,
    };
    return setRepeatMode(next);
  }

  Future<void> setRepeatMode(RepeatMode mode) async {
    if (mode == state.repeatMode) return;
    await _player.setRepeatMode(mode);
    state = state.copyWith(repeatMode: mode);
    unawaited(saveSession());
  }

  Future<void> setSpeed(double speed, {bool persist = true}) async {
    await _player.setSpeed(speed);
    state = state.copyWith(speed: speed);
    if (persist) unawaited(saveSession());
  }

  Future<void> setPitch(double pitch) async {
    await _player.setPitch(pitch);
    state = state.copyWith(pitch: pitch);
  }

  Future<void> setSkipSilenceEnabled(bool enabled) async {
    await _player.setSkipSilenceEnabled(enabled);
    state = state.copyWith(skipSilenceEnabled: enabled);
  }

  Future<void> setLoudnessGainDb(double gainDb) async {
    final clamped = gainDb.clamp(0.0, 15.0);
    await _player.setLoudnessGainDb(clamped);
    state = state.copyWith(loudnessGainDb: clamped);
  }

  /// Jumps straight to [index] in the queue (Queue screen "play now").
  Future<void> playAt(int index) async {
    if (index < 0 || index >= state.queue.length) return;
    _lastRecordedSongId = null;
    state = state.copyWith(currentIndex: index);
    await _player.jumpTo(index);
    await _player.play();
    unawaited(saveSession());
  }

  /// Moves the queue item at [oldIndex] to [newIndex] (Queue screen
  /// reorder). [newIndex] follows `ReorderableListView.onReorderItem`'s
  /// convention: already adjusted for the item's removal, usable directly.
  Future<void> reorderQueue(int oldIndex, int newIndex) async {
    if (oldIndex == newIndex) return;
    if (oldIndex < 0 || oldIndex >= state.queue.length) return;
    if (newIndex < 0 || newIndex >= state.queue.length) return;

    final newQueue = [...state.queue];
    final item = newQueue.removeAt(oldIndex);
    newQueue.insert(newIndex, item);

    final currentIdx = state.currentIndex;
    final int? adjustedIndex;
    if (currentIdx == null) {
      adjustedIndex = null;
    } else if (oldIndex == currentIdx) {
      adjustedIndex = newIndex;
    } else if (oldIndex < currentIdx && newIndex >= currentIdx) {
      adjustedIndex = currentIdx - 1;
    } else if (oldIndex > currentIdx && newIndex <= currentIdx) {
      adjustedIndex = currentIdx + 1;
    } else {
      adjustedIndex = currentIdx;
    }

    state = state.copyWith(
      queue: List<Song>.unmodifiable(newQueue),
      currentIndex: adjustedIndex,
    );
    await _player.moveQueueItem(oldIndex, newIndex);
    unawaited(saveSession());
  }

  /// Removes the queue item at [index] (Queue screen remove).
  Future<void> removeFromQueue(int index) async {
    if (index < 0 || index >= state.queue.length) return;

    final newQueue = [...state.queue]..removeAt(index);
    if (newQueue.isEmpty) {
      _lastRecordedSongId = null;
      state = state.copyWith(
        queue: const [],
        currentIndex: null,
        isPlaying: false,
        position: Duration.zero,
        duration: Duration.zero,
      );
      await _player.removeQueueItem(index);
      unawaited(ref.read(playbackSessionRepositoryProvider).clear());
      return;
    }

    final currentIdx = state.currentIndex;
    final int? adjustedIndex;
    if (currentIdx == null) {
      adjustedIndex = null;
    } else if (index < currentIdx) {
      adjustedIndex = currentIdx - 1;
    } else if (index == currentIdx) {
      _lastRecordedSongId = null;
      adjustedIndex = index.clamp(0, newQueue.length - 1);
    } else {
      adjustedIndex = currentIdx;
    }
    state = state.copyWith(
      queue: List<Song>.unmodifiable(newQueue),
      currentIndex: adjustedIndex,
    );
    await _player.removeQueueItem(index);
    unawaited(saveSession());
  }

  /// Removes every occurrence of [songId] from the active playback queue
  /// (e.g. when a song is removed from the library or deleted from the
  /// device), advancing or stopping playback if it was the current track.
  Future<void> removeSongById(String songId) async {
    for (var i = state.queue.length - 1; i >= 0; i--) {
      if (state.queue[i].id == songId) {
        await removeFromQueue(i);
      }
    }
  }

  /// Drops any queued tracks whose IDs are no longer in [validSongIds] (e.g.
  /// after toggling video inclusion off or narrowing library sources).
  Future<void> pruneSongsNotIn(Set<String> validSongIds) async {
    for (var i = state.queue.length - 1; i >= 0; i--) {
      if (!validSongIds.contains(state.queue[i].id)) {
        await removeFromQueue(i);
      }
    }
  }

  /// Scrambles the queue into a fresh random order and restarts playback
  /// from the top of the new order (Queue screen shuffle).
  Future<void> scrambleQueueAndPlay() async {
    if (state.queue.isEmpty) return;
    final scrambled = [...state.queue]..shuffle();
    await playQueue(
      scrambled,
      startIndex: 0,
      sourcePlaylistId: state.sourcePlaylistId,
    );
  }

  /// Sorts the queue by [sort] without interrupting the current track.
  Future<void> sortQueue(QueueSort sort) async {
    if (state.queue.isEmpty) return;
    final currentIdx = state.currentIndex;
    final current = state.currentSong;
    var currentOccurrence = 0;
    if (current != null && currentIdx != null) {
      for (var i = 0; i < currentIdx && i < state.queue.length; i++) {
        if (state.queue[i] == current) currentOccurrence++;
      }
    }

    final sorted = [...state.queue]
      ..sort(switch (sort) {
        QueueSort.title => (a, b) => a.title.toLowerCase().compareTo(
          b.title.toLowerCase(),
        ),
        QueueSort.artist => (a, b) => a.artist.toLowerCase().compareTo(
          b.artist.toLowerCase(),
        ),
        QueueSort.duration => (a, b) => a.duration.compareTo(b.duration),
      });

    int? newCurrentIndex;
    if (current != null) {
      var seen = 0;
      for (var i = 0; i < sorted.length; i++) {
        if (sorted[i] == current) {
          if (seen == currentOccurrence) {
            newCurrentIndex = i;
            break;
          }
          seen++;
        }
      }
      newCurrentIndex ??= sorted.indexOf(current);
      if (newCurrentIndex < 0) newCurrentIndex = 0;
    }

    state = state.copyWith(
      queue: List<Song>.unmodifiable(sorted),
      currentIndex: newCurrentIndex,
    );
    await _player.setQueueOrder(sorted);
    unawaited(saveSession());
  }
}

final playbackControllerProvider =
    NotifierProvider<PlaybackController, PlaybackState>(PlaybackController.new);
