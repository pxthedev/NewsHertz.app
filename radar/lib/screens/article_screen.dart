import 'dart:math' as math;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:material_ui/material_ui.dart';

import '../data/models.dart';
import '../data/repository.dart';
import '../services/platform_services.dart';
import '../sheets/share_sheet.dart';
import '../state/app_state.dart';
import '../theme/tokens.dart';
import '../utils/format.dart';
import '../widgets/primitives.dart';
import '../widgets/news.dart' show CategoryArt, CoverImage;
import '../l10n/app_copy.dart';
import '../widgets/article_comments.dart';
import '../widgets/article_debate_card.dart';
import '../widgets/conversation.dart' show SourceAvatar;
import 'full_article_screen.dart';
import '../services/article_text.dart';
import '../widgets/hidden_article_reader.dart';
import '../widgets/translation_toggle.dart';
import '../widgets/confirm_read_button.dart';
import '../sheets/ai_consent_sheet.dart';
import '../widgets/floating_bip.dart';
import '../widgets/article_audio_player.dart';
import '../widgets/article_video.dart';

/// 06 · Matéria
class ArticleScreen extends StatefulWidget {
  const ArticleScreen({super.key, required this.articleId});
  final String articleId;

  @override
  State<ArticleScreen> createState() => _ArticleScreenState();
}

class _ArticleScreenState extends State<ArticleScreen> {
  AppLanguage? _translationLanguage;
  Future<ArticleTranslation>? _translation;
  Article? _article;
  bool _fetching = false;
  bool _listening = false;
  bool _watching = false;

