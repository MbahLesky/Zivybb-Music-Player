import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import '../../../data/models/app_settings.dart';

/// One capture frame, stamped with the playback position it describes.
///
/// The native visualizer sends bare level lists with no timestamp of their
/// own, so whoever receives a frame has to stamp it — see `GameClock`.
@immutable
class BandFrame {
  const BandFrame({required this.bands, required this.position});

  /// Raw band levels in 0..1, low frequencies first.
  final List<double> bands;
  final Duration position;
}

/// A finished onset: one tile to spawn.
@immutable
class BeatEvent {
  const BeatEvent({
    required this.lane,
    required this.position,
    required this.sustain,
    required this.strength,
    required this.level,
  });

  /// Which lane the beat belongs in — low frequencies on the left.
  final int lane;

  /// Playback position of the frame the onset *started* on, not the frame it
  /// was emitted on. Tile timing keys off this so the wait for the sustain to
  /// finish doesn't shift the beat.
  final Duration position;

  /// How long the energy held. Drives tile length.
  final Duration sustain;

  /// How far above its threshold the onset was, 0..1. Drives scoring weight
  /// and glow.
  final double strength;

  /// The shaped level at the onset, 0..1 — the same `VisualizerMath.shape`
  /// the bars use, so tile brightness obeys the user's visualizer tuning.
  final double level;
}

/// Gameplay tuning derived from the user's visualizer settings, so the game
/// reacts the way their bars already do rather than carrying a second set of
/// knobs (the user's "properties should be based on the visualizer").
@immutable
class BeatDetectorConfig {
  const BeatDetectorConfig({
    this.laneBandEdges = defaultLaneEdges,
    this.thresholdMultiplier = 1.8,
    this.minimumFlux = 0.038,
    this.minimumEnergy = 0.12,
    this.fluxWindow = 40,
    this.laneRefractory = const Duration(milliseconds: 260),
    this.globalRefractory = const Duration(milliseconds: 165),
    this.minSustain = const Duration(milliseconds: 65),
    this.maxSustain = const Duration(milliseconds: 1400),
    this.sustainDropRatio = 0.55,
    this.maxLanesPerFrame = 2,
    this.resyncJump = const Duration(seconds: 1),
    this.tuning = const VisualizerTuning(),
    this.laneGateWeights = defaultLaneGateWeights,
    this.relativeEnergyFloor = 0.4,
    this.songLoudnessFloor = 0.32,
    this.peakFallPerSecond = 0.035,
  });

  /// Half-open `[start, end)` band ranges per lane over the 32 log-spaced
  /// bands: sub/kick, low-mid, mid, highs. Log spacing means the low lanes
  /// cover few Hz each and the high lanes many, which is what makes lane 0
  /// track the kick rather than everything at once.
  static const defaultLaneEdges = [0, 6, 14, 23, 32];

  /// Scales the absolute energy/flux gates per lane. Music is bass-heavy, so
  /// the upper lanes naturally sit lower; one shared absolute gate let the
  /// bass lane win nearly every onset, piling the tiles up on the left.
  static const defaultLaneGateWeights = [1.0, 0.8, 0.65, 0.5];

  final List<int> laneBandEdges;
  final double thresholdMultiplier;
  final double minimumFlux;

  /// Minimum average band level a lane must reach before an onset can open, so
  /// silent intros and quiet ambient passages do not trigger beat tiles.
  final double minimumEnergy;
  final int fluxWindow;
  final Duration laneRefractory;
  final Duration globalRefractory;
  final Duration minSustain;
  final Duration maxSustain;
  final double sustainDropRatio;
  final int maxLanesPerFrame;
  final Duration resyncJump;
  final VisualizerTuning tuning;
  final List<double> laneGateWeights;

  /// A lane must reach this fraction of its own recent peak to fire. Keeps a
  /// song's quiet outro — still audible, but far below the song itself — from
  /// spawning tiles.
  final double relativeEnergyFloor;

  /// The whole frame must reach this fraction of the song's recent overall
  /// loudness for anything to fire, so a fade-out stops the board as a whole.
  final double songLoudnessFloor;

  /// How fast the remembered peaks decay, in level per second.
  final double peakFallPerSecond;

  double gateWeight(int lane) =>
      lane < laneGateWeights.length ? laneGateWeights[lane] : 1.0;

  int get laneCount => laneBandEdges.length - 1;

