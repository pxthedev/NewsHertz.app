import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../data/models.dart';
import '../l10n/app_copy.dart';
import 'package:flutter_tabler_icons/flutter_tabler_icons.dart';

import '../services/article_text.dart';
import '../services/platform_services.dart';
import '../sheets/community_sheet.dart';
import '../sheets/rating_dialog.dart';
import '../state/app_state.dart';
import '../theme/tokens.dart';
import '../widgets/confirm_read_button.dart';
import '../widgets/primitives.dart';
import '../widgets/translation_toggle.dart';

class FullArticleScreen extends StatefulWidget {
  const FullArticleScreen({
    super.key,
    required this.articleId,
    required this.title,
    required this.paragraphs,
    this.openSource,
    this.translated = false,
    this.publisher,
    this.originalTitle,
    this.startInOriginal = false,
    this.translate,
  });

  final String articleId;
  final String title;
  final List<String> paragraphs;
  final Source? openSource;
  final bool translated;

  /// Veículo de onde o texto foi extraído no modo leitura (crédito no fim).
  final ({String name, Uri url})? publisher;

  /// Título no idioma do veículo, para o "Ver original".
  final String? originalTitle;
  final bool startInOriginal;

  /// Traduz [paragraphs] (um por entrada). Null quando não há o que traduzir.
  final Future<List<String>> Function()? translate;

  @override
  State<FullArticleScreen> createState() => _FullArticleScreenState();
}

class _FullArticleScreenState extends State<FullArticleScreen> {
  final _scroll = ScrollController();
  bool _finished = false;
  late bool _showOriginal = widget.startInOriginal;
  List<String>? _translated;
  bool _translating = false;
  bool _translationFailed = false;

  /// Esperando a tradução: a tela ainda não tem o texto que a pessoa vai ler.
  bool get _waiting => _translating && !_showOriginal;

  Future<void> _translate() async {
    final translate = widget.translate;
    if (translate == null || _translating || _translated != null) return;
    setState(() {
      _translating = true;
      _translationFailed = false;
    });
    try {
      final translated = await translate();
      if (mounted) setState(() => _translated = translated);
    } on Object {
      if (mounted) setState(() => _translationFailed = true);
    } finally {
      if (mounted) {
        setState(() => _translating = false);
        WidgetsBinding.instance.addPostFrameCallback((_) => _trackReading());
      }
    }
  }