  /// Título e resumo no idioma do veículo, em vez da tradução.
  bool _showOriginal = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    AppScope.read(context).registerArticleOpened();
    _article = Repo.instance.byId(widget.articleId);
    if (_article == null || _article!.body.trim().isEmpty) _fetch();
  }

  /// Abriu por deep link, push ou widget: a matéria ainda não está em memória.
  Future<void> _fetch() async {
    setState(() {
      _fetching = true;
      _error = null;
    });
    try {
      final a = await Repo.instance.article(widget.articleId);
      if (mounted && a != null) {
        setState(() {
          if (a.body != _article?.body) _translationLanguage = null;
          _article = a;
        });
      }
    } on RepoException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _fetching = false);
    }
  }

  void _toggleSave(Article a) {
    final state = AppScope.read(context);
    final saved = state.toggleSave(a.id);
    if (saved) {
      state.showToast('Salvo pra ler depois',
          actionLabel: 'Desfazer', onAction: () => state.toggleSave(a.id));
    } else {
      state.showToast('Removido dos salvos',
          actionLabel: 'Desfazer', onAction: () => state.toggleSave(a.id));
    }
  }

  /// Modo leitura: o texto da matéria é buscado na página do veículo, no
  /// próprio aparelho, assim que a matéria abre. Primeiro por HTTP; se o site
  /// bloquear, por uma WebView invisível. A página do veículo nunca é aberta.
  List<String>? _publisherText;
  Uri? _hiddenReaderUrl;
  String? _textFor;

  Future<void> _loadPublisherText(Uri url) async {
    if (kIsWeb) return;
    setState(() {
      _publisherText = null;
      _textFor = url.toString();
    });
    var paragraphs = const <String>[];
    try {
      paragraphs = await ArticleText.instance.fetch(url);
    } on Exception {
      paragraphs = const [];
    }
    if (!mounted || _textFor != url.toString()) return;
    if (paragraphs.isNotEmpty) {
      setState(() {
        _publisherText = paragraphs;
      });
    } else {
      // O resultado chega por _onHiddenReader.
      setState(() => _hiddenReaderUrl = url);
    }
  }

  void _onHiddenReader(Uri url, List<String> paragraphs) {
    if (!mounted || _textFor != url.toString()) return;
    setState(() {
      _publisherText = paragraphs;
      _hiddenReaderUrl = null;
    });
  }

  /// Tradução do texto do veículo; guardada para reabrir sem esperar.
  Future<List<String>>? _textTranslation;
  String? _textTranslationLanguage;

  Future<List<String>> _translateText(
      Article article, List<String> blocks, String language) {
    if (_textTranslationLanguage != language) _textTranslation = null;
    _textTranslationLanguage = language;
    return _textTranslation ??= () async {
      try {
        final translated = await Repo.instance.translateText(
            article.id, blocks.map(ArticleText.plain).toList(), language);
        return [
          for (final (i, text) in translated.indexed)
            ArticleText.isHeading(blocks[i])
                ? '${ArticleText.headingMark}$text'
                : text
        ];
      } on Object {
        _textTranslation = null; // "Tentar de novo" pede outra vez.
        rethrow;
      }
    }();
  }

  void _openPublisherText(Article article, String title,
      ({String name, Uri url}) publisher) {
    final paragraphs = _publisherText;
    if (paragraphs == null || paragraphs.isEmpty) return;
    final state = AppScope.read(context);
    final language = state.language;
    // O texto desses veículos é em inglês. Para outro idioma que não o
    // português, a tradução depende da permissão de IA.
    final translate = article.isForeign &&
        language != AppLanguage.english &&
        (language == AppLanguage.portuguese || state.aiConsent);
    Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => FullArticleScreen(
        articleId: article.id,
        title: title,
        paragraphs: paragraphs,
        publisher: publisher,
        originalTitle: article.original?.title,
        startInOriginal: _showOriginal,
        translate: translate
            ? () => _translateText(article, paragraphs, language.code)
            : null,
      ),
    ));
  }

  Future<void> _openReadingLink(Uri url) async {
    try {
      if (await PlatformServices.instance.openUrl(url.toString())) return;
    } on Exception {
      // O navegador do dispositivo pode estar indisponível.
    }
    if (mounted) {
      AppScope.read(context).showToast('Não foi possível abrir a página.');
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final article = _article;
    final top = MediaQuery.paddingOf(context).top;
    final bottom = MediaQuery.paddingOf(context).bottom;

    if (article == null && _fetching) {
      return const Scaffold(body: Center(child: CupertinoActivityIndicator()));
    }
    if (article == null) {
      return Scaffold(
        body: SafeArea(
          child: Column(
            children: [
              Align(
                alignment: Alignment.centerLeft,
                child: Padding(
                  padding: const EdgeInsets.only(left: 14),
                  child: CircleButton(
                    icon: Icons.chevron_left,
                    label: 'Voltar',
                    onTap: () => Navigator.of(context).pop(),
                  ),
                ),
              ),
              Expanded(
                child: Center(
                  child: _error != null
                      ? EmptyState(
                          icon: Icons.wifi_off,
                          title: _error!,
                          message: 'Confira a conexão e tente de novo.',
                          actionLabel: 'Tentar de novo',
                          onAction: _fetch,
                        )
                      : const EmptyState(
                          icon: Icons.article_outlined,
                          title: 'Essa matéria saiu do ar',
                          message:
                              'Volte pro feed pra ver as últimas notícias.',
                        ),
                ),
              ),
            ],
          ),
        ),
      );
    }

    final language = state.language;
    // Tradução para o idioma escolhido pelo leitor só com a permissão de IA;
    // sem ela, a matéria aparece no idioma original.
    final shouldTranslate = language != AppLanguage.portuguese
        ? state.aiConsent
        : article.isInternationalRss;
    if (shouldTranslate && _translationLanguage != language) {
      _translationLanguage = language;
      _translation = state.repo.translateArticle(article.id, language.code);
    } else if (!shouldTranslate) {
      _translationLanguage = null;
      _translation = null;
    }
    return FutureBuilder<ArticleTranslation>(
      key: ValueKey(language),
      future: _translation,
      builder: (context, result) => _reader(
          context,
          state,
          article,
          result.data,
          result.connectionState == ConnectionState.waiting,
          result.hasError,
          top,
          bottom),
    );
  }

  Widget _reader(
      BuildContext context,
      AppState state,
      Article article,
      ArticleTranslation? translation,
      bool translating,
      bool translationFailed,
      double top,
      double bottom) {
    final saved = state.isSaved(article.id);
    final paragraphs = (translation?.body ?? article.body)
        .split(RegExp(r'\r?\n\s*\r?\n'))
        .map((paragraph) => paragraph.trim())
        .where((paragraph) => paragraph.isNotEmpty)
        .toList();
    final title = translation?.title ?? article.title;
    final original = _showOriginal ? article.original : null;
    final synopsis = original != null
        ? _synopsis([original.synopsis], const [])
        : _synopsis(
            translation == null ? article.summary : [translation.synopsis],
            paragraphs);
    final openSource = article.sources
        .where(
            (source) => Uri.tryParse(source.url)?.host == 'diff.wikimedia.org')
        .firstOrNull;
    final publisher = article.id.startsWith('rss-') &&
            article.confirmed &&
            article.sources.length == 1
        ? article.sources.single
        : null;
    // Primeiro link válido da matéria, para ler a página do veículo no app.
    final readOn = article.sources
        .map((source) => (source.name, Uri.tryParse(source.url)))
        .where((pair) =>
            pair.$2 != null &&
            (pair.$2!.scheme == 'https' || pair.$2!.scheme == 'http') &&
            pair.$2!.host.isNotEmpty &&
            pair.$2!.userInfo.isEmpty)
        .map((pair) => (name: pair.$1, url: pair.$2!))
        .firstOrNull;
    final gutter = math.max(
      RSpace.screen,
      (MediaQuery.sizeOf(context).width - 744) / 2,
    );

    return Scaffold(
      body: Stack(
        children: [
          CustomScrollView(
            physics: const BouncingScrollPhysics(),
            slivers: [
              // A foto vai até as bordas e se dissolve no fundo.
              SliverToBoxAdapter(
                child: _HeroImage(
                  article: article,
                  height: top + 300,
                  gutter: gutter,
                ),
              ),
              SliverPadding(
                padding: EdgeInsets.symmetric(horizontal: gutter),
                sliver: SliverList.list(
                  children: [
                    if (_listening) ...[
                      ArticleAudioPlayer(
                        key: ValueKey('audio-${article.id}'),
                        article: article,
                        // A narração é da matéria inteira: o corpo, ou o texto
                        // que o app leu no site do veículo.
                        fullText: () => paragraphs.join(' ').length >= 400
                            ? paragraphs
                            : [
                                for (final block
                                    in _publisherText ?? const <String>[])
                                  ArticleText.plain(block)
                              ],
                        onClose: () => setState(() => _listening = false),
                      ),
                      const SizedBox(height: 12),
                    ],
                    Semantics(
                        header: true,
                        child: Text(original?.title ?? title,
                            style: RText.largeTitle)),
                    const SizedBox(height: 12),
                    if (publisher != null)
                      _MetaLine(
                        icon: Icons.article_outlined,
                        color: RColors.radar,
                        text: context.tr(
                            'Publicado por {name}', {'name': publisher.name}),
                      )
                    else if (article.confirmed && !article.possibleScoop)
                      _MetaLine(
                        icon: Icons.check_circle,
                        color: RColors.radar,
                        text: context.tr(
                            'Confirmado por {n} fontes · detectado às {time}', {
                          'n': article.sourceCount,
                          'time': hhmm(article.detectedAt)
                        }),
                      )
                    else
                      _MetaLine(
                        icon: Icons.warning_amber_rounded,
                        color: RColors.orange,
                        text: context.tr(
                            'Rumor não confirmado · {n} fonte(s) até agora',
                            {'n': article.sourceCount}),
                      ),
                    if (article.original != null) ...[
                      const SizedBox(height: 10),
                      TranslationToggle(
                        showingOriginal: _showOriginal,
                        onChanged: (value) =>
                            setState(() => _showOriginal = value),
                      ),
                    ],
                    if (article.video case final video?) ...[
                      const SizedBox(height: 20),
                      ArticleVideoCard(
                        article: article,
                        video: video,
                        playing: _watching,
                        // Vídeo e narração não tocam juntos.
                        onPlay: () => setState(() {
                          _watching = true;
                          _listening = false;
                        }),
                        onOpen: _openReadingLink,
                      ),
                    ],
                    if (article.firstInBrazil &&
                        article.leadMinutes != null) ...[
                      const SizedBox(height: 20),
                      _LeadCard(minutes: article.leadMinutes!),
                    ],
                    if (synopsis.isNotEmpty) ...[
                      SizedBox(
                          height: article.firstInBrazil &&
                                  article.leadMinutes != null
                              ? 10
                              : 20),
                      _SynopsisCard(text: synopsis),
                    ],
                    if (translating || translationFailed) ...[
                      const SizedBox(height: 10),
                      Text(
                          context.tr(translating
                              ? 'Traduzindo…'
                              : 'Tradução indisponível. Exibindo o original.'),
                          style:
                              RText.footnote.withColor(RColors.textSecondary)),
                      if (translationFailed)
                        RButton('Tentar de novo',
                            kind: RButtonKind.text,
                            onPressed: () =>
                                setState(() => _translationLanguage = null)),
                    ],
                    if (paragraphs.isNotEmpty) ...[
                      const SizedBox(height: 16),
                      RButton(
                        'Ler matéria completa',
                        icon: Icons.arrow_forward,
                        onPressed: () => Navigator.of(context).push(
                          MaterialPageRoute<void>(
                            builder: (_) => FullArticleScreen(
                              articleId: article.id,
                              title: translation?.title ?? article.title,
                              paragraphs: paragraphs,
                              openSource: openSource,
                              translated: translation != null,
                            ),
                          ),
                        ),
                      ),
                    ],
                    if (paragraphs.isEmpty && _fetching) ...[
                      const SizedBox(height: 12),
                      Text(context.tr('Carregando o texto…'),
                          style:
                              RText.footnote.withColor(RColors.textSecondary)),
                    ] else if (paragraphs.isEmpty && readOn != null) ...[
                      // Sem texto guardado: o aparelho busca o texto na página do
                      // veículo e mostra no leitor do app (modo leitura).
                      if (_textFor != readOn.url.toString() && !kIsWeb)
                        _StartOnce(() => _loadPublisherText(readOn.url)),
                      const SizedBox(height: 16),
                      // O navegador não deixa o PWA ler a página de outro site:
                      // ela abre por cima do app.
                      if (kIsWeb)
                        RButton(
                          'Ler matéria completa',
                          icon: Icons.arrow_forward,
                          onPressed: () => _openReadingLink(readOn.url),
                        )
                      else if (_publisherText == null ||
                          _publisherText!.isNotEmpty)
                        RButton(
                          context.tr(_publisherText == null
                              ? 'Carregando o texto…'
                              : 'Ler matéria completa'),
                          icon: Icons.arrow_forward,
                          onPressed: _publisherText == null
                              ? null
                              : () =>
                                  _openPublisherText(article, title, readOn),
                        )
                      else ...[
                        Text(
                            context.tr(article.video != null
                                ? 'Esta matéria é em vídeo e não tem texto para leitura no app.'
                                : 'Esta matéria não tem texto para leitura no app (por exemplo, é um vídeo).'),
                            style: RText.footnote
                                .withColor(RColors.textSecondary)),
                        RButton('Tentar de novo',
                            kind: RButtonKind.text,
                            onPressed: () => _loadPublisherText(readOn.url)),
                      ],
                      if (_hiddenReaderUrl case final hidden?)
                        HiddenArticleReader(
                          key: ValueKey(hidden),
                          url: hidden,
                          onResult: (p) => _onHiddenReader(hidden, p),
                        ),
                    ],
                    const SizedBox(height: 10),
                    ConfirmReadButton(
                        articleId: article.id, kind: RButtonKind.secondary),
                    if (article.sources.isNotEmpty) ...[
                      const SizedBox(height: RSpace.xl + RSpace.s),
                      _SourcesCard(article: article, onOpen: _openReadingLink),
                    ],
                    // Rumor não vai a debate: o servidor também recusa.
                    if (article.confirmed)
                      ArticleDebateCard(
                          key: ValueKey('debate-${article.id}'),
                          article: article),
                    const SizedBox(height: RSpace.xl + RSpace.l),
                    ArticleComments(
                        key: ValueKey(article.id), articleId: article.id),
                    // Espaço para o Bip flutuante não cobrir o fim da página.
                    SizedBox(height: 96 + bottom),
                  ],
                ),
              ),
            ],
          ),
          // Os botões ficam sempre à mão, por cima da foto e do texto.
          Positioned(
            top: top + 2,
            left: gutter,
            right: gutter,
            child: Row(
              children: [
                Transform.translate(
                  offset: const Offset(-2, 0),
                  child: CircleButton(
                    icon: Icons.chevron_left,
                    label: 'Voltar',
                    onTap: () => Navigator.of(context).pop(),
                  ),
                ),
                const Spacer(),
                CircleButton(
                  icon: Icons.headphones,
                  iconColor:
                      _listening ? RColors.radar : RColors.textPrimary,
                  label: _listening ? 'Fechar áudio' : 'Ouvir',
                  onTap: () async {
                    if (_listening) {
                      setState(() => _listening = false);
                    } else if (await ensureAiConsent(context) &&
                        mounted) {
                      setState(() {
                        _listening = true;
                        _watching = false;
                      });
                    }
                  },
                ),
                CircleButton(
                  icon: saved ? Icons.bookmark : Icons.bookmark_border,
                  iconColor:
                      saved ? RColors.radar : RColors.textPrimary,
                  label: saved ? 'Remover dos salvos' : 'Salvar',
                  onTap: () => _toggleSave(article),
                ),
                CircleButton(
                  icon: Icons.ios_share,
                  label: 'Compartilhar',
                  onTap: () => showShareSheet(context, article),
                ),
              ],
            ),
          ),
          Positioned(
            right: 16,
            bottom: 16 + bottom,
            child: FloatingBip(
              key: ValueKey('bip-${article.id}'),
              article: article,
              title: translation?.title,
            ),
          ),
        ],
      ),
    );
  }
}

