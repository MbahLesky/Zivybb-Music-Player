import 'dart:math' as math;

import 'tile_geometry.dart';

/// Decides whether a new tile fits on the board, so what comes down can always
/// be played with two thumbs.
abstract final class TilePlanner {
  /// The game is played with two thumbs, so no more than this many tiles may
  /// need a finger at the same moment.
  static const maxFingers = 2;

  /// Time to lift off one tile and be ready for the next.
  static const recoveryMs = 110.0;

  /// Shortest a hold may be cut to before the new tile is dropped instead.
  static const _minSustainMs = 65.0;

  /// Adds [tile] to [board], or returns false and leaves the board alone.
  ///
  /// A tile is only known once its beat has ended, so a long one reaches back
  /// over the next beat in its lane. The earlier of the two is shortened to
  /// end before the later one, which is not visible: its tail is still above
  /// the top of the board. [isHeld] tiles are never changed under the finger.
  static bool place(
    List<GameTile> board,
    GameTile tile, {
    required bool Function(int tileId) isHeld,
  }) {
    var added = tile;
    final shortened = <int, GameTile>{};
    for (var i = 0; i < board.length; i++) {
      final other = board[i];
      if (other.lane != tile.lane) continue;
      final otherFirst = other.hitMs <= tile.hitMs;
      final first = otherFirst ? other : added;
      final second = otherFirst ? tile : other;
      final room = second.hitMs - recoveryMs - first.hitMs;
      if (first.sustain.inMilliseconds <= room) continue;
      if (room < _minSustainMs || (otherFirst && isHeld(other.id))) {
        return false;
      }
      final cut = first.withSustain(Duration(milliseconds: room.floor()));
      if (otherFirst) {
        shortened[i] = cut;
      } else {
        added = cut;
      }
    }

    final planned = [
      for (var i = 0; i < board.length; i++) shortened[i] ?? board[i],
      added,
    ];
    if (fingersNeeded(planned) > maxFingers) return false;
    board.setAll(0, planned.take(board.length));
    board.add(added);
    return true;
  }

  /// The most tiles in [tiles] that need a finger at any one moment.
  static int fingersNeeded(List<GameTile> tiles) {
    var most = 0;
    // The count can only rise when a tile arrives, so those are the only
    // moments worth checking.
    for (final arrival in tiles) {
      var busy = 0;
      for (final tile in tiles) {
        final until =
            tile.hitMs +
            recoveryMs +
            (tile.isHoldTile ? tile.sustain.inMilliseconds : 0);
        if (tile.hitMs <= arrival.hitMs && arrival.hitMs < until) busy++;
      }
      most = math.max(most, busy);
    }
    return most;
  }
}
