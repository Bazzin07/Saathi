import 'dart:math' as math;
import 'package:flutter/material.dart';

enum OrbMode { idle, waiting, listening, hearing, preparing, speaking }

/// Decorative only. The accompanying localized text carries the live status.
class VoiceOrb extends StatefulWidget {
  const VoiceOrb({super.key, required this.mode, required this.diameter});

  final OrbMode mode;
  final double diameter;

  @override
  State<VoiceOrb> createState() => _VoiceOrbState();
}

class _VoiceOrbState extends State<VoiceOrb>
    with SingleTickerProviderStateMixin {
  late final _phase = AnimationController(vsync: this);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _sync();
  }

  @override
  void didUpdateWidget(VoiceOrb oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.mode != oldWidget.mode) _sync();
  }

  void _sync() {
    final period = switch (widget.mode) {
      OrbMode.hearing => 1900,
      OrbMode.speaking => 2300,
      OrbMode.listening => 6200,
      _ => 0,
    };
    if (period == 0 ||
        MediaQuery.disableAnimationsOf(context) ||
        !TickerMode.valuesOf(context).enabled) {
      _phase.stop();
      _phase.value = 0;
    } else {
      _phase.repeat(period: Duration(milliseconds: period));
    }
  }

  @override
  void dispose() {
    _phase.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: RepaintBoundary(
      child: CustomPaint(
        painter: _IceOrb(_phase, widget.mode),
        size: Size.square(widget.diameter),
      ),
    ),
  );
}

/// An optical shell with three overlapping ribbons. Each ribbon's filaments
/// follow interpolated Bézier curves so the two edges move independently.
class _IceOrb extends CustomPainter {
  _IceOrb(this.phase, this.mode) : super(repaint: phase);

  final Animation<double> phase;
  final OrbMode mode;
  static const _bounds = Rect.fromLTWH(-100, -100, 200, 200);

