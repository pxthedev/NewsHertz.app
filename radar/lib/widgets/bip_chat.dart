import 'package:material_ui/material_ui.dart';

import '../data/bip_history.dart';
import '../data/models.dart';
import '../data/repository.dart';
import '../l10n/app_copy.dart';
import '../state/app_state.dart';
import '../theme/tokens.dart';
import 'bip.dart';
import 'liquid_glass.dart';
import 'primitives.dart';

/// Quantas falas vão junto para o servidor (o limite dele é 12).
const _historyLimit = 12;
const bipMaxText = 500;

String _clip(String text) => text.runes.length <= bipMaxText
    ? text
    : String.fromCharCodes(text.runes.take(bipMaxText));

/// Falas enviadas ao Bip: o fim da conversa mais [text]. Numa conversa sobre
/// uma matéria, a primeira pergunta também cita o título.
List<BipChatMessage> bipMessages(
    BuildContext context, BipConversation conversation, String text) {
  final done = conversation.exchanges.where((e) => e.done).toList();
  final title = conversation.articleTitle;
  String ask(int index, String question) => index == 0 && title != null
      ? _clip(context.tr('Sobre a matéria "{title}": {question}',
          {'title': title, 'question': question}))
      : question;
  final all = <BipChatMessage>[
    for (final (i, e) in done.indexed) ...[
      BipChatMessage(ask(i, e.fromAsk ? context.tr(e.question) : e.question)),
      BipChatMessage(_clip([
          e.translate ? context.tr(e.text, e.values) : e.text,
          // Os títulos vão junto para o Bip saber qual é "a primeira".
          for (final (n, a) in e.articles.indexed) '${n + 1}. ${a.title}',
        ].join('\n')),
          fromBip: true),
    ],
    BipChatMessage(ask(done.length, text)),
  ];
  final recent = all.length > _historyLimit
      ? all.sublist(all.length - _historyLimit)
      : all;
  // O servidor quer a conversa começando por uma fala da pessoa.
  return recent.first.fromBip ? recent.sublist(1) : recent;
}

/// Espera a resposta e guarda a conversa. Não depende da tela: a resposta fica
/// no histórico mesmo que a pessoa já tenha saído de lá.
Future<void> answerWithBip(AppState state, BipConversation conversation,
    BipExchange exchange, List<BipChatMessage> messages) async {
  try {
    final reply = await state.repo.bipChat(messages,
        language: state.language.code,
        topics: state.topics,
        articleId: conversation.articleId);
    final articles =
        conversation.articleId == null ? reply.articles : const <Article>[];
    exchange.answer(
        articles.isEmpty ? BipMood.neutral : BipMood.happy, reply.text,
        articles: articles, translate: false);
  } on RepoException catch (e) {
    exchange.failed = true;
    exchange.answer(
        BipMood.thinking,
        e.offline
            ? 'Tô sem internet agora. Quando a conexão voltar, me chama de novo!'
            : e.message,
        translate: e.offline);
  } on Object {
    exchange.failed = true;
    exchange.answer(
        BipMood.thinking, 'Não consegui responder agora. Tenta de novo?');
  }
  state.saveBip(conversation);
}

/// Campo de conversa do Bip: vidro, texto em cima e botões embaixo.
class BipComposer extends StatelessWidget {
  const BipComposer(
      {super.key,
      required this.controller,
      required this.sending,
      required this.onSend,
      this.onShortcuts,
      this.shortcutsOpen = false});
  final TextEditingController controller;
  final bool sending;
  final VoidCallback onSend;

  /// Mostra ou esconde as sugestões; sem ele, o botão não aparece.
  final VoidCallback? onShortcuts;
  final bool shortcutsOpen;

  /// Altura com uma linha de texto.
  static const height = 98.0;

  @override
  Widget build(BuildContext context) {
    return LiquidGlass(
      borderRadius: BorderRadius.circular(26),
      blur: barGlassBlur,
      tint: barGlassTint,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(8, 4, 8, 8),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10),
              child: TextField(
                controller: controller,
                minLines: 1,
                maxLines: 4,
                maxLength: bipMaxText,
                textCapitalization: TextCapitalization.sentences,
                keyboardAppearance: Brightness.dark,
                style: RText.callout,
                cursorColor: RColors.radar,
                onSubmitted: (_) => onSend(),
                decoration: InputDecoration(
                  hintText: context.tr('Converse com o Bip…'),
                  hintStyle: RText.callout.withColor(RColors.textSecondary),
                  border: InputBorder.none,
                  isDense: true,
                  counterText: '',
                  contentPadding: const EdgeInsets.symmetric(vertical: 11),
                ),
              ),
            ),
            ValueListenableBuilder<TextEditingValue>(
              valueListenable: controller,
              builder: (context, value, _) {
                final ready = value.text.trim().isNotEmpty && !sending;
                final left = bipMaxText - value.text.characters.length;
                return Row(children: [
                  if (onShortcuts != null)
                    _tool(context,
                        icon: shortcutsOpen
                            ? Icons.close_rounded
                            : Icons.auto_awesome_outlined,
                        label: 'Sugestões',
                        onTap: onShortcuts),
                  const Spacer(),
                  if (left <= 100)
                    Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: Text('$left',
                          style: RText.caption1.withColor(left <= 20
                              ? RColors.urgent
                              : RColors.textSecondary)),
                    ),
                  _tool(context,
                      icon: Icons.arrow_upward_rounded,
                      label: 'Enviar para o Bip',
                      color: ready ? RColors.radar : const Color(0x24FFFFFF),
                      iconColor:
                          ready ? RColors.onRadar : RColors.textSecondary,
                      onTap: ready ? onSend : null),
                ]);
              },
            ),
          ],
        ),
      ),
    );
  }

  Widget _tool(BuildContext context,
          {required IconData icon,
          required String label,
          Color color = const Color(0x14FFFFFF),
          Color iconColor = const Color(0xFFD4D4D8),
          VoidCallback? onTap}) =>
      Semantics(
        button: true,
        label: context.tr(label),
        child: Pressable(
          onTap: onTap,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 180),
            width: 40,
            height: 40,
            decoration: BoxDecoration(shape: BoxShape.circle, color: color),
            child: Icon(icon, size: 20, color: iconColor),
          ),
        ),
      );
}
