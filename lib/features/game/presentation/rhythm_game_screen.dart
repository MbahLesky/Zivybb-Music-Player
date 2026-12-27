import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import '../../../core/services/audio_visualizer_service.dart';
import '../../../core/theme/app_gradients.dart';
import '../../../data/models/app_settings.dart';
import '../../../data/models/song.dart';
import '../../../data/repositories/game_score_repository.dart';
import '../../../data/repositories/song_repository.dart';
import '../../../shared/widgets/song_artwork.dart';
import '../../playback/application/playback_controller.dart';
import '../../settings/application/settings_controller.dart';
import '../../visualizer/application/visualizer_source_controller.dart';
import '../application/beat_detector.dart';
import '../application/game_clock.dart';
import '../application/game_scoring.dart';
import '../application/simulated_beat_source.dart';
import '../application/tile_geometry.dart';
import '../application/tile_planner.dart';
import 'rhythm_tile_painter.dart';

/// Rhythm mode: tap the tiles the music throws at you.
///
/// Three parts, top to bottom — artwork (which will later carry an ad), then
/// the title, scores and transport, then the board filling everything left.
/// The board goes last so it gets the tall end of the screen and so the
/// controls never move as tiles come and go. Everything about the tiles' look
/// comes from the visualizer settings, because this is meant to read as a
/// playable version of the visualizer rather than a separate game.
///
/// **What this is and is not.** The Android capture reports audio that has
/// already been rendered, so a tile can never land on the beat that created
/// it — the gap runs to about a second once capture, the wait for the beat's
/// sustain to finish, and the tile's own fall are added up. Fall time is
/// therefore snapped to a whole number of beat periods when one can be
/// estimated, so tiles land on a *later* beat and tapping along still lands
/// in time with the music. Judging happens purely on the game clock against
/// each tile's own arrival, never against audio position, so within the game
/// the timing is exact.
class RhythmGameScreen extends ConsumerStatefulWidget {
  const RhythmGameScreen({super.key});

  @override
  ConsumerState<RhythmGameScreen> createState() => _RhythmGameScreenState();
}

class _RhythmGameScreenState extends ConsumerState<RhythmGameScreen> {
  /// Lifted here so the board can write scores and the transport row can read
  /// them without either rebuilding the other.
  final ValueNotifier<RunScore> _run = ValueNotifier(const RunScore());

  /// Whether the tiles are coming from the stand-in pattern rather than the
  /// song. Written by the board — only it knows whether the real capture is
  /// actually producing beats, as opposed to merely being attached — and read
  /// by the banner.
  final ValueNotifier<bool> _simulated = ValueNotifier(true);

  @override
  void initState() {
    super.initState();
    // Keep the screen awake only while music is actively playing so pausing
    // lets the display sleep normally.
    ref.listenManual<bool>(
      playbackControllerProvider.select((state) => state.isPlaying),
      (_, isPlaying) {
        if (isPlaying) {
          WakelockPlus.enable();
        } else {
          WakelockPlus.disable();
        }
      },
      fireImmediately: true,
    );
  }

