import 'package:material_ui/material_ui.dart';

/// Design system do Radar. Único lugar com cores, tipografia e medidas.
/// Espelha a seção 3 do PROMPT_RADAR.md e as variáveis do Figma.

abstract final class RColors {
  static const bgBase = Color(0xFF09090B);
  static const bgCard = Color(0xFF151518);
  static const bgElevated = Color(0xFF232327);
  static const bgControl = Color(0xFF34343A);

  static const textPrimary = Color(0xFFFAFAFA);
  static const textSecondary = Color(0xFFA1A1AA);
  static const textTertiary = Color(0xFF71717A);

  static const radar = Color(0xFFD4FF3A);
  static const onRadar = Color(0xFF0D1400);

  static const urgent = Color(0xFFFF453A);
  static const link = Color(0xFF0A84FF);
  static const purple = Color(0xFFBF5AF2);
  static const orange = Color(0xFFFF9F0A);

  static const teal = Color(0xFF40C8E0);
  static const pink = Color(0xFFFF375F);

  static const separator = Color(0xFF27272A);

  /// Fundo de ícones: cor da categoria com 16–18% de opacidade.
  static Color tint(Color c, [double alpha = 0.17]) =>
      c.withValues(alpha: alpha);
}

/// Cores de destaque que o leitor pode escolher para o perfil.
/// A chave é o valor salvo no backend (`accentColor`).
enum ProfileAccent {
  radar('radar', 'Verde', RColors.radar),
  link('link', 'Azul', RColors.link),
  purple('purple', 'Roxo', RColors.purple),
  orange('orange', 'Laranja', RColors.orange),
  urgent('urgent', 'Vermelho', RColors.urgent),
  teal('teal', 'Ciano', RColors.teal),
  pink('pink', 'Rosa', RColors.pink);

  const ProfileAccent(this.key, this.label, this.color);
  final String key;
  final String label;
  final Color color;

  /// Cor do texto/ícone sobre a cor de destaque.
  Color get onColor => this == radar ? RColors.onRadar : Colors.white;

  static ProfileAccent fromKey(String? key) => ProfileAccent.values
      .firstWhere((a) => a.key == key, orElse: () => ProfileAccent.radar);
}

/// Escala tipográfica iOS. A fonte é a do sistema (SF Pro no iPhone).
abstract final class RText {
  static TextStyle _s(double size, double lineHeight, FontWeight weight,
          {double tracking = -0.01}) =>
      TextStyle(
        fontSize: size,
        height: lineHeight / size,
        fontWeight: weight,
        letterSpacing: size * tracking,
        color: RColors.textPrimary,
        leadingDistribution: TextLeadingDistribution.even,
      );

  static final display = _s(48, 52, FontWeight.w500, tracking: -0.04);
  static final largeTitle = _s(32, 38, FontWeight.w500, tracking: -0.035);
  static final title1 = _s(28, 34, FontWeight.w500, tracking: -0.035);
  static final title2 = _s(22, 28, FontWeight.w500, tracking: -0.03);
  static final title3 = _s(20, 25, FontWeight.w500, tracking: -0.03);
  static final bigNumber = _s(36, 40, FontWeight.w500, tracking: -0.04);
  static final headline = _s(17, 22, FontWeight.w500, tracking: -0.02);
  static final body = _s(17, 22, FontWeight.w400);
  static final callout = _s(16, 21, FontWeight.w400);
  static final subheadline = _s(15, 20, FontWeight.w400);
  static final subheadlineEmph = _s(15, 20, FontWeight.w600);
  static final footnote = _s(13, 18, FontWeight.w400);
  static final footnoteEmph = _s(13, 18, FontWeight.w600);
  static final caption1 = _s(12, 16, FontWeight.w400, tracking: 0);
  static final caption1Emph = _s(12, 16, FontWeight.w500, tracking: 0);
  static final caption2 = _s(11, 13, FontWeight.w600, tracking: 0);
}

abstract final class RSpace {
  static const xs = 4.0;
  static const s = 8.0;
  static const m = 12.0;
  static const l = 16.0;
  static const xl = 24.0;
  static const screen = 20.0;
  static const block = 16.0;
}

abstract final class RRadius {
  static const sm = 12.0;
  static const field = 14.0;
  static const thumb = 16.0;
  static const card = 22.0;
  static const cardLg = 24.0;
  static const hero = 28.0;
  static const sheet = 34.0;
  static const pill = 999.0;
}

abstract final class RSize {
  static const button = 54.0;
  static const tabBar = 64.0;
  static const circleButton = 40.0;
  static const thumb = 72.0;
  static const minTap = 44.0;
  static const screenPadding = EdgeInsets.symmetric(horizontal: RSpace.screen);

  /// Espaço no fim das listas pra o conteúdo não ficar atrás da tab bar.
  static double tabClearance(BuildContext context) =>
      MediaQuery.paddingOf(context).bottom + tabBar + 40;
}

extension RTextStyleX on TextStyle {
  TextStyle withColor(Color color) => copyWith(color: color);
}
