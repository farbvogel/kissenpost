import 'package:flutter/material.dart';

import 'theme.dart';
import 'tokens.dart';

/// Zeichen: Kissen mit kleinem Umschlag in der Farbe für Ruhe.
/// Maße wie in docs/design/Kissenpost Namen und Logos.dc.html (Einheit = Kantenlänge).
class KpLogo extends StatelessWidget {
  const KpLogo({super.key, this.size = 48, this.background});

  final double size;
  final Color? background;

  @override
  Widget build(BuildContext context) {
    final c = context.kp;
    return Semantics(
      label: 'Kissenpost',
      image: true,
      child: CustomPaint(
        size: Size.square(size),
        painter: _LogoPainter(ink: c.ink, accent: c.status[Level.ruhe]!, bg: background ?? c.bg),
      ),
    );
  }
}

class _LogoPainter extends CustomPainter {
  _LogoPainter({required this.ink, required this.accent, required this.bg});

  final Color ink, accent, bg;

  @override
  void paint(Canvas canvas, Size s) {
    final u = s.width;
    final stroke = 0.075 * u;
    final pillow = RRect.fromRectAndRadius(
      Rect.fromLTWH(0.06 * u + stroke / 2, 0.26 * u + stroke / 2, 0.8 * u - stroke, 0.56 * u - stroke),
      Radius.circular(0.26 * u - stroke / 2),
    );
    canvas.drawRRect(pillow, Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke
      ..color = ink);

    final envelope = RRect.fromRectAndRadius(Rect.fromLTWH(0.52 * u, 0.17 * u, 0.42 * u, 0.3 * u), Radius.circular(0.05 * u));
    canvas.drawRRect(envelope.inflate(0.055 * u), Paint()..color = bg);
    canvas.drawRRect(envelope, Paint()..color = accent);
    final flap = Path()
      ..moveTo(0.52 * u, 0.17 * u)
      ..lineTo(0.73 * u, 0.34 * u)
      ..lineTo(0.94 * u, 0.17 * u);
    canvas.drawPath(flap, Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.035 * u
      ..strokeJoin = StrokeJoin.round
      ..color = bg);
  }

  @override
  bool shouldRepaint(_LogoPainter old) => old.ink != ink || old.accent != accent || old.bg != bg;
}
