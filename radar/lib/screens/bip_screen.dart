import 'dart:async';
import 'dart:math' as math;

import 'package:cupertino_ui/cupertino_ui.dart' show CupertinoPageRoute;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../data/bip_history.dart';
import '../data/models.dart';
import '../data/repository.dart';
import '../l10n/app_copy.dart';
import '../routes.dart';
import '../sheets/ai_consent_sheet.dart';
import '../state/app_state.dart';
import '../theme/tokens.dart';
import '../widgets/appear.dart';
import '../widgets/bip.dart';
import '../widgets/bip_chat.dart';
import '../widgets/news.dart';
import '../widgets/primitives.dart';
import 'bip_history_screen.dart';

/// Atalhos de pergunta, respondidos na hora com o próprio feed (sem IA).
enum BipAsk {
  now('O que tá rolando agora?', Icons.bolt),
  urgent('Tem algo urgente?', Icons.priority_high_rounded),
  saved('O que eu salvei?', Icons.bookmark_border),
  surprise('Me surpreenda', Icons.casino_outlined),
  help('Como uso o app?', Icons.help_outline);

  const BipAsk(this.label, this.icon);
  final String label;
  final IconData icon;
}

const _tips = [
  'Toque no marcador de uma matéria pra salvar. Ela fica disponível até sem internet.',
  'Em Salvos, arraste uma matéria pro lado pra marcar como lida.',
  'Dentro da matéria, toque em ouvir e eu leio pra você.',
  'Em Perfil, escolha os tópicos que você segue e quais alertas quer receber.',
  'O selo "Primeiro no Brasil" mostra quando a gente deu a notícia antes de todo mundo.',
];

/// Aba do Bip: resumo do momento, atalhos e um bate-papo livre com ele.
/// Os atalhos saem do feed; o bate-papo usa o Gemini no servidor.
class BipScreen extends StatefulWidget {
  const BipScreen({super.key, this.random});

  /// Sorteio do "Me surpreenda" (fixo nos testes).
  final math.Random? random;

  @override
  State<BipScreen> createState() => _BipScreenState();
}

class _BipScreenState extends State<BipScreen> {
  final _scroll = ScrollController();
  final _input = TextEditingController();
  BipConversation _conversation = BipConversation();
  List<BipExchange> get _exchanges => _conversation.exchanges;

  /// Conversa reaberta do histórico: mostra só as falas.
  bool _resumed = false;
  late final math.Random _random = widget.random ?? math.Random();
  Future<void>? _ready;
  HomeSummary? _home;
  List<Article> _forYou = const [];
  List<Article> _all = const [];
  List<Article> _urgent = const [];
  bool _failed = false;
  int _talking = 0;

