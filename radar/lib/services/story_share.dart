import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;

import '../data/models.dart';

/// Formatos do painel da matéria gerado pelo backend (SharePanelController).
enum PanelFormat {
  /// 1080×1920, para os Stories.
  story('story.png'),

  /// 1200×630, o mesmo do og:image dos links.
  og('og.png');

  const PanelFormat(this.file);
  final String file;
}

/// Modelos dos Stories, como os do Strava: o leitor desliza entre eles.
enum StoryStyle {
  /// Capa em tela cheia com o título e os números por cima.
  photo('photo', 'Foto'),

  /// Sem foto: os números grandes são o desenho.
  stats('stats', 'Números'),

  /// PNG transparente que vai como sticker sobre a foto ou a câmera do leitor.
  sticker('sticker', 'Sticker');

  const StoryStyle(this.param, this.label);
  final String param;
  final String label;
}

/// Painel visual da matéria e envio para os Stories do Instagram.
class StoryShare {
  StoryShare({http.Client? client, MethodChannel? channel, String? facebookAppId})
      : _client = client,
        _channel = channel ?? const MethodChannel(channelName),
        _appId = facebookAppId ?? _envAppId;

  static final instance = StoryShare();

  static const channelName = 'app.radar.radar/instagram_stories';

  /// App ID do Facebook (Meta exige no compartilhamento para os Stories).
  /// Vem do build: --dart-define=FACEBOOK_APP_ID=...
  static const _envAppId = String.fromEnvironment('FACEBOOK_APP_ID');

  final http.Client? _client;
  final MethodChannel _channel;
  final String _appId;

  static Uri panelUrl(Article article, PanelFormat format,
          {StoryStyle style = StoryStyle.photo}) =>
      Uri.https(
          Article.shareHost,
          '/m/${article.id}/${format.file}',
          format == PanelFormat.story && style != StoryStyle.photo
              ? {'style': style.param}
              : null);

  /// Baixa o PNG do painel. null se o servidor não responder com um PNG.
  Future<Uint8List?> fetchPanel(Article article,
      {PanelFormat format = PanelFormat.story,
      StoryStyle style = StoryStyle.photo}) async {
    final client = _client ?? http.Client();
    try {
      final response = await client
          .get(panelUrl(article, format, style: style), headers: {'Accept': 'image/png'})
          .timeout(const Duration(seconds: 10));
      final bytes = response.bodyBytes;
      if (response.statusCode != 200 || !isPng(bytes)) return null;
      return bytes;
    } on Object catch (e) {
      debugPrint('[share] painel indisponível: $e');
      return null;
    } finally {
      if (_client == null) client.close();
    }
  }

  static bool isPng(Uint8List bytes) =>
      bytes.length > 8 &&
      bytes[0] == 0x89 &&
      bytes[1] == 0x50 &&
      bytes[2] == 0x4E &&
      bytes[3] == 0x47;

  /// Cores do fundo quando vai só o sticker (o leitor troca pela foto dele).
  static const stickerTop = '#0D1400';
  static const stickerBottom = '#1F5F2B';

  /// Abre o editor de Stories do Instagram com [png] de fundo e o link da
  /// matéria (o Instagram mostra o link como atribuição quando o App ID é
  /// aprovado; o leitor também pode colar com o sticker de link).
  /// Com [sticker], o PNG vai como sticker móvel sobre um fundo de cor, como
  /// no Strava: o leitor põe a foto ou a câmera dele por baixo.
  /// false quando não dá (sem Instagram, sem App ID, web, desktop).
  Future<bool> toInstagramStories(Uint8List png, String link,
      {bool sticker = false}) async {
    if (kIsWeb || _appId.isEmpty) return false;
    if (defaultTargetPlatform != TargetPlatform.iOS &&
        defaultTargetPlatform != TargetPlatform.android) {
      return false;
    }
    try {
      final opened = await _channel.invokeMethod<bool>('shareToStory', {
        'appId': _appId,
        if (sticker) ...{
          'stickerImage': png,
          'topColor': stickerTop,
          'bottomColor': stickerBottom,
        } else
          'backgroundImage': png,
        'contentUrl': link,
      });
      return opened ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException catch (e) {
      debugPrint('[share] Instagram Stories: ${e.message}');
      return false;
    }
  }
}
