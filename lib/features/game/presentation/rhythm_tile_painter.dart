import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../application/game_scoring.dart';
import '../application/tile_geometry.dart';

/// Info for an ongoing tap-and-hold on a long tile.
class ActiveHoldInfo {
  const ActiveHoldInfo({
    required this.tileId,
    required this.lane,
    required this.progress,
    required this.tailY,
    required this.headY,
  });

  final int tileId;
  final int lane;
  final double progress;
  final double tailY;
  final double headY;
}

/// A momentary hit animation effect when a tile is tapped or missed.
class HitEffect {
  const HitEffect({
    required this.lane,
    required this.y,
    required this.atMs,
    required this.judgement,
  });

  final int lane;
  final double y;
  final double atMs;
  final HitJudgement judgement;
}

/// Draws the falling tiles and interactive rhythm board.
///
/// Shares the visualizer's vocabulary on purpose — the same accent hue shift,
/// the same glow-then-fill order, the same rounded bars — because the user
/// asked for "a clickable version of the visualizer", so the two should read
/// as the same object in different modes.
class RhythmTilePainter extends CustomPainter {
  RhythmTilePainter({
    required this.tiles,
    required this.nowMs,
    required this.laneCount,
    required this.color,
    required this.hitLineFraction,
    this.flashes = const {},
    this.hitEffects = const [],
    this.activeHolds = const {},
    this.activeHoldsBuilder,
    super.repaint,
  }) : _accent = _computeAccent(color),
       _held = heldColorFor(color);

  final List<GameTile> tiles;
  final double Function() nowMs;
  final int laneCount;
  final Color color;

  /// Where the hit line sits as a fraction of the board height.
  final double hitLineFraction;

  /// Lane -> game-clock time of the flash, for tap feedback.
  final Map<int, double> flashes;

  /// Transient ripple animations on struck tiles.
  final List<HitEffect> hitEffects;

  /// Static active tap-and-holds mapped by tile ID (used by unit tests and
  /// snapshots when [activeHoldsBuilder] is not supplied).
  final Map<int, ActiveHoldInfo> activeHolds;

  /// Live per-frame resolver for active holds so hold tiles shrink and animate
  /// at 60fps without rebuilding the widget tree.
  final Map<int, ActiveHoldInfo> Function(double hitLineY, double nowMs)?
  activeHoldsBuilder;

  /// Precomputed two-tone partner: hue +42°, a little lighter.
  final Color _accent;

  final Color _held;

  /// The colour a long tile turns while it is held: gold, or cyan when the
  /// board itself is close to gold. The accent is only a shade away from the
  /// board colour, so it did not read as "you've got it".
  static Color heldColorFor(Color board) {
    const gold = Color(0xFFFFC400);
    const cyan = Color(0xFF00E5FF);
    final gap = (HSLColor.fromColor(board).hue - HSLColor.fromColor(gold).hue)
        .abs();
    return math.min(gap, 360 - gap) < 45 ? cyan : gold;
  }

  static Color _computeAccent(Color color) {
    final hsl = HSLColor.fromColor(color);
    return hsl
        .withHue((hsl.hue + 42) % 360)
        .withLightness((hsl.lightness + 0.12).clamp(0.0, 1.0))
        .toColor();
  }

  @override
  void paint(Canvas canvas, Size size) {
    if (size.width <= 0 || size.height <= 0 || laneCount <= 0) return;

    final laneWidth = size.width / laneCount;
    final hitLineY = size.height * hitLineFraction;
    final now = nowMs();
    final holds = activeHoldsBuilder?.call(hitLineY, now) ?? activeHolds;

    _paintLanes(canvas, size, laneWidth);
    _paintFlashes(canvas, size, laneWidth, now);
    _paintReceptors(canvas, size, laneWidth, hitLineY, now);
    _paintTiles(canvas, size, laneWidth, hitLineY, now, holds);
    _paintHitLine(canvas, size, hitLineY);
    _paintHoldEffects(canvas, size, laneWidth, hitLineY, now, holds);
    _paintHitEffects(canvas, size, laneWidth, now);
  }