// O backend gera a sinopse como um resumo de 2–3 frases (até ~480 caracteres).
const _synopsisMaxLength = 480;

String _synopsis(List<String> summary, List<String> paragraphs) {
  final excerpt = [...summary, ...paragraphs]
      .map((point) => point.replaceAll(RegExp(r'\s+'), ' ').trim())
      .where((text) => text.isNotEmpty)
      .firstOrNull;
  if (excerpt == null || excerpt.runes.length <= _synopsisMaxLength) {
    return excerpt ?? '';
  }
  final prefix =
      String.fromCharCodes(excerpt.runes.take(_synopsisMaxLength - 1));
  final word = prefix.lastIndexOf(' ');
  return '${word > prefix.length ~/ 2 ? prefix.substring(0, word) : prefix}…';
}

class _HeroImage extends StatelessWidget {
  const _HeroImage(
      {required this.article, required this.height, required this.gutter});
  final Article article;
  final double height;
  final double gutter;

  @override
  Widget build(BuildContext context) {
    final c = article.category;
    return SizedBox(
      height: height,
      child: Stack(
        fit: StackFit.expand,
        children: [
          Semantics(
            image: true,
            label: 'Ilustração de ${c.label}',
            // A foto, a segunda opção se ela falhar e, sem nenhuma, o ícone.
            child: CoverImage(
              urls: article.imageUrls,
              // Decodifica na largura da tela, não no tamanho original da foto.
              cacheWidth: (MediaQuery.sizeOf(context).width *
                      MediaQuery.devicePixelRatioOf(context))
                  .round(),
              loading: CategoryArt(category: c, fadeTo: RColors.bgBase),
              fallback: CategoryArt(
                  category: c, iconSize: 72, fadeTo: RColors.bgBase),
            ),
          ),
          const DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                stops: [0, 0.3, 0.55, 1],
                colors: [
                  Color(0x6609090B),
                  Color(0x0009090B),
                  Color(0x3309090B),
                  RColors.bgBase,
                ],
              ),
            ),
          ),
          Positioned(
            left: gutter,
            right: gutter,
            bottom: 12,
            child: Wrap(
              spacing: 8,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  decoration: BoxDecoration(
                    color: RColors.bgElevated,
                    borderRadius: BorderRadius.circular(RRadius.pill),
                  ),
                  child: Text(context.tr(article.kickerLabel),
                      style: RText.caption1Emph),
                ),
                if (article.firstInBrazil) const FirstBadge(),
                if (article.possibleScoop) const PossibleScoopPill(),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Quanto tempo antes da imprensa brasileira o leitor ficou sabendo.
class _LeadCard extends StatelessWidget {
  const _LeadCard({required this.minutes});
  final int minutes;

  @override
  Widget build(BuildContext context) => Semantics(
        label: context
            .tr('Você soube {n} min antes da imprensa BR', {'n': minutes}),
        excludeSemantics: true,
        child: RCard(
          padding: const EdgeInsets.fromLTRB(18, 12, 18, 12),
          child: Row(children: [
            Text('$minutes', style: RText.bigNumber.withColor(RColors.radar)),
            const SizedBox(width: 6),
            Text('min', style: RText.headline.withColor(RColors.textSecondary)),
            const SizedBox(width: 16),
            Expanded(
              child: Text(context.tr('Você soube antes da imprensa BR'),
                  style: RText.subheadline.withColor(RColors.textSecondary)),
            ),
          ]),
        ),
      );
}

class _MetaLine extends StatelessWidget {
  const _MetaLine(
      {required this.icon,
      required this.color,
      required this.text});
  final IconData icon;
  final Color color;
  final String text;

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
            padding: const EdgeInsets.only(top: 1),
            child: Icon(icon, size: 16, color: color)),
        const SizedBox(width: 6),
        Expanded(
          child: Text(
            text,
            style: RText.footnote.withColor(RColors.textSecondary),
          ),
        ),
      ],
    );
  }
}