  @override
  void paint(Canvas canvas, Size size) {
    final t = 2 * math.pi * phase.value;
    final strength = switch (mode) {
      OrbMode.hearing => 1.15,
      OrbMode.speaking => 1.0,
      OrbMode.listening => .35,
      _ => 0.0,
    };
    final a = strength * math.sin(t);
    final b = strength * math.sin(2 * t + .7);
    final c = strength * math.cos(t);
    canvas.save();
    canvas.translate(size.width / 2, size.height / 2);
    canvas.scale(size.width / 200);
    // Keep the outside bloom in the parent. Only this disc repaints on ticks.
    canvas.clipPath(Path()..addOval(_bounds));
    void glaze(Gradient gradient) => canvas.drawRect(
      _bounds,
      Paint()..shader = gradient.createShader(_bounds),
    );
    glaze(
      const RadialGradient(
        center: Alignment(.28, -.26),
        radius: .71,
        colors: [
          Color(0xff04104b),
          Color(0xff042680),
          Color(0xff139ffe),
          Color(0xffa6faff),
        ],
        stops: [0, .54, .84, 1],
      ),
    );
    glaze(
      RadialGradient(
        center: Alignment(-.52 + a * .16, -.8),
        radius: .65,
        colors: const [Color(0xffecffff), Color(0xff6cecff), Color(0x0127c6ff)],
        stops: const [0, .25, 1],
      ),
    );
    glaze(
      const RadialGradient(
        center: Alignment(.22, .47),
        radius: .56,
        colors: [Color(0xff021b75), Color(0xff0d3ac7), Color(0x001e71ee)],
      ),
    );
    // High reflected arc, behind the crossing waves.
    _ribbon(
      canvas,
      start: -33,
      end: -42,
      upper: (-110 + 22 * a, -64 + 40 * c),
      lower: (-64 + 36 * b, 73 - 32 * a),
      colors: const [Color(0xfff5ffff), Color(0xff69e6ff), Color(0xff2970ff)],
      opacity: .38,
    );
    _ribbon(
      canvas,
      start: 4 + 18 * c,
      end: 22 - 22 * a,
      upper: (-120 + 55 * a, 89 - 50 * b),
      lower: (5 - 42 * b, 115 + 34 * c),
      colors: const [Color(0xff67faff), Color(0xff5ba1ff), Color(0xffb396ff)],
      opacity: .74,
    );
    _ribbon(
      canvas,
      start: -19 + 18 * a,
      end: -23 + 26 * b,
      upper: (102 - 60 * c, -103 + 70 * a),
      lower: (132 + 36 * b, 32 - 55 * c),
      colors: const [Color(0xfff4ffff), Color(0xff72faff), Color(0xfff2fdff)],
      opacity: .90,
    );
    glaze(
      RadialGradient(
        center: Alignment(.56 - .12 * c, .72 + .1 * a),
        radius: .51,
        colors: const [Color(0xe0bbcfff), Color(0x895939f3), Color(0x001631cb)],
      ),
    );
    glaze(
      const RadialGradient(
        center: Alignment(.69, .58),
        radius: .25,
        colors: [Color(0xedc9fbff), Color(0x617caaff), Color(0x003f6fff)],
      ),
    );
    // Suspended points of light, deterministic across repaints.
    final fleck = Paint();
    for (var i = 1; i < 82; i++) {
      final x = (i * 73 % 187) - 94.0;
      final y = ((i * i * 31 + i * 9) % 157) - 78.0;
      fleck.color = Color.fromARGB(54 + (i * 107 % 156), 218, 252, 255);
      canvas.drawCircle(
        Offset(x + c * 3, y + a * (i % 6)),
        i % 11 == 0 ? 1 : .45,
        fleck,
      );
    }
    // Refracted edge, shade below the rim and directional highlights.
    glaze(
      const RadialGradient(
        colors: [
          Color(0x000744ca),
          Color(0x48011778),
          Color(0x85a8faff),
          Color(0xc9efffff),
        ],
        stops: [.69, .893, .982, 1],
      ),
    );
    const reflection = SweepGradient(
      colors: [
        Color(0x1061ccff),
        Color(0xdcadbfff),
        Color(0x1045bcff),
        Color(0xc990ffff),
        Color(0xffffffff),
        Color(0x4059bcff),
        Color(0x1061ccff),
      ],
      stops: [0, .16, .34, .51, .68, .84, 1],
    );
    canvas.drawCircle(
      Offset.zero,
      98.6,
      Paint()
        ..shader = reflection.createShader(_bounds)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.5,
    );
    canvas.drawArc(
      _bounds.deflate(5),
      math.pi * 1.13,
      .98,
      false,
      Paint()
        ..color = const Color(0x9ae8ffff)
        ..strokeWidth = 1.2
        ..style = PaintingStyle.stroke,
    );
    canvas.restore();
  }

  void _ribbon(
    Canvas canvas, {
    required double start,
    required double end,
    required (double, double) upper,
    required (double, double) lower,
    required List<Color> colors,
    required double opacity,
  }) {
    const left = -109.0, right = 109.0;
    final (u, v) = upper;
    final (l, r) = lower;
    final band = Path()
      ..moveTo(left, start)
      ..cubicTo(-45, u, 42, v, right, end)
      ..cubicTo(42, r, -45, l, left, start);
    final light = LinearGradient(colors: colors).createShader(_bounds);
    final paint = Paint()..shader = light;
    canvas.drawPath(
      band,
      paint..color = Colors.white.withValues(alpha: .16 * opacity),
    );
    paint.style = PaintingStyle.stroke;
    for (var i = 0; i <= 18; i++) {
      final f = i / 18;
      final k = f * f;
      final line = Path()
        ..moveTo(left, start)
        ..cubicTo(-45, u + k * (l - u), 42, v + k * (r - v), right, end);
      if (i == 0) {
        canvas.drawPath(
          line,
          paint
            ..strokeWidth = 11
            ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 6)
            ..color = Colors.white.withValues(alpha: .8 * opacity),
        );
        paint.maskFilter = null;
      }
      canvas.drawPath(
        line,
        paint
          ..strokeWidth = i == 0 ? 1.65 : .62
          ..color = Colors.white.withValues(alpha: opacity * (1 - f * .88)),
      );
    }
  }

  @override
  bool shouldRepaint(_IceOrb oldDelegate) =>
      mode != oldDelegate.mode || phase != oldDelegate.phase;
}