  /// Sugestões abertas pelo botão, com a conversa em andamento.
  bool _shortcuts = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _ready ??= _load();
  }

  @override
  void dispose() {
    _scroll.dispose();
    _input.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final state = AppScope.read(context);
    final repo = Repo.instance;
    final topics = state.topics;
    final rumors = state.showRumors;
    try {
      final results = await Future.wait([
        repo.home(showRumors: rumors, topics: topics),
        repo.feed(topics: topics, showRumors: rumors),
        repo.feed(
            filter: FeedFilter.urgent, topics: topics, showRumors: rumors),
        repo.feed(showRumors: rumors),
      ]);
      if (!mounted) return;
      setState(() {
        _home = results[0] as HomeSummary;
        _forYou = (results[1] as FeedPage).items;
        _urgent = (results[2] as FeedPage)
            .items
            .where((a) => a.urgency == Urgency.urgent)
            .toList();
        _all = (results[3] as FeedPage).items;
        _failed = false;
      });
    } on RepoException {
      if (mounted) setState(() => _failed = true);
    }
  }

  void _scrollToEnd() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scroll.hasClients) return;
      final end = _scroll.position.maxScrollExtent;
      if (MediaQuery.disableAnimationsOf(context)) {
        _scroll.jumpTo(end);
      } else {
        _scroll.animateTo(end,
            duration: const Duration(milliseconds: 420),
            curve: Curves.easeOutCubic);
      }
    });
  }

  /// As sugestões ocupam uma linha: a conversa sobe para não ficar embaixo.
  void _toggleShortcuts() {
    setState(() => _shortcuts = !_shortcuts);
    if (_shortcuts) _scrollToEnd();
  }

  Future<void> _ask(BipAsk ask) async {
    if (_conversation.waiting) return;
    HapticFeedback.selectionClick();
    await _ready;
    if (!mounted) return;
    final state = AppScope.read(context);
    setState(() {
      _shortcuts = false;
      _exchanges
          .add(_answerAsk(BipExchange(ask.label, fromAsk: true), ask, state));
      _talking++;
    });
    state.saveBip(_conversation, start: true);
    _scrollToEnd();
  }

  /// Manda o que a pessoa escreveu para o Bip (Gemini no servidor).
  Future<void> _send([String? suggestion]) async {
    final text = suggestion ?? _input.text.trim();
    if (text.isEmpty || _conversation.waiting) return;
    if (!await ensureAiConsent(context) || !mounted) return;
    final state = AppScope.read(context);
    final conversation = _conversation;
    final messages = bipMessages(context, conversation, text);
    final exchange = BipExchange(text);
    HapticFeedback.selectionClick();
    setState(() {
      conversation.exchanges.add(exchange);
      if (suggestion == null) _input.clear();
      _shortcuts = false;
    });
    state.saveBip(conversation, start: true);
    _scrollToEnd();
    await answerWithBip(state, conversation, exchange, messages);
    // A pessoa pode ter aberto outra conversa enquanto o Bip respondia.
    if (!mounted || conversation != _conversation) return;
    setState(() {
      if (exchange.done) _talking++;
    });
    _scrollToEnd();
  }

  void _show(BipConversation conversation, {bool resumed = false}) {
    setState(() {
      _conversation = conversation;
      _resumed = resumed;
    });
    if (resumed) {
      _scrollToEnd();
    } else if (_scroll.hasClients) {
      _scroll.jumpTo(0);
    }
  }

  Future<void> _openHistory() async {
    HapticFeedback.selectionClick();
    FocusScope.of(context).unfocus();
    final result = await Navigator.of(context).push<Object>(
        CupertinoPageRoute<Object>(builder: (_) => const BipHistoryScreen()));
    if (!mounted) return;
    if (result is BipConversation) {
      _show(result, resumed: true);
    } else if (result is String) {
      _show(BipConversation());
      _input.text = result;
      await _send();
    } else if (_exchanges.isNotEmpty &&
        !AppScope.read(context).hasBip(_conversation)) {
      // A conversa aberta foi apagada no histórico.
      _show(BipConversation());
    }
  }

  BipExchange _answerAsk(BipExchange e, BipAsk ask, AppState state) {
    if (_failed && ask != BipAsk.help && ask != BipAsk.saved) {
      return e
        ..answer(BipMood.thinking,
            'Não consegui buscar as notícias agora. Confere a internet e me pergunta de novo?');
    }
    switch (ask) {
      case BipAsk.now:
        final top = _forYou.take(3).toList();
        if (top.isEmpty) {
          return e
            ..answer(BipMood.thinking,
                'Ainda não chegou nada novo nos seus tópicos. Daqui a pouco eu olho de novo.');
        }
        return e
          ..answer(
              BipMood.happy, 'Separei as {n} mais quentes dos seus tópicos:',
              values: {'n': top.length}, articles: top);
      case BipAsk.urgent:
        if (_urgent.isEmpty) {
          return e
            ..answer(BipMood.happy,
                'Tudo tranquilo: nenhuma notícia urgente nos seus tópicos agora.');
        }
        return e
          ..answer(
              BipMood.alert,
              _urgent.length == 1
                  ? 'Atenção! Tem 1 notícia urgente:'
                  : 'Atenção! Tem {n} notícias urgentes:',
              values: {'n': _urgent.length},
              articles: _urgent.take(3).toList());
      case BipAsk.saved:
        final waiting = state.savedIds
            .where((id) => !state.archivedIds.contains(id))
            .map(Repo.instance.byId)
            .whereType<Article>()
            .toList();
        if (waiting.isEmpty) {
          return e
            ..answer(BipMood.neutral,
                'Você não tem nada guardado pra ler depois. Toque no marcador de uma matéria e eu seguro ela pra você.');
        }
        final minutes =
            waiting.fold<int>(0, (sum, a) => sum + a.readingMinutes);
        return e
          ..answer(
              BipMood.happy,
              waiting.length == 1
                  ? 'Tem 1 matéria te esperando, uns {min} min de leitura:'
                  : 'Tem {n} matérias te esperando, uns {min} min de leitura:',
              values: {'n': waiting.length, 'min': minutes},
              articles: waiting.take(3).toList());
      case BipAsk.surprise:
        final outside =
            _all.where((a) => !state.topics.contains(a.category)).toList();
        final pool = outside.isNotEmpty ? outside : _all;
        if (pool.isEmpty) {
          return e
            ..answer(BipMood.thinking,
                'Procurei, mas não achei nada diferente agora. Tenta de novo daqui a pouco?');
        }
        final pick = pool[_random.nextInt(pool.length)];
        return e
          ..answer(
              BipMood.happy,
              outside.isNotEmpty
                  ? 'Que tal sair um pouco da bolha? Olha essa de {topic}:'
                  : 'Olha essa de {topic} que eu achei:',
              values: {'topic': pick.category.label},
              articles: [pick]);
      case BipAsk.help:
        return e..answer(BipMood.neutral, 'Umas dicas rápidas:', tips: _tips);
    }
  }

  /// Resumo do momento, em uma linha.
  String _summary(BuildContext context) {
    final home = _home;
    if (home == null) return _failed ? '' : context.tr('Atualizando…');
    return context.tr(
        home.scoopsSinceLastNight == 1
            ? '{n} furo desde ontem à noite'
            : '{n} furos desde ontem à noite',
        {'n': home.scoopsSinceLastNight});
  }

  /// Fala nova entra com animação; as que já apareceram, não.
  Widget _entry(BipExchange e, Widget child) {
    final animate = e.fresh;
    e.fresh = false;
    return Appear(key: ObjectKey(e), animate: animate, child: child);
  }

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final media = MediaQuery.of(context);
    // A tela do Scaffold já encolhe com o teclado; aqui só importa saber se
    // ele está aberto (aí a barra de abas some e o campo desce).
    final keyboard =
        MediaQueryData.fromView(View.of(context)).viewInsets.bottom > 0;
    // O campo fica logo acima da barra de abas (que flutua sobre a tela).
    final composerBottom =
        math.max(media.padding.bottom - 6, 12.0) + RSize.tabBar + 10;
    final last = _exchanges.lastOrNull;
    final mood = last != null
        ? last.mood
        : (_urgent.isNotEmpty ? BipMood.alert : BipMood.neutral);

    final empty = !_resumed && _exchanges.isEmpty;
    final showAsks = empty || _shortcuts;
    final composerAt = keyboard ? 8.0 : composerBottom;

    return Stack(
      children: [
        // Luz suave atrás do campo de conversa.
        const Positioned(
          left: 0,
          right: 0,
          bottom: 0,
          height: 340,
          child: IgnorePointer(
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: RadialGradient(
                  center: Alignment(0, 1.1),
                  radius: 0.95,
                  colors: [Color(0x12D4FF3A), Color(0x00D4FF3A)],
                ),
              ),
            ),
          ),
        ),
        ListView(
          controller: _scroll,
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          padding: EdgeInsets.fromLTRB(20, media.padding.top + 62, 20,
              composerAt + BipComposer.height + (showAsks ? 72 : 24)),
          children: [
            if (_conversation.articleId case final id?) ...[
              _ArticleLink(id: id, title: _conversation.articleTitle ?? ''),
              const SizedBox(height: 14),
            ],
            if (empty)
              _Welcome(
                mood: mood,
                talking: _talking,
                greeting: context.newsGreeting(state.firstName),
                summary: _summary(context),
              ),
            for (final (i, e) in _exchanges.indexed) ...[
              if (i > 0) const SizedBox(height: 28),
              _entry(
                  e,
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      _Question(
                          e.fromAsk ? context.tr(e.question) : e.question),
                      const SizedBox(height: 18),
                      _Reply(
                        exchange: e,
                        // Só a última resposta sugere como continuar.
                        onFollow: i == _exchanges.length - 1 ? _send : null,
                      ),
                    ],
                  )),
            ],
          ],
        ),
        Positioned(
          top: media.padding.top + 6,
          left: RSpace.screen,
          right: RSpace.screen,
          child: Row(
            children: [
              CircleButton(
                  icon: Icons.history_rounded,
                  label: context.tr('Histórico'),
                  onTap: _openHistory),
              const SizedBox(width: 4),
              if (_exchanges.isNotEmpty)
                CircleButton(
                    icon: Icons.edit_square,
                    label: context.tr('Nova conversa'),
                    onTap: () => _show(BipConversation())),
            ],
          ),
        ),
        if (showAsks)
          Positioned(
            left: 0,
            right: 0,
            bottom: composerAt + BipComposer.height + 8,
            height: 44,
            child: ListView.separated(
              key: const ValueKey('bip-asks'),
              scrollDirection: Axis.horizontal,
              padding: RSize.screenPadding,
              itemCount: BipAsk.values.length,
              separatorBuilder: (_, __) => const SizedBox(width: 8),
              itemBuilder: (_, i) {
                final ask = BipAsk.values[i];
                return Center(
                    child: RChip(ask.label,
                        icon: ask.icon,
                        bordered: true,
                        onTap: () => _ask(ask)));
              },
            ),
          ),
        Positioned(
          left: RSpace.screen,
          right: RSpace.screen,
          bottom: composerAt,
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 720),
              child: BipComposer(
                controller: _input,
                sending: _conversation.waiting,
                onSend: _send,
                shortcutsOpen: _shortcuts,
                onShortcuts: empty
                    ? null
                    : _toggleShortcuts,
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// Conversa vazia: o Bip no centro, a saudação e o resumo do momento.
class _Welcome extends StatelessWidget {
  const _Welcome({
    required this.mood,
    required this.talking,
    required this.greeting,
    required this.summary,
  });
  final BipMood mood;
  final int talking;
  final String greeting;
  final String summary;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 84),
      child: Column(children: [
        BipAvatar(size: 128, mood: mood, talking: talking),
        const SizedBox(height: 20),
        Text(greeting, textAlign: TextAlign.center, style: RText.title2),
        Text(context.tr('Como posso te ajudar?'),
            textAlign: TextAlign.center,
            style: RText.title2.withColor(RColors.textTertiary)),
        const SizedBox(height: 16),
        Text(summary,
            textAlign: TextAlign.center,
            style: RText.footnote.withColor(RColors.textSecondary)),
      ]),
    );
  }
}