class _SynopsisCard extends StatelessWidget {
  const _SynopsisCard({required this.text});
  final String text;

  @override
  Widget build(BuildContext context) {
    return RCard(
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Semantics(
            header: true,
            child: Text(context.tr('Sinopse'),
                style: RText.footnote.withColor(RColors.textSecondary)),
          ),
          const SizedBox(height: 6),
          Text(text, style: RText.body.copyWith(height: 1.5)),
        ],
      ),
    );
  }
}

/// De onde veio a notícia: um veículo por linha (logo ou letra, nome e site),
/// com a contagem total no título. Com muitas fontes, mostra as três
/// primeiras e "Ver todas"; as que não vieram na lista ficam como "+N" no fim.
class _SourcesCard extends StatefulWidget {
  const _SourcesCard({required this.article, required this.onOpen});

  final Article article;
  final ValueChanged<Uri> onOpen;

  @override
  State<_SourcesCard> createState() => _SourcesCardState();
}

class _SourcesCardState extends State<_SourcesCard> {
  static const _collapsed = 3;
  static const _avatar = 36.0;
  static const _indent = RSpace.l + _avatar + RSpace.m;
  bool _all = false;

  /// Só abre links http(s) sem usuário/senha embutidos.
  static Uri? _link(Source source) {
    final url = Uri.tryParse(source.url);
    if (url == null ||
        !(url.scheme == 'https' || url.scheme == 'http') ||
        url.host.isEmpty ||
        url.userInfo.isNotEmpty) {
      return null;
    }
    return url;
  }

