import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart';

import 'package:zivybb/core/services/audio_player_service.dart';
import 'package:zivybb/data/models/song.dart';

class _FakeAudioPlayer implements AudioPlayer {
  _FakeAudioPlayer({this.brokenFileFragments = const {}});

  final Set<String> brokenFileFragments;

  final errorController = StreamController<PlayerException>.broadcast();
  final positionController = StreamController<Duration>.broadcast();
  final durationController = StreamController<Duration?>.broadcast();
  final playingController = StreamController<bool>.broadcast();
  final currentIndexController = StreamController<int?>.broadcast();
  final playerStateController = StreamController<PlayerState>.broadcast();
  final sessionIdController = StreamController<int?>.broadcast();

  bool _playing = false;
  Duration _position = Duration.zero;
  Duration? _duration = const Duration(minutes: 3);
  int? _currentIndex = 0;
  bool _shuffleEnabled = false;
  @override
  double volume = 1.0;
  @override
  double speed = 1.0;
  @override
  double pitch = 1.0;
  @override
  bool skipSilenceEnabled = false;
  Uri? loadedUri;

  @override
  Stream<PlayerException> get errorStream => errorController.stream;

  @override
  Stream<Duration> get positionStream => positionController.stream;

  @override
  Stream<Duration?> get durationStream => durationController.stream;

  @override
  Stream<bool> get playingStream => playingController.stream;

  @override
  Stream<int?> get currentIndexStream => currentIndexController.stream;

  @override
  Stream<PlayerState> get playerStateStream => playerStateController.stream;

  @override
  int? get androidAudioSessionId => null;

  @override
  Stream<int?> get androidAudioSessionIdStream => sessionIdController.stream;

  @override
  bool get playing => _playing;

  @override
  Duration get position => _position;

  @override
  Duration? get duration => _duration;

  @override
  int? get currentIndex => _currentIndex;

  @override
  bool get shuffleModeEnabled => _shuffleEnabled;

  void emitPosition(Duration pos) {
    _position = pos;
    positionController.add(pos);
  }

  @override
  Future<Duration?> setAudioSource(
    AudioSource source, {
    bool preload = true,
    int? initialIndex,
    Duration? initialPosition,
  }) async {
    if (source is UriAudioSource) {
      final path = source.uri.toString();
      for (final fragment in brokenFileFragments) {
        if (path.contains(fragment)) {
          final err = PlayerException(0, 'Failed to load $path', null);
          errorController.add(err);
          throw err;
        }
      }
      loadedUri = source.uri;
    }
    _duration = const Duration(minutes: 3);
    durationController.add(_duration);
    return _duration;
  }

  @override
  Future<Duration?> setAudioSources(
    List<AudioSource> children, {
    bool preload = true,
    int? initialIndex,
    Duration? initialPosition,
    ShuffleOrder? shuffleOrder,
  }) async {
    _currentIndex = initialIndex ?? 0;
    return _duration;
  }

  @override
  Future<void> play() async {
    _playing = true;
    playingController.add(true);
  }

  @override
  Future<void> pause() async {
    _playing = false;
    playingController.add(false);
  }

  @override
  Future<void> seek(Duration? position, {int? index}) async {
    _position = position ?? Duration.zero;
    if (index != null) {
      _currentIndex = index;
      currentIndexController.add(index);
    }
  }

  @override
  Future<void> setVolume(double volume) async {
    this.volume = volume;
  }

  @override
  Future<void> setSpeed(double speed) async {
    this.speed = speed;
  }

  @override
  Future<void> setPitch(double pitch) async {
    this.pitch = pitch;
  }

  @override
  Future<void> setSkipSilenceEnabled(bool enabled) async {
    skipSilenceEnabled = enabled;
  }

  @override
  Future<void> setShuffleModeEnabled(bool enabled) async {
    _shuffleEnabled = enabled;
  }

  @override
  Future<void> shuffle() async {}

  @override
  Future<void> setLoopMode(LoopMode mode) async {}

  @override
  Future<void> moveAudioSource(int currentIndex, int newIndex) async {}

  @override
  Future<void> removeAudioSourceAt(int index) async {}

  @override
  Future<void> insertAudioSources(
    int index,
    List<AudioSource> children,
  ) async {}

