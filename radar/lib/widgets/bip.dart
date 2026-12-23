import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../l10n/app_copy.dart';
import '../theme/tokens.dart';

/// Bip, o ajudante do NewsHertz: a bolinha limão com rosto e as duas barras
/// brancas da logo. As barras são a "voz" dele e mexem quando ele fala.
enum BipMood {
  /// Olhando para a pessoa, boca serena.
  neutral,

  /// Olhos fechados em arco e sorriso aberto.
  happy,

  /// Olhos arregalados, boca em "o" e o ponto vermelho de alerta nas barras.
  alert,

  /// Olhar para cima e para o lado, boca de lado.
  thinking,

  /// As duas barras viram mãos e tapam os olhos: a pessoa digita a senha.
  covering,

  /// Uma das mãos desce e ele espia: a senha está visível.
  peeking,
}

/// Bip animado: pisca, flutua de leve e, quando [talking] muda, fala por
/// alguns instantes (boca e barras acompanham). Sem animação quando o
/// sistema pede movimento reduzido.
class BipAvatar extends StatefulWidget {
  const BipAvatar({
    super.key,
    this.size = 120,
    this.mood = BipMood.neutral,
    this.talking = 0,
    this.idleLoops,
  });

  /// Largura; a altura é 5/6 dela.
  final double size;
  final BipMood mood;

  /// Aumente para o Bip falar de novo (cada valor novo dispara uma fala).
  final int talking;

  /// Quantos ciclos de flutuar e piscar antes de parar; null = sem fim.
  final int? idleLoops;

  @override
  State<BipAvatar> createState() => _BipAvatarState();
}

class _BipAvatarState extends State<BipAvatar> with TickerProviderStateMixin {
  /// Ciclo de 4 s: flutuação e uma piscada perto do fim.
  late final AnimationController _idle = AnimationController(
      vsync: this, duration: const Duration(milliseconds: 4000));
  late final AnimationController _talk = AnimationController(
      vsync: this, duration: const Duration(milliseconds: 1400));
  bool _still = false;
  bool _idleStarted = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _still = MediaQuery.disableAnimationsOf(context);
    if (_still) {
      _idle.stop();
      _idle.value = 0;
    } else if (!_idle.isAnimating &&
        (widget.idleLoops == null || !_idleStarted)) {
      _idleStarted = true;
      _idle.repeat(count: widget.idleLoops);
    }
  }

  @override
  void didUpdateWidget(BipAvatar old) {
    super.didUpdateWidget(old);
    if (widget.talking != old.talking && !_still) _talk.forward(from: 0);
  }

  @override
  void dispose() {
    _idle.dispose();
    _talk.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Semantics(
      image: true,
      label: context.tr('Bip, o ajudante do NewsHertz'),
      child: ExcludeSemantics(
        // O Bip se mexe sem parar: sem a camada própria, repintaria a tela toda.
        child: RepaintBoundary(
        child: AnimatedBuilder(
          animation: Listenable.merge([_idle, _talk]),
          builder: (context, _) {
            final t = _idle.value;
            // Piscada rápida entre 88% e 94% do ciclo.
            final blink = t > 0.88 && t < 0.94
                ? 1 - math.sin((t - 0.88) / 0.06 * math.pi)
                : 1.0;
            final talking = _talk.isAnimating
                ? (0.5 + 0.5 * math.sin(_talk.value * math.pi * 9)).abs() *
                    math.sin(_talk.value * math.pi)
                : 0.0;
            return CustomPaint(
              size: Size(widget.size, widget.size * 5 / 6),
              painter: _BipPainter(
                mood: widget.mood,
                bob: _still ? 0 : math.sin(t * math.pi * 2) * 3,
                eyeOpen: blink.clamp(0.08, 1.0),
                mouth: talking,
              ),
            );
          },
        ),
        ),
      ),
    );
  }
}

/// Bip pequeno e parado, para ícone de aba e avatar das falas.
class BipGlyph extends StatelessWidget {
  const BipGlyph({super.key, this.size = 22, this.color = RColors.radar});
  final double size;

  /// Cor da bolinha; as barras usam a mesma cor, como um ícone.
  final Color color;

  @override
  Widget build(BuildContext context) => CustomPaint(
        size: Size(size, size),
        painter: _BipGlyphPainter(color),
      );
}

class _BipPainter extends CustomPainter {
  const _BipPainter({
    required this.mood,
    required this.bob,
    required this.eyeOpen,
    required this.mouth,
  });

  final BipMood mood;
  final double bob;
  final double eyeOpen;

  /// 0 = boca parada; 1 = boca toda aberta.
  final double mouth;

  static const _ink = RColors.onRadar;
  static const _bars = Color(0xFFF2F6FF);

