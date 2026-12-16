import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../data/models.dart';
import '../data/repository.dart';
import '../l10n/app_copy.dart';
import '../sheets/ai_consent_sheet.dart';
import '../state/app_state.dart';
import '../theme/tokens.dart';
import '../widgets/bip.dart';
import '../widgets/conversation.dart';
import '../widgets/news.dart';
import '../widgets/primitives.dart';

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

/// Uma pergunta e a resposta do Bip. Textos dos atalhos ficam em português e
/// são traduzidos na hora de mostrar; o que a pessoa escreve e o que o Gemini
/// responde aparecem como vieram.
class _Exchange {
  _Exchange(this.question, {this.fromAsk = false});
  final String question;
  final bool fromAsk;
  BipMood mood = BipMood.thinking;
  String text = '';
  bool translate = true;
  Map<String, Object?> values = const {};
  List<Article> articles = const [];
  List<String> tips = const [];
  bool pending = true;
  bool failed = false;

  void answer(BipMood mood, String text,
      {Map<String, Object?> values = const {},
      List<Article> articles = const [],
      List<String> tips = const [],
      bool translate = true}) {
    this.mood = mood;
    this.text = text;
    this.values = values;
    this.articles = articles;
    this.tips = tips;
    this.translate = translate;
    pending = false;
  }
}

const _tips = [
  'Toque no marcador de uma matéria pra salvar. Ela fica disponível até sem internet.',
  'Em Salvos, arraste uma matéria pro lado pra marcar como lida.',
  'Dentro da matéria, toque em ouvir e eu leio pra você.',
  'Em Perfil, escolha os tópicos que você segue e quais alertas quer receber.',
  'O selo "Primeiro no Brasil" mostra quando a gente deu a notícia antes de todo mundo.',
];

