import 'dart:math' as math;

import 'package:flutter/foundation.dart' show listEquals;

import '../l10n/app_copy.dart';

import 'package:material_ui/material_ui.dart';

import '../data/models.dart';
import '../data/api/http_repository.dart';
import '../state/app_state.dart';
import '../routes.dart';
import '../theme/tokens.dart';
import 'conversation.dart' show SourceStack;
import 'primitives.dart';

class NewsHeadline extends StatelessWidget {
  const NewsHeadline(this.article,
      {super.key, required this.style, this.maxLines, this.overflow});

  final Article article;
  final TextStyle style;
  final int? maxLines;
  final TextOverflow? overflow;

  @override
  Widget build(BuildContext context) {
    final state =
        context.dependOnInheritedWidgetOfExactType<AppScope>()?.notifier;
    final repository = state?.repo;
    final language = state?.language;
    Widget label(String title) =>
        Text(title, style: style, maxLines: maxLines, overflow: overflow);
    if (repository is! HttpRepository ||
        language == null ||
        (language == AppLanguage.portuguese
            ? !article.isInternationalRss
            : !state!.aiConsent)) {
      return label(article.title);
    }
    return FutureBuilder<String?>(
      key: ValueKey((article.id, language)),
      future: repository.translatedHeadline(article, language.code),
      builder: (context, snapshot) => label(snapshot.data ?? article.title),
    );
  }
}

/// "SEGURANÇA · há 12 min" na cor da categoria.
class CategoryMeta extends StatelessWidget {
  const CategoryMeta({super.key, required this.article, this.showTime = true});
  final Article article;
  final bool showTime;

  @override
  Widget build(BuildContext context) {
    final label = context.tr(article.kickerLabel).toUpperCase();
    final text =
        showTime ? '$label · ${context.newsTime(article.publishedAt)}' : label;
    return Row(mainAxisSize: MainAxisSize.min, children: [
      Container(
          width: 6,
          height: 6,
          decoration: BoxDecoration(
              color: article.category.color, shape: BoxShape.circle)),
      const SizedBox(width: 6),
      Flexible(
          child: Text(text,
              style: RText.caption1Emph.withColor(RColors.textSecondary),
              overflow: TextOverflow.ellipsis,
              maxLines: 1)),
    ]);
  }
}

/// Miniatura: a foto da matéria (ou a segunda opção, se a primeira falhar);
/// sem nenhuma, o ícone da categoria.
class Thumbnail extends StatelessWidget {
  const Thumbnail({
    super.key,
    required this.category,
    this.imageUrls = const [],
    this.width = RSize.thumb,
    this.height = RSize.thumb,
    this.radius = RRadius.thumb,
    this.showIcon = false,
    this.hasVideo = false,
  });

  final NewsCategory category;

  /// Fotos na ordem de tentativa (ver [Article.imageUrls]).
  final List<String> imageUrls;
  final double width;
  final double height;
  final double radius;
  final bool showIcon;

  /// Marca de "tem vídeo" no canto da foto.
  final bool hasVideo;

  @override
  Widget build(BuildContext context) {
    // Fotos de veículo chegam com milhares de pixels; decodificar no tamanho da
    // miniatura evita ocupar dezenas de MB de memória por imagem. O dobro do lado
    // maior cobre fotos até 2:1 recortadas com BoxFit.cover sem perder nitidez.
    final decodeWidth =
        (math.max(width, height) * MediaQuery.devicePixelRatioOf(context) * 2)
            .round();
    final photo = ExcludeSemantics(
      child: ClipRRect(
        borderRadius: BorderRadius.circular(radius),
        child: SizedBox(
          width: width,
          height: height,
          child: CoverImage(
            urls: imageUrls,
            cacheWidth: decodeWidth,
            loading: CategoryArt(category: category),
            fallback: CategoryArt(
                category: category, iconSize: math.min(width, height) * 0.4),
          ),
        ),
      ),
    );
    if (!hasVideo) return photo;
    return Stack(children: [
      photo,
      Positioned(
        right: 5,
        bottom: 5,
        child: Semantics(
            label: context.tr('Tem vídeo'), child: const VideoBadge(size: 22)),
      ),
    ]);
  }
}

/// Botão de "play" sobre a foto.
class VideoBadge extends StatelessWidget {
  const VideoBadge({super.key, required this.size});
  final double size;

  @override
  Widget build(BuildContext context) => Container(
        width: size,
        height: size,
        decoration: const BoxDecoration(
            color: Color(0xB309090B), shape: BoxShape.circle),
        child: Icon(Icons.play_arrow_rounded,
            size: size * 0.68, color: Colors.white),
      );
}

/// Foto de capa com plano B: tenta cada endereço de [urls] em ordem e, se
/// nenhum carregar (fora do ar, formato que o celular não lê, foto grande
/// demais para decodificar), fica no [fallback]. Enquanto a foto chega, mostra
/// [loading] por baixo.
class CoverImage extends StatefulWidget {
  const CoverImage({
    super.key,
    required this.urls,
    required this.cacheWidth,
    required this.loading,
    required this.fallback,
  });

  final List<String> urls;
  final int cacheWidth;
  final Widget loading;
  final Widget fallback;

  @override
  State<CoverImage> createState() => _CoverImageState();
}

class _CoverImageState extends State<CoverImage> {
  var _attempt = 0;