  @override
  Widget build(BuildContext context) {
    final article = widget.article;
    final sources = article.sources;
    final total = math.max(article.sourceCount, sources.length);
    // Uma linha a mais que o limite não vale um "Ver todas".
    final folds = !_all && sources.length > _collapsed + 1;
    final shown = folds ? sources.take(_collapsed).toList() : sources;
    final rest = total - shown.length;
    return RCard(
      padding: EdgeInsets.zero,
      child: AnimatedSize(
        duration: const Duration(milliseconds: 260),
        curve: Curves.easeOutCubic,
        alignment: Alignment.topCenter,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(
                  RSpace.l, RSpace.l, RSpace.l, RSpace.xs),
              child: Row(
                children: [
                  Semantics(
                    header: true,
                    child: Text(context.tr(total == 1 ? 'Fonte' : 'Fontes'),
                        style: RText.headline),
                  ),
                  const SizedBox(width: RSpace.s),
                  if (total > 1)
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: RSpace.s, vertical: 2),
                      decoration: BoxDecoration(
                        color: RColors.bgElevated,
                        borderRadius: BorderRadius.circular(RRadius.pill),
                      ),
                      child: Text('$total',
                          style: RText.caption1Emph
                              .withColor(RColors.textSecondary)),
                    ),
                  const Spacer(),
                  if (article.confirmed && total > 1)
                    const TintPill('Confirmada', icon: Icons.check_rounded)
                  else if (!article.confirmed)
                    const TintPill('Não confirmada',
                        icon: Icons.warning_amber_rounded,
                        color: RColors.orange),
                ],
              ),
            ),
            for (var i = 0; i < shown.length; i++) ...[
              if (i > 0) const HairlineDivider(indent: _indent),
              _SourceRow(
                source: shown[i],
                link: _link(shown[i]),
                avatar: _avatar,
                onOpen: widget.onOpen,
              ),
            ],
            if (rest > 0) ...[
              const HairlineDivider(indent: _indent),
              _MoreSources(
                count: rest,
                size: _avatar,
                onTap: folds ? () => setState(() => _all = true) : null,
              ),
            ],
            const SizedBox(height: RSpace.xs),
          ],
        ),
      ),
    );
  }
}