/// Quantas falas anteriores vão junto para o servidor (o limite dele é 12).
const _historyLimit = 12;
const _maxText = 500;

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
  final List<_Exchange> _exchanges = [];
  late final math.Random _random = widget.random ?? math.Random();
  Future<void>? _ready;
  HomeSummary? _home;
  List<Article> _forYou = const [];
  List<Article> _all = const [];
  List<Article> _urgent = const [];
  bool _failed = false;
  bool _sending = false;
  int _talking = 0;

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

  Future<void> _ask(BipAsk ask) async {
    if (_sending) return;
    HapticFeedback.selectionClick();
    await _ready;
    if (!mounted) return;
    final state = AppScope.read(context);
    setState(() {
      _exchanges
          .add(_answerAsk(_Exchange(ask.label, fromAsk: true), ask, state));
      _talking++;
    });
    _scrollToEnd();
  }

  /// Manda o que a pessoa escreveu para o Bip (Gemini no servidor).
  Future<void> _send() async {
    final text = _input.text.trim();
    if (text.isEmpty || _sending) return;
    if (!await ensureAiConsent(context) || !mounted) return;
    final state = AppScope.read(context);
    final history = <BipChatMessage>[
      for (final e in _exchanges.where((e) => !e.pending && !e.failed)) ...[
        BipChatMessage(e.fromAsk ? context.tr(e.question) : e.question),
        BipChatMessage(e.translate ? context.tr(e.text, e.values) : e.text,
            fromBip: true),
      ],
      BipChatMessage(text),
    ];
    final messages = history.length > _historyLimit
        ? history.sublist(history.length - _historyLimit)
        : history;
    // O servidor quer a conversa começando por uma fala da pessoa.
    if (messages.first.fromBip) messages.removeAt(0);
    final exchange = _Exchange(text);
    HapticFeedback.selectionClick();
    setState(() {
      _sending = true;
      _exchanges.add(exchange);
      _input.clear();
    });
    _scrollToEnd();
    try {
      final reply = await Repo.instance.bipChat(messages,
          language: state.language.code, topics: state.topics);
      if (!mounted) return;
      setState(() {
        exchange.answer(
            reply.articles.isEmpty ? BipMood.neutral : BipMood.happy,
            reply.text,
            articles: reply.articles,
            translate: false);
        _talking++;
      });
    } on RepoException catch (e) {
      if (!mounted) return;
      setState(() {
        exchange.failed = true;
        exchange.answer(
            BipMood.thinking,
            e.offline
                ? 'Tô sem internet agora. Quando a conexão voltar, me chama de novo!'
                : e.message,
            translate: e.offline);
      });
    } finally {
      if (mounted) setState(() => _sending = false);
      _scrollToEnd();
    }
  }

  _Exchange _answerAsk(_Exchange e, BipAsk ask, AppState state) {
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

  /// Fala de abertura: saudação e o resumo do momento.
  List<String> _intro(BuildContext context, AppState state) {
    final lines = <String>[
      '${context.newsGreeting(state.firstName)}! '
          '${context.tr('Eu sou o Bip, seu ajudante aqui no NewsHertz.')}',
    ];
    final home = _home;
    if (home != null) {
      lines.add(context.tr(
          home.scoopsSinceLastNight == 1
              ? '{n} furo desde ontem à noite'
              : '{n} furos desde ontem à noite',
          {'n': home.scoopsSinceLastNight}));
      if (_urgent.isNotEmpty) {
        lines.add(context.tr(
            _urgent.length == 1
                ? '1 notícia urgente nos seus tópicos.'
                : '{n} notícias urgentes nos seus tópicos.',
            {'n': _urgent.length}));
      }
    }
    final streak = state.week.streakDays;
    if (streak > 1) {
      lines.add(context.tr(
          'Você está há {n} dias seguidos lendo. Bora manter?', {'n': streak}));
    }
    return lines;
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

    return Stack(
      children: [
        ListView(
          controller: _scroll,
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          padding: EdgeInsets.fromLTRB(20, media.padding.top + 8, 20,
              (keyboard ? 8 : composerBottom) + 76),
          children: [
            Semantics(
                header: true, child: Text('Bip', style: RText.largeTitle)),
            const SizedBox(height: 14),
            _HeroCard(
              mood: mood,
              talking: _talking,
              lines: _intro(context, state),
              loading: _home == null && !_failed,
            ),
            const SizedBox(height: 22),
            const GroupLabel('Pergunte ao Bip'),
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final ask in BipAsk.values)
                  RChip(ask.label,
                      icon: ask.icon, bordered: true, onTap: () => _ask(ask)),
              ],
            ),
            for (final e in _exchanges) ...[
              const SizedBox(height: 20),
              _Question(e.fromAsk ? context.tr(e.question) : e.question),
              const SizedBox(height: 10),
              _Reply(exchange: e),
            ],
          ],
        ),
        Positioned(
          left: RSpace.screen,
          right: RSpace.screen,
          bottom: keyboard ? 8 : composerBottom,
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 720),
              child: _Composer(
                controller: _input,
                sending: _sending,
                onSend: _send,
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _Composer extends StatelessWidget {
  const _Composer(
      {required this.controller, required this.sending, required this.onSend});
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
        maxLength: _maxText,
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

class _HeroCard extends StatelessWidget {
  const _HeroCard({
    required this.mood,
    required this.talking,
    required this.lines,
    required this.loading,
  });
  final BipMood mood;
  final int talking;
  final List<String> lines;
  final bool loading;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 16, 16, 16),
      decoration: BoxDecoration(
        color: RColors.bgCard,
        borderRadius: BorderRadius.circular(RRadius.cardLg),
      ),
      child: Row(
        children: [
          BipAvatar(size: 104, mood: mood, talking: talking),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(lines.first, style: RText.headline),
                for (final line in lines.skip(1)) ...[
                  const SizedBox(height: 6),
                  Text(line,
                      style:
                          RText.subheadline.withColor(RColors.textSecondary)),
                ],
                if (loading) ...[
                  const SizedBox(height: 6),
                  Text(context.tr('Atualizando…'),
                      style:
                          RText.subheadline.withColor(RColors.textSecondary)),
                ],
              ],
            ),
          ),
        ],
      ),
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
            color: RColors.radar,
            borderRadius: BorderRadius.only(
              topLeft: Radius.circular(18),
              topRight: Radius.circular(18),
              bottomLeft: Radius.circular(18),
              bottomRight: Radius.circular(6),
            ),
          ),
          child: Text(text,
              style: RText.subheadlineEmph.withColor(RColors.onRadar)),
        ),
      ),
    );
  }
}

class _Reply extends StatelessWidget {
  const _Reply({required this.exchange});
  final _Exchange exchange;

  @override
  Widget build(BuildContext context) {
    final e = exchange;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 6),
          child: BipGlyph(
              size: 26,
              color: e.mood == BipMood.alert ? RColors.urgent : RColors.radar),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Container(
            padding: const EdgeInsets.fromLTRB(14, 12, 14, 4),
            decoration: const BoxDecoration(
              color: RColors.bgCard,
              borderRadius: BorderRadius.only(
                topLeft: Radius.circular(6),
                topRight: Radius.circular(18),
                bottomLeft: Radius.circular(18),
                bottomRight: Radius.circular(18),
              ),
            ),
            child: e.pending
                ? Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Semantics(
                      liveRegion: true,
                      child: Text(context.tr('Bip está digitando…'),
                          style: RText.subheadline
                              .withColor(RColors.textSecondary)),
                    ),
                  )
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Semantics(
                        liveRegion: true,
                        child: Text(
                            e.translate ? context.tr(e.text, e.values) : e.text,
                            style: e.failed
                                ? RText.subheadline
                                    .withColor(RColors.textSecondary)
                                : RText.subheadline),
                      ),
                      const SizedBox(height: 8),
                      for (var i = 0; i < e.articles.length; i++)
                        NewsRow(
                            article: e.articles[i],
                            source: 'bip',
                            showDivider: i < e.articles.length - 1),
                      for (final tip in e.tips)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 10),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Padding(
                                padding: EdgeInsets.only(top: 7, right: 8),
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
                      if (e.tips.isEmpty && e.articles.isEmpty)
                        const SizedBox(height: 8),
                    ],
                  ),
          ),
        ),
      ],
    );
  }
}