  @override
  void didUpdateWidget(CoverImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!listEquals(oldWidget.urls, widget.urls)) _attempt = 0;
  }

  /// O errorBuilder roda no meio do build: a troca de endereço fica para
  /// depois do quadro.
  void _failed(int attempt) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _attempt == attempt) setState(() => _attempt++);
    });
  }

  @override
  Widget build(BuildContext context) {
    if (_attempt >= widget.urls.length) return widget.fallback;
    final attempt = _attempt;
    final url = widget.urls[attempt];
    return Stack(
      fit: StackFit.expand,
      children: [
        widget.loading,
        Image.network(
          url,
          key: ValueKey(url),
          fit: BoxFit.cover,
          cacheWidth: widget.cacheWidth,
          frameBuilder: (context, child, frame, loadedSync) => loadedSync
              ? child
              : AnimatedOpacity(
                  opacity: frame == null ? 0 : 1,
                  duration: const Duration(milliseconds: 250),
                  curve: Curves.easeOut,
                  child: child),
          errorBuilder: (context, error, stack) {
            _failed(attempt);
            return const SizedBox.shrink();
          },
        ),
      ],
    );
  }
}

/// Arte da categoria para matéria sem foto ou cuja foto não carregou: o ícone
/// da categoria sobre um degradê escuro, igual ao topo do leitor.
class CategoryArt extends StatelessWidget {
  const CategoryArt({
    super.key,
    required this.category,
    this.iconSize,
    this.fadeTo = RColors.bgElevated,
  });

  final NewsCategory category;

  /// Sem tamanho, só o degradê: é o fundo enquanto a foto carrega.
  final double? iconSize;
  final Color fadeTo;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            Color.alphaBlend(
                category.color.withValues(alpha: 0.28), category.deep),
            fadeTo,
          ],
        ),
      ),
      child: iconSize == null
          ? const SizedBox.expand()
          : Center(
              child: Icon(category.icon, size: iconSize, color: category.color),
            ),
    );
  }
}

/// Linha de notícia: categoria + tempo, título, fontes e miniatura 72×72.
class NewsRow extends StatelessWidget {
  const NewsRow(
      {super.key,
      required this.article,
      this.showDivider = true,
      this.source = 'feed'});
  final Article article;
  final bool showDivider;
  final String source;

  @override
  Widget build(BuildContext context) {
    return MergeSemantics(
      child: Pressable(
        pressedScale: 0.99,
        onTap: () => Routes.openArticle(article.id, source: source),
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 14),
          decoration: BoxDecoration(
            border: showDivider
                ? const Border(
                    bottom: BorderSide(color: RColors.separator, width: 0.5))
                : null,
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(children: [
                      Flexible(child: CategoryMeta(article: article)),
                      if (article.possibleScoop) ...[
                        const SizedBox(width: 6),
                        const PossibleScoopPill(),
                      ] else if (!article.confirmed) ...[
                        const SizedBox(width: 6),
                        const TintPill('não confirmado', color: RColors.orange),
                      ],
                    ]),
                    const SizedBox(height: 4),
                    NewsHeadline(article,
                        style: RText.headline,
                        maxLines: 3,
                        overflow: TextOverflow.ellipsis),
                    const SizedBox(height: 6),
                    SourcesLine(article: article),
                  ],
                ),
              ),
              const SizedBox(width: 14),
              Thumbnail(
                  category: article.category,
                  imageUrls: article.imageUrls,
                  hasVideo: article.video != null),
            ],
          ),
        ),
      ),
    );
  }
}

/// De onde veio a notícia, no card: os veículos empilhados (logo ou letra)
/// seguidos de "The Verge, Wired +6".
class SourcesLine extends StatelessWidget {
  const SourcesLine({super.key, required this.article});

  final Article article;

  @override
  Widget build(BuildContext context) {
    final label = article.sourcesLabel;
    if (label.isEmpty) return const SizedBox.shrink();
    return Row(
      children: [
        if (article.sources.isNotEmpty) ...[
          SourceStack(sources: article.sources, size: 16),
          const SizedBox(width: RSpace.s),
        ],
        Flexible(
          child: Text(label,
              style: RText.footnote.withColor(RColors.textSecondary),
              maxLines: 1,
              overflow: TextOverflow.ellipsis),
        ),
      ],
    );
  }
}

/// Skeleton do feed com shimmer escuro (bg/card → bg/elevated).
class FeedSkeleton extends StatefulWidget {
  const FeedSkeleton({super.key, this.count = 4});
  final int count;

  @override
  State<FeedSkeleton> createState() => _FeedSkeletonState();
}

class _FeedSkeletonState extends State<FeedSkeleton>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
      vsync: this, duration: const Duration(milliseconds: 900))
    ..repeat(reverse: true);
  late final Animation<double> _pulse = Tween(begin: 0.6, end: 1.0).animate(_c);

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: 'Carregando notícias',
      // Só a opacidade muda; os blocos são montados uma vez.
      child: RepaintBoundary(
        child: FadeTransition(
          opacity: _pulse,
          child: Builder(builder: (context) {
          const color = RColors.bgElevated;
          Widget box(double w, double h) => Container(
                width: w,
                height: h,
                decoration: BoxDecoration(
                    color: color, borderRadius: BorderRadius.circular(6)),
              );
          return Column(
            children: [
              for (var i = 0; i < widget.count; i++)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 14),
                  child: Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            box(110, 12),
                            const SizedBox(height: 8),
                            box(double.infinity, 16),
                            const SizedBox(height: 6),
                            box(180, 16),
                            const SizedBox(height: 8),
                            box(120, 12),
                          ],
                        ),
                      ),
                      const SizedBox(width: 14),
                      Container(
                        width: RSize.thumb,
                        height: RSize.thumb,
                        decoration: BoxDecoration(
                            color: color,
                            borderRadius: BorderRadius.circular(RRadius.thumb)),
                      ),
                    ],
                  ),
                ),
            ],
          );
        }),
        ),
      ),
    );
  }
}
