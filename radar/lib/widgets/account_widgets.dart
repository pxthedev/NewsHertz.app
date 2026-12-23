import 'dart:math' as math;

import 'package:flutter_tabler_icons/flutter_tabler_icons.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sign_in_with_apple/sign_in_with_apple.dart';

import '../l10n/app_copy.dart';
import '../services/legal_links.dart';
import '../services/platform_services.dart';
import '../theme/tokens.dart';
import 'primitives.dart';

/// "──── ou com seu email ────"
class OrDivider extends StatelessWidget {
  const OrDivider({super.key, required this.label});
  final String label;

  @override
  Widget build(BuildContext context) => Row(children: [
        const Expanded(child: Divider(color: RColors.separator, height: 1)),
        Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Text(label,
                style: RText.footnote.withColor(RColors.textTertiary))),
        const Expanded(child: Divider(color: RColors.separator, height: 1)),
      ]);
}

/// Botão de login social: cartão escuro com borda e o logo do serviço.
class SocialButton extends StatelessWidget {
  const SocialButton(
      {super.key,
      required this.label,
      required this.icon,
      required this.onPressed});
  final String label;
  final IconData icon;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) => Opacity(
        opacity: onPressed == null ? 0.5 : 1,
        child: Pressable(
          onTap: onPressed,
          child: Container(
            height: RSize.button,
            decoration: BoxDecoration(
              color: RColors.bgCard,
              borderRadius: BorderRadius.circular(RRadius.pill),
              border: Border.all(color: Colors.white.withValues(alpha: 0.12)),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(icon, size: 20, color: RColors.textPrimary),
                const SizedBox(width: 10),
                Flexible(
                  child: Text(context.tr(label),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: RText.headline),
                ),
              ],
            ),
          ),
        ),
      );
}

/// Aviso de erro (vermelho) ou de confirmação (verde) logo acima do botão.
class AccountNotice extends StatelessWidget {
  const AccountNotice({super.key, required this.text, this.error = false});
  final String text;
  final bool error;

  @override
  Widget build(BuildContext context) {
    final color = error ? RColors.urgent : RColors.radar;
    return Semantics(
      liveRegion: true,
      child: Container(
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
        decoration: BoxDecoration(
          color: RColors.tint(color, 0.12),
          borderRadius: BorderRadius.circular(RRadius.field),
          border: Border.all(color: color.withValues(alpha: 0.35)),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(error ? TablerIcons.alert_circle : TablerIcons.circle_check,
                size: 20, color: color),
            const SizedBox(width: 10),
            Expanded(
                child: Text(context.tr(text),
                    style: RText.subheadline.withColor(RColors.textPrimary))),
          ],
        ),
      ),
    );
  }
}

/// Botão no padrão da Apple (fundo branco no tema escuro, logo da Apple).
class AppleButton extends StatelessWidget {
  const AppleButton({super.key, required this.onPressed});
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) => Opacity(
        opacity: onPressed == null ? 0.5 : 1,
        child: SizedBox(
          height: RSize.button,
          child: SignInWithAppleButton(
            onPressed: onPressed ?? () {},
            text: context.tr('Continuar com Apple'),
            height: RSize.button,
            style: SignInWithAppleButtonStyle.white,
            borderRadius: const BorderRadius.all(Radius.circular(RRadius.pill)),
          ),
        ),
      );
}

/// Aviso de aceite com links para os termos e a política (regra 5.1.1(i)).
class LegalNotice extends StatelessWidget {
  const LegalNotice({super.key});

  @override
  Widget build(BuildContext context) {
    final style = RText.caption1.withColor(RColors.textTertiary);
    Widget link(String text, String url) => Semantics(
          link: true,
          child: GestureDetector(
            onTap: () => PlatformServices.instance.openUrl(url),
            child: Text(context.tr(text),
                style: RText.caption1Emph
                    .withColor(RColors.textSecondary)
                    .copyWith(
                        decoration: TextDecoration.underline,
                        decorationColor: RColors.textTertiary)),
          ),
        );
    return Wrap(
      alignment: WrapAlignment.center,
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: 4,
      runSpacing: 2,
      children: [
        Text(context.tr('Ao continuar, você concorda com os'), style: style),
        link('Termos de Uso', LegalLinks.terms),
        Text(context.tr('e a'), style: style),
        link('Política de Privacidade', LegalLinks.privacy),
      ],
    );
  }
}

/// "Continuar com Google" no padrão da marca: fundo branco e o G colorido.
class GoogleButton extends StatelessWidget {
  const GoogleButton({super.key, required this.onPressed});
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) => Opacity(
        opacity: onPressed == null ? 0.5 : 1,
        child: Pressable(
          onTap: onPressed,
          child: Container(
            height: RSize.button,
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(RRadius.pill),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                const CustomPaint(
                    size: Size(20, 20), painter: _GooglePainter()),
                const SizedBox(width: 10),
                Flexible(
                  child: Text(context.tr('Continuar com Google'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: RText.headline.withColor(const Color(0xFF1F1F1F))),
                ),
              ],
            ),
          ),
        ),
      );
}

class _GooglePainter extends CustomPainter {
  const _GooglePainter();

  @override
  void paint(Canvas canvas, Size size) {
    // Desenhado num quadro de 48×48, como o logo oficial.
    canvas.scale(size.width / 48);
    final arc = Rect.fromCircle(center: const Offset(24, 24), radius: 19.2);
    void part(int color, double from, double to) => canvas.drawArc(
        arc,
        from * math.pi / 180,
        (to - from) * math.pi / 180,
        false,
        Paint()
          ..color = Color(color)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 9.6);
    part(0xFFEA4335, 207, 315);
    part(0xFFFBBC05, 153, 207);
    part(0xFF34A853, 52, 153);
    part(0xFF4285F4, 0, 52);
    canvas.drawRect(const Rect.fromLTRB(24, 19.6, 47, 28.8),
        Paint()..color = const Color(0xFF4285F4));
  }

  @override
  bool shouldRepaint(_GooglePainter old) => false;
}
