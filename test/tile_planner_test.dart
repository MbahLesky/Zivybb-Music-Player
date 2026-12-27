import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zivybb/features/game/application/tile_geometry.dart';
import 'package:zivybb/features/game/application/tile_planner.dart';
import 'package:zivybb/features/game/presentation/rhythm_tile_painter.dart';
import 'package:zivybb/features/visualizer/application/visualizer_math.dart';

GameTile _tile(int id, int lane, double hitMs, [int sustainMs = 80]) =>
    GameTile(
      id: id,
      lane: lane,
      spawnMs: hitMs - 1000,
      hitMs: hitMs,
      travelMs: 1000,
      sustain: Duration(milliseconds: sustainMs),
      level: 1,
      strength: 0.5,
    );

bool _place(List<GameTile> board, GameTile tile, {int? held}) =>
    TilePlanner.place(board, tile, isHeld: (id) => id == held);

void main() {
  group('TilePlanner', () {
    test('shortens a hold so the next tile in its lane is clear of it', () {
      final board = [_tile(1, 0, 1000, 1400)];
      expect(_place(board, _tile(2, 0, 1600)), isTrue);
      expect(board.map((tile) => tile.id), [1, 2]);
      expect(board.first.sustain.inMilliseconds, 490);
    });

    test('drops a tile that lands on the one before it', () {
      final board = [_tile(1, 0, 1000)];
      expect(_place(board, _tile(2, 0, 1100)), isFalse);
      expect(board, hasLength(1));
    });

    test('never shortens a tile being held', () {
      final board = [_tile(1, 0, 1000, 1400)];
      expect(_place(board, _tile(2, 0, 1600), held: 1), isFalse);
      expect(board.single.sustain.inMilliseconds, 1400);
    });

    test('allows two tiles together but not three', () {
      final board = [_tile(1, 0, 1000)];
      expect(_place(board, _tile(2, 1, 1000)), isTrue);
      expect(_place(board, _tile(3, 2, 1000)), isFalse);
      expect(_place(board, _tile(4, 2, 1300)), isTrue);
    });

    test('leaves one finger free for taps beside a hold', () {
      final board = [_tile(1, 0, 1000, 1000)];
      expect(_place(board, _tile(2, 1, 1300)), isTrue);
      expect(_place(board, _tile(3, 2, 1350)), isFalse);
      expect(_place(board, _tile(4, 3, 1600)), isTrue);
    });

    test('any stream of tiles stays playable', () {
      final random = math.Random(7);
      final board = <GameTile>[];
      for (var i = 0; i < 300; i++) {
        _place(
          board,
          _tile(
            i,
            random.nextInt(4),
            i * 90.0 + random.nextInt(200),
            65 + random.nextInt(1335),
          ),
        );
      }
      expect(board.length, greaterThan(50));
      expect(TilePlanner.fingersNeeded(board), 2);
      for (var lane = 0; lane < 4; lane++) {
        final inLane = board.where((tile) => tile.lane == lane).toList()
          ..sort((a, b) => a.hitMs.compareTo(b.hitMs));
        for (var i = 1; i < inLane.length; i++) {
          final end =
              inLane[i - 1].hitMs + inLane[i - 1].sustain.inMilliseconds;
          expect(end, lessThan(inLane[i].hitMs));
        }
      }
    });
  });

  test('a held tile never takes a colour close to the board', () {
    for (var hue = 0.0; hue < 360; hue += 15) {
      final board = HSLColor.fromAHSL(1, hue, 0.6, 0.5).toColor();
      final held = HSLColor.fromColor(RhythmTilePainter.heldColorFor(board));
      final gap = (held.hue - HSLColor.fromColor(board).hue).abs();
      expect(math.min(gap, 360 - gap), greaterThan(40), reason: 'hue $hue');
    }
  });

  test('visualizer references keep up with a swell', () {
    final references = VisualizerMath.followBands(
      const [0.2, 0.9],
      const [0.8, 0.5],
      fall: 0.1,
    );
    expect(references.first, 0.8);
    expect(references.last, closeTo(0.86, 1e-9));
  });
}