  @override
  void dispose() {
    WakelockPlus.disable();
    _run.dispose();
    _simulated.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final queuedSong = ref.watch(
      playbackControllerProvider.select((state) => state.currentSong),
    );
    final song = queuedSong == null
        ? null
        : ref.watch(songStreamProvider(queuedSong.id)).value ?? queuedSong;
    final difficulty = ref.watch(rhythmDifficultyProvider);
    final isFullScreen = ref.watch(rhythmFullScreenProvider);

    return Scaffold(
      extendBodyBehindAppBar: true,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
        leading: const BackButton(),
        title: song == null
            ? const Text('Rhythm mode')
            : _AppBarScoreHeader(song: song, run: _run),
        actions: [
          PopupMenuButton<RhythmDifficulty>(
            tooltip: 'Difficulty (${difficulty.label})',
            initialValue: difficulty,
            onSelected: (selected) => ref
                .read(settingsControllerProvider.notifier)
                .setRhythmDifficulty(selected),
            itemBuilder: (context) => [
              for (final level in RhythmDifficulty.values)
                PopupMenuItem(
                  value: level,
                  child: Row(
                    children: [
                      Icon(
                        level == difficulty
                            ? Icons.radio_button_checked
                            : Icons.radio_button_off,
                        size: 18,
                        color: level == difficulty
                            ? scheme.primary
                            : scheme.onSurfaceVariant,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              level.label,
                              style: const TextStyle(
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            Text(
                              level.description,
                              style: Theme.of(context).textTheme.bodySmall,
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
            ],
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: Chip(
                visualDensity: VisualDensity.compact,
                avatar: const Icon(Icons.speed, size: 16),
                label: Text(difficulty.label),
              ),
            ),
          ),
        ],
      ),
      body: DecoratedBox(
        decoration: BoxDecoration(gradient: AppGradients.surface(scheme)),
        child: song == null
            ? const SafeArea(
                child: Center(child: Text('Play something to start a run.')),
              )
            : Column(
                children: [
                  Expanded(
                    child: isFullScreen
                        ? Stack(
                            children: [
                              Positioned.fill(
                                child: _TileField(
                                  song: song,
                                  run: _run,
                                  simulated: _simulated,
                                ),
                              ),
                              Positioned(
                                top:
                                    MediaQuery.paddingOf(context).top +
                                    kToolbarHeight +
                                    4,
                                left: 12,
                                right: 12,
                                child: _SimulatedSourceBanner(
                                  simulated: _simulated,
                                ),
                              ),
                            ],
                          )
                        : Column(
                            children: [
                              SizedBox(
                                height:
                                    MediaQuery.paddingOf(context).top +
                                    kToolbarHeight,
                              ),
                              _ArtworkPanel(song: song),
                              _SimulatedSourceBanner(simulated: _simulated),
                              Expanded(
                                child: _TileField(
                                  song: song,
                                  run: _run,
                                  simulated: _simulated,
                                ),
                              ),
                            ],
                          ),
                  ),
                  _BottomTransportControls(song: song),
                ],
              ),
      ),
    );
  }
}

/// Live points, best score, and combo badge displayed in the AppBar.
class _AppBarScoreHeader extends ConsumerWidget {
  const _AppBarScoreHeader({required this.song, required this.run});

  final Song song;
  final ValueNotifier<RunScore> run;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final best = ref.watch(gameScoreStreamProvider(song.id)).value;

    return ValueListenableBuilder<RunScore>(
      valueListenable: run,
      builder: (context, score, _) {
        final isNewHigh =
            best != null && best.highScore > 0 && score.score > best.highScore;

        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              'Rhythm mode',
              style: theme.textTheme.titleSmall?.copyWith(
                fontWeight: FontWeight.w700,
                shadows: [
                  Shadow(
                    color: Colors.black.withValues(alpha: 0.7),
                    blurRadius: 4,
                  ),
                ],
              ),
            ),
            const SizedBox(height: 1),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 2,
                    ),
                    decoration: BoxDecoration(
                      color: Colors.black.withValues(alpha: 0.45),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(
                        color: theme.colorScheme.outlineVariant.withValues(
                          alpha: 0.25,
                        ),
                      ),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          'Score ${score.score}',
                          style: theme.textTheme.labelMedium?.copyWith(
                            fontWeight: FontWeight.w800,
                            color: Colors.white,
                          ),
                        ),
                        const SizedBox(width: 8),
                        Text(
                          'Best ${best?.highScore ?? 0}',
                          style: theme.textTheme.labelSmall?.copyWith(
                            fontWeight: FontWeight.w600,
                            color: Colors.white70,
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (isNewHigh) ...[
                    const SizedBox(width: 6),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: theme.colorScheme.primaryContainer,
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Text(
                        'NEW BEST!',
                        style: theme.textTheme.labelSmall?.copyWith(
                          fontWeight: FontWeight.w900,
                          color: theme.colorScheme.onPrimaryContainer,
                        ),
                      ),
                    ),
                  ],
                  if (score.combo > 1) ...[
                    const SizedBox(width: 6),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: theme.colorScheme.primary.withValues(alpha: 0.9),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Text(
                        'Combo ×${score.combo}',
                        style: theme.textTheme.labelSmall?.copyWith(
                          fontWeight: FontWeight.w800,
                          color: theme.colorScheme.onPrimary,
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ],
        );
      },
    );
  }
}

/// Part 1 — the artwork.
///
/// Fixed height on purpose: an ad is meant to sit in this box later, and a
/// panel that changes height would relayout the board underneath it.
class _ArtworkPanel extends StatelessWidget {
  const _ArtworkPanel({required this.song});

  static const _heightFraction = 0.24;

  final Song song;

  @override
  Widget build(BuildContext context) {
    final height = MediaQuery.sizeOf(context).height * _heightFraction;
    final size = height - 24;

    return SizedBox(
      height: height,
      child: Center(
        child: SongArtwork(
          song: song,
          size: size < 0 ? 0 : size,
          borderRadius: 18,
          iconSize: 40,
        ),
      ),
    );
  }
}

/// Says plainly when the tiles are not following the song.
///
/// Without the opt-in Android capture there is no real audio to read, and the
/// stand-in pattern has nothing to do with the track. The game stays playable
/// in that case, but it must not imply it is hearing anything.
///
/// Driven by [simulated] — what the board actually ended up using — rather
/// than by whether a capture is attached. On some devices the capture attaches
/// and then reports silence, and a banner keyed off attachment alone would
/// claim the tiles were following a song they were not.
class _SimulatedSourceBanner extends ConsumerWidget {
  const _SimulatedSourceBanner({required this.simulated});

  final ValueNotifier<bool> simulated;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return ValueListenableBuilder<bool>(
      valueListenable: simulated,
      builder: (context, isSimulated, _) =>
          isSimulated ? _banner(context, ref) : const SizedBox.shrink(),
    );
  }

  Widget _banner(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final supported = ref.watch(audioVisualizerServiceProvider).isSupported;
    // Attached but producing nothing is a different situation from never
    // having been switched on, and only one of the two has a useful button.
    final attached = ref.watch(realVisualizerActiveProvider);

    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          color: scheme.tertiaryContainer,
          borderRadius: BorderRadius.circular(14),
        ),
        child: Row(
          children: [
            Icon(
              Icons.info_outline,
              size: 18,
              color: scheme.onTertiaryContainer,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(switch ((supported, attached)) {
                (false, _) =>
                  'Simulated beat — reading real audio is only available '
                      'on Android.',
                (true, true) =>
                  "Simulated beat — this device's audio capture isn't "
                      'reporting anything to follow.',
                (true, false) =>
                  'Simulated beat — these tiles follow a stand-in pattern, '
                      'not this song.',
              }, style: TextStyle(color: scheme.onTertiaryContainer)),
            ),
            if (supported && !attached) ...[
              const SizedBox(width: 8),
              TextButton(
                onPressed: () => _enableRealAudio(context, ref),
                child: const Text('Use real audio'),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Future<void> _enableRealAudio(BuildContext context, WidgetRef ref) async {
    final messenger = ScaffoldMessenger.of(context);
    final enabled = await ref
        .read(settingsControllerProvider.notifier)
        .setRealVisualizerEnabled(true);
    if (!enabled) {
      // The controller already leaves the setting off when the microphone
      // permission is refused; say so rather than looking inert.
      messenger.showSnackBar(
        const SnackBar(
          content: Text('Permission denied, so the beat stays simulated.'),
        ),
      );
    }
  }
}

class _ActiveHold {
  _ActiveHold({
    required this.pointerId,
    required this.tile,
    required this.lane,
    required this.startMs,
    required this.totalHoldMs,
    required this.lastTickMs,
  });

  final int pointerId;
  final GameTile tile;
  final int lane;
  final double startMs;
  final double totalHoldMs;
  double lastTickMs;
}

/// Part 2 — the board.
///
/// Owns everything that moves at frame rate and never calls `setState`: the
/// painter repaints off a [Listenable], and the score goes out through a
/// [ValueNotifier]. A `setState` per frame here would rebuild the artwork and
/// the transport row sixty times a second for nothing.
class _TileField extends ConsumerStatefulWidget {
  const _TileField({
    required this.song,
    required this.run,
    required this.simulated,
  });

  final Song song;
  final ValueNotifier<RunScore> run;

  /// Set to true whenever the board is running on the stand-in pattern, so
  /// the banner above can say so.
  final ValueNotifier<bool> simulated;

  @override
  ConsumerState<_TileField> createState() => _TileFieldState();
}

class _TileFieldState extends ConsumerState<_TileField>
    with SingleTickerProviderStateMixin {
  static const _laneCount = 4;
  static const _hitLineFraction = 0.82;

  /// Keeps the board from becoming a wall on a dense track, and caps the
  /// per-frame painting cost.
  static const _maxTiles = 32;

  /// How long a tap's verdict stays on screen.
  static const _judgementLinger = Duration(milliseconds: 550);

  late final Ticker _ticker = createTicker(_onTick);
  final ValueNotifier<int> _repaint = ValueNotifier(0);

  /// The most recent tap's verdict and when it happened, so the overlay can
  /// fade it out on the game clock rather than running a second animation.
  final ValueNotifier<({HitJudgement judgement, double atMs})?> _judgement =
      ValueNotifier(null);
  final GameClock _clock = GameClock();
  final List<GameTile> _tiles = [];
  final Map<int, _ActiveHold> _activeHolds = {};
  final Map<int, double> _flashes = {};
  final List<HitEffect> _hitEffects = [];
  final List<Duration> _recentOnsets = [];
  double _lastHitLineY = 0.0;

  late BeatDetector _detector;
  late SimulatedBeatSource _simulated;
  late GameScoreRepository _scores;

  /// How long the board may sit empty when a capture is attached before the
  /// stand-in pattern takes over.
  ///
  /// The capture can attach and then report a frozen/zero signal on some OEMs.
  /// Waiting 2s avoids spawning premature fake tiles during a song's opening
  /// silence while still recovering if the capture never produces a signal.
  static const _silenceBeforeFallback = Duration(milliseconds: 2000);

  /// A position change larger than this is a seek, not ordinary progress.
  static const _seekTolerance = Duration(seconds: 1);

  RhythmDifficulty _difficulty = RhythmDifficulty.medium;
  Duration _travel = TileGeometry.defaultTravel;
  Duration _simulatedCursor = Duration.zero;

  /// The playhead the last stand-in generation ran against, for spotting a
  /// seek. Null until the first one.
  Duration? _lastSimulatedPosition;
  int _nextTileId = 0;
  String? _runSongId;
  bool _committed = false;

  /// Game-clock time of the last beat the *real* detector produced, used to
  /// decide when to fall back and when to hand control back.
  double? _lastRealBeatMs;

  /// Whether the attached audio capture has delivered any varying signal on
  /// this track. Once true, the capture is known to be working, so quiet
  /// intros, verses, and pauses stay genuinely quiet instead of triggering
  /// simulated fallback beats.
  bool _everReceivedRealSignal = false;
  List<double>? _previousRawBands;

  @override
  void initState() {
    super.initState();
    _scores = ref.read(gameScoreRepositoryProvider);
    _startRun(widget.song);
    _ticker.start();

    // Real capture frames. `listenManual` rather than `watch` so a 20 Hz feed
    // never rebuilds a widget.
    ref.listenManual<List<double>?>(visualizerSourceControllerProvider, (
      _,
      bands,
    ) {
      if (bands == null) return;
      _onBands(bands);
    });

    ref.listenManual<Duration>(
      playbackControllerProvider.select((state) => state.position),
      (previous, position) {
        final playback = ref.read(playbackControllerProvider);
        final song = playback.currentSong;
        // Going back over a stretch already played ends the run and starts
        // another. Scoring straight on let one good chorus, rewound or left
        // on repeat, build a high score no single playthrough could reach. A
        // jump that comes with a new track is that listener's business.
        if (song != null &&
            song.id == _runSongId &&
            previous != null &&
            previous - position > _seekTolerance) {
          _commitRun();
          _startRun(song);
        }
        _clock.sync(position, speed: playback.speed);
      },
      fireImmediately: true,
    );

    ref.listenManual<bool>(
      playbackControllerProvider.select((state) => state.isPlaying),
      (_, playing) {
        playing ? _clock.resume() : _clock.pause();
        // One last frame on pause so the board settles at its frozen state,
        // then nothing: a stopped clock would otherwise have the ticker
        // repainting an identical picture sixty times a second.
        if (playing) {
          if (!_ticker.isActive) _ticker.start();
        } else {
          _repaint.value++;
          if (_ticker.isActive) _ticker.stop();
        }
      },
      fireImmediately: true,
    );

    ref.listenManual<String?>(
      playbackControllerProvider.select((state) => state.currentSong?.id),
      (_, songId) {
        if (songId == null || songId == _runSongId) return;
        _commitRun();
        final song = ref.read(playbackControllerProvider).currentSong;
        if (song != null) _startRun(song);
      },
    );

    ref.listenManual<RhythmDifficulty>(rhythmDifficultyProvider, (
      _,
      difficulty,
    ) {
      if (difficulty == _difficulty) return;
      _difficulty = difficulty;
      _travel = difficulty.travelDuration;
      _detector = BeatDetector(
        config: BeatDetectorConfig.from(
          ref.read(visualizerTuningProvider),
          difficulty: difficulty,
        ),
      );
      final songId = _runSongId;
      if (songId != null) {
        _simulated = SimulatedBeatSource(
          seed: songId.hashCode,
          difficulty: difficulty,
        );
      }
    });
  }

  @override
  void dispose() {
    _ticker.dispose();
    _commitRun();
    _repaint.dispose();
    _judgement.dispose();
    super.dispose();
  }

  void _startRun(Song song) {
    _runSongId = song.id;
    _committed = false;
    _tiles.clear();
    _activeHolds.clear();
    _flashes.clear();
    _hitEffects.clear();
    _recentOnsets.clear();
    _difficulty = ref.read(rhythmDifficultyProvider);
    _travel = _difficulty.travelDuration;
    _lastRealBeatMs = null;
    _everReceivedRealSignal = false;
    _previousRawBands = null;
    _detector = BeatDetector(
      config: BeatDetectorConfig.from(
        ref.read(visualizerTuningProvider),
        difficulty: _difficulty,
      ),
    );
    _simulated = SimulatedBeatSource(
      seed: song.id.hashCode,
      difficulty: _difficulty,
    );
    _clock.reset();
    final playback = ref.read(playbackControllerProvider);
    _clock.sync(playback.position, speed: playback.speed);
    // Seeded from where the track actually is, not from zero: a cursor left
    // at zero would emit every beat since the start of the song on entry.
    _simulatedCursor = _clock.audioPosition;
    _lastSimulatedPosition = null;
    widget.run.value = const RunScore();
  }

  /// Stores the finished run. Guarded because both a track change and
  /// `dispose` can reach it, and a run must only be recorded once.
  void _commitRun() {
    _activeHolds.clear();
    if (_committed) return;
    _committed = true;
    final songId = _runSongId;
    final score = widget.run.value;
    if (songId == null || score.judged == 0) return;
    // Deliberately not awaited: this runs on the dispose path, where there is
    // nothing left to report a failure to.
    _scores.recordRun(songId, score: score.score, maxCombo: score.bestCombo);
  }

  bool _isTileHeld(int tileId) {
    for (final hold in _activeHolds.values) {
      if (hold.tile.id == tileId) return true;
    }
    return false;
  }

  void _onBands(List<double> bands) {
    final prev = _previousRawBands;
    _previousRawBands = List<double>.of(bands, growable: false);
    if (prev != null && !_everReceivedRealSignal) {
      var maxDiff = 0.0;
      final len = math.min(bands.length, prev.length);
      for (var i = 0; i < len; i++) {
        final diff = (bands[i] - prev[i]).abs();
        if (diff > maxDiff) maxDiff = diff;
      }
      if (maxDiff > 0.004) {
        _everReceivedRealSignal = true;
        widget.simulated.value = false;
      }
    }

    final playback = ref.read(playbackControllerProvider);
    final duration = playback.duration;
    final position = _clock.audioPosition;
    if (duration > const Duration(seconds: 5) &&
        position >= duration - const Duration(milliseconds: 2200)) {
      // Song is in its concluding outro; stop spawning beats so the board clears.
      return;
    }

    // Energy threshold: avoid phantom beats during silent/quiet gaps.
    if (bands.isNotEmpty) {
      final avgEnergy = bands.reduce((a, b) => a + b) / bands.length;
      if (avgEnergy < 0.035) {
        return;
      }
    }

    final events = _detector.add(
      BandFrame(bands: bands, position: _clock.audioPosition),
    );
    if (events.isEmpty) return;
    if (_lastRealBeatMs == null && widget.simulated.value) {
      // Real beats have arrived after a simulated fallback; clear stand-in
      // tiles so the board strictly reflects the actual music from here on.
      _tiles.clear();
    }
    _lastRealBeatMs = _clock.nowMs;
    _everReceivedRealSignal = true;
    // A capture that has started producing takes the board back.
    widget.simulated.value = false;
    for (final event in events) {
      _spawn(event);
    }
  }

  /// Adds a tile for [event].
  ///
  /// [hitAtMs] is for beats that are still in the *future* — the stand-in
  /// pattern is generated a fall-time ahead, so each of its beats knows
  /// exactly when it should land and a window of them spreads out down the
  /// board. Real onsets have no such luxury: the capture only reports what has
  /// already played, so they take the default of "one fall from now", with the
  /// fall snapped to a whole number of beat periods so the tile still lands on
  /// a beat. See the class doc.
  void _spawn(BeatEvent event, {double? hitAtMs}) {
    _recentOnsets.add(event.position);
    if (_recentOnsets.length > 24) _recentOnsets.removeAt(0);

    _travel = TileGeometry.quantiseTravel(
      _difficulty.travelDuration,
      estimateBeatPeriod(_recentOnsets),
    );

    if (_tiles.length >= math.min(_maxTiles, _difficulty.maxLiveTiles)) return;
    final now = _clock.nowMs;
    final hitMs = hitAtMs ?? now + _travel.inMilliseconds;
    TilePlanner.place(
      _tiles,
      isHeld: _isTileHeld,
      GameTile(
        id: _nextTileId++,
        lane: event.lane.clamp(0, _laneCount - 1),
        spawnMs: now,
        hitMs: hitMs,
        // The board's fall time as it stands *now*, captured per tile, so
        // re-estimating the beat period later moves nothing already on screen.
        //
        // Not the gap between now and the arrival: a stand-in beat due sooner
        // than a full fall is one that has notionally already fallen part of
        // the way, and should enter partway down. Using its own short gap as
        // the fall would instead start it at the very top and slam it to the
        // line in a fraction of a second.
        travelMs: _travel.inMilliseconds.toDouble(),
        sustain: event.sustain,
        level: event.level,
        strength: event.strength,
      ),
    );
  }

  /// Whether the stand-in pattern should be driving the board right now.
  ///
  /// True when there is no capture at all, or when an attached capture has
  /// emitted neither a real beat nor any varying signal for
  /// [_silenceBeforeFallback]. Once the capture has proven it is delivering
  /// real audio for the track, quiet intros, verses, and pauses stay quiet
  /// rather than spawning fake beats.
  bool get _needsSimulatedBeats {
    if (ref.read(visualizerSourceControllerProvider) == null) return true;
    if (_everReceivedRealSignal || _lastRealBeatMs != null) return false;
    return _clock.nowMs > _silenceBeforeFallback.inMilliseconds;
  }

  /// Lays down the stand-in pattern's beats for the stretch of song about to
  /// play.
  ///
  /// Generated a fall-time *ahead* of the playhead, so each tile can be given
  /// the exact moment its beat lands and a whole window of them arrives
  /// spread down the board rather than stacked on one instant.
  void _generateSimulatedBeats() {
    if (!_needsSimulatedBeats) return;
    widget.simulated.value = true;

    final position = _clock.audioPosition;
    final duration = ref.read(playbackControllerProvider).duration;

    if (position < const Duration(milliseconds: 600)) return;
    if (duration > const Duration(seconds: 5) &&
        position >= duration - const Duration(milliseconds: 2200)) {
      return;
    }

    final previous = _lastSimulatedPosition;
    _lastSimulatedPosition = position;

    // A seek — or the clock's first resync away from zero — lands the playhead
    // somewhere unrelated to what the cursor has already covered. Anything
    // else is ordinary progress, and the cursor must only ever move *forward*
    // through it: winding it back would re-emit beats already on the board as
    // duplicate tiles, which is what a shrinking fall time used to do.
    final jumped =
        previous == null || (position - previous).abs() > _seekTolerance;
    if (jumped || _simulatedCursor < position) _simulatedCursor = position;

    final until = position + _travel;
    if (until <= _simulatedCursor) return;

    for (final event in _simulated.eventsBetween(_simulatedCursor, until)) {
      final aheadMs = (event.position - position).inMilliseconds.toDouble();
      _spawn(event, hitAtMs: _clock.nowMs + (aheadMs < 0 ? 0 : aheadMs));
    }
    _simulatedCursor = until;
  }

  void _onTick(Duration elapsed) {
    _clock.tick(elapsed);

    if (_clock.isRunning) {
      widget.simulated.value = _needsSimulatedBeats;
      _generateSimulatedBeats();
    }

    final now = _clock.nowMs;
    const config = ScoringConfig();

    // Process active holds: ticking score points and auto-completion
    final completedHolds = <int>[];
    for (final hold in _activeHolds.values) {
      final elapsedHold = now - hold.startMs;
      if (now - hold.lastTickMs >= 100) {
        hold.lastTickMs = now;
        widget.run.value = widget.run.value.applyHoldTick(20);
        _flashes[hold.lane] = now;
      }
      if (elapsedHold >= hold.totalHoldMs) {
        completedHolds.add(hold.pointerId);
      }
    }
    for (final pointerId in completedHolds) {
      _terminateHold(pointerId, completed: true);
    }

    var missed = 0;
    _tiles.removeWhere((tile) {
      if (_isTileHeld(tile.id)) return false;
      final expired = TileGeometry.isExpired(
        nowMs: now,
        hitMs: tile.hitMs,
        goodWindow: config.goodWindow,
      );
      if (expired) missed++;
      return expired;
    });
    for (var i = 0; i < missed; i++) {
      widget.run.value = widget.run.value.applyMiss();
    }
    if (missed > 0) {
      _showJudgement(HitJudgement.miss);
    }

    _flashes.removeWhere((_, at) => now - at > 240);
    _hitEffects.removeWhere((effect) => now - effect.atMs > 350);
    _repaint.value++;
  }

  void _onPointerDown(int pointerId, Offset localPosition, Size size) {
    // Ignore taps while paused so touching the frozen board can't penalize the
    // player's combo or score stray misses.
    if (!_clock.isRunning) return;
    if (size.width <= 0 || size.height <= 0) return;
    final lane = (localPosition.dx / (size.width / _laneCount)).floor().clamp(
      0,
      _laneCount - 1,
    );
    final now = _clock.nowMs;
    _flashes[lane] = now;

    const config = ScoringConfig();
    final hitLineY = size.height * _hitLineFraction;
    _lastHitLineY = hitLineY;
    final tapY = localPosition.dy;

    GameTile? best;
    var bestError = double.infinity;
    bool directTileTap = false;

    for (final tile in _tiles) {
      if (tile.lane != lane) continue;
      if (_isTileHeld(tile.id)) continue;

      final head = TileGeometry.headY(
        nowMs: now,
        hitMs: tile.hitMs,
        travelMs: tile.travelMs,
        hitLineY: hitLineY,
      );
      final length = TileGeometry.lengthPx(
        sustain: tile.sustain,
        travelMs: tile.travelMs,
        hitLineY: hitLineY,
        level: tile.level,
      );
      final top = head - length;

      // Check if user tapped directly on the tile along its path
      final touchesTile = tapY >= (top - 20) && tapY <= (head + 25);
      final error = (tile.hitMs - now).abs();

      if (touchesTile) {
        best = tile;
        bestError = error;
        directTileTap = true;
        break;
      }

      if (error < bestError) {
        bestError = error;
        best = tile;
      }
    }

    if (best == null ||
        (!directTileTap &&
            bestError > config.goodWindow.inMilliseconds.toDouble())) {
      // A tap with nothing in reach. It costs the combo, which is what stops
      // mashing every lane from being the best strategy.
      widget.run.value = widget.run.value.applyStray();
      _showJudgement(HitJudgement.miss);
      _hitEffects.add(
        HitEffect(lane: lane, y: tapY, atMs: now, judgement: HitJudgement.miss),
      );
      return;
    }

    HitJudgement judgement = judgeHit(
      Duration(milliseconds: (now - best.hitMs).round()),
      config: config,
    );
    if (directTileTap && judgement == HitJudgement.miss) {
      judgement = HitJudgement.good;
    }

    final hitHeadY = TileGeometry.headY(
      nowMs: now,
      hitMs: best.hitMs,
      travelMs: best.travelMs,
      hitLineY: hitLineY,
    );
    final effectY = directTileTap ? tapY : hitHeadY;

    if (best.isHoldTile) {
      final holdMs = best.sustain.inMilliseconds.toDouble();
      _activeHolds[pointerId] = _ActiveHold(
        pointerId: pointerId,
        tile: best,
        lane: lane,
        startMs: now,
        totalHoldMs: holdMs,
        lastTickMs: now,
      );
      widget.run.value = widget.run.value.applyHit(judgement, Duration.zero);
      _showJudgement(judgement);
      _hitEffects.add(
        HitEffect(lane: lane, y: effectY, atMs: now, judgement: judgement),
      );
    } else {
      widget.run.value = widget.run.value.applyHit(judgement, best.sustain);
      _showJudgement(judgement);
      _hitEffects.add(
        HitEffect(lane: lane, y: effectY, atMs: now, judgement: judgement),
      );
      _tiles.remove(best);
    }
  }

  void _onPointerMove(int pointerId, Offset localPosition, Size size) {
    final hold = _activeHolds[pointerId];
    if (hold == null || size.width <= 0) return;
    final currentLane = (localPosition.dx / (size.width / _laneCount))
        .floor()
        .clamp(0, _laneCount - 1);
    if (currentLane != hold.lane) {
      _terminateHold(pointerId, completed: false);
    }
  }

  void _onPointerUp(int pointerId) {
    final hold = _activeHolds[pointerId];
    if (hold == null) return;
    final now = _clock.nowMs;
    final heldRatio = (now - hold.startMs) / hold.totalHoldMs;
    _terminateHold(pointerId, completed: heldRatio >= 0.8);
  }

  void _onPointerCancel(int pointerId) {
    _terminateHold(pointerId, completed: false);
  }

  void _terminateHold(int pointerId, {required bool completed}) {
    final hold = _activeHolds.remove(pointerId);
    if (hold == null) return;
    _tiles.remove(hold.tile);

    final now = _clock.nowMs;
    final y = _lastHitLineY > 0 ? _lastHitLineY : 0.0;
    if (completed) {
      widget.run.value = widget.run.value.applyHit(
        HitJudgement.perfect,
        Duration.zero,
      );
      _showJudgement(HitJudgement.perfect);
      _hitEffects.add(
        HitEffect(
          lane: hold.lane,
          y: y,
          atMs: now,
          judgement: HitJudgement.perfect,
        ),
      );
    } else {
      widget.run.value = widget.run.value.applyMiss();
      _showJudgement(HitJudgement.miss);
      _hitEffects.add(
        HitEffect(
          lane: hold.lane,
          y: y,
          atMs: now,
          judgement: HitJudgement.miss,
        ),
      );
    }
  }

  /// Puts the verdict on screen for a moment.
  ///
  /// Without it the only feedback for a tap was a faint lane flash, which
  /// happens whether or not anything was hit — so there was no way to tell a
  /// perfect hit from a wild stab, and the game read as unresponsive.
  void _showJudgement(HitJudgement judgement) {
    _judgement.value = (judgement: judgement, atMs: _clock.nowMs);
  }

  /// Builds live [ActiveHoldInfo] entries on every painter frame so held tiles
  /// stay pinned at the hit line and shrink smoothly as the hold progresses.
  Map<int, ActiveHoldInfo> _buildActiveHolds(double hitLineY, double now) {
    if (_activeHolds.isEmpty) return const {};
    final result = <int, ActiveHoldInfo>{};
    for (final hold in _activeHolds.values) {
      final elapsed = (now - hold.startMs).clamp(0.0, hold.totalHoldMs);
      final progress = hold.totalHoldMs > 0
          ? (elapsed / hold.totalHoldMs).clamp(0.0, 1.0)
          : 1.0;
      final initialLength = TileGeometry.lengthPx(
        sustain: hold.tile.sustain,
        travelMs: hold.tile.travelMs,
        hitLineY: hitLineY,
        level: hold.tile.level,
      );
      final tailY = (hitLineY - initialLength) + (initialLength * progress);
      result[hold.tile.id] = ActiveHoldInfo(
        tileId: hold.tile.id,
        lane: hold.lane,
        progress: progress,
        tailY: tailY,
        headY: hitLineY,
      );
    }
    return result;
  }

  @override
  Widget build(BuildContext context) {
    final color = ref.watch(visualizerColorProvider);
    final isPlaying = ref.watch(
      playbackControllerProvider.select((state) => state.isPlaying),
    );

    return LayoutBuilder(
      builder: (context, constraints) {
        final size = Size(constraints.maxWidth, constraints.maxHeight);
        final hitLineY = size.height * _hitLineFraction;
        _lastHitLineY = hitLineY;

        return RepaintBoundary(
          child: Listener(
            behavior: HitTestBehavior.opaque,
            onPointerDown: (event) =>
                _onPointerDown(event.pointer, event.localPosition, size),
            onPointerMove: (event) =>
                _onPointerMove(event.pointer, event.localPosition, size),
            onPointerUp: (event) => _onPointerUp(event.pointer),
            onPointerCancel: (event) => _onPointerCancel(event.pointer),
            child: Stack(
              children: [
                CustomPaint(
                  size: Size.infinite,
                  painter: RhythmTilePainter(
                    tiles: _tiles,
                    nowMs: () => _clock.nowMs,
                    laneCount: _laneCount,
                    color: color,
                    hitLineFraction: _hitLineFraction,
                    flashes: _flashes,
                    hitEffects: _hitEffects,
                    activeHoldsBuilder: _buildActiveHolds,
                    repaint: _repaint,
                  ),
                ),
                Positioned.fill(
                  child: IgnorePointer(
                    child: _JudgementOverlay(
                      judgement: _judgement,
                      run: widget.run,
                      repaint: _repaint,
                      nowMs: () => _clock.nowMs,
                      linger: _judgementLinger,
                    ),
                  ),
                ),
                if (!isPlaying)
                  Positioned.fill(
                    child: IgnorePointer(
                      child: Center(
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 20,
                            vertical: 10,
                          ),
                          decoration: BoxDecoration(
                            color: Colors.black.withValues(alpha: 0.65),
                            borderRadius: BorderRadius.circular(24),
                            border: Border.all(
                              color: color.withValues(alpha: 0.4),
                              width: 1.5,
                            ),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(Icons.pause, color: color, size: 20),
                              const SizedBox(width: 8),
                              Text(
                                'PAUSED',
                                style: TextStyle(
                                  color: color,
                                  fontWeight: FontWeight.bold,
                                  letterSpacing: 1.5,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }
}

/// The verdict on the last tap, floating over the board and fading out.
///
/// Repaints off the board's own [repaint] notifier and reads the game clock
/// through [nowMs], so it fades on game time: a paused game holds its last
/// verdict instead of quietly ageing it out behind a stopped board.
class _JudgementOverlay extends StatelessWidget {
  const _JudgementOverlay({
    required this.judgement,
    required this.run,
    required this.repaint,
    required this.nowMs,
    required this.linger,
  });

  final ValueNotifier<({HitJudgement judgement, double atMs})?> judgement;
  final ValueNotifier<RunScore> run;
  final Listenable repaint;
  final double Function() nowMs;
  final Duration linger;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([judgement, repaint]),
      builder: (context, _) {
        final latest = judgement.value;
        if (latest == null) return const SizedBox.shrink();

        final age = nowMs() - latest.atMs;
        if (age < 0 || age > linger.inMilliseconds) {
          return const SizedBox.shrink();
        }
        final fade = (1 - age / linger.inMilliseconds).clamp(0.0, 1.0);
        final scale = 0.85 + 0.15 * (1.0 - (age / 120.0).clamp(0.0, 1.0));
        final scheme = Theme.of(context).colorScheme;
        final combo = run.value.combo;

        return Align(
          alignment: const Alignment(0, 0.45),
          child: Transform.scale(
            scale: scale,
            child: Opacity(
              opacity: fade,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    latest.judgement.label.toUpperCase(),
                    style: Theme.of(context).textTheme.headlineMedium?.copyWith(
                      fontWeight: FontWeight.w900,
                      letterSpacing: 2.0,
                      color: switch (latest.judgement) {
                        HitJudgement.perfect => scheme.primary,
                        HitJudgement.great => scheme.tertiary,
                        HitJudgement.good => scheme.secondary,
                        HitJudgement.miss => scheme.error,
                      },
                      shadows: [
                        Shadow(
                          color: Colors.black.withValues(alpha: 0.6),
                          blurRadius: 8,
                          offset: const Offset(0, 2),
                        ),
                      ],
                    ),
                  ),
                  if (combo > 1 && latest.judgement != HitJudgement.miss) ...[
                    const SizedBox(height: 2),
                    Text(
                      '$combo COMBO',
                      style: Theme.of(context).textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w800,
                        letterSpacing: 1.5,
                        color: scheme.primary,
                        shadows: [
                          Shadow(
                            color: Colors.black.withValues(alpha: 0.6),
                            blurRadius: 6,
                          ),
                        ],
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

/// Bottom playback transport controls for Rhythm Mode: previous, play/pause, next.
class _BottomTransportControls extends ConsumerWidget {
  const _BottomTransportControls({required this.song});

  final Song song;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final isPlaying = ref.watch(
      playbackControllerProvider.select((state) => state.isPlaying),
    );
    final controller = ref.read(playbackControllerProvider.notifier);

    return Container(
      padding: EdgeInsets.fromLTRB(
        20,
        10,
        20,
        MediaQuery.paddingOf(context).bottom + 12,
      ),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.55),
        border: Border(
          top: BorderSide(
            color: theme.colorScheme.outlineVariant.withValues(alpha: 0.25),
          ),
        ),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  song.title,
                  style: theme.textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w700,
                    color: Colors.white,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                const SizedBox(height: 2),
                Text(
                  song.displayArtist,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: Colors.white70,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
          const SizedBox(width: 12),
          IconButton(
            iconSize: 32,
            icon: const Icon(Icons.skip_previous, color: Colors.white),
            tooltip: 'Previous',
            onPressed: controller.previous,
          ),
          const SizedBox(width: 8),
          IconButton(
            iconSize: 46,
            icon: Icon(
              isPlaying ? Icons.pause_circle_filled : Icons.play_circle_fill,
              color: theme.colorScheme.primary,
            ),
            tooltip: isPlaying ? 'Pause' : 'Play',
            onPressed: controller.togglePlayPause,
          ),
          const SizedBox(width: 8),
          IconButton(
            iconSize: 32,
            icon: const Icon(Icons.skip_next, color: Colors.white),
            tooltip: 'Next',
            onPressed: controller.next,
          ),
        ],
      ),
    );
  }
}
