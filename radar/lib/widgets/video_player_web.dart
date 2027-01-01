import 'package:material_ui/material_ui.dart';
import 'package:web/web.dart' as web;

import '../data/models.dart';

/// Player oficial do YouTube no PWA.
class YouTubePlayer extends StatelessWidget {
  const YouTubePlayer({super.key, required this.videoId, required this.onOpen});

  final String videoId;
  final ValueChanged<Uri> onOpen;

  @override
  Widget build(BuildContext context) => HtmlElementView.fromTagName(
        tagName: 'iframe',
        onElementCreated: (element) {
          (element as web.HTMLIFrameElement)
            ..style.border = '0'
            ..style.width = '100%'
            ..style.height = '100%'
            ..style.background = '#000'
            ..title = 'YouTube'
            ..allow = 'autoplay; encrypted-media; picture-in-picture; fullscreen'
            ..allowFullscreen = true
            ..referrerPolicy = 'strict-origin-when-cross-origin'
            ..src = youtubeEmbedUrl(videoId);
        },
      );
}
