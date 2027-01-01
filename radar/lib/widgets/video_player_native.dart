import 'package:material_ui/material_ui.dart';
import 'package:webview_flutter/webview_flutter.dart';
import 'package:webview_flutter_android/webview_flutter_android.dart';
import 'package:webview_flutter_wkwebview/webview_flutter_wkwebview.dart';

import '../data/models.dart';

/// Player oficial do YouTube dentro do app (Android e iPhone).
class YouTubePlayer extends StatefulWidget {
  const YouTubePlayer({super.key, required this.videoId, required this.onOpen});

  final String videoId;

  /// Links do player ("Assistir no YouTube") saem do app.
  final ValueChanged<Uri> onOpen;

  @override
  State<YouTubePlayer> createState() => _YouTubePlayerState();
}

class _YouTubePlayerState extends State<YouTubePlayer> {
  /// O YouTube exige saber que página está exibindo o player.
  static final _base = Uri.https(Article.shareHost, '/');

  WebViewController? _controller;

  @override
  void initState() {
    super.initState();
    final platform = WebViewPlatform.instance;
    if (platform == null) return; // testes
    final controller = WebViewController.fromPlatformCreationParams(
      platform is WebKitWebViewPlatform
          ? WebKitWebViewControllerCreationParams(
              allowsInlineMediaPlayback: true,
              mediaTypesRequiringUserAction: const {})
          : const PlatformWebViewControllerCreationParams(),
    )
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setBackgroundColor(Colors.black)
      ..setNavigationDelegate(
          NavigationDelegate(onNavigationRequest: _navigate));
    if (controller.platform case final AndroidWebViewController android) {
      android.setMediaPlaybackRequiresUserGesture(false);
    }
    _controller = controller
      ..loadHtmlString(_html(widget.videoId), baseUrl: _base.toString());
  }

  NavigationDecision _navigate(NavigationRequest request) {
    final uri = Uri.tryParse(request.url);
    if (!request.isMainFrame || uri == null) return NavigationDecision.navigate;
    if (uri.scheme == 'about' || uri.scheme == 'data' || uri == _base) {
      return NavigationDecision.navigate;
    }
    if (uri.scheme == 'https') widget.onOpen(uri);
    return NavigationDecision.prevent;
  }

  static String _html(String id) => '<!DOCTYPE html><html><head>'
      '<meta name="viewport" content="width=device-width,initial-scale=1">'
      '<meta name="referrer" content="strict-origin-when-cross-origin">'
      '<style>html,body{margin:0;height:100%;background:#000;overflow:hidden}'
      'iframe{width:100%;height:100%;border:0;display:block}</style></head>'
      '<body><iframe src="${youtubeEmbedUrl(id)}" '
      'allow="autoplay; encrypted-media; picture-in-picture; fullscreen" '
      'referrerpolicy="strict-origin-when-cross-origin" allowfullscreen>'
      '</iframe></body></html>';

  @override
  void dispose() {
    // Sem isto o som pode continuar depois de sair da tela.
    _controller?.loadHtmlString('');
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final controller = _controller;
    return ColoredBox(
      color: Colors.black,
      child: controller == null ? null : WebViewWidget(controller: controller),
    );
  }
}
