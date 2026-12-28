import 'dart:ui' as ui;

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zivybb/data/datasources/app_database.dart';
import 'package:zivybb/data/models/song.dart';
import 'package:zivybb/features/game/application/game_scoring.dart';
import 'package:zivybb/features/game/application/tile_geometry.dart';
import 'package:zivybb/features/game/presentation/rhythm_game_screen.dart';
import 'package:zivybb/features/game/presentation/rhythm_tile_painter.dart';
import 'package:zivybb/features/playback/application/playback_controller.dart';
import 'package:zivybb/features/playback/presentation/now_playing_more_sheet.dart';
import 'package:zivybb/features/playback/presentation/now_playing_screen.dart';
import 'package:zivybb/features/visualizer/application/visualizer_source_controller.dart';

import 'support/fake_playback.dart';

/// Stands in for the native capture so a test can choose whether the game is
/// following real audio or the simulated fallback.
class FakeVisualizerSource extends VisualizerSourceController {
  FakeVisualizerSource(this.bands);

  final List<double>? bands;

  @override
  List<double>? build() => bands;
}

/// Notes where tiles are drawn, ignoring everything else on the board.
class _TileCanvas implements Canvas {
  final tops = <double>[];

  @override
  void drawRRect(RRect rrect, Paint paint) => tops.add(rrect.top);

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

GameTile _tile({
  int lane = 0,
  double hitMs = 900,
  double level = 0.6,
  double strength = 0.8,
  Duration sustain = const Duration(milliseconds: 200),
  double travelMs = 900,
}) => GameTile(
  id: 1,
  lane: lane,
  spawnMs: 0,
  hitMs: hitMs,
  travelMs: travelMs,
  sustain: sustain,
  level: level,
  strength: strength,
);

/// Runs the board's ticker for a few seconds of game time, returning every
/// distinct arrival time it saw on the way.
///
/// Sampled per frame rather than at the end because tiles expire: by the time
/// a run finishes, only the last beat or two are still on the board, and a
/// snapshot then says nothing about whether they arrived spread out.
///
/// Long enough to pass the silence window before the stand-in pattern takes
/// over, which is what most of these assertions are about.
Future<Set<double>> _run(
  WidgetTester tester, [
  Duration total = const Duration(seconds: 4),
]) async {
  const frame = Duration(milliseconds: 50);
  final arrivals = <double>{};
  for (var elapsed = Duration.zero; elapsed < total; elapsed += frame) {
    await tester.pump(frame);
    arrivals.addAll(_boardTiles(tester).map((tile) => tile.hitMs));
  }
  return arrivals;
}

/// A library row for [song], so a finished run has something to hang its high
/// score off — `game_scores.song_id` is a foreign key.
Future<void> _seedSong(AppDatabase database, Song song) {
  return database
      .into(database.songs)
      .insert(
        SongsCompanion.insert(
          id: song.id,
          filePath: song.filePath,
          title: song.title,
          artist: song.artist,
          album: song.album,
          durationMs: song.duration.inMilliseconds,
        ),
      );
}

/// The tiles the board is currently holding, read off the painter — the only
/// place the board's private state is observable from outside.
List<GameTile> _boardTiles(WidgetTester tester) {
  for (final paint in tester.widgetList<CustomPaint>(
    find.byType(CustomPaint),
  )) {
    final painter = paint.painter;
    if (painter is RhythmTilePainter) return painter.tiles;
  }
  return const [];
}

/// Drift schedules a zero-duration cleanup timer on cancellation, so every
/// widget test has to unmount and pump once or the test ends with a pending
/// timer.
Future<void> _teardown(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox());
  await tester.pump(const Duration(milliseconds: 1));
}

