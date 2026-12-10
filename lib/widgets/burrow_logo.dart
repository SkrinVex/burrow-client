import 'package:material_ui/material_ui.dart';

/// Знак Burrow: вход в нору, он же облачко сообщения (хвостик слева внизу),
/// а из темноты смотрят два глаза. Нора всегда тёмная, глаза всегда светятся —
/// поэтому знак читается и на тёмном, и на светлом фоне.
/// Исходник: assets/brand/mark.svg (те же координаты, поле 100×100).
class BurrowLogo extends StatelessWidget {
  const BurrowLogo({super.key, this.size = 48, this.framed = false});

  final double size;

  /// С тёмной подложкой, как иконка приложения.
  final bool framed;

  @override
  Widget build(BuildContext context) {
    final mark = CustomPaint(
      size: Size.square(size),
      painter: _MarkPainter(framed: framed),
    );
    return Semantics(label: 'Burrow', image: true, child: mark);
  }
}

class _MarkPainter extends CustomPainter {
  _MarkPainter({required this.framed});

  final bool framed;

  static const _accent = Color(0xFFFF8A3D);
  static const _hole = Color(0xFF1F1006);
  static const _frame = Color(0xFF141210);
  static const _eyes = Color(0xFFFFB27A);

  @override
  void paint(Canvas canvas, Size size) {
    if (framed) {
      final k = size.width / 100;
      canvas.drawRRect(RRect.fromRectAndRadius(Offset.zero & size, Radius.circular(24 * k)), Paint()..color = _frame);
      canvas.scale(k);
    } else {
      // Без подложки — знак во всё поле: его рамка 10..82 × 18..88.
      final k = size.width / 72;
      canvas.scale(k);
      canvas.translate(-10, -18 + (72 - 70) / 2);
    }
    final arch = Path()
      ..moveTo(13, 84)
      ..quadraticBezierTo(21, 81, 22, 72)
      ..lineTo(22, 50)
      ..arcToPoint(const Offset(78, 50), radius: const Radius.circular(28))
      ..lineTo(78, 78)
      ..quadraticBezierTo(78, 84, 72, 84)
      ..close();
    final hole = Path()
      ..moveTo(38, 84)
      ..lineTo(38, 58)
      ..arcToPoint(const Offset(62, 58), radius: const Radius.circular(12))
      ..lineTo(62, 84)
      ..close();
    canvas.drawPath(arch, Paint()..color = _accent);
    canvas.drawPath(hole, Paint()..color = framed ? _frame : _hole);
    final eyes = Paint()..color = _eyes;
    canvas.drawCircle(const Offset(45, 67), 3, eyes);
    canvas.drawCircle(const Offset(55, 67), 3, eyes);
  }

  @override
  bool shouldRepaint(_MarkPainter old) => old.framed != framed;
}
