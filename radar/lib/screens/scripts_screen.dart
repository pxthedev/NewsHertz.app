import 'dart:async';

import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:material_ui/material_ui.dart';

import '../data/models.dart';
import '../data/repository.dart';
import '../data/video_script.dart';
import '../l10n/app_copy.dart';
import '../services/pro_checkout.dart';
import '../sheets/ai_consent_sheet.dart';
import '../state/app_state.dart';
import '../theme/tokens.dart';
import '../widgets/bip.dart';
import '../widgets/news.dart';
import '../widgets/primitives.dart';
import 'script_screen.dart';

/// Roteiros de vídeo (Pro): escolher as matérias e o estilo, e rever os que o Bip já escreveu.
class ScriptsScreen extends StatefulWidget {
  const ScriptsScreen({super.key});

  @override
  State<ScriptsScreen> createState() => _ScriptsScreenState();
}

class _ScriptsScreenState extends State<ScriptsScreen> {
  int _tab = 0; // Novo / Meus roteiros
  ScriptFormat _format = ScriptFormat.short;
  ScriptTone _tone = ScriptTone.casual;

  /// Matérias escolhidas, na ordem do toque.
  final Map<String, Article> _picked = {};
  String? _error;

  void _toggle(Article article) {
    final state = AppScope.read(context);
    if (!_picked.containsKey(article.id) &&
        _picked.length >= RadarRepository.maxScriptArticles) {
      state.showToast(context.tr('Escolha no máximo {n} matérias.',
          {'n': RadarRepository.maxScriptArticles}));
      return;
    }
    setState(() {
      if (_picked.remove(article.id) == null) _picked[article.id] = article;
    });
  }

  Future<void> _write() async {
    final state = AppScope.read(context);
    if (state.writingScript || !await ensureAiConsent(context) || !mounted) {
      return;
    }
    setState(() => _error = null);
    FocusScope.of(context).unfocus();
    try {
      final script = await state.writeScript(_picked.keys.toList(),
          format: _format, tone: _tone);
      if (script == null) return;
      if (!mounted) {
        state.showToast('Seu roteiro está pronto em Perfil > Roteiros.');
        return;
      }
      setState(() {
        _picked.clear();
        _tab = 1;
      });
      _open(script);
    } on RepoException catch (e) {
      final message = e.offline
          ? 'Não consegui falar com o Bip. Confira a conexão e tente de novo.'
          : e.message;
      if (mounted) {
        setState(() => _error = message);
      } else {
        state.showToast(message);
      }
    } on Object {
      if (mounted) {
        setState(() => _error = 'Não deu certo. Tente de novo.');
      }
    }
  }