void main() {
  group('RhythmTilePainter', () {
    void paint(RhythmTilePainter painter, [Size size = const Size(360, 600)]) {
      final recorder = ui.PictureRecorder();
      painter.paint(Canvas(recorder), size);
      recorder.endRecording().dispose();
    }

    RhythmTilePainter painterWith(List<GameTile> tiles, {double nowMs = 450}) {
      return RhythmTilePainter(
        tiles: tiles,
        nowMs: () => nowMs,
        laneCount: 4,
        color: const Color(0xFF673AB7),
        hitLineFraction: 0.82,
      );
    }

    test('paints an empty board without throwing', () {
      expect(() => paint(painterWith(const [])), returnsNormally);
    });

    test('paints tiles in every lane', () {
      final tiles = [for (var lane = 0; lane < 4; lane++) _tile(lane: lane)];
      expect(() => paint(painterWith(tiles)), returnsNormally);
    });

    test('survives tiles above, below, and past the board', () {
      final tiles = [
        _tile(hitMs: -5000),
        _tile(hitMs: 50000),
        _tile(hitMs: 450),
      ];
      expect(() => paint(painterWith(tiles)), returnsNormally);
    });

    test('survives hostile tile values', () {
      final tiles = [
        _tile(level: double.nan, strength: double.infinity),
        _tile(level: -3, strength: -1),
        _tile(lane: 99),
        _tile(sustain: Duration.zero),
      ];
      expect(() => paint(painterWith(tiles)), returnsNormally);
    });

    test('survives a degenerate canvas', () {
      expect(() => paint(painterWith([_tile()]), Size.zero), returnsNormally);
      expect(
        () => paint(painterWith([_tile()]), const Size(1, 1)),
        returnsNormally,
      );
    });

    test('paints a full board without throwing', () {
      final tiles = [
        for (var i = 0; i < 200; i++)
          _tile(lane: i % 4, hitMs: 100.0 * i, level: (i % 10) / 10),
      ];
      expect(() => paint(painterWith(tiles)), returnsNormally);
    });

    test('paints lane receptors and hit effects without throwing', () {
      final painter = RhythmTilePainter(
        tiles: [_tile(lane: 1, hitMs: 500)],
        nowMs: () => 450,
        laneCount: 4,
        color: const Color(0xFF673AB7),
        hitLineFraction: 0.82,
        flashes: {1: 400},
        hitEffects: [
          const HitEffect(
            lane: 1,
            y: 400,
            atMs: 420,
            judgement: HitJudgement.perfect,
          ),
        ],
      );
      expect(() => paint(painter), returnsNormally);
    });

    test('identifies hold tiles with sustain >= 280ms', () {
      final shortTile = _tile(sustain: const Duration(milliseconds: 200));
      final holdTile = _tile(sustain: const Duration(milliseconds: 350));
      expect(shortTile.isHoldTile, isFalse);
      expect(holdTile.isHoldTile, isTrue);
    });

    test('paints active hold effects without throwing', () {
      final painter = RhythmTilePainter(
        tiles: [_tile(lane: 2, sustain: const Duration(milliseconds: 500))],
        nowMs: () => 500,
        laneCount: 4,
        color: const Color(0xFF673AB7),
        hitLineFraction: 0.82,
        activeHolds: {
          1: const ActiveHoldInfo(
            tileId: 1,
            lane: 2,
            progress: 0.4,
            tailY: 200,
            headY: 500,
          ),
        },
      );
      expect(() => paint(painter), returnsNormally);
    });
  });

  group('RhythmGameScreen', () {
    Widget wrap({
      required AppDatabase database,
      required PlaybackState playback,
      List<double>? bands,
    }) {
      return ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWithValue(database),
          playbackControllerProvider.overrideWith(
            () => FakePlaybackController(initial: playback),
          ),
          visualizerSourceControllerProvider.overrideWith(
            () => FakeVisualizerSource(bands),
          ),
        ],
        child: const MaterialApp(home: RhythmGameScreen()),
      );
    }

    testWidgets('says so when nothing is playing', (tester) async {
      final database = AppDatabase.connect(NativeDatabase.memory());
      addTearDown(database.close);

      await tester.pumpWidget(
        wrap(database: database, playback: const PlaybackState()),
      );
      await tester.pump();

      expect(find.text('Play something to start a run.'), findsOneWidget);
      await _teardown(tester);
    });

    testWidgets('shows the three parts while a song is playing', (
      tester,
    ) async {
      final database = AppDatabase.connect(NativeDatabase.memory());
      addTearDown(database.close);
      final song = fakeSong(title: 'Blue Monday');

      await tester.pumpWidget(
        wrap(
          database: database,
          playback: playingState(song),
          bands: List<double>.filled(32, 0.4),
        ),
      );
      await tester.pump();

      // Part 3 carries the title and the scores; part 2 is the painted board.
      expect(find.text('Blue Monday'), findsOneWidget);
      expect(find.textContaining('Score 0'), findsOneWidget);
      expect(find.byType(CustomPaint), findsWidgets);
      expect(find.byIcon(Icons.skip_next), findsOneWidget);
      expect(find.byIcon(Icons.skip_previous), findsOneWidget);

      await _teardown(tester);
    });

    testWidgets('draws tiles that move down the board', (tester) async {
      // Regression test: the painter held the clock reading from when the
      // screen was built, so tiles existed and expired but none was drawn.
      final database = AppDatabase.connect(NativeDatabase.memory());
      addTearDown(database.close);
      final song = fakeSong();
      await _seedSong(database, song);
      await tester.pumpWidget(
        wrap(database: database, playback: playingState(song)),
      );

      final board = find.byWidgetPredicate(
        (widget) =>
            widget is CustomPaint && widget.painter is RhythmTilePainter,
      );
      List<double> tops() {
        final canvas = _TileCanvas();
        (tester.widget<CustomPaint>(board).painter! as RhythmTilePainter).paint(
          canvas,
          tester.getSize(board),
        );
        return canvas.tops;
      }

      await _run(tester);
      final before = tops();
      await tester.pump(const Duration(milliseconds: 50));
      final after = tops();

      expect(before, isNotEmpty);
      expect(after.last, greaterThan(before.last));
      await _teardown(tester);
    });

    testWidgets('warns that the beat is simulated when there is no feed', (
      tester,
    ) async {
      final database = AppDatabase.connect(NativeDatabase.memory());
      addTearDown(database.close);

      await tester.pumpWidget(
        wrap(
          database: database,
          playback: playingState(fakeSong()),
          bands: null,
        ),
      );
      await tester.pump();

      expect(find.textContaining('Simulated beat'), findsOneWidget);
      await _teardown(tester);
    });

    testWidgets('says the beat is simulated when an attached feed reports '
        'nothing to follow', (tester) async {
      // Regression test: the banner used to key off whether a capture was
      // attached, so a device whose capture attaches and then reports a flat
      // signal claimed the tiles were following the song while the board sat
      // empty. It now reports what the board is actually using.
      final database = AppDatabase.connect(NativeDatabase.memory());
      addTearDown(database.close);
      final song = fakeSong();
      await _seedSong(database, song);

      await tester.pumpWidget(
        wrap(
          database: database,
          playback: playingState(song),
          // A constant level is no beat at all: onset detection reads a rise
          // in energy, and there isn't one.
          bands: List<double>.filled(32, 0.4),
        ),
      );
      await _run(tester);

      expect(find.textContaining('Simulated beat'), findsOneWidget);
      await _teardown(tester);
    });

    testWidgets('an attached feed with no beats still fills the board', (
      tester,
    ) async {
      // The bug the fallback exists for: with the capture attached but silent,
      // nothing ever spawned and rhythm mode showed an empty board.
      final database = AppDatabase.connect(NativeDatabase.memory());
      addTearDown(database.close);
      final song = fakeSong();
      await _seedSong(database, song);

      await tester.pumpWidget(
        wrap(
          database: database,
          playback: playingState(song),
          bands: List<double>.filled(32, 0.4),
        ),
      );
      final arrivals = await _run(tester);

      expect(
        arrivals,
        isNotEmpty,
        reason: 'the stand-in pattern must take over rather than show nothing',
      );
      await _teardown(tester);
    });

    testWidgets('never spawns the same beat twice', (tester) async {
      // Regression test: the stand-in generator tracked a time cursor that was
      // wound back to the playhead whenever the fall time shrank, re-emitting
      // beats already on the board as duplicate tiles stacked on each other.
      final database = AppDatabase.connect(NativeDatabase.memory());
      addTearDown(database.close);
      final song = fakeSong();
      await _seedSong(database, song);

      await tester.pumpWidget(
        wrap(database: database, playback: playingState(song), bands: null),
      );

      const frame = Duration(milliseconds: 50);
      for (
        var elapsed = Duration.zero;
        elapsed < const Duration(seconds: 6);
        elapsed += frame
      ) {
        await tester.pump(frame);
        final live = _boardTiles(tester);
        final arrivals = live.map((t) => '${t.lane}@${t.hitMs}').toList();
        expect(
          arrivals.length,
          arrivals.toSet().length,
          reason:
              'two tiles in one lane arriving at one instant is a '
              'duplicate, and unhittable — only one of them can be tapped',
        );
      }

      await _teardown(tester);
    });

    testWidgets('a tile keeps the fall it spawned with', (tester) async {
      // Regression test: the fall time was a single board-wide value that got
      // re-quantised as onsets accumulated, so every tile already in flight
      // jumped to a new height the instant the estimate changed.
      final database = AppDatabase.connect(NativeDatabase.memory());
      addTearDown(database.close);
      final song = fakeSong();
      await _seedSong(database, song);

      await tester.pumpWidget(
        wrap(database: database, playback: playingState(song), bands: null),
      );

      final travelById = <int, double>{};
      const frame = Duration(milliseconds: 50);
      for (
        var elapsed = Duration.zero;
        elapsed < const Duration(seconds: 6);
        elapsed += frame
      ) {
        await tester.pump(frame);
        for (final tile in _boardTiles(tester)) {
          final seen = travelById[tile.id];
          if (seen == null) {
            travelById[tile.id] = tile.travelMs;
          } else {
            expect(
              tile.travelMs,
              seen,
              reason: 'a tile that changes its fall mid-descent teleports',
            );
          }
        }
      }
      expect(travelById, isNotEmpty);

      await _teardown(tester);
    });

    testWidgets('the stand-in beats land spread out, not stacked', (
      tester,
    ) async {
      final database = AppDatabase.connect(NativeDatabase.memory());
      addTearDown(database.close);
      final song = fakeSong();
      await _seedSong(database, song);

      await tester.pumpWidget(
        wrap(database: database, playback: playingState(song), bands: null),
      );
      final arrivals = await _run(tester);

      expect(
        arrivals.length,
        greaterThan(3),
        reason:
            'a window of beats generated in one frame used to collapse '
            'onto a single instant, arriving as one unplayable wall',
      );
      await _teardown(tester);
    });

    testWidgets(
      'RhythmTilePainter reads live game clock so tiles descend across frames',
      (tester) async {
        // Regression test: RhythmTilePainter previously received `_clock.nowMs`
        // by value at build time (`0.0`), while repaints were driven solely by
        // `_repaint` without rebuilding `_TileField`, freezing all painted tiles
        // at their t=0 coordinates.
        final database = AppDatabase.connect(NativeDatabase.memory());
        addTearDown(database.close);
        final song = fakeSong();
        await _seedSong(database, song);

        await tester.pumpWidget(
          wrap(database: database, playback: playingState(song), bands: null),
        );
        await tester.pump();

        RhythmTilePainter? findPainter() {
          for (final paint in tester.widgetList<CustomPaint>(
            find.byType(CustomPaint),
          )) {
            final painter = paint.painter;
            if (painter is RhythmTilePainter) return painter;
          }
          return null;
        }

        final initialPainter = findPainter();
        expect(initialPainter, isNotNull);
        final t0 = initialPainter!.nowMs();

        await tester.pump(const Duration(milliseconds: 250));
        final t1 = findPainter()!.nowMs();
        await tester.pump(const Duration(milliseconds: 250));
        final t2 = findPainter()!.nowMs();

        expect(t1, greaterThan(t0));
        expect(t2, greaterThan(t1));

        await _teardown(tester);
      },
    );

    testWidgets(
      'places points in the transparent AppBar and controls below the board without seek bar',
      (tester) async {
        final database = AppDatabase.connect(NativeDatabase.memory());
        addTearDown(database.close);
        final song = fakeSong(title: 'Synthwave');

        await tester.pumpWidget(
          wrap(
            database: database,
            playback: playingState(song),
            bands: List<double>.filled(32, 0.4),
          ),
        );
        await tester.pump();

        // Points and difficulty badge live inside the AppBar.
        expect(
          find.descendant(
            of: find.byType(AppBar),
            matching: find.textContaining('Score 0'),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: find.byType(AppBar),
            matching: find.textContaining('Best 0'),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: find.byType(AppBar),
            matching: find.text('Medium'),
          ),
          findsOneWidget,
        );

        // Seek bar (Slider) is removed from the game screen.
        expect(find.byType(Slider), findsNothing);

        // Bottom transport controls (skip_previous, play/pause, skip_next) are rendered below the board.
        expect(find.byIcon(Icons.skip_previous), findsOneWidget);
        expect(find.byIcon(Icons.pause_circle_filled), findsOneWidget);
        expect(find.byIcon(Icons.skip_next), findsOneWidget);

        final appBarBottom = tester.getBottomLeft(find.byType(AppBar)).dy;
        final controlsTop = tester
            .getTopLeft(find.byIcon(Icons.pause_circle_filled))
            .dy;
        expect(controlsTop, greaterThan(appBarBottom));

        await _teardown(tester);
      },
    );

    testWidgets(
      'does not spawn premature tiles while the song is just starting',
      (tester) async {
        final database = AppDatabase.connect(NativeDatabase.memory());
        addTearDown(database.close);
        final song = fakeSong();
        await _seedSong(database, song);

        await tester.pumpWidget(
          wrap(
            database: database,
            playback: playingState(song),
            bands: List<double>.filled(32, 0.0),
          ),
        );

        // Pump 800ms of silent intro while capture is attached.
        for (var i = 0; i < 16; i++) {
          await tester.pump(const Duration(milliseconds: 50));
          expect(
            _boardTiles(tester),
            isEmpty,
            reason: 'no beat tiles should appear during a silent track intro',
          );
        }

        await _teardown(tester);
      },
    );
  });

  group('the equalizer moved off the Now Playing app bar', () {
    testWidgets('the app bar offers rhythm mode, not the equalizer', (
      tester,
    ) async {
      final database = AppDatabase.connect(NativeDatabase.memory());
      addTearDown(database.close);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            appDatabaseProvider.overrideWithValue(database),
            playbackControllerProvider.overrideWith(
              () => FakePlaybackController(),
            ),
          ],
          child: const MaterialApp(home: NowPlayingScreen()),
        ),
      );
      await tester.pump();

      expect(find.byIcon(Icons.equalizer), findsNothing);
      expect(find.byIcon(Icons.videogame_asset_outlined), findsOneWidget);

      await _teardown(tester);
    });

    testWidgets('the more sheet lists Equalizer directly under Edit tags', (
      tester,
    ) async {
      final database = AppDatabase.connect(NativeDatabase.memory());
      addTearDown(database.close);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [appDatabaseProvider.overrideWithValue(database)],
          child: const MaterialApp(
            home: Scaffold(
              body: NowPlayingMoreSheet(canRemoveFromPlaylist: false),
            ),
          ),
        ),
      );
      await tester.pump();

      expect(find.text('Equalizer'), findsOneWidget);
      expect(
        tester.getTopLeft(find.text('Equalizer')).dy,
        greaterThan(tester.getTopLeft(find.text('Edit tags')).dy),
        reason: 'the user asked for it directly under Edit tags',
      );
      expect(
        tester.getTopLeft(find.text('Equalizer')).dy,
        lessThan(tester.getTopLeft(find.text('Set as ringtone')).dy),
      );

      await _teardown(tester);
    });
  });
}