/// Última linha do card: "+9 · Ver todas as fontes" (abre a lista) ou
/// "+6 · Mais 6 fontes" (as que o backend só contou).
class _MoreSources extends StatelessWidget {
  const _MoreSources({required this.count, required this.size, this.onTap});

  final int count;
  final double size;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final label = onTap == null
        ? context.tr('Mais {n} fontes', {'n': count})
        : context.tr('Ver todas as fontes');
    final row = ConstrainedBox(
      constraints: const BoxConstraints(minHeight: RSize.button + 8),
      child: Padding(
        padding: const EdgeInsets.symmetric(
            horizontal: RSpace.l, vertical: RSpace.m),
        child: Row(
          children: [
            Container(
              width: size,
              height: size,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: RColors.bgElevated,
                borderRadius: BorderRadius.circular(size * 0.28),
              ),
              child: Text('+$count',
                  style: RText.footnoteEmph.withColor(RColors.textSecondary)),
            ),
            const SizedBox(width: RSpace.m),
            Expanded(
              child: Text(label,
                  style: onTap == null
                      ? RText.subheadline.withColor(RColors.textSecondary)
                      : RText.subheadlineEmph.withColor(RColors.radar)),
            ),
            if (onTap != null)
              const Icon(Icons.keyboard_arrow_down_rounded,
                  size: 22, color: RColors.radar),
          ],
        ),
      ),
    );
    if (onTap == null) {
      return Semantics(label: label, excludeSemantics: true, child: row);
    }
    return Pressable(
      onTap: onTap,
      pressedScale: 0.98,
      semanticLabel: label,
      child: ExcludeSemantics(child: row),
    );
  }
}