  /// Reads the gameplay knobs out of the user's visualizer tuning and
  /// selected [difficulty].
  ///
  /// Sensitivity lowers the bar an onset has to clear, so a more sensitive
  /// visualizer gives a busier board. Responsiveness shortens the refractory
  /// and the memory window, so a twitchy visualizer gives a twitchier game.
  /// Contrast and floor are not used here — they shape [BeatEvent.level],
  /// which is appearance only.
  factory BeatDetectorConfig.from(
    VisualizerTuning tuning, {
    RhythmDifficulty difficulty = RhythmDifficulty.medium,
  }) {
    final safe = tuning.clamped();
    final responsiveness = safe.responsiveness;
    final baseRefractoryMs = difficulty.laneRefractory.inMilliseconds;
    final minRefractoryMs = (baseRefractoryMs * 0.72).round();
    final maxRefractoryMs = (baseRefractoryMs * 1.28).round();
    return BeatDetectorConfig(
      thresholdMultiplier: (difficulty.thresholdMultiplier / safe.sensitivity)
          .clamp(0.9, 3.4),
      minimumFlux: difficulty.minimumFlux,
      minimumEnergy: difficulty.minimumEnergy,
      fluxWindow: _lerpInt(61, 25, responsiveness),
      laneRefractory: Duration(
        milliseconds: _lerpInt(
          maxRefractoryMs,
          minRefractoryMs,
          responsiveness,
        ),
      ),
      globalRefractory: difficulty.globalRefractory,
      maxLanesPerFrame: difficulty.maxLanesPerFrame,
      tuning: safe,
    );
  }

  static int _lerpInt(int from, int to, double t) =>
      (from + (to - from) * t).round();
}

/// Finds beat onsets in a stream of band frames.
///
/// Spectral flux, not level: a beat is a *rise* in energy, so a loud sustained
/// pad produces no tiles while a quiet drum loop does. The threshold is a
/// rolling median rather than a mean, because the onsets themselves sit in the
/// window and would drag a mean up behind them.
///
/// Onsets are emitted when they *end*, not when they start, because a tile's
/// length is its beat's sustain and that is only knowable afterwards. The
/// event still carries the start position, so the delay does not move the
/// beat. Emitting on start would mean a tile that grows while it falls.
class BeatDetector {
  BeatDetector({BeatDetectorConfig config = const BeatDetectorConfig()})
    : _config = config,
      _lanes = List.generate(
        config.laneCount,
        (_) => _LaneState(),
        growable: false,
      );

  final BeatDetectorConfig _config;
  final List<_LaneState> _lanes;

  List<double>? _previousBands;
  Duration? _previousPosition;
  Duration? _lastGlobalOnset;

  BeatDetectorConfig get config => _config;

  /// Clears all history. Called on a track change or a seek.
  void reset() {
    for (final lane in _lanes) {
      lane.reset();
    }
    _previousBands = null;
    _previousPosition = null;
    _lastGlobalOnset = null;
  }

  /// Feeds one frame and returns any onsets that finished on it — usually
  /// none, at most [BeatDetectorConfig.maxLanesPerFrame].
  List<BeatEvent> add(BandFrame frame) {
    final bands = _sanitize(frame.bands);
    if (bands.isEmpty) return const [];

    // A seek, a track change, or a crossfade handing over to the other audio
    // session all break continuity. Without this the jump reads as a huge
    // flux across every lane and sprays phantom tiles.
    final previousPosition = _previousPosition;
    if (previousPosition != null &&
        (frame.position < previousPosition ||
            frame.position - previousPosition > _config.resyncJump)) {
      reset();
      _previousBands = bands;
      _previousPosition = frame.position;
      return const [];
    }

    final previous = _previousBands;
    _previousBands = bands;
    _previousPosition = frame.position;
    _updatePeaks(
      bands,
      previousPosition == null
          ? Duration.zero
          : frame.position - previousPosition,
    );
    if (previous == null) return const [];

    final finished = _closeSustains(bands, frame.position);
    _openOnsets(bands, previous, frame.position);
    return finished;
  }

  /// Song-wide loudness memory, decaying slowly. See [_updatePeaks].
  double _songLoudnessPeak = 0;

  /// Tracks each lane's recent peak and the frame loudness's recent peak:
  /// instantly up, slowly down. These are what let the detector tell "the
  /// quiet part of a loud song" from "a quiet song".
  void _updatePeaks(List<double> bands, Duration elapsed) {
    final fall =
        _config.peakFallPerSecond * (elapsed.inMicroseconds / 1e6).clamp(0, 1);
    for (var lane = 0; lane < _lanes.length; lane++) {
      final level = _laneEnergy(bands, lane);
      final state = _lanes[lane];
      state.energyPeak = math.max(level, state.energyPeak - fall);
    }
    _songLoudnessPeak = math.max(
      _frameLoudness(bands),
      _songLoudnessPeak - fall,
    );
  }

