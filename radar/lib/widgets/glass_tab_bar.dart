import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/physics.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../l10n/app_copy.dart';
import '../theme/tokens.dart';
import 'liquid_glass.dart';
import 'system.dart' show TabItem;

/// Tab bar de vidro no estilo do iOS 26.
///
/// Parada, a aba ativa tem uma pílula escura. Ao tocar ou arrastar, a pílula
/// vira uma lente de vidro maior que a barra, que amplia os ícones por baixo,
/// segue o dedo esticando com a velocidade e, ao soltar, assenta na aba mais
/// próxima com efeito de mola.
class GlassTabBar extends StatefulWidget {
  const GlassTabBar({
    super.key,
    required this.items,
    required this.index,
    required this.onTap,
  });

  final List<TabItem> items;
  final int index;
  final ValueChanged<int> onTap;

  @override
  State<GlassTabBar> createState() => _GlassTabBarState();
}

class _GlassTabBarState extends State<GlassTabBar>
    with TickerProviderStateMixin {
  static const _inset = 6.0;
  static const _magnify = 1.22;
  static const _spring =
      SpringDescription(mass: 1, stiffness: 340, damping: 24);

  /// Posição da lente em abas (0 = primeira); fracionária durante o gesto.
  late final AnimationController _position = AnimationController.unbounded(
      vsync: this, value: widget.index.toDouble());

  /// 0 = pílula parada; 1 = lente de vidro ativa.
  late final AnimationController _lift = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 260),
    reverseDuration: const Duration(milliseconds: 320),
  );

  bool _touching = false;
  // O toque é cancelado quando vira arraste, às vezes depois do arraste já
  // ter começado; nesse caso o cancelamento não pode guardar a lente.
  bool _dragging = false;
  int _hapticSlot = 0;
  double _dragVelocity = 0;

  int get _count => widget.items.length;

  @override
  void didUpdateWidget(GlassTabBar old) {
    super.didUpdateWidget(old);
    // Troca de aba vinda de fora (ex.: link): só desliza a pílula.
    if (!_touching && widget.index != _position.value.round()) {
      _animateTo(widget.index, lift: false);
    }
  }

  @override
  void dispose() {
    _position.dispose();
    _lift.dispose();
    super.dispose();
  }

  double _slotAt(double x, double width) {
    final slot = (width - _inset * 2) / _count;
    return ((x - _inset) / slot - 0.5).clamp(0.0, _count - 1.0);
  }

  void _start(double x, double width) {
    _touching = true;
    _hapticSlot = _position.value.round();
    _lift.forward();
    _position.stop();
  }

  void _drag(double x, double width, double velocity) {
    final slot = (width - _inset * 2) / _count;
    _dragVelocity = velocity / slot;
    _position.value = _slotAt(x, width);
    final nearest = _position.value.round();
    if (nearest != _hapticSlot) {
      _hapticSlot = nearest;
      HapticFeedback.selectionClick();
    }
  }

  void _release(int target, {double velocity = 0}) {
    _touching = false;
    _dragVelocity = 0;
    if (target != widget.index) {
      HapticFeedback.selectionClick();
      widget.onTap(target);
    }
    _animateTo(target, velocity: velocity, lift: true);
  }

  void _animateTo(int target, {double velocity = 0, required bool lift}) {
    if (MediaQuery.disableAnimationsOf(context)) {
      _position.value = target.toDouble();
      _lift.value = 0;
      return;
    }
    if (lift && _lift.value < 1) _lift.forward();
    _position
        .animateWith(SpringSimulation(
            _spring, _position.value, target.toDouble(), velocity))
        .whenComplete(() {
      if (!_touching && mounted) _lift.reverse();
    });
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (context, constraints) {
      final width = constraints.maxWidth;
      final height = RSize.tabBar;
      return GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapDown: (d) => _start(d.localPosition.dx, width),
        onTapUp: (d) => _release(_slotAt(d.localPosition.dx, width).round()),
        onTapCancel: () {
          if (!_dragging) _release(_position.value.round());
        },
        onHorizontalDragStart: (d) {
          _dragging = true;
          _start(d.localPosition.dx, width);
          // A lente vai direto para baixo do dedo.
          _drag(d.localPosition.dx, width, 0);
        },
        onHorizontalDragUpdate: (d) => _drag(d.localPosition.dx, width,
            d.primaryDelta == null ? 0 : d.primaryDelta! * 60),
        onHorizontalDragCancel: () {
          _dragging = false;
          _release(_position.value.round());
        },
        onHorizontalDragEnd: (d) {
          _dragging = false;
          final slot = (width - _inset * 2) / _count;
          final velocity = d.velocity.pixelsPerSecond.dx / slot;
          // Um peteleco rápido leva para a aba seguinte na direção do gesto.
          final projected = _position.value + velocity * 0.08;
          _release(projected.round().clamp(0, _count - 1), velocity: velocity);
        },
        child: AnimatedBuilder(
          animation: Listenable.merge([_position, _lift]),
          builder: (context, _) => _paint(context, Size(width, height)),
        ),
      );
    });
  }

  Widget _paint(BuildContext context, Size size) {
    final lift = Curves.easeOutCubic.transform(_lift.value);
    final position = _position.value;
    final slot = (size.width - _inset * 2) / _count;
    final velocity = _touching
        ? _dragVelocity
        : (_position.isAnimating ? _position.velocity : 0.0);
    // A lente estica na direção do movimento e afina um pouco.
    final stretch = (velocity.abs() * 0.045).clamp(0.0, 0.4) * lift;
    final restHeight = size.height - _inset * 2;
    final lensWidth = slot * (1 + 0.2 * lift + stretch);
    final lensHeight = restHeight + 28 * lift - 8 * stretch;
    final center = Offset(_inset + slot * (position + 0.5), size.height / 2);
    final lens =
        Rect.fromCenter(center: center, width: lensWidth, height: lensHeight);
    final selected = position.round();

    return Transform.scale(
      scale: 1 + 0.035 * lift,
      child: SizedBox(
        width: size.width,
        height: size.height,
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            Positioned.fill(
              child: LiquidGlass(
                borderRadius: BorderRadius.circular(RRadius.pill),
                blur: barGlassBlur,
                tint: barGlassTint,
                child: Stack(
                  children: [
                    // Pílula parada da aba ativa; some quando vira lente.
                    Positioned.fromRect(
                      rect: lens,
                      child: Opacity(
                        opacity: 1 - lift,
                        child: const DecoratedBox(
                          decoration: BoxDecoration(
                            color: Color(0x2EFFFFFF),
                            borderRadius:
                                BorderRadius.all(Radius.circular(RRadius.pill)),
                          ),
                        ),
                      ),
                    ),
                    _row(context, size, selected, bright: false),
                  ],
                ),
              ),
            ),
            if (lift > 0.01)
              Positioned.fromRect(
                rect: lens,
                child: Opacity(
                  opacity: lift,
                  child: _Lens(
                    // Mesma fileira de abas, ampliada em volta do centro da
                    // lente e recortada no formato dela.
                    content: Positioned(
                      left: -lens.left,
                      top: -lens.top,
                      width: size.width,
                      height: size.height,
                      child: Transform(
                        transform: Matrix4.identity()
                          ..translateByDouble(center.dx, center.dy, 0, 1)
                          ..scaleByDouble(_magnify, _magnify, 1, 1)
                          ..translateByDouble(-center.dx, -center.dy, 0, 1),
                        child: _row(context, size, selected, bright: true),
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _row(BuildContext context, Size size, int selected,
      {required bool bright}) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: _inset),
      child: Row(
        children: [
          for (var i = 0; i < _count; i++)
            Expanded(
              child: Semantics(
                button: true,
                selected: i == widget.index,
                label: context.tr(widget.items[i].label),
                onTap: bright ? null : () => _release(i),
                excludeSemantics: true,
                child: _TabLabel(
                  item: widget.items[i],
                  color: i == selected
                      ? RColors.radar
                      : (bright
                          ? RColors.textPrimary
                          : const Color(0xFFD4D4D8)),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _TabLabel extends StatelessWidget {
  const _TabLabel({required this.item, required this.color});
  final TabItem item;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        item.iconWidget(color, 22),
        const SizedBox(height: 2),
        // Rótulos longos ("Comunidade") encolhem para caber na lente.
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 7),
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              context.tr(item.label),
              maxLines: 1,
              softWrap: false,
              style: RText.caption2.copyWith(
                  color: color,
                  fontWeight: FontWeight.w600,
                  letterSpacing: 0.1),
            ),
          ),
        ),
      ],
    );
  }
}

/// Lente de vidro: quase transparente, difunde o que está atrás, mostra o
/// conteúdo ampliado e tem borda com reflexo levemente colorido (refração).
class _Lens extends StatelessWidget {
  const _Lens({required this.content});
  final Widget content;

  @override
  Widget build(BuildContext context) {
    const radius = BorderRadius.all(Radius.circular(RRadius.pill));
    return DecoratedBox(
      decoration: const BoxDecoration(
        borderRadius: radius,
        boxShadow: [
          BoxShadow(
              color: Color(0x40000000), blurRadius: 18, offset: Offset(0, 6)),
        ],
      ),
      child: ClipRRect(
        borderRadius: radius,
        child: BackdropFilter(
          filter: ui.ImageFilter.blur(sigmaX: 7, sigmaY: 7),
          child: CustomPaint(
            foregroundPainter: const _LensRim(),
            child: DecoratedBox(
              decoration: const BoxDecoration(color: Color(0x2EFFFFFF)),
              child: Stack(clipBehavior: Clip.hardEdge, children: [content]),
            ),
          ),
        ),
      ),
    );
  }
}

class _LensRim extends CustomPainter {
  const _LensRim();

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final r = Radius.circular(math.min(size.height, size.width) / 2);
    RRect shape(double dx, double dy) =>
        RRect.fromRectAndRadius(rect.shift(Offset(dx, dy)).deflate(1), r);
    Paint stroke(Color color, double width) => Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = width
      ..color = color;

    // Franjas de cor da refração, deslocadas para lados opostos.
    canvas.drawRRect(shape(-0.9, 0), stroke(const Color(0x5566E0FF), 1.4));
    canvas.drawRRect(shape(0.9, 0), stroke(const Color(0x55FF6FD0), 1.4));
    // Sombra interna embaixo e brilho em cima.
    canvas.drawRRect(shape(0, 1.2), stroke(const Color(0x33000000), 1.6));
    canvas.drawRRect(
      shape(0, 0),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.2
        ..shader = const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0xCCFFFFFF), Color(0x1AFFFFFF), Color(0x66FFFFFF)],
          stops: [0, 0.5, 1],
        ).createShader(rect),
    );
  }

  @override
  bool shouldRepaint(_LensRim old) => false;
}
