import 'package:material_ui/material_ui.dart';

import '../data/bip_history.dart';
import '../l10n/app_copy.dart';
import '../state/app_state.dart';
import '../theme/tokens.dart';
import '../widgets/bip.dart';
import '../widgets/bip_chat.dart';
import '../widgets/primitives.dart';
import '../widgets/social.dart';
import '../widgets/system.dart' show showRSheet;

/// Conversas guardadas com o Bip. Fecha devolvendo a [BipConversation] tocada
/// ou a [String] escrita no campo (que começa uma conversa nova).
class BipHistoryScreen extends StatefulWidget {
  const BipHistoryScreen({super.key});

  @override
  State<BipHistoryScreen> createState() => _BipHistoryScreenState();
}

class _BipHistoryScreenState extends State<BipHistoryScreen> {
  final _input = TextEditingController();

  @override
  void dispose() {
    _input.dispose();
    super.dispose();
  }

  void _send() {
    final text = _input.text.trim();
    if (text.isNotEmpty) Navigator.of(context).pop(text);
  }

  Future<bool> _confirm(String title, String body) async =>
      await showRSheet<bool>(context,
          builder: (_) => DeleteSheet(title: title, body: body)) ??
      false;

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final items = state.bipHistory;
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 720),
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(18, 4, 20, 8),
                  child: Row(
                    children: [
                      CircleButton(
                          icon: Icons.chevron_left,
                          label: context.tr('Voltar'),
                          onTap: () => Navigator.of(context).pop()),
                      const SizedBox(width: RSpace.s),
                      Expanded(
                        child: Semantics(
                            header: true,
                            child: Text(context.tr('Histórico'),
                                style: RText.title2)),
                      ),
                      if (items.isNotEmpty)
                        CircleButton(
                          icon: Icons.delete_outline_rounded,
                          label: context.tr('Apagar tudo'),
                          onTap: () async {
                            if (await _confirm('Apagar todas as conversas?',
                                context.tr('Isso não dá para desfazer.'))) {
                              state.clearBip();
                            }
                          },
                        ),
                    ],
                  ),
                ),
                Expanded(
                  child: items.isEmpty
                      ? const SingleChildScrollView(
                          child: EmptyState(
                            icon: Icons.history_rounded,
                            title: 'Nenhuma conversa ainda',
                            message:
                                'O que você conversar com o Bip fica guardado aqui, só neste aparelho.',
                          ),
                        )
                      : ListView.separated(
                          keyboardDismissBehavior:
                              ScrollViewKeyboardDismissBehavior.onDrag,
                          padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
                          itemCount: items.length,
                          separatorBuilder: (_, __) => const HairlineDivider(),
                          itemBuilder: (context, i) {
                            final item = items[i];
                            Future<bool> confirm() => _confirm(
                                'Apagar esta conversa?', _title(context, item));
                            return Dismissible(
                              key: ValueKey(item.id),
                              direction: DismissDirection.endToStart,
                              confirmDismiss: (_) => confirm(),
                              onDismissed: (_) => state.deleteBip(item),
                              background: Container(
                                alignment: Alignment.centerRight,
                                padding: const EdgeInsets.only(right: 20),
                                color: RColors.tint(RColors.urgent),
                                child: const Icon(Icons.delete_outline_rounded,
                                    color: RColors.urgent),
                              ),
                              child: _Row(
                                conversation: item,
                                title: _title(context, item),
                                onTap: () => Navigator.of(context).pop(item),
                                onLongPress: () async {
                                  if (await confirm()) state.deleteBip(item);
                                },
                              ),
                            );
                          },
                        ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 4, 20, 12),
                  child: BipComposer(
                      controller: _input, sending: false, onSend: _send),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  static String _title(BuildContext context, BipConversation c) {
    final first = c.exchanges.firstWhere((e) => e.done);
    return first.fromAsk ? context.tr(first.question) : first.question;
  }
}

class _Row extends StatelessWidget {
  const _Row(
      {required this.conversation,
      required this.title,
      required this.onTap,
      required this.onLongPress});
  final BipConversation conversation;
  final String title;
  final VoidCallback onTap;
  final VoidCallback onLongPress;

  @override
  Widget build(BuildContext context) {
    final last = conversation.exchanges.lastWhere((e) => e.done);
    final preview = conversation.articleTitle ??
        (last.translate ? context.tr(last.text, last.values) : last.text);
    return Pressable(
      onTap: onTap,
      onLongPress: onLongPress,
      pressedScale: 0.99,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 14),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: RText.headline),
                  const SizedBox(height: 3),
                  Text(preview,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style:
                          RText.subheadline.withColor(RColors.textSecondary)),
                  const SizedBox(height: 3),
                  Text(context.newsTime(conversation.updatedAt),
                      style: RText.caption1.withColor(RColors.textTertiary)),
                ],
              ),
            ),
            const SizedBox(width: RSpace.m),
            Container(
              width: 40,
              height: 40,
              alignment: Alignment.center,
              decoration: const BoxDecoration(
                  color: RColors.bgCard, shape: BoxShape.circle),
              child: conversation.articleId == null
                  ? const BipGlyph(size: 22)
                  : const Icon(Icons.article_outlined,
                      size: 20, color: RColors.radar),
            ),
          ],
        ),
      ),
    );
  }
}