  void _paintLanes(Canvas canvas, Size size, double laneWidth) {
    final divider = Paint()
      ..color = color.withValues(alpha: 0.18)
      ..strokeWidth = 1.5;
    for (var lane = 1; lane < laneCount; lane++) {
      final x = lane * laneWidth;
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), divider);
    }
  }

  void _paintFlashes(Canvas canvas, Size size, double laneWidth, double now) {
    const flashMs = 220.0;
    flashes.forEach((lane, at) {
      final age = now - at;
      if (age < 0 || age > flashMs) return;
      final strength = 1 - age / flashMs;
      canvas.drawRect(
        Rect.fromLTWH(lane * laneWidth, 0, laneWidth, size.height),
        Paint()..color = _accent.withValues(alpha: 0.14 * strength),
      );
    });
  }

  void _paintReceptors(
    Canvas canvas,
    Size size,
    double laneWidth,
    double hitLineY,
    double now,
  ) {
    final inset = laneWidth * 0.12;
    const receptorHeight = 36.0;
    final receptorY = hitLineY - receptorHeight / 2;

    final baseFill = Paint()..color = color.withValues(alpha: 0.10);
    final baseStroke = Paint()
      ..color = color.withValues(alpha: 0.32)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5;
    final flashGlow = Paint()
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 6);
    final flashStroke = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.0;

    for (var lane = 0; lane < laneCount; lane++) {
      final rect = RRect.fromRectAndRadius(
        Rect.fromLTWH(
          lane * laneWidth + inset,
          receptorY,
          laneWidth - inset * 2,
          receptorHeight,
        ),
        const Radius.circular(10),
      );

      // Subtle base receptor outline and pad
      canvas.drawRRect(rect, baseFill);
      canvas.drawRRect(rect, baseStroke);

      // Illumination pulse on tap
      final flashAt = flashes[lane];
      if (flashAt != null) {
        final age = now - flashAt;
        if (age >= 0 && age <= 220) {
          final factor = 1.0 - (age / 220.0);
          flashGlow.color = _accent.withValues(alpha: 0.45 * factor);
          flashStroke.color = Colors.white.withValues(alpha: 0.7 * factor);
          canvas.drawRRect(rect, flashGlow);
          canvas.drawRRect(rect, flashStroke);
        }
      }
    }
  }

  void _paintTiles(
    Canvas canvas,
    Size size,
    double laneWidth,
    double hitLineY,
    double now,
    Map<int, ActiveHoldInfo> holds,
  ) {
    final inset = laneWidth * 0.12;

    for (final tile in tiles) {
      if (tile.lane < 0 || tile.lane >= laneCount) continue;

      final hold = holds[tile.id];
      double head;
      double top;
      double length;

      if (hold != null) {
        // While held, the head is pinned at the hit line and the tile body
        // trails upwards to tailY, shrinking as it is consumed.
        head = hitLineY;
        top = hold.tailY.clamp(0.0, hitLineY);
        length = (head - top).clamp(0.0, hitLineY);
        if (length <= 0) continue;
      } else {
        head = TileGeometry.headY(
          nowMs: now,
          hitMs: tile.hitMs,
          travelMs: tile.travelMs,
          hitLineY: hitLineY,
        );
        if (!head.isFinite) continue;

        length = TileGeometry.lengthPx(
          sustain: tile.sustain,
          travelMs: tile.travelMs,
          hitLineY: hitLineY,
          level: tile.level,
        );
        top = head - length;
        if (top > size.height || head < 0) continue;
      }

      final rect = RRect.fromRectAndRadius(
        Rect.fromLTWH(
          tile.lane * laneWidth + inset,
          top,
          laneWidth - inset * 2,
          length,
        ),
        const Radius.circular(12),
      );

      final level = tile.level.isFinite ? tile.level.clamp(0.0, 1.0) : 0.0;
      final isHeld = hold != null;
      final body = Paint()
        ..shader = ui.Gradient.linear(
          Offset(0, top),
          Offset(0, top + length),
          isHeld
              ? [_held, Color.lerp(_held, Colors.white, 0.45)!]
              : [
                  Color.lerp(color, _accent, level * 0.8) ?? color,
                  color.withValues(alpha: 0.82),
                ],
        );

      // Glow only for the strong hits or when actively held.
      if (isHeld || tile.strength > 0.45) {
        canvas.drawRRect(
          rect,
          Paint()
            ..color = (isHeld ? _held : _accent).withValues(
              alpha: isHeld ? 0.8 : 0.45,
            )
            ..maskFilter = MaskFilter.blur(BlurStyle.normal, isHeld ? 12 : 8),
        );
      }
      canvas.drawRRect(rect, body);
      if (isHeld) {
        canvas.drawRRect(
          rect,
          Paint()
            ..color = Colors.white
            ..style = PaintingStyle.stroke
            ..strokeWidth = 3,
        );
      }

      // Distinctive visual for hold tiles: longitudinal center track + head indicator
      if (tile.isHoldTile && length > 44) {
        final cx = tile.lane * laneWidth + laneWidth / 2;
        // Inner sustained beam line
        canvas.drawLine(
          Offset(cx, top + 8),
          Offset(cx, head - 8),
          Paint()
            ..color = Colors.white.withValues(alpha: isHeld ? 0.85 : 0.45)
            ..strokeWidth = isHeld ? 3.5 : 2.0
            ..strokeCap = StrokeCap.round,
        );
        // Head pill outline / accent
        final headRect = RRect.fromRectAndRadius(
          Rect.fromLTWH(
            tile.lane * laneWidth + inset + 4,
            head - 14,
            laneWidth - inset * 2 - 8,
            10,
          ),
          const Radius.circular(5),
        );
        canvas.drawRRect(
          headRect,
          Paint()
            ..color = Colors.white.withValues(alpha: isHeld ? 0.95 : 0.6)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.5,
        );
      }
    }
  }

  void _paintHoldEffects(
    Canvas canvas,
    Size size,
    double laneWidth,
    double hitLineY,
    double now,
    Map<int, ActiveHoldInfo> holds,
  ) {
    if (holds.isEmpty) return;
    final sparkPaint = Paint();

    for (final hold in holds.values) {
      final cx = (hold.lane + 0.5) * laneWidth;
      final cy = hitLineY;

      // 1. Column illumination beam from hitLine up to tile top
      final topY = hold.tailY.clamp(0.0, hitLineY);
      final beamRect = Rect.fromLTWH(
        hold.lane * laneWidth + laneWidth * 0.10,
        topY,
        laneWidth * 0.80,
        hitLineY - topY,
      );
      canvas.drawRect(
        beamRect,
        Paint()
          ..shader = ui.Gradient.linear(Offset(0, topY), Offset(0, hitLineY), [
            _held.withValues(alpha: 0.05),
            _held.withValues(alpha: 0.30),
          ]),
      );

      // 2. Multi-ring pulsating energy corona at the receptor contact
      final pulse = (math.sin(now * 0.035) + 1.0) / 2.0; // 0..1 oscillating
      final outerRadius = 24.0 + pulse * 10.0;
      canvas.drawCircle(
        Offset(cx, cy),
        outerRadius,
        Paint()
          ..color = _held.withValues(alpha: 0.35 + pulse * 0.25)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 10),
      );

      // Inner white-hot laser spark
      canvas.drawCircle(
        Offset(cx, cy),
        10.0 + pulse * 3.0,
        Paint()
          ..color = Colors.white.withValues(alpha: 0.95)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 4),
      );

      // 3. Dynamic shooting sparks / lightning arcs rising into the tile
      for (var s = 0; s < 6; s++) {
        final sparkPhase = (now * 0.015 + s * 1.1) % 1.0;
        final sparkDist = sparkPhase * 36.0;
        final sparkAngle =
            -math.pi / 2 + (math.sin(s * 2.3 + now * 0.02)) * 0.6;
        final sx = cx + math.cos(sparkAngle) * sparkDist;
        final sy = cy + math.sin(sparkAngle) * sparkDist;
        final sparkAlpha = (1.0 - sparkPhase).clamp(0.0, 1.0);

        sparkPaint.color = Colors.white.withValues(alpha: 0.85 * sparkAlpha);
        canvas.drawCircle(Offset(sx, sy), 2.5 * sparkAlpha, sparkPaint);
      }
    }
  }

  void _paintHitLine(Canvas canvas, Size size, double hitLineY) {
    canvas.drawLine(
      Offset(0, hitLineY),
      Offset(size.width, hitLineY),
      Paint()
        ..color = _accent.withValues(alpha: 0.85)
        ..strokeWidth = 3
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 4),
    );
  }

  void _paintHitEffects(
    Canvas canvas,
    Size size,
    double laneWidth,
    double now,
  ) {
    const durationMs = 320.0;
    for (final effect in hitEffects) {
      final age = now - effect.atMs;
      if (age < 0 || age > durationMs) continue;
      final progress = age / durationMs;
      final alpha = (1.0 - progress).clamp(0.0, 1.0);
      final centerX = (effect.lane + 0.5) * laneWidth;
      final centerY = effect.y;

      final effectColor = switch (effect.judgement) {
        HitJudgement.perfect => _accent,
        HitJudgement.great => _accent.withValues(alpha: 0.9),
        HitJudgement.good => color,
        HitJudgement.miss => Colors.redAccent,
      };

      // Expanding ripple ring
      final radius = 14.0 + progress * 28.0;
      canvas.drawCircle(
        Offset(centerX, centerY),
        radius,
        Paint()
          ..color = effectColor.withValues(alpha: 0.6 * alpha)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 3.0 * (1.0 - progress * 0.7),
      );

      // Inner burst glow on successful hits
      if (effect.judgement != HitJudgement.miss && progress < 0.5) {
        final innerAlpha = (1.0 - progress * 2.0) * alpha;
        canvas.drawCircle(
          Offset(centerX, centerY),
          10.0 * (1.0 - progress),
          Paint()
            ..color = Colors.white.withValues(alpha: 0.8 * innerAlpha)
            ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 4),
        );
      }
    }
  }

  @override
  bool shouldRepaint(covariant RhythmTilePainter oldDelegate) {
    // Driven by a Listenable, so this only matters when the widget itself is
    // rebuilt with new configuration.
    return oldDelegate.color != color ||
        oldDelegate.laneCount != laneCount ||
        oldDelegate.hitLineFraction != hitLineFraction;
  }
}