  @override
  Future<void> dispose() async {
    await errorController.close();
    await positionController.close();
    await durationController.close();
    await playingController.close();
    await currentIndexController.close();
    await playerStateController.close();
    await sessionIdController.close();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Song _song(int index) => Song(
  id: 'song-$index',
  filePath: '/music/track_$index.mp3',
  title: 'Track $index',
  artist: 'Artist',
  album: 'Album',
  duration: const Duration(minutes: 3),
);

void main() {
  group('effectiveCrossfadeFor', () {
    // Regression: the ramp used to be skipped outright when a track was no
    // longer than the configured crossfade. Since nothing else advances the
    // queue while crossfade is on, playback stopped dead on the short track
    // instead of moving to the next one.
    const configured = Duration(seconds: 15);

    Duration fadeFor(Duration trackLength) =>
        effectiveCrossfadeFor(configured, trackLength);

    test('uses the configured fade on comfortably long tracks', () {
      expect(fadeFor(const Duration(minutes: 4)), configured);
      expect(fadeFor(const Duration(seconds: 46)), configured);
    });

    test('caps the fade at a third of a short track', () {
      expect(fadeFor(const Duration(seconds: 30)), const Duration(seconds: 10));
      expect(fadeFor(const Duration(seconds: 15)), const Duration(seconds: 5));
      expect(fadeFor(const Duration(seconds: 6)), const Duration(seconds: 2));
    });

    test('always leaves room to play before fading', () {
      // The trigger fires at `duration - fade`, so a fade equal to the whole
      // track would start it at zero and never let the track be heard.
      for (final seconds in [1, 2, 5, 10, 15, 20, 30, 45, 60, 300]) {
        final length = Duration(seconds: seconds);
        final fade = fadeFor(length);
        expect(
          fade,
          lessThan(length),
          reason: '${seconds}s track must keep some solo playing time',
        );
        expect(fade, greaterThanOrEqualTo(Duration.zero));
      }
    });

    test('leaves the incoming track time of its own before it fades out', () {
      // The incoming track plays throughout the ramp, so it becomes active
      // already `fade` in. Capping at a third guarantees it still has more
      // than that left, otherwise it would fade straight back out and the
      // queue would drain far faster than real time.
      for (final seconds in [6, 12, 15, 20, 30, 45, 90]) {
        final length = Duration(seconds: seconds);
        final fade = fadeFor(length);
        expect(
          fade * 2,
          lessThanOrEqualTo(length),
          reason: '${seconds}s track would re-trigger immediately',
        );
      }
    });

    test('degenerate durations do not produce a negative fade', () {
      expect(fadeFor(Duration.zero), Duration.zero);
      expect(fadeFor(const Duration(seconds: -5)), Duration.zero);
    });

    test('a fade shorter than the track is left untouched', () {
      expect(
        effectiveCrossfadeFor(
          const Duration(seconds: 2),
          const Duration(minutes: 3),
        ),
        const Duration(seconds: 2),
      );
    });
  });

  group('crossfadeBetween', () {
    const configured = Duration(seconds: 15);

    test('a long pair gets the configured overlap', () {
      expect(
        crossfadeBetween(
          configured,
          const Duration(minutes: 4),
          const Duration(minutes: 3),
        ),
        configured,
      );
    });

    test('a short incoming track shortens the overlap', () {
      // The bug this exists for: a long track fading into a short one for the
      // full 15s hands the short track over already past its own ramp point,
      // so it immediately fades out again into the track after — which plays
      // as though the short track were skipped.
      final fade = crossfadeBetween(
        configured,
        const Duration(minutes: 4),
        const Duration(seconds: 20),
      );
      expect(fade, const Duration(microseconds: 20000000 ~/ 3));
    });

    test('the overlap always leaves the incoming track more than it takes', () {
      for (final nextSeconds in [10, 20, 30, 45, 60, 120]) {
        final next = Duration(seconds: nextSeconds);
        final fade = crossfadeBetween(
          configured,
          const Duration(minutes: 5),
          next,
        );
        expect(
          fade * 2,
          lessThan(next),
          reason: 'a \${nextSeconds}s track must not be consumed by the fade',
        );
      }
    });

    test('whichever track is shorter decides', () {
      final shortOutgoing = crossfadeBetween(
        configured,
        const Duration(seconds: 21),
        const Duration(minutes: 4),
      );
      final shortIncoming = crossfadeBetween(
        configured,
        const Duration(minutes: 4),
        const Duration(seconds: 21),
      );
      expect(shortOutgoing, shortIncoming);
    });

    test('an unknown incoming duration falls back to the outgoing cap', () {
      // Unknown is not the same as short — a missing duration must not
      // collapse the crossfade to nothing.
      expect(
        crossfadeBetween(configured, const Duration(minutes: 4), Duration.zero),
        configured,
      );
    });
  });

  group('shouldAdvanceOnCompletion', () {
    test('the active player finishing advances the queue', () {
      expect(
        shouldAdvanceOnCompletion(
          crossfadeEnabled: true,
          rampInProgress: false,
          fromActivePlayer: true,
        ),
        isTrue,
      );
    });

    test('the faded-out player finishing does not', () {
      // The regression this guards: the outgoing player reaches its end just
      // after the swap has already moved the queue on, so acting on it
      // advances a second time and lands on the track *after* the one that
      // just faded in.
      expect(
        shouldAdvanceOnCompletion(
          crossfadeEnabled: true,
          rampInProgress: false,
          fromActivePlayer: false,
        ),
        isFalse,
      );
    });

    test('nothing advances while a ramp is still running', () {
      expect(
        shouldAdvanceOnCompletion(
          crossfadeEnabled: true,
          rampInProgress: true,
          fromActivePlayer: true,
        ),
        isFalse,
      );
    });

    test('the gapless engine drives its own queue', () {
      expect(
        shouldAdvanceOnCompletion(
          crossfadeEnabled: false,
          rampInProgress: false,
          fromActivePlayer: true,
        ),
        isFalse,
      );
    });
  });

  group('shouldKeepSkippingAfterError', () {
    test('skips past the first few failures', () {
      expect(shouldKeepSkippingAfterError(1), isTrue);
      expect(shouldKeepSkippingAfterError(4), isTrue);
    });

    test('stops once a run of tracks has failed', () {
      // Without a bound this recursion runs the whole queue as fast as files
      // can fail to load, which looks like a frozen player rather than an
      // error — a folder that moved, or a card pulled out, is enough.
      expect(shouldKeepSkippingAfterError(5), isFalse);
      expect(shouldKeepSkippingAfterError(50), isFalse);
    });

    test('the limit is configurable', () {
      expect(shouldKeepSkippingAfterError(2, limit: 2), isFalse);
      expect(shouldKeepSkippingAfterError(1, limit: 2), isTrue);
    });
  });

  group('crossfade error recovery', () {
    test(
      'seekToNext in crossfade mode reports a broken track and skips past it',
      () async {
        final players = <_FakeAudioPlayer>[];
        final gapless = _FakeAudioPlayer(brokenFileFragments: {'track_1.mp3'});
        final service = AudioPlayerService(
          player: gapless,
          fadePlayerFactory: () {
            final p = _FakeAudioPlayer(brokenFileFragments: {'track_1.mp3'});
            players.add(p);
            return p;
          },
        );
        addTearDown(service.dispose);

        final errors = <int>[];
        final indices = <int?>[];
        final errSub = service.playbackErrorIndexStream.listen(errors.add);
        final idxSub = service.currentIndexStream.listen(indices.add);
        addTearDown(errSub.cancel);
        addTearDown(idxSub.cancel);

        await service.setCrossfadeSettings(
          enabled: true,
          duration: const Duration(seconds: 12),
        );
        await service.loadQueue([
          _song(0),
          _song(1),
          _song(2),
        ], initialIndex: 0);
        await service.play();

        await service.seekToNext();
        await Future<void>.delayed(Duration.zero);

        expect(errors, [1]);
        expect(indices.last, 2);
        expect(players[1].loadedUri.toString(), contains('track_2.mp3'));
        expect(players[1].playing, isTrue);
      },
    );

    test(
      'crossfade preload failure keeps active song playing and preloads the following track',
      () async {
        final players = <_FakeAudioPlayer>[];
        final gapless = _FakeAudioPlayer(brokenFileFragments: {'track_1.mp3'});
        final service = AudioPlayerService(
          player: gapless,
          fadePlayerFactory: () {
            final p = _FakeAudioPlayer(brokenFileFragments: {'track_1.mp3'});
            players.add(p);
            return p;
          },
        );
        addTearDown(service.dispose);

        final errors = <int>[];
        final errSub = service.playbackErrorIndexStream.listen(errors.add);
        addTearDown(errSub.cancel);

        await service.setCrossfadeSettings(
          enabled: true,
          duration: const Duration(seconds: 15),
        );
        await service.loadQueue([
          _song(0),
          _song(1),
          _song(2),
        ], initialIndex: 0);
        await service.play();

        // Enter the final 15s crossfade window of Track 0 (3:00 duration).
        players[0].emitPosition(const Duration(minutes: 2, seconds: 50));
        await Future<void>.delayed(const Duration(milliseconds: 20));

        // Track 1 failed to preload and was reported exactly once; Track 0
        // keeps playing while standby player preloaded Track 2 instead.
        expect(errors, [1]);
        expect(players[0].playing, isTrue);
        expect(players[1].loadedUri.toString(), contains('track_2.mp3'));
        expect(players[1].playing, isTrue);
      },
    );

    test(
      'removing tracks in gapless mode then enabling crossfade rebuilds order without RangeError',
      () async {
        final players = <_FakeAudioPlayer>[];
        final gapless = _FakeAudioPlayer();
        final service = AudioPlayerService(
          player: gapless,
          fadePlayerFactory: () {
            final p = _FakeAudioPlayer();
            players.add(p);
            return p;
          },
        );
        addTearDown(service.dispose);

        await service.loadQueue([
          _song(0),
          _song(1),
          _song(2),
        ], initialIndex: 0);
        await service.play();

        // Remove Track 2 and Track 1 while in gapless mode so only 1 song
        // remains, then enable crossfade with RepeatMode.all and advance.
        await service.removeQueueItem(2);
        await service.removeQueueItem(1);
        await service.setRepeatMode(RepeatMode.all);

        await service.setCrossfadeSettings(
          enabled: true,
          duration: const Duration(seconds: 12),
        );

        await expectLater(service.seekToNext(), completes);
        expect(players[1].loadedUri.toString(), contains('track_0.mp3'));
      },
    );

    test(
      'insertQueueItems with playNext places the inserted track next in play order',
      () async {
        final players = <_FakeAudioPlayer>[];
        _FakeAudioPlayer createPlayer() {
          final p = _FakeAudioPlayer();
          players.add(p);
          return p;
        }

        final service = AudioPlayerService(
          player: createPlayer(),
          fadePlayerFactory: createPlayer,
        );
        addTearDown(service.dispose);

        await service.setCrossfadeSettings(
          enabled: true,
          duration: const Duration(seconds: 12),
        );
        await service.loadQueue([_song(0), _song(2)], initialIndex: 0);
        await service.play();

        await service.insertQueueItems(1, [_song(1)], playNext: true);
        await service.seekToNext();

        expect(players[2].loadedUri.toString(), contains('track_1.mp3'));
      },
    );

    test(
      'setPitch and setSkipSilenceEnabled propagate across gapless and crossfade players',
      () async {
        final players = <_FakeAudioPlayer>[];
        _FakeAudioPlayer createPlayer() {
          final p = _FakeAudioPlayer();
          players.add(p);
          return p;
        }

        final service = AudioPlayerService(
          player: createPlayer(),
          fadePlayerFactory: createPlayer,
        );
        addTearDown(service.dispose);

        await service.setPitch(1.25);
        await service.setSkipSilenceEnabled(true);
        expect(players[0].pitch, 1.25);
        expect(players[0].skipSilenceEnabled, isTrue);

        await service.loadQueue([_song(0), _song(1)], initialIndex: 0);
        await service.setCrossfadeSettings(
          enabled: true,
          duration: const Duration(seconds: 12),
        );

        expect(players[1].pitch, 1.25);
        expect(players[1].skipSilenceEnabled, isTrue);
        expect(players[2].pitch, 1.25);
        expect(players[2].skipSilenceEnabled, isTrue);
      },
    );
  });
}
