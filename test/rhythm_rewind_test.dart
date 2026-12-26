import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zivybb/data/datasources/app_database.dart';
import 'package:zivybb/data/repositories/game_score_repository.dart';
import 'package:zivybb/features/game/presentation/rhythm_game_screen.dart';
import 'package:zivybb/features/playback/application/playback_controller.dart';
import 'package:zivybb/features/visualizer/application/visualizer_source_controller.dart';

import 'support/fake_playback.dart';

class _SeekablePlayback extends FakePlaybackController {
  _SeekablePlayback({super.initial});

  void moveTo(Duration position) => state = state.copyWith(position: position);
}

class _NoCapture extends VisualizerSourceController {
  @override
  List<double>? build() => null;
}

/// Counts runs without a database, whose timers don't mix with fake time.
class _RecordingScores implements GameScoreRepository {
  int runs = 0;

  @override
  Stream<GameScoreEntry> watchScore(String songId) =>
      Stream.value(GameScoreEntry.none(songId));

  @override
  Future<bool> recordRun(
    String songId, {
    required int score,
    required int maxCombo,
  }) async {
    runs++;
    return true;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  testWidgets('going back starts a new run; going forward does not', (
    tester,
  ) async {
    final database = AppDatabase.connect(NativeDatabase.memory());
    addTearDown(database.close);
    final playback = _SeekablePlayback(initial: playingState(fakeSong()));
    final scores = _RecordingScores();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWithValue(database),
          gameScoreRepositoryProvider.overrideWithValue(scores),
          playbackControllerProvider.overrideWith(() => playback),
          visualizerSourceControllerProvider.overrideWith(_NoCapture.new),
        ],
        child: const MaterialApp(home: RhythmGameScreen()),
      ),
    );

    // Long enough for stand-in tiles to go by untapped, so there is a run.
    Future<void> play() async {
      for (var i = 0; i < 80; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
    }

    await play();
    playback.moveTo(const Duration(seconds: 60));
    await play();
    // An ordinary correction is not a rewind.
    playback.moveTo(const Duration(milliseconds: 59500));
    await play();
    expect(scores.runs, 0);

    playback.moveTo(const Duration(seconds: 10));
    await tester.pump();
    expect(scores.runs, 1);
    await play();

    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(milliseconds: 1));
    expect(scores.runs, 2);
  });
}
