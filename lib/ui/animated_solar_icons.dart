import 'dart:math' as math;
import 'package:flutter/material.dart';

/// Semantic icon kinds with distinct animated Day Mode & Night Mode artwork
/// inspired by the luminous cyan-bezel solar squircle aesthetic.
enum SolarIconKind {
  brandEmblem,
  home,
  estimator,
  appliance,
  inverter,
  service,
  mapPick,
  mapTrace,
  mapObstacle,
  mapGps,
  mapUndo,
  mapClear,
  mapExport,
}

/// Interactive animated Day/Night icon widget for Solar Planner Pro.
///
/// Renders distinctly different Day Mode (sunlit sky, glowing rotating sun,
/// drifting clouds, warm gold/green energy) and Night Mode (midnight indigo
/// aurora, luminous crescent moon, twinkling stars, electric-cyan energy)
/// inside a glossy luminous squircle badge.
class AnimatedSolarIcon extends StatefulWidget {
  /// Widget tests set this to `false` so `pumpAndSettle` stays finite.
  static bool animate = true;

  final SolarIconKind kind;
  final bool dark;
  final bool active;
  final double size;

  const AnimatedSolarIcon({
    super.key,
    required this.kind,
    required this.dark,
    this.active = true,
    this.size = 30,
  });

  @override
  State<AnimatedSolarIcon> createState() => _AnimatedSolarIconState();
}

class _AnimatedSolarIconState extends State<AnimatedSolarIcon>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctl;

  @override
  void initState() {
    super.initState();
    _ctl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 3600),
      value: 0.25,
    );
    _syncAnim();
  }

  @override
  void didUpdateWidget(covariant AnimatedSolarIcon oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.active != widget.active || oldWidget.dark != widget.dark) {
      _syncAnim();
    }
  }

  void _syncAnim() {
    if (!AnimatedSolarIcon.animate) {
      if (_ctl.isAnimating) _ctl.stop();
      return;
    }
    if (widget.active || widget.kind == SolarIconKind.brandEmblem) {
      if (!_ctl.isAnimating) _ctl.repeat();
    } else {
      if (_ctl.isAnimating) _ctl.stop();
    }
  }

  @override
  void dispose() {
    _ctl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final glowColor = widget.dark
        ? const Color(0xFF38BDF8)
        : const Color(0xFF0EA5E9);
    return AnimatedScale(
      scale: widget.active ? 1.06 : 0.94,
      duration: const Duration(milliseconds: 220),
      curve: Curves.easeOutBack,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 240),
        width: widget.size,
        height: widget.size,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(widget.size * 0.28),
          boxShadow: widget.active
              ? [
                  BoxShadow(
                    color: glowColor.withValues(alpha: widget.dark ? 0.45 : 0.34),
                    blurRadius: widget.size * 0.36,
                    spreadRadius: widget.size * 0.02,
                  ),
                ]
              : const [],
        ),
        child: AnimatedBuilder(
          animation: _ctl,
          builder: (_, __) => CustomPaint(
            size: Size.square(widget.size),
            painter: _SolarIconPainter(
              kind: widget.kind,
              dark: widget.dark,
              active: widget.active,
              phase: _ctl.value,
            ),
          ),
        ),
      ),
    );
  }
}

class _SolarIconPainter extends CustomPainter {
  final SolarIconKind kind;
  final bool dark;
  final bool active;
  final double phase;