  double _frameLoudness(List<double> bands) {
    if (bands.isEmpty) return 0;
    var total = 0.0;
    for (final band in bands) {
      total += band;
    }
    return total / bands.length;
  }

  /// Closes any onset whose energy has decayed or which has hit the cap, and
  /// returns them as events.
  List<BeatEvent> _closeSustains(List<double> bands, Duration position) {
    final events = <BeatEvent>[];
    for (var lane = 0; lane < _lanes.length; lane++) {
      final open = _lanes[lane].open;
      if (open == null) continue;

      final level = _laneEnergy(bands, lane);
      if (level > open.peakLevel) open.peakLevel = level;

      final held = position - open.startedAt;
      final decayed = level < open.peakLevel * _config.sustainDropRatio;
      if (!decayed && held < _config.maxSustain) continue;

      _lanes[lane].open = null;
      final weightedPeak = (open.peakLevel / _config.gateWeight(lane)).clamp(
        0.0,
        1.0,
      );
      final energyScale = 0.45 + 0.55 * weightedPeak;
      final scaledHeld = Duration(
        microseconds: (held.inMicroseconds * energyScale).round(),
      );
      events.add(
        BeatEvent(
          lane: lane,
          position: open.startedAt,
          sustain: scaledHeld < _config.minSustain
              ? _config.minSustain
              : (scaledHeld > _config.maxSustain
                    ? _config.maxSustain
                    : scaledHeld),
          strength: (open.strength * (0.5 + 0.5 * open.peakLevel)).clamp(
            0.0,
            1.0,
          ),
          level: shapeLevel(open.peakLevel, _config.tuning),
        ),
      );
    }
    return events;
  }

  /// Opens onsets on lanes whose flux and energy clear the adaptive threshold.
  void _openOnsets(
    List<double> bands,
    List<double> previous,
    Duration position,
  ) {
    final candidates = <_Candidate>[];

    // A fade-out or a near-silent outro: the music is still audible, but far
    // quieter than the song has been. Nothing fires, so the board winds down
    // with the song instead of spawning tiles from the last whispers.
    final songQuiet =
        _songLoudnessPeak > 0 &&
        _frameLoudness(bands) < _songLoudnessPeak * _config.songLoudnessFloor;

    for (var lane = 0; lane < _lanes.length; lane++) {
      final state = _lanes[lane];
      final weight = _config.gateWeight(lane);
      final level = _laneEnergy(bands, lane);
      final flux = _laneFlux(bands, previous, lane);
      final threshold = math.max(
        _config.minimumFlux * weight,
        state.medianFlux() * _config.thresholdMultiplier,
      );
      state.pushFlux(flux, _config.fluxWindow);

      if (songQuiet) continue;
      if (state.open != null) continue;
      if (level < _config.minimumEnergy) continue;
      if (level < state.energyPeak * _config.relativeEnergyFloor) continue;
      if (flux <= threshold) continue;

      // Low-energy beats wait longer before firing again, so quiet/low-beat
      // tracks naturally produce fewer tiles than loud, driving tracks. Judged
      // against the lane's own weight so the treble isn't throttled just for
      // being the treble.
      final weightedLevel = (level / weight).clamp(0.0, 1.0);
      final quietCooldownScale =
          1.0 + (0.50 - weightedLevel).clamp(0.0, 0.38) * 1.6;
      final effectiveLaneRefractory = Duration(
        microseconds:
            (_config.laneRefractory.inMicroseconds * quietCooldownScale)
                .round(),
      );
      final lastOnset = state.lastOnsetAt;
      if (lastOnset != null && position - lastOnset < effectiveLaneRefractory) {
        continue;
      }
      candidates.add(
        _Candidate(lane, flux - threshold, flux / threshold, level),
      );
    }
    if (candidates.isEmpty) return;

    // Ranked by how far each lane cleared its *own* threshold (a ratio), not
    // by the raw margin: the raw margin is always biggest in the bass, which
    // is what used to send most tiles down the left-hand lane.
    candidates.sort((a, b) => b.ratio.compareTo(a.ratio));
    final bestLevel =
        (candidates.first.level / _config.gateWeight(candidates.first.lane))
            .clamp(0.0, 1.0);
    final globalQuietScale = 1.0 + (0.50 - bestLevel).clamp(0.0, 0.38) * 1.5;
    final effectiveGlobalRefractory = Duration(
      microseconds: (_config.globalRefractory.inMicroseconds * globalQuietScale)
          .round(),
    );

    // One kick drum smears energy across every band. Without a global gate it
    // would light all four lanes at once, which is unplayable and doesn't
    // reflect the music either.
    final lastGlobal = _lastGlobalOnset;
    if (lastGlobal != null &&
        position - lastGlobal < effectiveGlobalRefractory) {
      return;
    }

    final taken = candidates.take(_config.maxLanesPerFrame);
    for (final candidate in taken) {
      final level = candidate.level;
      _lanes[candidate.lane]
        ..lastOnsetAt = position
        ..open = _OpenOnset(
          startedAt: position,
          peakLevel: level,
          strength: ((candidate.ratio - 1) / 3).clamp(0.0, 1.0),
          shapedLevel: shapeLevel(level, _config.tuning),
        );
    }
    _lastGlobalOnset = position;
  }

