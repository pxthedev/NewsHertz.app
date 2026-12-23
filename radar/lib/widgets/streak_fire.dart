import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../l10n/app_copy.dart';
import '../theme/tokens.dart';

/// Comemoração a cada 10 dias de sequência: o fogo sobe pela tela com o número
/// de dias no meio. Some sozinha ou com um toque. Só o desenho é refeito a
/// cada quadro. Com "reduzir movimento", aparece parada.
class StreakFire extends StatefulWidget {
  const StreakFire({super.key, required this.days, required this.onDone});
  final int days;
  final VoidCallback onDone;

  @override
  State<StreakFire> createState() => _StreakFireState();
}

class _StreakFireState extends State<StreakFire>
    with SingleTickerProviderStateMixin {
  // preserve: com "reduzir movimento" o tempo na tela continua o mesmo.
  late final AnimationController _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 3800),
      animationBehavior: AnimationBehavior.preserve)
    ..addStatusListener((status) {
      if (status == AnimationStatus.completed) widget.onDone();
    });

  late final Animation<double> _fade = TweenSequence<double>([
    TweenSequenceItem(tween: Tween(begin: 0, end: 1), weight: 7),
    TweenSequenceItem(tween: ConstantTween(1), weight: 80),
    TweenSequenceItem(tween: Tween(begin: 1, end: 0), weight: 13),
  ]).animate(_controller);

  late final Animation<double> _pop = CurvedAnimation(
      parent: _controller,
      curve: const Interval(0.04, 0.3, curve: Curves.easeOutBack));

  @override
  void initState() {
    super.initState();
    HapticFeedback.heavyImpact();
    _controller.forward();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _close() {
    if (_controller.value < 0.87) _controller.forward(from: 0.87);
  }

  @override
  Widget build(BuildContext context) {
    final still = MediaQuery.disableAnimationsOf(context);
    final message = Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        SizedBox(
          width: 190,
          height: 236,
          child: CustomPaint(
            painter: _FlamePainter(_controller, still: still),
            child: Align(
              alignment: const Alignment(0, 0.52),
              child: Text('${widget.days}',
                  style: RText.display.copyWith(
                      fontSize: widget.days > 99 ? 50 : 62,
                      height: 1,
                      color: const Color(0xFF5A1200))),
            ),
          ),
        ),
        const SizedBox(height: 18),
        Text(context.tr('{n} dias seguidos!', {'n': widget.days}),
            style: RText.title1, textAlign: TextAlign.center),
        const SizedBox(height: 6),
        Text(context.tr('Sua sequência tá pegando fogo!'),
            style: RText.body.withColor(const Color(0xFFE5E5EA)),
            textAlign: TextAlign.center),
      ],
    );
    return Semantics(
      liveRegion: true,
      container: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: _close,
        child: RepaintBoundary(
          child: FadeTransition(
            opacity: _fade,
            child: ColoredBox(
              color: const Color(0xD9000000),
              child: CustomPaint(
                painter: _FirePainter(_controller, still: still),
                child: Center(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(24, 0, 24, 90),
                    child: still
                        ? message
                        : ScaleTransition(scale: _pop, child: message),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Labaredas na base da tela e faíscas subindo.
class _FirePainter extends CustomPainter {
  _FirePainter(this.animation, {required this.still})
      : super(repaint: still ? null : animation);
  final Animation<double> animation;
  final bool still;

  static const _layers = [
    // altura (fração da tela), quantidade, cor embaixo, cor em cima
    (0.36, 6, Color(0xFFFF3B1F), Color(0x33FF2D00)),
    (0.26, 7, Color(0xFFFF8A00), Color(0xB3FF5A00)),
    (0.15, 8, Color(0xFFFFE066), Color(0xCCFFB300)),
  ];

  @override
  void paint(Canvas canvas, Size size) {
    final v = still ? 0.5 : animation.value;
    final time = v * 3.8;
    final grow = Curves.easeOutCubic.transform((v / 0.22).clamp(0.0, 1.0));
    for (final (depth, (height, count, low, high)) in _layers.indexed) {
      final top = size.height * height * grow;
      final path = Path();
      final step = size.width / (count - 1);
      for (var i = 0; i < count; i++) {
        final seed = i * 1.7 + depth * 2.3;
        final flicker = 0.72 +
            0.2 * math.sin(time * (5 + depth) + seed * 2) +
            0.08 * math.sin(time * 13 + seed * 5);
        _tongue(path, i * step, size.height, step * 1.7, top * flicker,
            math.sin(time * 4 + seed) * step * 0.22);
      }
      canvas.drawPath(
        path,
        Paint()
          ..shader = LinearGradient(
            begin: Alignment.bottomCenter,
            end: Alignment.topCenter,
            colors: [low, high],
          ).createShader(Rect.fromLTWH(
              0, size.height - math.max(top, 1), size.width, math.max(top, 1))),
      );
    }
    final spark = Paint();
    for (var i = 0; i < 28; i++) {
      final phase = (i * 0.618) % 1;
      final life = (time * (0.28 + (i % 5) * 0.06) + phase) % 1;
      final x = size.width * ((i * 0.377) % 1) +
          math.sin(time * 2.4 + i) * 14 * life;
      final y = size.height * (0.92 - life * 0.8);
      spark.color = Color.lerp(
              const Color(0xFFFFE066), const Color(0xFFFF4A1F), life)!
          .withValues(alpha: (1 - life) * grow);
      canvas.drawCircle(Offset(x, y), 1.4 + (i % 3) * 0.9, spark);
    }
  }

  static void _tongue(
      Path path, double x, double base, double w, double h, double sway) {
    path
      ..moveTo(x - w / 2, base + 1)
      ..cubicTo(x - w * 0.5, base - h * 0.45, x - w * 0.12 + sway * 0.4,
          base - h * 0.55, x + sway, base - h)
      ..cubicTo(x + w * 0.12 + sway * 0.4, base - h * 0.55, x + w * 0.5,
          base - h * 0.45, x + w / 2, base + 1)
      ..close();
  }

  @override
  bool shouldRepaint(_FirePainter old) => old.still != still;
}

/// Chama do meio, atrás do número.
class _FlamePainter extends CustomPainter {
  _FlamePainter(this.animation, {required this.still})
      : super(repaint: still ? null : animation);
  final Animation<double> animation;
  final bool still;

  /// Desenhada num quadro de 100×125, com a base no centro embaixo.
  static final _shape = Path()
    ..moveTo(54, 0)
    ..cubicTo(56, 28, 95, 42, 95, 78)
    ..cubicTo(95, 108, 75, 125, 50, 125)
    ..cubicTo(25, 125, 5, 108, 5, 78)
    ..cubicTo(5, 58, 16, 48, 21, 32)
    ..cubicTo(27, 42, 31, 47, 37, 47)
    ..cubicTo(47, 40, 42, 16, 54, 0)
    ..close();

  static const _colors = [
    (1.0, Color(0xFFFF3B1F)),
    (0.8, Color(0xFFFF8A00)),
    (0.6, Color(0xFFFFD84D)),
  ];

  @override
  void paint(Canvas canvas, Size size) {
    final time = still ? 0.0 : animation.value * 3.8;
    canvas.save();
    canvas.translate(size.width / 2, size.height);
    canvas.scale(size.width / 100);
    for (final (i, (scale, color)) in _colors.indexed) {
      canvas.save();
      canvas.skew(math.sin(time * 5 + i) * 0.05, 0);
      canvas.scale(scale * (1 + math.sin(time * 7 + i * 2) * 0.025),
          scale * (1 + math.sin(time * 9 + i) * 0.045));
      canvas.translate(-50, -125);
      canvas.drawPath(_shape, Paint()..color = color);
      canvas.restore();
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_FlamePainter old) => old.still != still;
}
