import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/services/audio_player_service.dart';
import 'playback_controller.dart';

/// Preset durations offered in the sleep-timer picker.
const sleepTimerPresets = [
  Duration(minutes: 5),
  Duration(minutes: 15),
  Duration(minutes: 30),
  Duration(minutes: 45),
  Duration(minutes: 60),
  Duration(minutes: 90),
];

/// State of the sleep timer: how long is left, and whether the current track
/// gets to finish once the clock runs out.
class SleepTimerState {
  const SleepTimerState({this.remaining, this.finishCurrentTrack = false});

  /// `null` when no timer is armed.
  final Duration? remaining;

  /// When set, hitting zero waits for the current track to end rather than
  /// cutting it off mid-song.
  final bool finishCurrentTrack;

  bool get isActive => remaining != null;
}

/// Pauses playback after a chosen delay (a bedtime staple: start an album,
/// fall asleep, and the phone goes quiet on its own).
///
/// Counts down in real time so the UI can show the remaining minutes, and
/// pauses rather than stops so resuming picks up exactly where it left off.
class SleepTimerController extends Notifier<SleepTimerState> {
  Timer? _ticker;
  DateTime? _endTime;
  ProviderSubscription<(int?, bool, RepeatMode, Duration, Duration)>?
  _trackEndSubscription;

  @override
  SleepTimerState build() {
    ref.onDispose(() {
      _ticker?.cancel();
      _trackEndSubscription?.close();
    });
    return const SleepTimerState();
  }

  void start(Duration duration, {bool finishCurrentTrack = false}) {
    _ticker?.cancel();
    _trackEndSubscription?.close();
    _trackEndSubscription = null;
    _endTime = DateTime.now().add(duration);
    state = SleepTimerState(
      remaining: duration,
      finishCurrentTrack: finishCurrentTrack,
    );
    _ticker = Timer.periodic(const Duration(seconds: 1), (_) => _tick());
  }

  /// Updates the "finish current track" option on an already-armed timer.
  void setFinishCurrentTrack(bool finishCurrentTrack) {
    if (!state.isActive) return;
    if (!finishCurrentTrack && state.remaining == Duration.zero) {
      // Already past the deadline waiting for track end; pause immediately.
      ref.read(playbackControllerProvider.notifier).pause();
      cancel();
      return;
    }
    state = SleepTimerState(
      remaining: state.remaining,
      finishCurrentTrack: finishCurrentTrack,
    );
  }

  void cancel() {
    _ticker?.cancel();
    _ticker = null;
    _endTime = null;
    _trackEndSubscription?.close();
    _trackEndSubscription = null;
    state = const SleepTimerState();
  }

  void _tick() {
    final endTime = _endTime;
    if (endTime == null || state.remaining == null) {
      cancel();
      return;
    }

    // Wall-clock deadline prevents drift when Android Doze throttles timers.
    final next = endTime.difference(DateTime.now());
    if (next > Duration.zero) {
      state = SleepTimerState(
        remaining: next,
        finishCurrentTrack: state.finishCurrentTrack,
      );
      return;
    }

    if (state.finishCurrentTrack) {
      _pauseAfterCurrentTrack();
    } else {
      ref.read(playbackControllerProvider.notifier).pause();
      cancel();
    }
  }

  /// Holds the timer at zero and waits for the track to end, then pauses.
  ///
  /// "Ended" is detected by the queue index moving on (for gapless/crossfade
  /// transitions) or by the playhead wrapping from near the end back to the
  /// start under [RepeatMode.one].
  void _pauseAfterCurrentTrack() {
    _ticker?.cancel();
    _ticker = null;
    _endTime = null;
    state = const SleepTimerState(
      remaining: Duration.zero,
      finishCurrentTrack: true,
    );

    final initial = ref.read(playbackControllerProvider);
    if (!initial.isPlaying) {
      cancel();
      return;
    }
    final startingIndex = initial.currentIndex;
    _trackEndSubscription?.close();
    _trackEndSubscription = ref.listen(
      playbackControllerProvider.select(
        (s) =>
            (s.currentIndex, s.isPlaying, s.repeatMode, s.position, s.duration),
      ),
      (previous, next) {
        final (currentIndex, isPlaying, repeatMode, position, duration) = next;
        final wrappedRepeatOne =
            repeatMode == RepeatMode.one &&
            previous != null &&
            duration > const Duration(seconds: 5) &&
            previous.$4 >= duration - const Duration(seconds: 4) &&
            position < const Duration(seconds: 3);
        if (currentIndex == startingIndex && isPlaying && !wrappedRepeatOne) {
          return;
        }
        ref.read(playbackControllerProvider.notifier).pause();
        cancel();
      },
    );
  }
}

final sleepTimerControllerProvider =
    NotifierProvider<SleepTimerController, SleepTimerState>(
      SleepTimerController.new,
    );