  const _SolarIconPainter({
    required this.kind,
    required this.dark,
    required this.active,
    required this.phase,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.shortestSide;
    final rect = Offset.zero & size;
    final radius = Radius.circular(s * 0.27);
    final rrect = RRect.fromRectAndRadius(rect, radius);
    final t = phase * 2 * math.pi;

    canvas.save();
    canvas.clipRRect(rrect);

    // 1. Distinct Day vs Night sky background gradient
    final bgColors = dark
        ? (active
            ? const [Color(0xFF09142F), Color(0xFF132C5E), Color(0xFF0F4C6C)]
            : const [Color(0xFF0F172A), Color(0xFF1E293B), Color(0xFF1E3A5F)])
        : (active
            ? const [Color(0xFF1D8CF8), Color(0xFF5CC4FF), Color(0xFFFDE68A)]
            : const [Color(0xFFE0F2FE), Color(0xFFBAE6FD), Color(0xFFF1F5F9)]);

    final bgPaint = Paint()
      ..shader = LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: bgColors,
        stops: const [0.0, 0.58, 1.0],
      ).createShader(rect);
    canvas.drawRect(rect, bgPaint);

    // 2. Day sky celestial elements (sun + clouds) OR Night sky elements (crescent moon + twinkling stars)
    if (dark) {
      _drawNightBackdrop(canvas, s, t);
    } else {
      _drawDayBackdrop(canvas, s, t);
    }

    // 3. Kind-specific foreground solar/EPC artwork
    switch (kind) {
      case SolarIconKind.brandEmblem:
        _drawBrandEmblem(canvas, s, t);
        break;
      case SolarIconKind.home:
        _drawHome(canvas, s, t);
        break;
      case SolarIconKind.estimator:
        _drawEstimator(canvas, s, t);
        break;
      case SolarIconKind.appliance:
        _drawAppliance(canvas, s, t);
        break;
      case SolarIconKind.inverter:
        _drawInverter(canvas, s, t);
        break;
      case SolarIconKind.service:
        _drawService(canvas, s, t);
        break;
      case SolarIconKind.mapPick:
        _drawMapPick(canvas, s, t);
        break;
      case SolarIconKind.mapTrace:
        _drawMapTrace(canvas, s, t);
        break;
      case SolarIconKind.mapObstacle:
        _drawMapObstacle(canvas, s, t);
        break;
      case SolarIconKind.mapGps:
        _drawMapGps(canvas, s, t);
        break;
      case SolarIconKind.mapUndo:
        _drawMapUndo(canvas, s);
        break;
      case SolarIconKind.mapClear:
        _drawMapClear(canvas, s);
        break;
      case SolarIconKind.mapExport:
        _drawMapExport(canvas, s, t);
        break;
    }

    // 4. Sweeping luminous energy comet arc (matches user's reference icon!)
    if (active || kind == SolarIconKind.brandEmblem) {
      _drawEnergyComet(canvas, s, t);
    }

    // 5. Top glass specular highlight
    final glossPaint = Paint()
      ..shader = LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [
          Colors.white.withValues(alpha: dark ? 0.22 : 0.36),
          Colors.white.withValues(alpha: 0.0),
        ],
      ).createShader(Rect.fromLTWH(0, 0, s, s * 0.42));
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(s * 0.04, s * 0.03, s * 0.92, s * 0.36),
        Radius.circular(s * 0.22),
      ),
      glossPaint,
    );

    canvas.restore();

    // 6. Crisp glowing cyan-white bezel rim
    final rimColor = dark
        ? (active ? const Color(0xFF38BDF8) : const Color(0xFF475569))
        : (active ? const Color(0xFF38BDF8) : const Color(0xFF94A3B8));
    canvas.drawRRect(
      rrect.deflate(s * 0.025),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = active ? math.max(1.3, s * 0.048) : math.max(1.0, s * 0.035)
        ..color = rimColor.withValues(alpha: active ? 0.92 : 0.55),
    );
  }

  void _drawDayBackdrop(Canvas canvas, double s, double t) {
    final isFull = kind == SolarIconKind.brandEmblem;
    final sunC = isFull ? Offset(s * 0.32, s * 0.44) : Offset(s * 0.24, s * 0.25);
    final sunR = isFull ? s * 0.11 : s * 0.095;
    final pulse = 1.0 + 0.08 * math.sin(t);

    // Warm sun bloom
    canvas.drawCircle(
      sunC,
      sunR * 2.1 * pulse,
      Paint()
        ..color = const Color(0xFFFEF08A).withValues(alpha: active ? 0.42 : 0.22),
    );

    // Rotating sun rays
    final rayPaint = Paint()
      ..color = (active ? const Color(0xFFFEF08A) : const Color(0xFFF59E0B))
          .withValues(alpha: active ? 0.85 : 0.45)
      ..strokeWidth = math.max(1.0, s * 0.036)
      ..strokeCap = StrokeCap.round;
    for (var i = 0; i < 8; i++) {
      final a = t * 0.25 + i * math.pi / 4;
      final p1 = sunC + Offset(math.cos(a) * sunR * 1.25, math.sin(a) * sunR * 1.25);
      final p2 = sunC + Offset(math.cos(a) * sunR * 1.78, math.sin(a) * sunR * 1.78);
      canvas.drawLine(p1, p2, rayPaint);
    }

    // Bright sun orb
    canvas.drawCircle(
      sunC,
      sunR,
      Paint()..color = active ? const Color(0xFFFFFBEB) : const Color(0xFFF59E0B),
    );

    // Soft drifting cloud puff
    final dx = math.sin(t) * s * 0.025;
    final cloudPaint = Paint()
      ..color = Colors.white.withValues(alpha: active ? 0.62 : 0.35);
    canvas.drawCircle(Offset(s * 0.64 + dx, s * 0.24), s * 0.065, cloudPaint);
    canvas.drawCircle(Offset(s * 0.71 + dx, s * 0.22), s * 0.08, cloudPaint);
    canvas.drawCircle(Offset(s * 0.78 + dx, s * 0.25), s * 0.06, cloudPaint);
  }

  void _drawNightBackdrop(Canvas canvas, double s, double t) {
    final isFull = kind == SolarIconKind.brandEmblem;
    final moonC = isFull ? Offset(s * 0.30, s * 0.38) : Offset(s * 0.24, s * 0.25);
    final moonR = isFull ? s * 0.115 : s * 0.095;

    // Cool moonlight halo
    canvas.drawCircle(
      moonC,
      moonR * 1.9,
      Paint()
        ..color = const Color(0xFF38BDF8).withValues(alpha: active ? 0.28 : 0.14),
    );

    // Crescent moon using clipped shadow circle
    final moonPath = Path.combine(
      PathOperation.difference,
      Path()..addOval(Rect.fromCircle(center: moonC, radius: moonR)),
      Path()
        ..addOval(
          Rect.fromCircle(
            center: moonC + Offset(moonR * 0.45, -moonR * 0.25),
            radius: moonR * 0.88,
          ),
        ),
    );
    canvas.drawPath(
      moonPath,
      Paint()..color = active ? const Color(0xFFE0F2FE) : const Color(0xFF94A3B8),
    );

    // Twinkling stars
    const stars = <Offset>[
      Offset(0.56, 0.20),
      Offset(0.75, 0.28),
      Offset(0.45, 0.15),
      Offset(0.82, 0.17),
    ];
    for (var i = 0; i < stars.length; i++) {
      final tw = 0.45 + 0.55 * (0.5 + 0.5 * math.sin(t * 1.5 + i * 1.7));
      final p = Offset(s * stars[i].dx, s * stars[i].dy);
      final sr = s * (i.isEven ? 0.026 : 0.02) * tw;
      canvas.drawCircle(
        p,
        sr,
        Paint()..color = const Color(0xFFBAE6FD).withValues(alpha: active ? 0.9 * tw : 0.4),
      );
    }
  }

  void _drawEnergyComet(Canvas canvas, double s, double t) {
    final arcRect = Rect.fromLTWH(s * 0.22, s * 0.08, s * 0.72, s * 0.68);
    final startAngle = -math.pi * 0.72 + math.sin(t) * 0.09;
    final sweepAngle = math.pi * 0.42;

    canvas.drawArc(
      arcRect,
      startAngle,
      sweepAngle,
      false,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = math.max(1.4, s * 0.045)
        ..strokeCap = StrokeCap.round
        ..color = (dark ? const Color(0xFF38BDF8) : const Color(0xFFE0F2FE))
            .withValues(alpha: 0.92),
    );

    // Glowing comet head moving subtly along arc
    final headAngle = startAngle + sweepAngle * (0.25 + 0.55 * (0.5 + 0.5 * math.sin(t)));
    final cx = arcRect.center.dx + (arcRect.width / 2) * math.cos(headAngle);
    final cy = arcRect.center.dy + (arcRect.height / 2) * math.sin(headAngle);
    canvas.drawCircle(
      Offset(cx, cy),
      s * 0.055,
      Paint()..color = const Color(0xFF38BDF8).withValues(alpha: 0.45),
    );
    canvas.drawCircle(
      Offset(cx, cy),
      s * 0.028,
      Paint()..color = Colors.white,
    );
  }

  void _drawBrandEmblem(Canvas canvas, double s, double t) {
    // Rolling hills
    final hillPath = Path()
      ..moveTo(0, s * 0.68)
      ..quadraticBezierTo(s * 0.28, s * 0.54, s * 0.56, s * 0.64)
      ..quadraticBezierTo(s * 0.80, s * 0.50, s, s * 0.62)
      ..lineTo(s, s)
      ..lineTo(0, s)
      ..close();
    canvas.drawPath(
      hillPath,
      Paint()
        ..color = dark ? const Color(0xFF064E3B) : const Color(0xFF22C55E),
    );

    // Perspective angled solar panel array (matches reference!)
    final panel = Path()
      ..moveTo(s * 0.08, s * 0.78)
      ..lineTo(s * 0.54, s * 0.88)
      ..lineTo(s * 0.90, s * 0.50)
      ..lineTo(s * 0.52, s * 0.46)
      ..close();
    canvas.drawPath(
      panel,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: dark
              ? const [Color(0xFF0F294A), Color(0xFF1D4ED8), Color(0xFF0EA5E9)]
              : const [Color(0xFF1E3A8A), Color(0xFF2563EB), Color(0xFF60A5FA)],
        ).createShader(Rect.fromLTWH(0, s * 0.44, s, s * 0.46)),
    );
    canvas.drawPath(
      panel,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = math.max(1.2, s * 0.028)
        ..color = dark ? const Color(0xFF7DD3FC) : Colors.white.withValues(alpha: 0.9),
    );

    // Solar cell grid lines
    final gridPaint = Paint()
      ..color = Colors.white.withValues(alpha: dark ? 0.45 : 0.68)
      ..strokeWidth = math.max(0.8, s * 0.016);
    for (var i = 1; i <= 3; i++) {
      final f = i / 4.0;
      final p1 = Offset.lerp(Offset(s * 0.08, s * 0.78), Offset(s * 0.54, s * 0.88), f)!;
      final p2 = Offset.lerp(Offset(s * 0.52, s * 0.46), Offset(s * 0.90, s * 0.50), f)!;
      canvas.drawLine(p1, p2, gridPaint);
    }
    for (var j = 1; j <= 2; j++) {
      final f = j / 3.0;
      final p1 = Offset.lerp(Offset(s * 0.08, s * 0.78), Offset(s * 0.52, s * 0.46), f)!;
      final p2 = Offset.lerp(Offset(s * 0.54, s * 0.88), Offset(s * 0.90, s * 0.50), f)!;
      canvas.drawLine(p1, p2, gridPaint);
    }

    // Fresh green sprout leaf in bottom-right corner
    final leaf = Path()
      ..moveTo(s * 0.74, s * 0.94)
      ..quadraticBezierTo(s * 0.72, s * 0.72, s * 0.92, s * 0.66)
      ..quadraticBezierTo(s * 0.90, s * 0.86, s * 0.74, s * 0.94)
      ..close();
    canvas.drawPath(
      leaf,
      Paint()..color = dark ? const Color(0xFF34D399) : const Color(0xFF4ADE80),
    );
  }

  void _drawHome(Canvas canvas, double s, double t) {
    // Ground curve
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(0, s * 0.76, s, s * 0.28),
        Radius.circular(s * 0.1),
      ),
      Paint()..color = dark ? const Color(0xFF064E3B) : const Color(0xFF22C55E),
    );

    // House body
    final body = Rect.fromLTWH(s * 0.24, s * 0.52, s * 0.52, s * 0.34);
    canvas.drawRRect(
      RRect.fromRectAndRadius(body, Radius.circular(s * 0.06)),
      Paint()..color = dark ? const Color(0xFF1E293B) : Colors.white.withValues(alpha: 0.96),
    );

    // Solar roof
    final roof = Path()
      ..moveTo(s * 0.16, s * 0.55)
      ..lineTo(s * 0.50, s * 0.29)
      ..lineTo(s * 0.84, s * 0.55)
      ..close();
    canvas.drawPath(
      roof,
      Paint()..color = dark ? const Color(0xFF0284C7) : const Color(0xFF1D4ED8),
    );
    canvas.drawPath(
      roof,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = math.max(1.0, s * 0.032)
        ..color = Colors.white.withValues(alpha: 0.85),
    );

    // Warm lit window (glows brighter at night!)
    final winAlpha = dark ? (0.78 + 0.22 * math.sin(t)) : 0.9;
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(s * 0.42, s * 0.62, s * 0.16, s * 0.16),
        Radius.circular(s * 0.035),
      ),
      Paint()
        ..color = (dark ? const Color(0xFFFDE047) : const Color(0xFFF59E0B))
            .withValues(alpha: winAlpha),
    );
  }

  void _drawEstimator(Canvas canvas, double s, double t) {
    final lift = active ? (0.04 * math.sin(t)) : 0.0;
    final barColors = dark
        ? const [Color(0xFF38BDF8), Color(0xFF22D3EE), Color(0xFF34D399)]
        : const [Color(0xFF1D4ED8), Color(0xFF0EA5E9), Color(0xFF10B981)];
    final heights = [0.22 + lift, 0.34 - lift * 0.5, 0.44 + lift];
    for (var i = 0; i < 3; i++) {
      final bh = s * heights[i];
      final bx = s * (0.20 + i * 0.22);
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(bx, s * 0.84 - bh, s * 0.16, bh),
          Radius.circular(s * 0.045),
        ),
        Paint()..color = barColors[i],
      );
    }
    // Base line
    canvas.drawLine(
      Offset(s * 0.16, s * 0.85),
      Offset(s * 0.84, s * 0.85),
      Paint()
        ..color = Colors.white.withValues(alpha: 0.85)
        ..strokeWidth = math.max(1.2, s * 0.04)
        ..strokeCap = StrokeCap.round,
    );
  }

  void _drawAppliance(Canvas canvas, double s, double t) {
    // Glowing smart battery / load card
    final batt = RRect.fromRectAndRadius(
      Rect.fromLTWH(s * 0.24, s * 0.36, s * 0.52, s * 0.48),
      Radius.circular(s * 0.09),
    );
    canvas.drawRRect(
      batt,
      Paint()..color = dark ? const Color(0xFF0F172A).withValues(alpha: 0.85) : Colors.white.withValues(alpha: 0.92),
    );
    canvas.drawRRect(
      batt,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = math.max(1.2, s * 0.045)
        ..color = dark ? const Color(0xFF38BDF8) : const Color(0xFF0284C7),
    );
    // Battery cap
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(s * 0.40, s * 0.28, s * 0.20, s * 0.09),
        Radius.circular(s * 0.03),
      ),
      Paint()..color = dark ? const Color(0xFF38BDF8) : const Color(0xFF0284C7),
    );
    // Animated charge bars
    final fillPct = active ? (0.48 + 0.38 * (0.5 + 0.5 * math.sin(t))) : 0.65;
    final fh = s * 0.36 * fillPct;
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(s * 0.30, s * 0.78 - fh, s * 0.40, fh),
        Radius.circular(s * 0.05),
      ),
      Paint()..color = dark ? const Color(0xFF34D399) : const Color(0xFF22C55E),
    );
  }

  void _drawInverter(Canvas canvas, double s, double t) {
    final pulse = 1.0 + (active ? 0.07 * math.sin(t * 2) : 0.0);
    canvas.save();
    canvas.translate(s * 0.5, s * 0.56);
    canvas.scale(pulse);
    canvas.translate(-s * 0.5, -s * 0.56);

    // High-contrast lightning energy bolt
    final bolt = Path()
      ..moveTo(s * 0.55, s * 0.24)
      ..lineTo(s * 0.30, s * 0.58)
      ..lineTo(s * 0.49, s * 0.58)
      ..lineTo(s * 0.43, s * 0.86)
      ..lineTo(s * 0.72, s * 0.50)
      ..lineTo(s * 0.52, s * 0.50)
      ..close();

    canvas.drawPath(
      bolt,
      Paint()
        ..color = dark ? const Color(0xFF38BDF8) : const Color(0xFFF59E0B),
    );
    canvas.drawPath(
      bolt,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = math.max(1.0, s * 0.032)
        ..color = Colors.white.withValues(alpha: 0.92),
    );
    canvas.restore();
  }

  void _drawService(Canvas canvas, double s, double t) {
    final c = Offset(s * 0.52, s * 0.56);
    final r = s * 0.24;
    // Outer precision gear / compass ring
    canvas.save();
    canvas.translate(c.dx, c.dy);
    canvas.rotate(active ? t * 0.25 : 0);
    final gearPaint = Paint()
      ..color = dark ? const Color(0xFF7DD3FC) : Colors.white.withValues(alpha: 0.95)
      ..style = PaintingStyle.stroke
      ..strokeWidth = math.max(1.5, s * 0.06);
    canvas.drawCircle(Offset.zero, r * 0.72, gearPaint);
    for (var i = 0; i < 6; i++) {
      final a = i * math.pi / 3;
      canvas.drawLine(
        Offset(math.cos(a) * r * 0.78, math.sin(a) * r * 0.78),
        Offset(math.cos(a) * r * 1.12, math.sin(a) * r * 1.12),
        gearPaint..strokeCap = StrokeCap.round,
      );
    }
    canvas.restore();
    // Center dot
    canvas.drawCircle(
      c,
      s * 0.07,
      Paint()..color = dark ? const Color(0xFF38BDF8) : const Color(0xFFF97316),
    );
  }

  void _drawMapPick(Canvas canvas, double s, double t) {
    // Glowing roof footprint polygon + beacon pin
    final roof = Path()
      ..moveTo(s * 0.18, s * 0.66)
      ..lineTo(s * 0.52, s * 0.48)
      ..lineTo(s * 0.84, s * 0.62)
      ..lineTo(s * 0.50, s * 0.84)
      ..close();
    canvas.drawPath(
      roof,
      Paint()
        ..color = (dark ? const Color(0xFF38BDF8) : const Color(0xFFF97316))
            .withValues(alpha: 0.72),
    );
    canvas.drawPath(
      roof,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = math.max(1.2, s * 0.04)
        ..color = Colors.white,
    );
    // Hovering target pin
    final bob = active ? math.sin(t * 1.5) * s * 0.03 : 0.0;
    canvas.drawCircle(
      Offset(s * 0.51, s * 0.42 + bob),
      s * 0.10,
      Paint()..color = dark ? const Color(0xFFFDE047) : Colors.white,
    );
    canvas.drawCircle(
      Offset(s * 0.51, s * 0.42 + bob),
      s * 0.045,
      Paint()..color = dark ? const Color(0xFF0284C7) : const Color(0xFFF97316),
    );
  }

  void _drawMapTrace(Canvas canvas, double s, double t) {
    final pts = <Offset>[
      Offset(s * 0.22, s * 0.72),
      Offset(s * 0.34, s * 0.38),
      Offset(s * 0.76, s * 0.44),
      Offset(s * 0.68, s * 0.78),
    ];
    final poly = Path()..addPolygon(pts, true);
    canvas.drawPath(
      poly,
      Paint()
        ..color = (dark ? const Color(0xFF38BDF8) : const Color(0xFFF59E0B))
            .withValues(alpha: 0.28),
    );
    canvas.drawPath(
      poly,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = math.max(1.3, s * 0.045)
        ..color = dark ? const Color(0xFF7DD3FC) : Colors.white,
    );
    for (var i = 0; i < pts.length; i++) {
      final pulse = (active && i == ((phase * 4).floor() % 4)) ? 1.35 : 1.0;
      canvas.drawCircle(
        pts[i],
        s * 0.052 * pulse,
        Paint()..color = dark ? const Color(0xFF38BDF8) : const Color(0xFFF97316),
      );
      canvas.drawCircle(pts[i], s * 0.024, Paint()..color = Colors.white);
    }
  }

  void _drawMapObstacle(Canvas canvas, double s, double t) {
    // Animated shade shadow ellipse
    final shDx = math.sin(t) * s * 0.04;
    canvas.drawOval(
      Rect.fromCenter(
        center: Offset(s * 0.60 + shDx, s * 0.76),
        width: s * 0.46,
        height: s * 0.14,
      ),
      Paint()..color = Colors.black.withValues(alpha: 0.34),
    );
    // Tree / obstacle silhouette
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(s * 0.44, s * 0.58, s * 0.12, s * 0.20),
        Radius.circular(s * 0.03),
      ),
      Paint()..color = dark ? const Color(0xFF94A3B8) : const Color(0xFF78350F),
    );
    canvas.drawCircle(
      Offset(s * 0.50, s * 0.46),
      s * 0.18,
      Paint()..color = dark ? const Color(0xFF34D399) : const Color(0xFF16A34A),
    );
  }

  void _drawMapGps(Canvas canvas, double s, double t) {
    final c = Offset(s * 0.50, s * 0.54);
    final ringR = s * (0.18 + 0.14 * (active ? phase : 0.4));
    canvas.drawCircle(
      c,
      ringR,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = math.max(1.2, s * 0.04)
        ..color = (dark ? const Color(0xFF38BDF8) : Colors.white)
            .withValues(alpha: active ? (1.0 - phase * 0.75) : 0.7),
    );
    canvas.drawCircle(
      c,
      s * 0.11,
      Paint()..color = dark ? const Color(0xFF38BDF8) : Colors.white,
    );
    canvas.drawCircle(
      c,
      s * 0.055,
      Paint()..color = dark ? const Color(0xFF0F172A) : const Color(0xFF0284C7),
    );
  }

  void _drawMapUndo(Canvas canvas, double s) {
    final p = Paint()
      ..color = Colors.white
      ..style = PaintingStyle.stroke
      ..strokeWidth = math.max(1.6, s * 0.065)
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    final path = Path()
      ..moveTo(s * 0.38, s * 0.42)
      ..lineTo(s * 0.24, s * 0.54)
      ..lineTo(s * 0.38, s * 0.66);
    canvas.drawPath(path, p);
    canvas.drawArc(
      Rect.fromLTWH(s * 0.28, s * 0.52, s * 0.46, s * 0.30),
      -math.pi,
      math.pi * 0.85,
      false,
      p,
    );
  }

  void _drawMapClear(Canvas canvas, double s) {
    final p = Paint()
      ..color = dark ? const Color(0xFFFCA5A5) : Colors.white
      ..style = PaintingStyle.stroke
      ..strokeWidth = math.max(1.5, s * 0.06)
      ..strokeCap = StrokeCap.round;
    canvas.drawLine(Offset(s * 0.32, s * 0.40), Offset(s * 0.68, s * 0.74), p);
    canvas.drawLine(Offset(s * 0.68, s * 0.40), Offset(s * 0.32, s * 0.74), p);
  }

  void _drawMapExport(Canvas canvas, double s, double t) {
    final bob = active ? math.sin(t * 2) * s * 0.03 : 0.0;
    final p = Paint()
      ..color = Colors.white
      ..style = PaintingStyle.stroke
      ..strokeWidth = math.max(1.6, s * 0.065)
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    canvas.drawLine(Offset(s * 0.50, s * 0.30 + bob), Offset(s * 0.50, s * 0.64 + bob), p);
    final arrow = Path()
      ..moveTo(s * 0.36, s * 0.52 + bob)
      ..lineTo(s * 0.50, s * 0.66 + bob)
      ..lineTo(s * 0.64, s * 0.52 + bob);
    canvas.drawPath(arrow, p);
    canvas.drawLine(Offset(s * 0.26, s * 0.78), Offset(s * 0.74, s * 0.78), p);
  }

  @override
  bool shouldRepaint(covariant _SolarIconPainter oldDelegate) =>
      oldDelegate.kind != kind ||
      oldDelegate.dark != dark ||
      oldDelegate.active != active ||
      oldDelegate.phase != phase;
}