  void _open(VideoScript script) => Navigator.of(context).push(
      CupertinoPageRoute<void>(builder: (_) => ScriptScreen(script: script)));

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final composing = state.isPro && !state.writingScript && _tab == 0;
    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 720),
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(18, 4, 20, 0),
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: CircleButton(
                        icon: Icons.chevron_left,
                        label: 'Voltar',
                        onTap: () => Navigator.of(context).pop()),
                  ),
                ),
                Expanded(
                  child: ListView(
                    keyboardDismissBehavior:
                        ScrollViewKeyboardDismissBehavior.onDrag,
                    padding: const EdgeInsets.fromLTRB(20, 8, 20, 32),
                    children: [
                      Semantics(
                          header: true,
                          child: Text(context.tr('Roteiros de vídeo'),
                              style: RText.largeTitle)),
                      const SizedBox(height: 4),
                      Text(
                          context.tr(
                              'Escolha as notícias e o Bip escreve um roteiro pronto para gravar.'),
                          style: RText.subheadline
                              .withColor(RColors.textSecondary)),
                      const SizedBox(height: 18),
                      // Quem deixou de assinar ainda vê os roteiros que já tem.
                      if (state.isPro || state.scripts.isNotEmpty) ...[
                        Align(
                          alignment: Alignment.centerLeft,
                          // Com letra grande, encolhe em vez de sair da tela.
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            child: SegmentedPill(
                              segments: const ['Novo roteiro', 'Meus roteiros'],
                              index: _tab,
                              onChanged: (i) => setState(() => _tab = i),
                            ),
                          ),
                        ),
                        const SizedBox(height: 22),
                      ],
                      if (_tab == 1)
                        ..._saved(state)
                      else if (!state.isPro)
                        const _ProInvite()
                      else if (state.writingScript)
                        const _Writing()
                      else ...[
                        ..._style(),
                        const SizedBox(height: 26),
                        _ArticlePicker(picked: _picked, onToggle: _toggle),
                      ],
                    ],
                  ),
                ),
                if (composing) _bar(),
              ],
            ),
          ),
        ),
      ),
    );
  }

  List<Widget> _style() => [
        Text(context.tr('Formato'), style: RText.headline),
        const SizedBox(height: 10),
        Wrap(spacing: 8, runSpacing: 8, children: [
          for (final f in ScriptFormat.values)
            RChip(f.label,
                active: _format == f,
                onTap: () => setState(() => _format = f)),
        ]),
        const SizedBox(height: 8),
        Text(context.tr(_format.description),
            style: RText.footnote.withColor(RColors.textSecondary)),
        const SizedBox(height: 22),
        Text(context.tr('Tom'), style: RText.headline),
        const SizedBox(height: 10),
        Wrap(spacing: 8, runSpacing: 8, children: [
          for (final t in ScriptTone.values)
            RChip(t.label,
                active: _tone == t, onTap: () => setState(() => _tone = t)),
        ]),
      ];

  Widget _bar() => Container(
        padding: EdgeInsets.fromLTRB(
            20, 12, 20, 12 + MediaQuery.paddingOf(context).bottom),
        decoration: const BoxDecoration(
          color: RColors.bgBase,
          border: Border(top: BorderSide(color: RColors.separator, width: 0.5)),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (_error != null) ...[
              Semantics(
                liveRegion: true,
                child: Text(context.tr(_error!),
                    textAlign: TextAlign.center,
                    style: RText.footnote.withColor(RColors.urgent)),
              ),
              const SizedBox(height: 10),
            ],
            RButton('Escrever roteiro',
                onPressed: _picked.isEmpty ? null : _write),
            const SizedBox(height: 8),
            Text(
              _picked.isEmpty
                  ? context.tr('Escolha de 1 a {n} matérias.',
                      {'n': RadarRepository.maxScriptArticles})
                  : context.tr(
                      '{n} de {max} matérias. Conta como uma conversa com o Bip.',
                      {
                          'n': _picked.length,
                          'max': RadarRepository.maxScriptArticles
                        }),
              textAlign: TextAlign.center,
              style: RText.caption1.withColor(RColors.textSecondary),
            ),
          ],
        ),
      );

  List<Widget> _saved(AppState state) {
    if (state.scripts.isEmpty) {
      return [
        const EmptyState(
          icon: Icons.movie_creation_outlined,
          title: 'Nenhum roteiro ainda',
          message: 'Os roteiros que o Bip escrever ficam guardados neste aparelho.',
        ),
      ];
    }
    return [
      for (final (i, s) in state.scripts.indexed) ...[
        Pressable(
          pressedScale: 0.99,
          onTap: () => _open(s),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 14),
            child: Row(children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(s.title.isEmpty ? s.hook : s.title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: RText.headline),
                    const SizedBox(height: 4),
                    Text(
                        [
                          context.tr(s.format.label),
                          VideoScript.clock(s.durationSeconds),
                          context.newsTime(s.createdAt),
                        ].join(' · '),
                        style:
                            RText.footnote.withColor(RColors.textSecondary)),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              const Icon(Icons.chevron_right, color: RColors.textTertiary),
            ]),
          ),
        ),
        if (i < state.scripts.length - 1) const HairlineDivider(),
      ],
    ];
  }
}

/// Lista para escolher as matérias: recentes, salvas ou busca.
class _ArticlePicker extends StatefulWidget {
  const _ArticlePicker({required this.picked, required this.onToggle});
  final Map<String, Article> picked;
  final ValueChanged<Article> onToggle;

  @override
  State<_ArticlePicker> createState() => _ArticlePickerState();
}

