import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:radar/data/mock_data.dart';
import 'package:radar/services/story_share.dart';

final _png = Uint8List.fromList(
    [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0, 0, 0, 0]);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final article = buildMockArticles().first;
  const channel = MethodChannel('test/instagram_stories');

  test('panel URLs live next to the public article page', () {
    expect(StoryShare.panelUrl(article, PanelFormat.story).toString(),
        'https://appnewsai.discloud.app/m/${article.id}/story.png');
    expect(StoryShare.panelUrl(article, PanelFormat.og).toString(),
        'https://appnewsai.discloud.app/m/${article.id}/og.png');
    // Modelos no estilo Strava: o de foto é o padrão, sem parâmetro.
    expect(
        StoryShare.panelUrl(article, PanelFormat.story,
                style: StoryStyle.sticker)
            .toString(),
        'https://appnewsai.discloud.app/m/${article.id}/story.png?style=sticker');
    expect(
        StoryShare.panelUrl(article, PanelFormat.og, style: StoryStyle.stats)
            .query,
        isEmpty);
  });

  test('downloads the story panel and rejects anything that is not a PNG',
      () async {
    Uri? asked;
    var body = _png;
    var status = 200;
    final share = StoryShare(
      client: MockClient((request) async {
        asked = request.url;
        return http.Response.bytes(body, status);
      }),
    );
    expect(await share.fetchPanel(article), _png);
    expect(asked!.path, '/m/${article.id}/story.png');
    await share.fetchPanel(article, style: StoryStyle.stats);
    expect(asked!.queryParameters['style'], 'stats');

    body = Uint8List.fromList('<html>erro</html>'.codeUnits);
    expect(await share.fetchPanel(article), isNull);

    body = _png;
    status = 503;
    expect(await share.fetchPanel(article), isNull);
  });

  test('a network failure falls back to null instead of throwing', () async {
    final share = StoryShare(
        client: MockClient((_) async => throw http.ClientException('offline')));
    expect(await share.fetchPanel(article), isNull);
  });

  group('Instagram Stories', () {
    final calls = <MethodCall>[];
    setUp(() {
      calls.clear();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        return true;
      });
    });
    tearDown(() {
      debugDefaultTargetPlatformOverride = null;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
    });

    test('sends the panel, the link and the Facebook App ID to the app',
        () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      final share = StoryShare(channel: channel, facebookAppId: '1234');
      expect(await share.toInstagramStories(_png, article.shareUrl), isTrue);
      expect(calls.single.method, 'shareToStory');
      final args = calls.single.arguments as Map;
      expect(args['appId'], '1234');
      expect(args['backgroundImage'], _png);
      expect(args['contentUrl'], article.shareUrl);
    });

    test('the sticker style goes as a sticker over two background colors',
        () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      final share = StoryShare(channel: channel, facebookAppId: '1234');
      expect(
          await share.toInstagramStories(_png, article.shareUrl, sticker: true),
          isTrue);
      final args = calls.single.arguments as Map;
      expect(args['stickerImage'], _png);
      expect(args.containsKey('backgroundImage'), isFalse);
      expect(args['topColor'], StoryShare.stickerTop);
      expect(args['bottomColor'], StoryShare.stickerBottom);
    });

    test('without an App ID it does not try Instagram (share sheet instead)',
        () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      final share = StoryShare(channel: channel, facebookAppId: '');
      expect(await share.toInstagramStories(_png, article.shareUrl), isFalse);
      expect(calls, isEmpty);
    });

    test('a missing native side counts as "not installed"', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      final share = StoryShare(
          channel: const MethodChannel('test/sem_plugin'),
          facebookAppId: '1234');
      expect(await share.toInstagramStories(_png, article.shareUrl), isFalse);
    });
  });
}