class _SourceRow extends StatelessWidget {
  const _SourceRow({
    required this.source,
    required this.link,
    required this.avatar,
    required this.onOpen,
  });

  final Source source;
  final Uri? link;
  final double avatar;
  final ValueChanged<Uri> onOpen;

  @override
  Widget build(BuildContext context) {
    final url = link;
    final host = url?.host.replaceFirst(RegExp(r'^www\.'), '');
    final row = ConstrainedBox(
      constraints: const BoxConstraints(minHeight: RSize.button + 8),
      child: Padding(
        padding: const EdgeInsets.symmetric(
            horizontal: RSpace.l, vertical: RSpace.m),
        child: Row(
          children: [
            SourceAvatar(source: source, size: avatar),
            const SizedBox(width: RSpace.m),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(source.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: RText.subheadlineEmph),
                  if (host != null && host.isNotEmpty)
                    Text(host,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: RText.footnote.withColor(RColors.textSecondary)),
                ],
              ),
            ),
            if (url != null) ...[
              const SizedBox(width: RSpace.s),
              const Icon(Icons.north_east_rounded,
                  size: 18, color: RColors.textTertiary),
            ],
          ],
        ),
      ),
    );
    if (url == null) {
      return Semantics(label: source.name, excludeSemantics: true, child: row);
    }
    return Pressable(
      onTap: () => onOpen(url),
      pressedScale: 0.98,
      semanticLabel: context.tr('Abrir {name}', {'name': source.name}),
      child: ExcludeSemantics(child: row),
    );
  }
}

/// Dispara [action] uma vez, depois do quadro atual (não pode ser no build).
class _StartOnce extends StatefulWidget {
  const _StartOnce(this.action);
  final VoidCallback action;

  @override
  State<_StartOnce> createState() => _StartOnceState();
}

class _StartOnceState extends State<_StartOnce> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) widget.action();
    });
  }

  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}
