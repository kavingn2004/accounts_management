import 'package:flutter/material.dart';

/// Timeline of the sign-in entrance, as fractions of [GrowthLogo.duration].
/// The logo's own parts and the name / tagline / form that follow it.
abstract final class GrowthTimeline {
  static const line = Interval(0, 0.42, curve: Curves.easeInOut);
  static const head = Interval(0.39, 0.5);
  static const logo = Interval(0.29, 0.53, curve: Curves.easeOutBack);
  static const lineOut = Interval(0.74, 1);
  static const name = Interval(0.47, 0.74, curve: Curves.easeOut);
  static const tagline = Interval(0.55, 0.82, curve: Curves.easeOut);
  static const form = Interval(0.63, 0.9, curve: Curves.easeOut);
}

/// The Accounflow logo arriving on a rising gold line, like the arrow in the
/// logo itself: the line draws in, the logo lands on it, the line fades.
class GrowthLogo extends StatelessWidget {
  const GrowthLogo({super.key, required this.animation});

  static const duration = Duration(milliseconds: 1900);

  /// 0 → 1 over [duration].
  final Animation<double> animation;

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: animation,
      builder: (context, _) {
        final v = animation.value;
        final logo = GrowthTimeline.logo.transform(v);
        return SizedBox(
          width: 204,
          height: 84,
          child: Stack(
            alignment: Alignment.center,
            clipBehavior: Clip.none,
            children: [
              Positioned(
                left: 0,
                top: 6,
                width: 204,
                height: 72,
                child: Opacity(
                  opacity: 1 - GrowthTimeline.lineOut.transform(v),
                  child: CustomPaint(
                    painter: _GrowthLinePainter(
                      drawn: GrowthTimeline.line.transform(v),
                      head: GrowthTimeline.head.transform(v),
                    ),
                  ),
                ),
              ),
              Opacity(
                opacity: logo.clamp(0.0, 1.0),
                child: Transform.scale(
                  scale: 0.4 + 0.6 * logo,
                  child: const _Mark(),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _Mark extends StatelessWidget {
  const _Mark();

  @override
  Widget build(BuildContext context) => Container(
        width: 76,
        height: 76,
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(20),
          boxShadow: const [
            BoxShadow(
                color: Color(0x38000000), blurRadius: 22, offset: Offset(0, 8)),
          ],
        ),
        child: Image.asset('assets/icon/mark.png',
            fit: BoxFit.cover, semanticLabel: 'Accounflow logo'),
      );
}

/// A rising zig-zag in a 204×72 box, drawn up to [drawn] (0 → 1), with an
/// arrowhead that fades in by [head].
class _GrowthLinePainter extends CustomPainter {
  _GrowthLinePainter({required this.drawn, required this.head});
  final double drawn;
  final double head;

  static const _gold = Color(0xFFE2B04A);
  static const _points = [
    Offset(4, 64),
    Offset(44, 52),
    Offset(74, 58),
    Offset(110, 36),
    Offset(140, 40),
    Offset(196, 6),
  ];

  @override
  void paint(Canvas canvas, Size size) {
    if (drawn > 0) {
      final path = Path()..moveTo(_points.first.dx, _points.first.dy);
      for (final p in _points.skip(1)) {
        path.lineTo(p.dx, p.dy);
      }
      final metric = path.computeMetrics().first;
      canvas.drawPath(
        metric.extractPath(0, metric.length * drawn),
        Paint()
          ..color = _gold
          ..style = PaintingStyle.stroke
          ..strokeWidth = 3
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round,
      );
    }
    if (head > 0) {
      canvas.drawPath(
        Path()
          ..moveTo(196, 6)
          ..lineTo(184, 6)
          ..lineTo(193, 15)
          ..close(),
        Paint()..color = _gold.withValues(alpha: head),
      );
    }
  }

  @override
  bool shouldRepaint(_GrowthLinePainter old) =>
      old.drawn != drawn || old.head != head;
}
