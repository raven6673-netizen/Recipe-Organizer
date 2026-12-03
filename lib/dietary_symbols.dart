import 'package:flutter/material.dart';

import 'dietary_watch.dart';

({Color fill, Color ink}) _freeColors(Brightness brightness) =>
    brightness == Brightness.dark
    ? (fill: const Color(0xFF123A24), ink: const Color(0xFFA7EDB9))
    : (fill: const Color(0xFFDEF5E3), ink: const Color(0xFF1E6237));

/// Original circular line-art symbols. Text next to the symbol carries status;
/// neither color nor the artwork alone is needed to understand the badge.
class DietarySymbol extends StatelessWidget {
  const DietarySymbol({super.key, required this.category, this.status});
  final DietaryWatch category;
  final DietaryStatus? status;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final color = switch (status) {
      DietaryStatus.printedFree => _freeColors(colors.brightness).ink,
      DietaryStatus.conflict || DietaryStatus.ingredient => colors.error,
      DietaryStatus.advisory => colors.tertiary,
      _ => colors.onSurfaceVariant,
    };
    return ExcludeSemantics(
      child: CustomPaint(
        size: const Size.square(36),
        painter: _SymbolPainter(category, status, color),
      ),
    );
  }
}

class DietaryBadges extends StatelessWidget {
  const DietaryBadges({super.key, required this.checks});
  final Iterable<DietaryCheck> checks;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Wrap(
      spacing: 8,
      runSpacing: 6,
      children: [
        for (final check in checks) _badge(check, colors),
      ],
    );
  }

  Widget _badge(DietaryCheck check, ColorScheme colors) {
    final danger = switch (check.status) {
      DietaryStatus.ingredient || DietaryStatus.conflict => true,
      _ => false,
    };
    final free = check.status == DietaryStatus.printedFree;
    final green = _freeColors(colors.brightness);
    final fill = danger ? colors.errorContainer : free ? green.fill : null;
    final ink = danger ? colors.onErrorContainer : free ? green.ink : null;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: fill,
        border: Border.all(
          color: danger ? colors.error : free ? green.ink : colors.outlineVariant,
        ),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            DietarySymbol(category: check.category, status: check.status),
            const SizedBox(width: 5),
            Flexible(
              child: Text(
                check.message,
                style: ink == null
                    ? null
                    : TextStyle(color: ink, fontWeight: FontWeight.w600),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SymbolPainter extends CustomPainter {
  const _SymbolPainter(this.category, this.status, this.color);
  final DietaryWatch category;
  final DietaryStatus? status;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.scale(size.width / 36, size.height / 36);
    final ink = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.55
      ..strokeJoin = StrokeJoin.round
      ..strokeCap = StrokeCap.round;
    void stroke(List<double> points, {bool close = false}) {
      final shape = Path()..moveTo(points[0], points[1]);
      for (var i = 2; i < points.length; i += 2) {
        shape.lineTo(points[i], points[i + 1]);
      }
      if (close) shape.close();
      canvas.drawPath(shape, ink);
    }

    void oval(double x, double y, double w, double h) => canvas.drawOval(
      Rect.fromCenter(center: Offset(x, y), width: w, height: h),
      ink,
    );
    void text(String word, {double size = 11}) {
      final p = TextPainter(
        text: TextSpan(
          text: word,
          style: TextStyle(
            color: color,
            fontSize: size,
            fontWeight: FontWeight.w700,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      p.paint(canvas, Offset((36 - p.width) / 2, (36 - p.height) / 2));
      p.dispose();
    }

    oval(18, 18, 33, 33);
    switch (category) {
      case DietaryWatch.dairy:
      case DietaryWatch.lactose:
        stroke([11, 27, 11, 13, 15, 8, 22, 8, 26, 13, 26, 27], close: true);
        stroke([15, 8, 19, 13, 19, 27]);
        stroke([11, 13, 26, 13]);
        if (status == DietaryStatus.printedFree) stroke([7, 28, 29, 7]);
      case DietaryWatch.wheat:
      case DietaryWatch.lupin:
      case DietaryWatch.corn:
        stroke([18, 28, 18, 11]);
        oval(18, 10, 4, 6);
        for (final y in [15.0, 21.0]) {
          canvas.save();
          canvas.translate(15, y);
          canvas.rotate(-.7);
          oval(0, 0, 4, 7);
          canvas.restore();
          canvas.save();
          canvas.translate(21, y);
          canvas.rotate(.7);
          oval(0, 0, 4, 7);
          canvas.restore();
        }
      case DietaryWatch.gluten:
        text(status == DietaryStatus.printedFree ? 'GF' : 'GL', size: 13);
      case DietaryWatch.fish:
      case DietaryWatch.seafood:
        oval(15, 18, 15, 10);
        stroke([22, 18, 28, 12, 28, 24, 22, 18]);
        oval(11, 17, 1, 1);
      case DietaryWatch.egg:
        final path = Path()
          ..moveTo(18, 7)
          ..cubicTo(8, 12, 6, 28, 18, 28)
          ..cubicTo(30, 28, 28, 12, 18, 7)
          ..close();
        canvas.drawPath(path, ink);
      case DietaryWatch.treeNuts:
      case DietaryWatch.nutOil:
        oval(18, 20, 12, 15);
        stroke([10, 16, 12, 12, 24, 12, 26, 16, 10, 16, 26, 16]);
        stroke([18, 12, 20, 8, 23, 7]);
      case DietaryWatch.peanuts:
      case DietaryWatch.soy:
        final pod = Path()
          ..moveTo(10, 23)
          ..cubicTo(8, 17, 15, 17, 16, 13)
          ..cubicTo(20, 5, 29, 9, 27, 15)
          ..cubicTo(26, 19, 21, 19, 20, 23)
          ..cubicTo(16, 30, 10, 28, 10, 23)
          ..close();
        canvas.drawPath(pod, ink);
        oval(14.5, 23, 2.5, 3);
        oval(23, 13, 2.5, 3);
      case DietaryWatch.sesame:
        for (final (x, y) in [
          (14.0, 11.0),
          (21.0, 14.0),
          (12.0, 19.0),
          (23.0, 23.0),
          (16.0, 26.0),
        ]) {
          oval(x, y, 3, 5);
        }
      case DietaryWatch.mollusc:
        final shell = Path()
          ..moveTo(16, 27)
          ..quadraticBezierTo(3, 17, 9, 13)
          ..quadraticBezierTo(10, 8, 15, 10)
          ..quadraticBezierTo(18, 6, 22, 10)
          ..quadraticBezierTo(27, 9, 28, 14)
          ..quadraticBezierTo(32, 18, 20, 27)
          ..close();
        canvas.drawPath(shell, ink);
        for (final x in [12.0, 18.0, 24.0]) {
          stroke([18, 26, x, 13]);
        }
      case DietaryWatch.crustacean:
        oval(18, 20, 13, 9);
        oval(10, 11, 6, 5);
        oval(26, 11, 6, 5);
        stroke([10, 13, 12, 18, 7, 20, 6, 24]);
        stroke([26, 13, 24, 18, 29, 20, 30, 24]);
        stroke([13, 23, 10, 27]);
        stroke([23, 23, 26, 27]);
      case DietaryWatch.mushroom:
        final cap = Path()
          ..moveTo(8, 17)
          ..quadraticBezierTo(18, 3, 28, 17)
          ..quadraticBezierTo(18, 21, 8, 17)
          ..close();
        canvas.drawPath(cap, ink);
        stroke([15, 19, 14, 27, 22, 27, 21, 19]);
      case DietaryWatch.celery:
        stroke([10, 10, 14, 27, 22, 27, 26, 10]);
        stroke([16, 24, 15, 9, 12, 7]);
        stroke([20, 24, 21, 9, 24, 7]);
      case DietaryWatch.mustard:
        stroke([
          12,
          27,
          12,
          14,
          15,
          12,
          16,
          8,
          20,
          8,
          21,
          12,
          24,
          14,
          24,
          27,
        ], close: true);
        stroke([12, 22, 24, 17]);
      case DietaryWatch.honey:
        stroke([12, 11, 16, 8, 23, 15, 20, 19, 12, 11], close: true);
        stroke([21, 18, 28, 25]);
        stroke([14, 13, 13, 23, 16, 23, 17, 17]);
      case DietaryWatch.caffeine:
        oval(18, 18, 13, 19);
        final split = Path()
          ..moveTo(20, 9)
          ..cubicTo(10, 18, 26, 19, 16, 27);
        canvas.drawPath(split, ink);
      case DietaryWatch.palmOil:
        stroke([17, 27, 18, 12, 16, 9, 12, 9, 8, 11]);
        stroke([18, 12, 22, 8, 27, 10]);
        stroke([18, 12, 23, 12, 27, 16]);
        stroke([18, 12, 13, 13, 10, 17]);
      case DietaryWatch.sugar:
        stroke([10, 15, 18, 10, 26, 15, 26, 23, 18, 28, 10, 23], close: true);
        stroke([10, 15, 18, 20, 26, 15]);
        stroke([18, 20, 18, 28]);
      case DietaryWatch.alcohol:
        final glass = Path()
          ..moveTo(11, 9)
          ..lineTo(25, 9)
          ..cubicTo(25, 24, 11, 24, 11, 9)
          ..close();
        canvas.drawPath(glass, ink);
        stroke([18, 20, 18, 27]);
        stroke([13, 27, 23, 27]);
      case DietaryWatch.transFat:
        final drop = Path()
          ..moveTo(18, 8)
          ..cubicTo(8, 20, 9, 27, 18, 27)
          ..cubicTo(27, 27, 28, 20, 18, 8)
          ..close();
        canvas.drawPath(drop, ink);
      case DietaryWatch.meat:
        oval(18, 18, 20, 13);
        oval(15, 18, 7, 5);
      case DietaryWatch.sodium:
      case DietaryWatch.sulfite:
        text(category.mark);
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _SymbolPainter oldDelegate) =>
      oldDelegate.category != category ||
      oldDelegate.status != status ||
      oldDelegate.color != color;
}
