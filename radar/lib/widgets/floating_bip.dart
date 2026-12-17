import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../data/models.dart';
import '../data/repository.dart';
import '../l10n/app_copy.dart';
import '../sheets/ai_consent_sheet.dart';
import '../state/app_state.dart';
import '../theme/tokens.dart';
import 'bip.dart';
import 'conversation.dart';
import 'primitives.dart';
import 'system.dart' show showRSheet;

/// Bip flutuando no canto da matéria. Ao abrir a tela ele acena com um
/// balão; um toque abre um bate-papo sobre a matéria que está na tela.
class FloatingBip extends StatefulWidget {
  const FloatingBip({super.key, required this.article, this.title});
  final Article article;

  /// Título como aparece na tela (traduzido, se for o caso).
  final String? title;

  @override
  State<FloatingBip> createState() => _FloatingBipState();
}

class _FloatingBipState extends State<FloatingBip>
    with SingleTickerProviderStateMixin {
  /// Entrada com pulo e o balão: aparece em 0,6 s e some perto dos 6 s.
  late final AnimationController _intro = AnimationController(
      vsync: this, duration: const Duration(milliseconds: 6500));

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) {
      _intro.value = 1;
    } else if (_intro.isDismissed) {
      _intro.forward();
    }
  }

  @override
  void dispose() {
    _intro.dispose();
    super.dispose();
  }

  void _open() {
    HapticFeedback.selectionClick();
    _intro.value = 1;
    showRSheet<void>(context,
        builder: (_) =>
            BipArticleChat(article: widget.article, title: widget.title));
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _intro,
      builder: (context, child) {
        final t = _intro.value * 6.5; // segundos
        final pop = Curves.elasticOut.transform((t / 0.9).clamp(0.0, 1.0));
        final hint = t < 0.6
            ? 0.0
            : t < 0.9
                ? (t - 0.6) / 0.3
                : t < 5.6
                    ? 1.0
                    : (1 - (t - 5.6) / 0.6).clamp(0.0, 1.0);
        return Row(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            if (hint > 0)
              Opacity(
                opacity: hint,
                child: Transform.translate(
                  offset: Offset(12 * (1 - hint), 0),
                  child: _HintBubble(onTap: _open),
                ),
              ),
            const SizedBox(width: 8),
            Transform.scale(scale: 0.4 + 0.6 * pop, child: child),
          ],
        );
      },
      child: Semantics(
        button: true,
        label: context.tr('Conversar com o Bip sobre esta matéria'),
        child: Pressable(
          onTap: _open,
          pressedScale: 0.92,
          child: Container(
            width: 62,
            height: 62,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: RColors.bgElevated,
              border: Border.all(color: RColors.tint(RColors.radar, 0.45)),
              boxShadow: const [
                BoxShadow(
                    color: Color(0x99000000),
                    blurRadius: 18,
                    offset: Offset(0, 6)),
              ],
            ),
            alignment: Alignment.center,
            child: const ExcludeSemantics(
              child: BipAvatar(size: 46, mood: BipMood.happy, idleLoops: 3),
            ),
          ),
        ),
      ),
    );
  }
}

class _HintBubble extends StatelessWidget {
  const _HintBubble({required this.onTap});
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        constraints: const BoxConstraints(maxWidth: 190),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: BoxDecoration(
          color: RColors.bgElevated,
          border: Border.all(color: RColors.radar),
          boxShadow: const [
            BoxShadow(
                color: Color(0x99000000), blurRadius: 14, offset: Offset(0, 4)),
          ],
          borderRadius: const BorderRadius.only(
            topLeft: Radius.circular(16),
            topRight: Radius.circular(16),
            bottomLeft: Radius.circular(16),
            bottomRight: Radius.circular(4),
          ),
        ),
        child: Text(context.tr('Dúvida sobre a matéria? Me pergunta!'),
            style: RText.footnote),
      ),
    );
  }
}

/// Atalhos da conversa sobre a matéria.
const _quick = [
  ('Resume pra mim', Icons.short_text_rounded),
  ('Por que isso importa?', Icons.lightbulb_outline),
  ('Explica de um jeito simples', Icons.child_care_outlined),
];

const _maxText = 500;
const _historyLimit = 12;

class _Turn {
  _Turn(this.question);
  final String question;
  String answer = '';
  bool pending = true;
  bool failed = false;
}

/// Bate-papo com o Bip sobre uma matéria (Gemini no servidor). A matéria vai
/// junto pelo id; a primeira pergunta também cita o título.
class BipArticleChat extends StatefulWidget {
  const BipArticleChat({super.key, required this.article, this.title});
  final Article article;
  final String? title;

  @override
  State<BipArticleChat> createState() => _BipArticleChatState();
}

class _BipArticleChatState extends State<BipArticleChat> {
  final _input = TextEditingController();
  final List<_Turn> _turns = [];
  bool _sending = false;
  int _talking = 0;

  @override
  void dispose() {
    _input.dispose();
    super.dispose();
  }

