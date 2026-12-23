import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

/// Visual "Liquid Glass" do iOS: o conteúdo de trás aparece desfocado e mais
/// saturado, com um brilho de borda que imita a luz batendo no vidro.
///
/// Vale no iPhone, no app e no PWA (o Safari do iPhone se apresenta como
/// iOS para o Flutter web); Android e computador mantêm as superfícies sólidas.
bool useLiquidGlass(BuildContext context) =>
    Theme.of(context).platform == TargetPlatform.iOS;

/// Vidro das barras flutuantes: escuro o bastante para o texto continuar
/// legível sobre fotos.
const barGlassTint = Color(0x8C151518);
const barGlassBlur = 16.0;

class LiquidGlass extends StatelessWidget {
  const LiquidGlass({
    super.key,
    required this.child,
    required this.borderRadius,
    this.blur = 18,
    this.tint = const Color(0x24FFFFFF),
    this.shadow = true,
  });

  final Widget child;
  final BorderRadius borderRadius;
  final double blur;

  /// Véu sobre o desfoque; mais opaco = vidro mais fosco.
  final Color tint;
  final bool shadow;

  /// Matriz de saturação 1.6×: o vidro realça as cores de trás.
  static const _saturate = ui.ColorFilter.matrix(<double>[
    1.4252, -0.3576, -0.0676, 0, 0, //
    -0.1188, 1.2584, -0.1396, 0, 0, //
    -0.1188, -0.3576, 1.4764, 0, 0, //
    0, 0, 0, 1, 0,
  ]);

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: borderRadius,
        boxShadow: shadow
            ? const [
                BoxShadow(
                    color: Color(0x59000000),
                    blurRadius: 28,
                    offset: Offset(0, 10)),
              ]
            : null,
      ),
      child: ClipRRect(
        borderRadius: borderRadius,
        child: BackdropFilter(
          filter: ui.ImageFilter.compose(
            outer: _saturate,
            inner: ui.ImageFilter.blur(
                sigmaX: blur, sigmaY: blur, tileMode: TileMode.mirror),
          ),
          child: CustomPaint(
            foregroundPainter: _GlassRim(borderRadius),
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: tint,
                // Reflexo suave no alto, como a luz numa lente.
                gradient: const LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [Color(0x1FFFFFFF), Color(0x00FFFFFF)],
                  stops: [0, 0.55],
                ),
              ),
              child: child,
            ),
          ),
        ),
      ),
    );
  }
}

/// Borda especular: mais clara no canto de cima à esquerda e de baixo à
/// direita, quase invisível nas laterais.
class _GlassRim extends CustomPainter {
  _GlassRim(this.radius);
  final BorderRadius radius;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final rrect = radius.toRRect(rect).deflate(0.5);
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1
      ..shader = const LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [
          Color(0x8CFFFFFF),
          Color(0x14FFFFFF),
          Color(0x0AFFFFFF),
          Color(0x40FFFFFF),
        ],
        stops: [0, 0.35, 0.65, 1],
      ).createShader(rect);
    canvas.drawRRect(rrect, paint);
  }

  @override
  bool shouldRepaint(_GlassRim old) => old.radius != radius;
}
