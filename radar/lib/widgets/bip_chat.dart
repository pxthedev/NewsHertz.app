import 'package:material_ui/material_ui.dart';

import '../data/bip_history.dart';
import '../data/models.dart';
import '../data/repository.dart';
import '../l10n/app_copy.dart';
import '../state/app_state.dart';
import '../theme/tokens.dart';
import 'bip.dart';
import 'conversation.dart';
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
      BipChatMessage(
          _clip(e.translate ? context.tr(e.text, e.values) : e.text),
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

/// Campo de conversa do Bip, com o botão de enviar dentro.
class BipComposer extends StatelessWidget {
  const BipComposer(
      {super.key,
      required this.controller,
      required this.sending,
      required this.onSend});
  final TextEditingController controller;
  final bool sending;
  final VoidCallback onSend;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(RRadius.card),
        boxShadow: const [
          BoxShadow(
              color: Color(0x99000000), blurRadius: 24, offset: Offset(0, 8)),
        ],
      ),
      child: RTextField(
        controller: controller,
        hint: 'Converse com o Bip…',
        maxLines: 4,
        maxLength: bipMaxText,
        color: RColors.bgElevated,
        onSubmitted: onSend,
        trailing: ValueListenableBuilder<TextEditingValue>(
          valueListenable: controller,
          builder: (context, value, _) {
            final ready = value.text.trim().isNotEmpty && !sending;
            return Semantics(
              button: true,
              label: context.tr('Enviar para o Bip'),
              child: Pressable(
                onTap: ready ? onSend : null,
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 180),
                  width: 36,
                  height: 36,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: ready ? RColors.radar : RColors.bgControl,
                  ),
                  child: Icon(Icons.arrow_upward_rounded,
                      size: 20,
                      color: ready ? RColors.onRadar : RColors.textTertiary),
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}