  String _withTitle(String question) {
    final text = context.tr('Sobre a matéria "{title}": {question}', {
      'title': widget.title ?? widget.article.title,
      'question': question,
    });
    return text.runes.length <= _maxText
        ? text
        : String.fromCharCodes(text.runes.take(_maxText));
  }

  Future<void> _send(String question) async {
    final text = question.trim();
    if (text.isEmpty || _sending) return;
    if (!await ensureAiConsent(context) || !mounted) return;
    final state = AppScope.read(context);
    final done = _turns.where((t) => !t.pending && !t.failed).toList();
    final history = <BipChatMessage>[
      for (var i = 0; i < done.length; i++) ...[
        BipChatMessage(
            i == 0 ? _withTitle(done[i].question) : done[i].question),
        BipChatMessage(done[i].answer, fromBip: true),
      ],
      BipChatMessage(done.isEmpty ? _withTitle(text) : text),
    ];
    var messages = history.length > _historyLimit
        ? history.sublist(history.length - _historyLimit)
        : history;
    if (messages.first.fromBip) messages = messages.sublist(1);
    final turn = _Turn(text);
    HapticFeedback.selectionClick();
    setState(() {
      _sending = true;
      _turns.add(turn);
      _input.clear();
    });
    try {
      final reply = await Repo.instance.bipChat(messages,
          language: state.language.code,
          topics: state.topics,
          articleId: widget.article.id);
      if (!mounted) return;
      setState(() {
        turn
          ..answer = reply.text
          ..pending = false;
        _talking++;
      });
    } on RepoException catch (e) {
      if (!mounted) return;
      setState(() {
        turn
          ..answer = e.offline
              ? context.tr(
                  'Tô sem internet agora. Quando a conexão voltar, me chama de novo!')
              : e.message
          ..failed = true
          ..pending = false;
      });
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final keyboard = MediaQuery.viewInsetsOf(context).bottom;
    final last = _turns.lastOrNull;
    final mood = last == null
        ? BipMood.happy
        : last.pending
            ? BipMood.thinking
            : last.failed
                ? BipMood.thinking
                : BipMood.neutral;
    return Padding(
      padding: EdgeInsets.only(bottom: keyboard),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              BipAvatar(size: 64, mood: mood, talking: _talking, idleLoops: 4),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Bip', style: RText.title3),
                    const SizedBox(height: 2),
                    Text(
                      context.tr('Pergunte qualquer coisa sobre esta matéria.'),
                      style: RText.footnote.withColor(RColors.textSecondary),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Text(widget.title ?? widget.article.title,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: RText.subheadlineEmph.withColor(RColors.textSecondary)),
          const SizedBox(height: 14),
          if (_turns.isEmpty)
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final (label, icon) in _quick)
                  RChip(label,
                      icon: icon,
                      bordered: true,
                      onTap: () => _send(context.tr(label))),
              ],
            ),
          for (final t in _turns) ...[
            const SizedBox(height: 12),
            _Question(t.question),
            const SizedBox(height: 8),
            _Answer(turn: t),
          ],
          const SizedBox(height: 16),
          RTextField(
            controller: _input,
            hint: 'Pergunte sobre a matéria…',
            maxLines: 3,
            maxLength: 300,
            color: RColors.bgElevated,
            onSubmitted: () => _send(_input.text),
            trailing: ValueListenableBuilder<TextEditingValue>(
              valueListenable: _input,
              builder: (context, value, _) {
                final ready = value.text.trim().isNotEmpty && !_sending;
                return Semantics(
                  button: true,
                  label: context.tr('Enviar para o Bip'),
                  child: Pressable(
                    onTap: ready ? () => _send(_input.text) : null,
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
                          color:
                              ready ? RColors.onRadar : RColors.textTertiary),
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

class _Question extends StatelessWidget {
  const _Question(this.text);
  final String text;

  @override
  Widget build(BuildContext context) {
    return Align(
      alignment: Alignment.centerRight,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
        decoration: const BoxDecoration(
          color: RColors.radar,
          borderRadius: BorderRadius.only(
            topLeft: Radius.circular(18),
            topRight: Radius.circular(18),
            bottomLeft: Radius.circular(18),
            bottomRight: Radius.circular(6),
          ),
        ),
        child:
            Text(text, style: RText.subheadlineEmph.withColor(RColors.onRadar)),
      ),
    );
  }
}

class _Answer extends StatelessWidget {
  const _Answer({required this.turn});
  final _Turn turn;

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Padding(
          padding: EdgeInsets.only(top: 6),
          child: BipGlyph(size: 24),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Container(
            padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
            decoration: const BoxDecoration(
              color: RColors.bgElevated,
              borderRadius: BorderRadius.only(
                topLeft: Radius.circular(6),
                topRight: Radius.circular(18),
                bottomLeft: Radius.circular(18),
                bottomRight: Radius.circular(18),
              ),
            ),
            child: Semantics(
              liveRegion: true,
              child: Text(
                turn.pending ? context.tr('Bip está digitando…') : turn.answer,
                style: turn.pending || turn.failed
                    ? RText.subheadline.withColor(RColors.textSecondary)
                    : RText.subheadline,
              ),
            ),
          ),
        ),
      ],
    );
  }
}
