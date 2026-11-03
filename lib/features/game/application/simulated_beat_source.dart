import 'dart:math' as math;

import '../../../data/models/app_settings.dart';
import 'beat_detector.dart';

/// Generates a playable beat pattern when there is no real audio feed.
///
/// Deliberately *not* the simulated visualizer waveform run through
/// [BeatDetector]. `VisualizerMath.amplitudesAt` is two sine waves at roughly
/// 0.35 Hz and 0.9 Hz; sampled at the capture's ~20 Hz and differenced, its
/// per-lane flux barely varies, so an adaptive threshold would yield either
/// almost no tiles or a metronomic drone at the sine period — and it would
/// read as a bug in the detector rather than a limit of the input.
///
/// So the fallback lays its own beats on a grid instead. It is honest rather
/// than accurate: it plays properly, and the screen says plainly that the
/// tiles are not this song. Seeded from the track so a given song always
/// produces the same pattern, with an intro silence window so tiles never
/// flood the screen while a track is just starting.
class SimulatedBeatSource {
  SimulatedBeatSource({
    required this.seed,
    this.laneCount = 4,
    this.difficulty = RhythmDifficulty.medium,
    Duration? beatPeriod,
    this.introSilence = const Duration(milliseconds: 1000),
    double? trackEnergy,
  }) : beatPeriod = beatPeriod ?? difficulty.simulatedBeatPeriod,
       trackEnergy = (trackEnergy ?? _defaultTrackEnergy(seed)).clamp(
         0.25,
         1.0,
       );

  /// Track-derived, so a given song always produces the same pattern.
  final int seed;
  final int laneCount;
  final RhythmDifficulty difficulty;

  /// Grid period between potential beats, scaled by [difficulty].
  final Duration beatPeriod;

  /// Initial quiet period at the start of a track where no tiles are spawned.
  final Duration introSilence;

  /// Overall energy profile (0.25..1.0) of the simulated track: lower-energy
  /// tracks produce fewer and shorter tiles than higher-energy tracks.
  final double trackEnergy;

  static double _defaultTrackEnergy(int seed) {
    final rng = math.Random(seed ^ 0x5DEECE66D);
    return 0.55 + rng.nextDouble() * 0.40;
  }

  /// The events whose beat falls in `(from, to]`.
  ///
  /// Keyed off absolute playback position rather than a running counter, so
  /// seeking produces the pattern that belongs to where you landed and the
  /// same window always yields the same events.
  List<BeatEvent> eventsBetween(Duration from, Duration to) {
    if (to <= from) return const [];
    final periodMs = beatPeriod.inMilliseconds;
    if (periodMs <= 0) return const [];

    final firstIndex = (from.inMilliseconds / periodMs).floor() + 1;
    final lastIndex = (to.inMilliseconds / periodMs).floor();
    if (lastIndex < firstIndex) return const [];

    final baseSkipChance = switch (difficulty) {
      RhythmDifficulty.easy => 0.36,
      RhythmDifficulty.medium => 0.24,
      RhythmDifficulty.hard => 0.16,
    };
    // Low-energy tracks skip more beats so they have fewer tiles.
    final skipChance = (baseSkipChance + (1.0 - trackEnergy) * 0.28).clamp(
      0.12,
      0.65,
    );

    final events = <BeatEvent>[];
    for (var index = firstIndex; index <= lastIndex; index++) {
      final beatMs = index * periodMs;
      if (beatMs < introSilence.inMilliseconds) {
        continue;
      }
      if (beatMs <= from.inMilliseconds || beatMs > to.inMilliseconds) {
        continue;
      }
      // Per-beat rather than per-call, so the same beat is identical however
      // the window happens to be sliced.
      final random = math.Random(seed ^ (index * 0x9E3779B1));

      if (random.nextDouble() < skipChance) continue;

      // Ramp energy gently right after the intro so the opening beats start
      // softer and shorter.
      final postIntroMs = (beatMs - introSilence.inMilliseconds).clamp(0, 3000);
      final introRamp = 0.55 + 0.45 * (postIntroMs / 3000.0);
      final effectiveEnergy = (trackEnergy * introRamp).clamp(0.25, 1.0);

      final rawStrength = 0.30 + random.nextDouble() * 0.70;
      final strength = (rawStrength * effectiveEnergy).clamp(0.15, 1.0);
      final maxExtraSustain = (300 * effectiveEnergy).round().clamp(40, 320);
      events.add(
        BeatEvent(
          lane: random.nextInt(laneCount),
          position: Duration(milliseconds: beatMs),
          sustain: Duration(
            milliseconds:
                (70 * effectiveEnergy).round() +
                random.nextInt(maxExtraSustain),
          ),
          strength: strength,
          level: (0.20 + strength * 0.75).clamp(0.0, 1.0),
        ),
      );
    }
    return events;
  }
}