class _ArticlePickerState extends State<_ArticlePicker> {
  final _query = TextEditingController();
  Timer? _debounce;
  bool _fromSaved = false;
  List<Article>? _items;
  String? _error;
  int _request = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _query.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final request = ++_request;
    final state = AppScope.read(context);
    final q = _query.text.trim();
    setState(() {
      _items = null;
      _error = null;
    });
    try {
      final List<Article> items;
      if (q.isNotEmpty) {
        items = (await state.repo.search(q, showRumors: state.showRumors))
            .articles;
      } else if (_fromSaved) {
        items = await state.repo.articles(state.savedIds.toList());
      } else {
        items = (await state.repo.feed(
                topics: state.topics, showRumors: state.showRumors))
            .items;
      }
      if (mounted && request == _request) setState(() => _items = items);
    } on RepoException catch (e) {
      if (mounted && request == _request) setState(() => _error = e.message);
    }
  }

  void _typed() {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 300), _load);
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final items = _items;
    final shown = [
      // As escolhidas continuam à vista ao trocar de lista ou buscar.
      if (items != null || _error != null)
        for (final a in widget.picked.values)
          if (!(items ?? const []).any((i) => i.id == a.id)) a,
      ...?items,
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(context.tr('Matérias'), style: RText.headline),
        const SizedBox(height: 10),
        _field(),
        const SizedBox(height: 10),
        if (_query.text.trim().isEmpty)
          Wrap(spacing: 8, runSpacing: 8, children: [
            for (final (saved, label) in const [
              (false, 'Recentes'),
              (true, 'Salvos')
            ])
              RChip(label, active: _fromSaved == saved, onTap: () {
                if (_fromSaved == saved) return;
                _fromSaved = saved;
                _load();
              }),
          ]),
        const SizedBox(height: 6),
        for (final (i, a) in shown.indexed) ...[
          _PickRow(
              article: a,
              picked: widget.picked.containsKey(a.id),
              onTap: () => widget.onToggle(a)),
          if (i < shown.length - 1) const HairlineDivider(indent: 72),
        ],
        if (_error != null)
          EmptyState(
              icon: Icons.wifi_off,
              title: _error!,
              actionLabel: 'Tentar de novo',
              onAction: _load)
        else if (items == null)
          const Padding(
              padding: EdgeInsets.all(28),
              child: Center(child: CupertinoActivityIndicator()))
        else if (shown.isEmpty)
          EmptyState(
            icon: _query.text.trim().isEmpty && _fromSaved
                ? Icons.bookmark_border
                : Icons.search,
            title: _query.text.trim().isEmpty && _fromSaved
                ? 'Nenhuma matéria salva'
                : 'Nenhuma matéria encontrada',
          ),
      ],
    );
  }

  Widget _field() => Container(
        height: 46,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        decoration: BoxDecoration(
          color: RColors.bgCard,
          borderRadius: BorderRadius.circular(RRadius.field),
          border: Border.all(color: RColors.separator),
        ),
        child: Row(children: [
          const Icon(Icons.search, color: RColors.textSecondary, size: 20),
          const SizedBox(width: 8),
          Expanded(
            child: TextField(
              controller: _query,
              cursorColor: RColors.radar,
              style: RText.body,
              textInputAction: TextInputAction.search,
              decoration: InputDecoration.collapsed(
                hintText: context.tr('Buscar matérias'),
                hintStyle: RText.body.withColor(RColors.textSecondary),
              ),
              onChanged: (_) => _typed(),
            ),
          ),
          if (_query.text.isNotEmpty)
            Pressable(
              semanticLabel: context.tr('Limpar busca'),
              onTap: () {
                _query.clear();
                _debounce?.cancel();
                _load();
              },
              child: const Padding(
                padding: EdgeInsets.all(10),
                child:
                    Icon(Icons.cancel, size: 18, color: RColors.textTertiary),
              ),
            ),
        ]),
      );
}

class _PickRow extends StatelessWidget {
  const _PickRow(
      {required this.article, required this.picked, required this.onTap});
  final Article article;
  final bool picked;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => MergeSemantics(
        child: Pressable(
          pressedScale: 0.99,
          selected: picked,
          haptic: true,
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 11),
            child: Row(children: [
              Thumbnail(
                  category: article.category,
                  imageUrls: article.imageUrls,
                  width: 58,
                  height: 58,
                  radius: RRadius.sm),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    NewsHeadline(article,
                        style: RText.subheadlineEmph,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis),
                    const SizedBox(height: 3),
                    Text(context.newsTime(article.publishedAt),
                        style:
                            RText.footnote.withColor(RColors.textSecondary)),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              Icon(picked ? Icons.check_circle : Icons.circle_outlined,
                  size: 26,
                  color: picked ? RColors.radar : RColors.textTertiary),
            ]),
          ),
        ),
      );
}

class _Writing extends StatelessWidget {
  const _Writing();

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 36, horizontal: 12),
        child: Column(children: [
          const BipAvatar(size: 128, mood: BipMood.thinking),
          const SizedBox(height: 22),
          Semantics(
            liveRegion: true,
            child: Text(context.tr('O Bip está escrevendo seu roteiro'),
                textAlign: TextAlign.center, style: RText.title3),
          ),
          const SizedBox(height: 6),
          Text(
              context.tr(
                  'Pode levar até um minuto. Se você sair desta tela, ele fica guardado em Meus roteiros.'),
              textAlign: TextAlign.center,
              style: RText.subheadline.withColor(RColors.textSecondary)),
        ]),
      );
}

class _ProInvite extends StatelessWidget {
  const _ProInvite();

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 28, horizontal: 12),
        child: Column(children: [
          const BipAvatar(size: 128, mood: BipMood.happy),
          const SizedBox(height: 22),
          Text(context.tr('Roteiros fazem parte do NewsHertz Pro'),
              textAlign: TextAlign.center, style: RText.title3),
          const SizedBox(height: 6),
          Text(
              context.tr(
                  'O Bip escreve a fala, sugere as imagens e prepara a legenda do seu vídeo.'),
              textAlign: TextAlign.center,
              style: RText.subheadline.withColor(RColors.textSecondary)),
          const SizedBox(height: 22),
          RButton('Assinar o Pro', onPressed: () => openProCheckout(context)),
        ]),
      );
}