  @override
  void paint(Canvas canvas, Size size) {
    // Desenhado num quadro de 240×200, o mesmo das artes do Bip.
    final scale = size.width / 240;
    canvas.save();
    canvas.scale(scale);
    canvas.translate(0, bob);

    final ink = Paint()..color = _ink;

    // Sombra suave e corpo.
    canvas.drawOval(
        Rect.fromCenter(center: Offset(84, 186 - bob), width: 96, height: 12),
        Paint()..color = const Color(0x33000000));
    canvas.drawCircle(
        const Offset(84, 100), 64, Paint()..color = RColors.radar);
    canvas.drawCircle(
        const Offset(62, 78), 16, Paint()..color = const Color(0x40FFFFFF));

    // Barras: a voz do Bip, como na logo.
    final barPaint = Paint()
      ..color = _bars
      ..strokeWidth = 14
      ..strokeCap = StrokeCap.round;
    final wave = mouth;
    final hands = mood == BipMood.covering || mood == BipMood.peeking;
    if (!hands) {
      canvas.drawLine(
          const Offset(158, 86), Offset(186 + 12 * wave, 86), barPaint);
      canvas.drawLine(
          const Offset(158, 112), Offset(176 + 20 * wave, 112), barPaint);
    }
    if (mood == BipMood.alert) {
      canvas.drawCircle(
          const Offset(198, 66), 9, Paint()..color = RColors.urgent);
    }

    // Olhos.
    final look = switch (mood) {
      BipMood.thinking => const Offset(6, -8),
      _ => Offset.zero,
    };
    for (final x in const [66.0, 104.0]) {
      final c = Offset(x, 90) + look;
      if (mood == BipMood.happy) {
        final arc = Path()
          ..moveTo(c.dx - 10, c.dy + 3)
          ..quadraticBezierTo(c.dx, c.dy - 11, c.dx + 10, c.dy + 3);
        canvas.drawPath(
            arc,
            Paint()
              ..color = _ink
              ..style = PaintingStyle.stroke
              ..strokeWidth = 6
              ..strokeCap = StrokeCap.round);
        continue;
      }
      final h = (mood == BipMood.alert ? 30.0 : 24.0) * eyeOpen;
      final w = mood == BipMood.alert ? 20.0 : 17.0;
      canvas.drawOval(Rect.fromCenter(center: c, width: w, height: h), ink);
      if (eyeOpen > 0.5) {
        canvas.drawCircle(c + const Offset(3, -5), 3,
            Paint()..color = const Color(0xCCFFFFFF));
      }
    }

    // Mãos: as barras saem do lado e vão para o rosto.
    if (hands) {
      final hand = Paint()
        ..color = _bars
        ..strokeWidth = 20
        ..strokeCap = StrokeCap.round;
      final (left, right) =
          mood == BipMood.covering ? (91.0, 91.0) : (110.0, 80.0);
      canvas.drawLine(Offset(57, left), Offset(73, left), hand);
      canvas.drawLine(Offset(97, right), Offset(113, right), hand);
    }

    // Boca.
    final stroke = Paint()
      ..color = _ink
      ..style = PaintingStyle.stroke
      ..strokeWidth = 6
      ..strokeCap = StrokeCap.round;
    const m = Offset(85, 126);
    if (mouth > 0.02) {
      canvas.drawOval(
          Rect.fromCenter(
              center: m, width: 22 - 6 * mouth, height: 6 + 16 * mouth),
          ink);
    } else {
      switch (mood) {
        case BipMood.neutral || BipMood.covering:
          canvas.drawPath(
              Path()
                ..moveTo(m.dx - 10, m.dy - 2)
                ..quadraticBezierTo(m.dx, m.dy + 7, m.dx + 10, m.dy - 2),
              stroke);
        case BipMood.happy:
          canvas.drawPath(
              Path()
                ..moveTo(m.dx - 15, m.dy - 5)
                ..quadraticBezierTo(m.dx, m.dy + 18, m.dx + 15, m.dy - 5)
                ..close(),
              ink);
        case BipMood.alert:
          canvas.drawOval(
              Rect.fromCenter(center: m, width: 14, height: 18), ink);
        case BipMood.thinking || BipMood.peeking:
          canvas.drawLine(
              m + const Offset(-6, 2), m + const Offset(9, -3), stroke);
      }
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_BipPainter old) =>
      old.mood != mood ||
      old.bob != bob ||
      old.eyeOpen != eyeOpen ||
      old.mouth != mouth;
}

class _BipGlyphPainter extends CustomPainter {
  const _BipGlyphPainter(this.color);
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.width / 24;
    final paint = Paint()..color = color;
    final bar = Paint()
      ..color = color
      ..strokeWidth = 2.6 * s
      ..strokeCap = StrokeCap.round;
    canvas.drawLine(Offset(17.5 * s, 9.5 * s), Offset(22 * s, 9.5 * s), bar);
    canvas.drawLine(
        Offset(17.5 * s, 14.5 * s), Offset(20.5 * s, 14.5 * s), bar);
    // Olhinhos vazados, para o ícone ter rosto.
    final eye = Paint()..blendMode = BlendMode.clear;
    canvas.saveLayer(Offset.zero & size, Paint());
    canvas.drawCircle(Offset(8.5 * s, 12 * s), 6.5 * s, paint);
    canvas.drawOval(
        Rect.fromCenter(
            center: Offset(6.4 * s, 11 * s), width: 1.9 * s, height: 3 * s),
        eye);
    canvas.drawOval(
        Rect.fromCenter(
            center: Offset(10.6 * s, 11 * s), width: 1.9 * s, height: 3 * s),
        eye);
    canvas.restore();
  }

  @override
  bool shouldRepaint(_BipGlyphPainter old) => old.color != color;
}