/// O que a pessoa pediu ou escreveu, à direita, como numa conversa.
class _Question extends StatelessWidget {
  const _Question(this.text);
  final String text;

  @override
  Widget build(BuildContext context) {
    return Align(
      alignment: Alignment.centerRight,
      child: ConstrainedBox(
        constraints:
            BoxConstraints(maxWidth: MediaQuery.sizeOf(context).width * 0.78),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
          decoration: const BoxDecoration(
            color: RColors.bgElevated,
            borderRadius: BorderRadius.only(
              topLeft: Radius.circular(18),
              topRight: Radius.circular(18),
              bottomLeft: Radius.circular(18),
              bottomRight: Radius.circular(6),
            ),
          ),
          child: Text(text, style: RText.subheadline),
        ),
      ),
    );
  }
}

class _Reply extends StatelessWidget {
  const _Reply({required this.exchange, this.onFollow});
  final BipExchange exchange;

  /// Manda uma pergunta sugerida; nulo esconde as sugestões.
  final ValueChanged<String>? onFollow;

  @override
  Widget build(BuildContext context) {
    final e = exchange;
    if (e.pending) return const _Thinking();
    final text = e.translate ? context.tr(e.text, e.values) : e.text;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        BipGlyph(
            size: 28,
            color: e.mood == BipMood.alert ? RColors.urgent : RColors.radar),
        const SizedBox(height: 8),
        Semantics(
          liveRegion: true,
          child: Text(text,
              style: e.failed
                  ? RText.body.withColor(RColors.textSecondary)
                  : RText.body),
        ),
        if (e.articles.isNotEmpty) ...[
          const SizedBox(height: 14),
          RCard(
            padding: const EdgeInsets.symmetric(horizontal: 14),
            child: Column(children: [
              for (var i = 0; i < e.articles.length; i++)
                NewsRow(
                    article: e.articles[i],
                    source: 'bip',
                    showDivider: i < e.articles.length - 1),
            ]),
          ),
        ],
        if (e.tips.isNotEmpty) ...[
          const SizedBox(height: 14),
          RCard(
            child: Column(children: [
              for (final (i, tip) in e.tips.indexed)
                Padding(
                  padding: EdgeInsets.only(top: i == 0 ? 0 : 12),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Padding(
                        padding: EdgeInsets.only(top: 7, right: 10),
                        child: CircleAvatar(
                            radius: 3, backgroundColor: RColors.radar),
                      ),
                      Expanded(
                        child: Text(context.tr(tip),
                            style: RText.subheadline
                                .withColor(RColors.textSecondary)),
                      ),
                    ],
                  ),
                ),
            ]),
          ),
        ],
        if (!e.failed) _CopyButton(text: _copyText(text)),
        if (onFollow case final follow? when e.articles.isNotEmpty)
          Wrap(spacing: 8, runSpacing: 8, children: [
            for (final q in e.articles.length > 1
                ? const [
                    'Resume a primeira pra mim',
                    'Qual é a mais importante?'
                  ]
                : const ['Resume pra mim', 'Por que isso importa?'])
              RChip(q, bordered: true, onTap: () => follow(context.tr(q))),
          ]),
      ],
    );
  }

  String _copyText(String text) =>
      [text, for (final a in exchange.articles) '• ${a.title}'].join('\n');
}