  double _laneEnergy(List<double> bands, int lane) {
    final start = _config.laneBandEdges[lane];
    final end = math.min(_config.laneBandEdges[lane + 1], bands.length);
    if (end <= start) return 0;
    var total = 0.0;
    for (var i = start; i < end; i++) {
      total += bands[i];
    }
    return total / (end - start);
  }

  double _laneFlux(List<double> bands, List<double> previous, int lane) {
    final start = _config.laneBandEdges[lane];
    final end = math.min(_config.laneBandEdges[lane + 1], bands.length);
    if (end <= start) return 0;
    var total = 0.0;
    for (var i = start; i < end; i++) {
      // Half-wave rectified: only rises count. A fall is the tail of the
      // previous beat, not a new one.
      final rise = bands[i] - (i < previous.length ? previous[i] : 0);
      if (rise > 0) total += rise;
    }
    return total / (end - start);
  }

  /// Coerces a frame into the shape the lane maths expects, so a short,
  /// empty, or hostile frame degrades instead of throwing.
  List<double> _sanitize(List<double> bands) {
    if (bands.isEmpty) return const [];
    final wanted = _config.laneBandEdges.last;
    return List<double>.generate(wanted, (i) {
      final value = i < bands.length ? bands[i] : 0.0;
      if (!value.isFinite) return 0.0;
      return value.clamp(0.0, 1.0);
    }, growable: false);
  }
}

/// Applies the user's contrast/sensitivity/floor to a single level.
///
/// Mirrors `VisualizerMath.shape` for one value — that method takes a whole
/// list, and building a one-element list per onset just to reach it would be
/// wasteful in the detector's hot path.
double shapeLevel(double value, VisualizerTuning tuning) {
  final clamped = value.isFinite ? value.clamp(0.0, 1.0) : 0.0;
  final curved = math.pow(clamped, tuning.contrast).toDouble();
  final gained = (curved * tuning.sensitivity).clamp(0.0, 1.0);
  return (tuning.floor + (1 - tuning.floor) * gained).clamp(0.0, 1.0);
}

class _Candidate {
  const _Candidate(this.lane, this.margin, this.ratio, this.level);
  final int lane;
  final double margin;
  final double ratio;
  final double level;
}

class _OpenOnset {
  _OpenOnset({
    required this.startedAt,
    required this.peakLevel,
    required this.strength,
    required this.shapedLevel,
  });
  final Duration startedAt;
  double peakLevel;
  final double strength;
  final double shapedLevel;
}

class _LaneState {
  final List<double> _flux = [];
  Duration? lastOnsetAt;
  _OpenOnset? open;

  /// The loudest this lane has been lately on this track, decaying slowly.
  /// Deliberately *not* cleared by [reset]: a seek doesn't make the song any
  /// quieter, and the song-relative gate needs that memory to recognise a
  /// fade-out as quiet.
  double energyPeak = 0;

  void pushFlux(double value, int window) {
    _flux.add(value);
    while (_flux.length > window) {
      _flux.removeAt(0);
    }
  }

  double medianFlux() {
    if (_flux.isEmpty) return 0;
    final sorted = List<double>.of(_flux)..sort();
    final middle = sorted.length ~/ 2;
    return sorted.length.isOdd
        ? sorted[middle]
        : (sorted[middle - 1] + sorted[middle]) / 2;
  }

  void reset() {
    _flux.clear();
    lastOnsetAt = null;
    open = null;
  }
}
