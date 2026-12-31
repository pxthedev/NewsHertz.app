import 'package:material_ui/material_ui.dart';

import '../l10n/app_copy.dart';
import '../theme/tokens.dart';

/// "Ver original" / "Ver traduzida": troca o idioma do que está na tela.
class TranslationToggle extends StatelessWidget {
  const TranslationToggle(
      {super.key, required this.showingOriginal, required this.onChanged});

  final bool showingOriginal;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final label =
        context.tr(showingOriginal ? 'Ver traduzida' : 'Ver original');
    return Align(
      alignment: Alignment.centerLeft,
      child: Semantics(
        button: true,
        label: label,
        excludeSemantics: true,
        child: InkWell(
          onTap: () => onChanged(!showingOriginal),
          borderRadius: BorderRadius.circular(RRadius.pill),
          // Área de toque de 44 pt em volta da pílula.
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 5),
            child: Container(
              constraints: const BoxConstraints(minHeight: 34),
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
              decoration: BoxDecoration(
                color: RColors.bgElevated,
                borderRadius: BorderRadius.circular(RRadius.pill),
              ),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                const Icon(Icons.translate, size: 16, color: RColors.radar),
                const SizedBox(width: 8),
                Flexible(
                  child: Text(label,
                      style: RText.footnote.withColor(RColors.textPrimary)),
                ),
              ]),
            ),
          ),
        ),
      ),
    );
  }
}