/// Enquanto a resposta não chega: o Bip e o que ele está fazendo.
class _Thinking extends StatefulWidget {
  const _Thinking();

  @override
  State<_Thinking> createState() => _ThinkingState();
}

class _ThinkingState extends State<_Thinking>
    with SingleTickerProviderStateMixin {
  late final AnimationController _shine = AnimationController(
      vsync: this, duration: const Duration(milliseconds: 1500));

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    MediaQuery.disableAnimationsOf(context) ? _shine.stop() : _shine.repeat();
  }

  @override
  void dispose() {
    _shine.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Align(
        alignment: Alignment.centerLeft,
        child: Container(
          padding: const EdgeInsets.fromLTRB(12, 9, 16, 9),
          decoration: BoxDecoration(
            color: RColors.bgCard,
            borderRadius: BorderRadius.circular(RRadius.pill),
            border: Border.all(color: const Color(0x14FFFFFF)),
          ),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            const BipGlyph(size: 24, color: RColors.radar),
            const SizedBox(width: 10),
            AnimatedBuilder(
              animation: _shine,
              // Um brilho atravessa o texto enquanto espera.
              builder: (context, child) => ShaderMask(
                shaderCallback: (rect) => LinearGradient(
                  begin: Alignment(-3 + 4 * _shine.value, 0),
                  end: Alignment(-1 + 4 * _shine.value, 0),
                  colors: const [
                    RColors.textTertiary,
                    RColors.textPrimary,
                    RColors.textTertiary
                  ],
                ).createShader(rect),
                child: child,
              ),
              child: Semantics(
                liveRegion: true,
                child: Text(context.tr('Procurando nas notícias…'),
                    style: RText.subheadline),
              ),
            ),
          ]),
        ),
      );
}

