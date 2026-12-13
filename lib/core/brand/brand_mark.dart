import 'package:flutter/material.dart';

/// Logo of the app: a coin with growing bars and one amber "tiyn" on top.
/// Geometry matches branding/logo.svg (108 x 108 grid).
class BrandMark extends StatelessWidget {
  const BrandMark({super.key, this.size = 40});

  final double size;

  static const background = Color(0xFF0F5C56);
  static const accent = Color(0xFFF2B84B);

  @override
  Widget build(BuildContext context) {
    return ExcludeSemantics(
      child: CustomPaint(size: Size.square(size), painter: _MarkPainter()),
    );
  }
}

class _MarkPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    // The launcher icon shows the central 72 units of the 108 grid.
    canvas.scale(size.width / 72);
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        const Rect.fromLTWH(0, 0, 72, 72),
        const Radius.circular(18),
      ),
      Paint()..color = BrandMark.background,
    );
    canvas.translate(-18, -18);

    final ring = Paint()
      ..color = Colors.white
      ..style = PaintingStyle.stroke
      ..strokeWidth = 5
      ..strokeCap = StrokeCap.round;
    // Open coin: the gap at the top right is where the amber tiyn sits.
    canvas.drawArc(
      Rect.fromCircle(center: const Offset(54, 54), radius: 26),
      -0.33,
      5.38,
      false,
      ring,
    );

    final bar = Paint()
      ..color = Colors.white
      ..strokeWidth = 6
      ..strokeCap = StrokeCap.round;
    canvas.drawLine(const Offset(43, 65), const Offset(43, 58), bar);
    canvas.drawLine(const Offset(54, 65), const Offset(54, 51), bar);
    canvas.drawLine(const Offset(65, 65), const Offset(65, 44), bar);

    canvas.drawCircle(
      const Offset(72.4, 35.6),
      6,
      Paint()..color = BrandMark.accent,
    );
  }

  @override
  bool shouldRepaint(_MarkPainter oldDelegate) => false;
}
