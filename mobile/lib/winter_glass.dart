import 'dart:math' as math;
import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';

const midnight = Color(0xff061327);
const deepBlue = Color(0xff102745);
const icePanel = Color(0xd81a395f);
const snow = Color(0xfff7fbff);
const mist = Color(0xffc4d8ef);
const glacier = Color(0xff99e4ff);
const iceEdge = Color(0x75abd8ff);
const micRed = Color(0xffe0364e);
const stopRed = Color(0xffb72040);

/// Limit the backdrop filter to the pinned composer. The scrolling bubbles
/// use the same light edge and tinted fill without a blur per history item.
class FrostedComposer extends StatelessWidget {
  const FrostedComposer({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final radius = BorderRadius.circular(35);
    return ClipRRect(
      borderRadius: radius,
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 15, sigmaY: 15),
        child: DecoratedBox(
          decoration: BoxDecoration(
            borderRadius: radius,
            gradient: const LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [Color(0xb535567b), Color(0xcc122b46), Color(0xb7234365)],
            ),
            border: Border.all(color: iceEdge),
          ),
          child: child,
        ),
      ),
    );
  }
}

/// An icy highlight along the upper edge with blue behind the reading area.
class WinterGradient extends StatelessWidget {
  const WinterGradient({super.key});

  @override
  Widget build(BuildContext context) => const DecoratedBox(
    decoration: BoxDecoration(
      gradient: LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [
          Color(0xff4f78a3),
          Color(0xff213b64),
          Color(0xff09172f),
          Color(0xff183859),
        ],
        stops: [0, .20, .60, 1],
      ),
    ),
    child: DecoratedBox(
      decoration: BoxDecoration(
        gradient: RadialGradient(
          center: Alignment(-1.25, -1.2),
          radius: 1.4,
          colors: [Color(0xffe6f4ff), Color(0x507eb1dc), Color(0x006796bd)],
          stops: [0, .46, 1],
        ),
      ),
    ),
  );
}

/// Snow edging never intercepts taps or becomes part of a control's label.
class SnowTrim extends StatelessWidget {
  const SnowTrim({super.key, required this.child, this.wide = false});
  final Widget child;
  final bool wide;

  @override
  Widget build(BuildContext context) => Stack(
    clipBehavior: Clip.none,
    children: [
      child,
      Positioned(
        left: wide ? 25 : 13,
        top: -2,
        width: wide ? 104 : 38,
        height: wide ? 12 : 8,
        child: IgnorePointer(
          child: ExcludeSemantics(child: CustomPaint(painter: _SnowEdge())),
        ),
      ),
    ],
  );
}

class _SnowEdge extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width, h = size.height;
    final path = Path()
      ..moveTo(0, h * .56)
      ..quadraticBezierTo(w * .08, 0, w * .21, h * .23)
      ..quadraticBezierTo(w * .33, -h * .12, w * .47, h * .10)
      ..quadraticBezierTo(w * .57, -h * .08, w * .72, h * .23)
      ..quadraticBezierTo(w * .90, h * .17, w, h * .61)
      ..quadraticBezierTo(w * .81, h * .83, w * .66, h * .64)
      ..quadraticBezierTo(w * .56, h * 1.12, w * .43, h * .87)
      ..quadraticBezierTo(w * .30, h * .57, w * .20, h * .90)
      ..quadraticBezierTo(w * .08, h, 0, h * .56)
      ..close();
    canvas.drawPath(
      path,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Colors.white, Color(0xffd7efff), Color(0x887fb6e8)],
        ).createShader(Offset.zero & size),
    );
  }

  @override
  bool shouldRepaint(_SnowEdge oldDelegate) => false;
}

/// A few flakes cross the sky once when a conversation starts.
class SnowFlurry extends StatelessWidget {
  const SnowFlurry({super.key});

  @override
  Widget build(BuildContext context) => IgnorePointer(
    child: ExcludeSemantics(
      child: TweenAnimationBuilder<double>(
        tween: Tween(begin: 0, end: 1),
        duration: const Duration(milliseconds: 2200),
        builder: (_, progress, _) =>
            RepaintBoundary(child: CustomPaint(painter: _Flurry(progress))),
      ),
    ),
  );
}

class _Flurry extends CustomPainter {
  const _Flurry(this.progress);
  final double progress;

  @override
  void paint(Canvas canvas, Size size) {
    final opacity = math.sin(progress * math.pi) * .54;
    if (opacity < .01) return;
    final stroke = Paint()
      ..color = snow.withValues(alpha: opacity)
      ..strokeWidth = 1.15
      ..strokeCap = StrokeCap.round;
    for (var i = 0; i < 7; i++) {
      final x = size.width * (.08 + .135 * i) + math.sin(i + progress * 4) * 12;
      final y = size.height * (.05 + (i % 3) * .09 + progress * .23);
      final radius = 3.5 + (i % 3) * 1.2;
      final origin = Offset(x, y);
      for (var arm = 0; arm < 6; arm++) {
        final angle = progress + math.pi * arm / 3;
        canvas.drawLine(
          origin,
          origin + Offset.fromDirection(angle, radius),
          stroke,
        );
      }
    }
  }

  @override
  bool shouldRepaint(_Flurry oldDelegate) => progress != oldDelegate.progress;
}