class _CopyButton extends StatefulWidget {
  const _CopyButton({required this.text});
  final String text;

  @override
  State<_CopyButton> createState() => _CopyButtonState();
}

class _CopyButtonState extends State<_CopyButton> {
  bool _copied = false;

  Future<void> _copy() async {
    await Clipboard.setData(ClipboardData(text: widget.text));
    if (mounted) setState(() => _copied = true);
  }

  @override
  Widget build(BuildContext context) => Pressable(
        onTap: _copy,
        haptic: true,
        semanticLabel: context.tr(_copied ? 'Copiado' : 'Copiar resposta'),
        child: SizedBox(
          height: RSize.minTap,
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            Icon(_copied ? Icons.check_rounded : Icons.copy_rounded,
                size: 17, color: RColors.textSecondary),
            const SizedBox(width: 6),
            Text(context.tr(_copied ? 'Copiado' : 'Copiar'),
                style: RText.footnote.withColor(RColors.textSecondary)),
          ]),
        ),
      );
}

/// Matéria sobre a qual a conversa guardada foi feita.
class _ArticleLink extends StatelessWidget {
  const _ArticleLink({required this.id, required this.title});
  final String id;
  final String title;

  @override
  Widget build(BuildContext context) => Pressable(
        onTap: () => Routes.openArticle(id, source: 'bip'),
        child: RCard(
          padding: const EdgeInsets.all(RSpace.m),
          radius: RRadius.field,
          child: Row(
            children: [
              const Icon(Icons.article_outlined,
                  size: 20, color: RColors.radar),
              const SizedBox(width: RSpace.m),
              Expanded(
                child: Text(title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: RText.subheadlineEmph),
              ),
              const Icon(Icons.chevron_right, color: RColors.textTertiary),
            ],
          ),
        ),
      );
}