  void _setOriginal(bool value) {
    setState(() => _showOriginal = value);
    if (!value) _translate();
  }

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_trackReading);
    if (!_showOriginal) _translate();
    WidgetsBinding.instance.addPostFrameCallback((_) => _trackReading());
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  void _trackReading() {
    if (!mounted || !_scroll.hasClients || _waiting) return;
    final position = _scroll.position;
    final extent = position.maxScrollExtent;
    final progress =
        extent <= 0 ? 1.0 : (position.pixels / extent).clamp(0.0, 1.0);
    final state = AppScope.read(context);
    final id = widget.articleId;
    if (progress > (state.readProgress[id] ?? 0)) {
      state.setReadProgress(id, progress);
    }
    if (_finished || position.extentAfter > 40) return;
    _finished = true;
    Future.delayed(const Duration(milliseconds: 600), () {
      if (!mounted || ModalRoute.of(context)?.isCurrent != true) return;
      if (state.shouldAskRating) {
        showRatingDialog(context);
      } else if (state.articlesOpened >= 5 && state.canShowCommunityTeaser) {
        showCommunitySheet(context);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final gutter =
        math.max(RSpace.screen, (MediaQuery.sizeOf(context).width - 680) / 2);
    final translated = _showOriginal ? null : _translated;
    // Sem tradução (falhou ou não se aplica), o texto é o do veículo.
    final inOriginal = widget.translate != null && translated == null;
    final blocks = [
      for (final block in translated ?? widget.paragraphs)
        if (ArticleText.plain(block).trim().isNotEmpty) block
    ];
    final words = blocks
        .map((b) => ArticleText.plain(b).split(RegExp(r'\s+')).length)
        .fold<int>(0, (sum, n) => sum + n);
    final minutes = math.max(1, (words / 220).round());
    final kicker = widget.publisher?.name ?? widget.openSource?.name;
    final firstText = blocks.indexWhere((b) => !ArticleText.isHeading(b));
    return Scaffold(
      appBar: AppBar(
        leadingWidth: 64,
        leading: Center(
          child: CircleButton(
              icon: Icons.chevron_left,
              label: 'Voltar',
              onTap: () => Navigator.of(context).pop()),
        ),
        title: Text(context.tr('Matéria completa'),
            style: RText.footnote.withColor(RColors.textSecondary)),
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(2),
          child: _ReadingProgress(controller: _scroll),
        ),
      ),
      body: SafeArea(
        top: false,
        child: SingleChildScrollView(
          controller: _scroll,
          padding: EdgeInsets.fromLTRB(gutter, 20, gutter, 48),
          child: SelectionArea(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (kicker != null) ...[
                  Text(kicker.toUpperCase(),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: RText.caption2
                          .withColor(RColors.radar)
                          .copyWith(letterSpacing: 1.1)),
                  const SizedBox(height: 10),
                ],
                Semantics(
                  header: true,
                  child: Text(
                      inOriginal && !_waiting
                          ? widget.originalTitle ?? widget.title
                          : widget.title,
                      style: RText.title1),
                ),
                const SizedBox(height: 14),
                Row(children: [
                  const Icon(TablerIcons.clock,
                      size: 16, color: RColors.textSecondary),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                        [
                          context.tr('{n} min de leitura', {'n': minutes}),
                          if (widget.translated || translated != null)
                            context.tr('Traduzido'),
                        ].join('  ·  '),
                        style: RText.footnote.withColor(RColors.textSecondary)),
                  ),
                ]),
                if (widget.translate != null) ...[
                  const SizedBox(height: 10),
                  TranslationToggle(
                      // Se a tradução falhou, o que está na tela é o original.
                      showingOriginal: _showOriginal || _translationFailed,
                      onChanged: _setOriginal),
                  if (_translationFailed && !_showOriginal)
                    Text(
                        context
                            .tr('Tradução indisponível. Exibindo o original.'),
                        style: RText.footnote.withColor(RColors.textSecondary)),
                ],
                const SizedBox(height: 20),
                const Divider(color: RColors.separator, height: 1),
                const SizedBox(height: 24),
                if (_waiting)
                  Semantics(
                    liveRegion: true,
                    child: Row(children: [
                      const SizedBox.square(
                          dimension: 18,
                          child: CircularProgressIndicator(
                              strokeWidth: 2, color: RColors.radar)),
                      const SizedBox(width: 12),
                      Text(context.tr('Traduzindo…'),
                          style: RText.body.withColor(RColors.textSecondary)),
                    ]),
                  )
                else
                  for (final (i, block) in blocks.indexed)
                    _Block(text: block, lead: i == firstText),
                const SizedBox(height: 8),
                if (widget.publisher case final publisher?)
                  _CreditCard(
                    icon: TablerIcons.news,
                    text: context.tr('Texto publicado por {name}.',
                        {'name': publisher.name}),
                    note: context.tr(
                        'Extraído da página do veículo para leitura no app.'),
                    actions: [
                      _CreditLink(
                          label: context.tr('Abrir no site'),
                          onTap: () => PlatformServices.instance
                              .openUrl(publisher.url.toString())),
                    ],
                  ),
                if (widget.openSource case final source?)
                  _CreditCard(
                    icon: TablerIcons.book,
                    text: context.tr(widget.translated
                        ? 'Texto adaptado e traduzido.'
                        : 'Texto adaptado para leitura.'),
                    actions: [
                      _CreditLink(
                          label: source.name,
                          onTap: () =>
                              PlatformServices.instance.openUrl(source.url)),
                      _CreditLink(
                          label: 'CC BY-SA 4.0',
                          onTap: () => PlatformServices.instance.openUrl(
                              'https://creativecommons.org/licenses/by-sa/4.0/')),
                    ],
                  ),
                const SizedBox(height: 24),
                if (!_waiting) ConfirmReadButton(articleId: widget.articleId),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Corpo do texto: 18 pt com entrelinha folgada, em branco suave.
final _bodyStyle = RText.body.copyWith(
    fontSize: 18,
    height: 1.62,
    letterSpacing: -0.1,
    color: const Color(0xFFE5E5EA));

/// Um bloco do texto: intertítulo, citação, primeiro parágrafo ou parágrafo.
class _Block extends StatelessWidget {
  const _Block({required this.text, this.lead = false});
  final String text;
  final bool lead;

  /// Citação: começa com aspas e fecha perto do fim, com ou sem o
  /// "disse fulano" depois (“...”, disse Huang.).
  static bool _isQuote(String text) {
    if (text.length < 40 || !'“"«'.contains(text[0])) return false;
    final close = text.lastIndexOf(RegExp(r'[”"»]'));
    return close > 0 && close >= text.length * 0.6;
  }

  @override
  Widget build(BuildContext context) {
    final plain = ArticleText.plain(text).trim();
    if (ArticleText.isHeading(text)) {
      return Padding(
        padding: const EdgeInsets.only(top: 12, bottom: 12),
        child: Semantics(header: true, child: Text(plain, style: RText.title3)),
      );
    }
    if (_isQuote(plain)) {
      return Padding(
        padding: const EdgeInsets.only(top: 4, bottom: 22),
        child: Container(
          padding: const EdgeInsets.only(left: 16),
          decoration: const BoxDecoration(
              border: Border(left: BorderSide(color: RColors.radar, width: 3))),
          child: Text(plain,
              style: _bodyStyle.copyWith(
                  fontSize: 19,
                  fontStyle: FontStyle.italic,
                  color: RColors.textPrimary)),
        ),
      );
    }
    return Padding(
      padding: const EdgeInsets.only(bottom: 20),
      child: Text(plain,
          style: lead
              ? _bodyStyle.copyWith(
                  fontSize: 20,
                  height: 1.5,
                  fontWeight: FontWeight.w500,
                  color: RColors.textPrimary)
              : _bodyStyle),
    );
  }
}

/// Barra fina em verde sob o título, com o quanto do texto já foi lido.
class _ReadingProgress extends StatelessWidget {
  const _ReadingProgress({required this.controller});
  final ScrollController controller;

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
        animation: controller,
        builder: (context, _) {
          var progress = 0.0;
          if (controller.hasClients &&
              controller.position.hasContentDimensions) {
            final max = controller.position.maxScrollExtent;
            progress = max <= 0
                ? 1
                : (controller.position.pixels / max).clamp(0.0, 1.0);
          }
          return Align(
            alignment: Alignment.centerLeft,
            child: FractionallySizedBox(
              widthFactor: progress,
              child: Container(height: 2, color: RColors.radar),
            ),
          );
        },
      );
}

/// Crédito no fim do texto: de onde ele veio e o link para o original.
class _CreditCard extends StatelessWidget {
  const _CreditCard(
      {required this.icon,
      required this.text,
      this.note,
      this.actions = const []});
  final IconData icon;
  final String text;
  final String? note;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) => Container(
        width: double.infinity,
        margin: const EdgeInsets.only(top: 8),
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 10),
        decoration: BoxDecoration(
          color: RColors.bgCard,
          borderRadius: BorderRadius.circular(RRadius.card),
          border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.only(top: 1),
              child: Icon(icon, size: 20, color: RColors.textSecondary),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(text, style: RText.subheadlineEmph),
                  if (note != null) ...[
                    const SizedBox(height: 2),
                    Text(note!,
                        style: RText.footnote.withColor(RColors.textSecondary)),
                  ],
                  if (actions.isNotEmpty) Wrap(spacing: 16, children: actions),
                ],
              ),
            ),
          ],
        ),
      );
}

class _CreditLink extends StatelessWidget {
  const _CreditLink({required this.label, required this.onTap});
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Semantics(
        link: true,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(8),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              Text(label, style: RText.footnoteEmph.withColor(RColors.radar)),
              const SizedBox(width: 4),
              const Icon(TablerIcons.external_link,
                  size: 14, color: RColors.radar),
            ]),
          ),
        ),
      );
}
