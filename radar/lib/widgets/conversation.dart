import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../data/json.dart' show colorFromText;
import '../data/models.dart';
import '../l10n/app_copy.dart';
import '../theme/tokens.dart';
import 'primitives.dart';

/// Padrões de conversa e de autoria do Radar, para comentários, perfil e
/// listas de pessoas ou veículos:
///
/// - Pessoa é sempre círculo ([PersonAvatar]); veículo/fonte é sempre
///   quadrado arredondado ([SourceAvatar]). A forma já diz quem fala.
/// - Campo de texto é [RTextField]: fundo bg/card, raio de campo, sem borda
///   Material; a borda limão só aparece no foco.
/// - Lista sem cartão por item: avatar + nome + meta cinza, separador
///   [HairlineDivider] recuado até o texto.

// ---------------------------------------------------------------------------
// Avatares

/// Iniciais de um nome: "Ana Lima" → "AL", "ana" → "A".
String initialsOf(String name) {
  final parts = name.split(RegExp(r'\s+')).where((p) => p.isNotEmpty).toList();
  if (parts.isEmpty) return '?';
  final first = String.fromCharCode(parts.first.runes.first);
  if (parts.length == 1) return first.toUpperCase();
  return (first + String.fromCharCode(parts.last.runes.first)).toUpperCase();
}

/// Avatar de pessoa: a foto quando houver; senão as iniciais sobre uma cor
/// estável derivada do nome (a mesma pessoa tem sempre a mesma cor).
class PersonAvatar extends StatelessWidget {
  const PersonAvatar({
    super.key,
    required this.name,
    this.size = 36,
    this.photo,
    this.color,
  });

  final String name;
  final double size;
  final Uint8List? photo;

  /// Cor das iniciais; sem ela, vem do nome.
  final Color? color;

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
        child: InitialsAvatar(initialsOf(name),
            size: size, color: color ?? colorFromText(name), photo: photo),
      );
}

/// Avatar de veículo: o logo quando o backend manda `logoUrl`; senão a letra
/// do veículo sobre a cor dele. Quadrado arredondado (pessoa é círculo).
class SourceAvatar extends StatelessWidget {
  const SourceAvatar({super.key, required this.source, this.size = 32});

  final Source source;
  final double size;

  static const _skip = {'the', 'o', 'a', 'blog', 'do', 'da', 'de', 'el', 'la'};

  /// "The Verge" → "V", "Blog do GitHub" → "G", "g1" → "G".
  static String monogram(String name) {
    final words =
        name.split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();
    final word = words
            .where((w) => !_skip.contains(w.toLowerCase()))
            .firstOrNull ??
        words.firstOrNull;
    if (word == null) return '?';
    return String.fromCharCode(word.runes.first).toUpperCase();
  }

  @override
  Widget build(BuildContext context) {
    final radius = BorderRadius.circular(size * 0.28);
    final letter = Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: source.color,
        borderRadius: radius,
        // Fio fino para a cor escura de alguns veículos não sumir no fundo.
        border: Border.all(color: RColors.separator, width: 0.5),
      ),
      child: Text(
        monogram(source.name),
        style: RText.headline.copyWith(
          fontSize: size * 0.46,
          height: 1,
          fontWeight: FontWeight.w700,
          color: RColors.textPrimary,
        ),
      ),
    );
    final logo = source.logoUrl;
    return ExcludeSemantics(
      child: logo == null || logo.isEmpty
          ? letter
          : ClipRRect(
              borderRadius: radius,
              child: Container(
                width: size,
                height: size,
                color: RColors.bgElevated,
                child: Image.network(
                  logo,
                  fit: BoxFit.cover,
                  cacheWidth:
                      (size * MediaQuery.devicePixelRatioOf(context)).round(),
                  errorBuilder: (_, __, ___) => letter,
                ),
              ),
            ),
    );
  }
}

/// Faixa com os logos das primeiras fontes, lado a lado. Sem sobreposição,
/// para funcionar em qualquer fundo (preto do feed ou card elevado).
class SourceStack extends StatelessWidget {
  const SourceStack({
    super.key,
    required this.sources,
    this.size = 18,
    this.max = 3,
  });

  final List<Source> sources;
  final double size;
  final int max;

