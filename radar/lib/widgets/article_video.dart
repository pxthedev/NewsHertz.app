import 'package:material_ui/material_ui.dart';

import '../data/models.dart';
import '../l10n/app_copy.dart';
import '../services/platform_services.dart';
import '../theme/tokens.dart';
import 'news.dart' show CategoryArt, CoverImage, VideoBadge;
import 'video_player_native.dart'
    if (dart.library.js_interop) 'video_player_web.dart';

/// Vídeo da matéria. O do YouTube toca aqui mesmo, no player oficial, e só
/// carrega quando a pessoa toca nele; o de player próprio do veículo (g1,
/// Band) abre no site.
class ArticleVideoCard extends StatelessWidget {
  const ArticleVideoCard({
    super.key,
    required this.article,
    required this.video,
    required this.playing,
    required this.onPlay,
    required this.onOpen,
  });

  final Article article;
  final ArticleVideo video;

  /// O player está aberto. Quem guarda é a tela, para o áudio da narração e o
  /// vídeo não tocarem juntos.
  final bool playing;
  final VoidCallback onPlay;
  final ValueChanged<Uri> onOpen;

  @override
  Widget build(BuildContext context) {
    final youtubeId = video.youtubeId;
    final outlet = article.sources.firstOrNull?.name ?? '';
    final credit = youtubeId != null
        ? ['YouTube', if (video.channel.isNotEmpty) video.channel].join(' · ')
        : context.tr('Assistir no site: {name}', {'name': outlet});
    void tap() => youtubeId != null ? onPlay() : onOpen(video.url);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(RRadius.card),
          child: AspectRatio(
            aspectRatio: 16 / 9,
            child: playing && youtubeId != null
                ? _KeepPlaying(
                    child: YouTubePlayer(
                      key: ValueKey(youtubeId),
                      videoId: youtubeId,
                      onOpen: (url) =>
                          PlatformServices.instance.openUrl(url.toString()),
                    ),
                  )
                : Semantics(
                    button: true,
                    label: video.title.isEmpty
                        ? context.tr('Assistir ao vídeo')
                        : '${context.tr('Assistir ao vídeo')}: ${video.title}',
                    excludeSemantics: true,
                    onTap: tap,
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: tap,
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          CoverImage(
                            urls: [
                              if (youtubeId != null)
                                'https://i.ytimg.com/vi/$youtubeId/hqdefault.jpg',
                              ...article.imageUrls,
                            ],
                            cacheWidth: (MediaQuery.sizeOf(context).width *
                                    MediaQuery.devicePixelRatioOf(context))
                                .round(),
                            loading: CategoryArt(category: article.category),
                            fallback: CategoryArt(category: article.category),
                          ),
                          const ColoredBox(color: Color(0x33000000)),
                          const Center(child: VideoBadge(size: 60)),
                        ],
                      ),
                    ),
                  ),
          ),
        ),
        const SizedBox(height: 8),
        if (video.title.isNotEmpty)
          Text(video.title,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: RText.subheadlineEmph),
        Text(credit,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: RText.footnote.withColor(RColors.textSecondary)),
      ],
    );
  }
}

/// Rolar a tela não fecha o vídeo que está tocando.
class _KeepPlaying extends StatefulWidget {
  const _KeepPlaying({required this.child});
  final Widget child;

  @override
  State<_KeepPlaying> createState() => _KeepPlayingState();
}

class _KeepPlayingState extends State<_KeepPlaying>
    with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return widget.child;
  }
}