  @override
  Widget build(BuildContext context) {
    final shown = sources.where((s) => s.name.isNotEmpty).take(max).toList();
    if (shown.isEmpty) return const SizedBox.shrink();
    return ExcludeSemantics(
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (var i = 0; i < shown.length; i++) ...[
            if (i > 0) const SizedBox(width: 3),
            SourceAvatar(source: shown[i], size: size),
          ],
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Campo de texto

/// Campo de texto do Radar: fundo bg/card, raio de campo, borda limão no foco
/// e contador só quando falta pouco para o limite. [trailing] fica dentro do
/// campo, alinhado à última linha (ex.: botão de enviar).
class RTextField extends StatefulWidget {
  const RTextField({
    super.key,
    required this.controller,
    required this.hint,
    this.minLines = 1,
    this.maxLines = 5,
    this.maxLength,
    this.enabled = true,
    this.autofocus = false,
    this.trailing,
    this.color = RColors.bgCard,
    this.onSubmitted,
    this.textCapitalization = TextCapitalization.sentences,
    this.keyboardType,
    this.autocorrect = true,
    this.hasError = false,
    this.counterWhenLeft = 100,
    this.prefix,
    this.inputFormatters,
  });

  final TextEditingController controller;
  final String hint;
  final int minLines;
  final int maxLines;
  final int? maxLength;
  final bool enabled;
  final bool autofocus;
  final Widget? trailing;
  final Color color;
  final VoidCallback? onSubmitted;
  final TextCapitalization textCapitalization;
  final TextInputType? keyboardType;
  final bool autocorrect;

  /// Borda vermelha, para um campo que não passou na validação.
  final bool hasError;

  /// O contador aparece quando faltam esta quantidade de caracteres ou menos.
  final int counterWhenLeft;

  /// Texto fixo antes do que a pessoa digita (ex.: "@").
  final String? prefix;
  final List<TextInputFormatter>? inputFormatters;

  @override
  State<RTextField> createState() => _RTextFieldState();
}

class _RTextFieldState extends State<RTextField> {
  final _focus = FocusNode();

  @override
  void initState() {
    super.initState();
    _focus.addListener(_changed);
  }

  @override
  void dispose() {
    _focus.removeListener(_changed);
    _focus.dispose();
    super.dispose();
  }

  void _changed() => setState(() {});

  @override
  Widget build(BuildContext context) {
    final focused = _focus.hasFocus;
    final limit = widget.maxLength;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.end,
      mainAxisSize: MainAxisSize.min,
      children: [
        AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          curve: Curves.easeOut,
          padding: EdgeInsets.only(
              left: RSpace.l - 2, right: widget.trailing == null ? 14 : 2),
          decoration: BoxDecoration(
            color: widget.color,
            borderRadius: BorderRadius.circular(RRadius.field),
            border: Border.all(
              color: widget.hasError
                  ? RColors.urgent
                  : focused
                      ? RColors.tint(RColors.radar, 0.7)
                      : RColors.tint(RColors.separator, 0),
            ),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              if (widget.prefix case final prefix?)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: RSpace.m),
                  child: Text(prefix,
                      style: RText.callout.withColor(RColors.textSecondary)),
                ),
              Expanded(
                child: TextField(
                  controller: widget.controller,
                  focusNode: _focus,
                  enabled: widget.enabled,
                  autofocus: widget.autofocus,
                  minLines: widget.minLines,
                  maxLines: widget.maxLines,
                  maxLength: limit,
                  maxLengthEnforcement: MaxLengthEnforcement.enforced,
                  textCapitalization: widget.textCapitalization,
                  keyboardType: widget.keyboardType,
                  autocorrect: widget.autocorrect,
                  inputFormatters: widget.inputFormatters,
                  keyboardAppearance: Brightness.dark,
                  style: RText.callout,
                  cursorColor: RColors.radar,
                  onSubmitted: widget.onSubmitted == null
                      ? null
                      : (_) => widget.onSubmitted!(),
                  decoration: InputDecoration(
                    hintText: context.tr(widget.hint),
                    hintStyle: RText.callout.withColor(RColors.textTertiary),
                    border: InputBorder.none,
                    isDense: true,
                    counterText: '',
                    contentPadding:
                        const EdgeInsets.symmetric(vertical: RSpace.m),
                  ),
                ),
              ),
              if (widget.trailing case final trailing?) trailing,
            ],
          ),
        ),
        if (limit != null)
          ListenableBuilder(
            listenable: widget.controller,
            builder: (context, _) {
              final left = limit - widget.controller.text.characters.length;
              if (left > widget.counterWhenLeft) return const SizedBox.shrink();
              return Padding(
                padding: const EdgeInsets.only(top: RSpace.xs, right: RSpace.xs),
                child: Text('$left',
                    style: RText.caption1.withColor(
                        left <= 20 ? RColors.urgent : RColors.textTertiary)),
              );
            },
          ),
      ],
    );
  }
}

/// Botão circular de enviar (32, área de toque de 44) para dentro de
/// [RTextField]. Desligado fica cinza.
class SendButton extends StatelessWidget {
  const SendButton({super.key, required this.label, this.onPressed});

  final String label;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final enabled = onPressed != null;
    return Pressable(
      onTap: onPressed,
      pressedScale: 0.88,
      haptic: true,
      semanticLabel: context.tr(label),
      child: SizedBox(
        width: RSize.minTap,
        height: RSize.minTap,
        child: Center(
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 180),
            width: 32,
            height: 32,
            decoration: BoxDecoration(
              color: enabled ? RColors.radar : RColors.bgControl,
              shape: BoxShape.circle,
            ),
            child: Icon(Icons.arrow_upward_rounded,
                size: 20,
                color: enabled ? RColors.onRadar : RColors.textTertiary),
          ),
        ),
      ),
    );
  }
}
