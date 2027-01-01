import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:radar/data/mock_repository.dart';
import 'package:radar/data/models.dart';
import 'package:radar/state/app_state.dart';
import 'package:radar/widgets/article_video.dart';
import 'package:radar/widgets/news.dart';

import 'data_test.dart' show goArticle;

const _youtube = {
  'provider': 'youtube',
  'id': 'uA8JlZrGUe4',
  'url': 'https://www.youtube.com/watch?v=uA8JlZrGUe4',
  'title': 'Lei dos chips',
  'channel': 'CNN Brasil',
};
const _link = {
  'provider': 'link',
  'url': 'https://globoplay.globo.com/v/15364543/',
  'title': 'Proteja seu celular',
};

Article _article(Map<String, dynamic>? video) =>
    Article.fromJson({...goArticle, if (video != null) 'video': video});

void main() {
  test('lê e guarda o vídeo da matéria', () {
    final article = Article.fromJson(_article(_youtube).toJson());
    expect(article.video!.youtubeId, 'uA8JlZrGUe4');
    expect(article.video!.channel, 'CNN Brasil');
    expect(Article.fromJson(_article(_link).toJson()).video!.youtubeId, isNull);
    expect(_article(null).video, isNull);
    // Identificador ou endereço inválido nunca chega ao player.
    expect(_article({..._youtube, 'id': '"><script>'}).video, isNull);
    expect(_article({..._link, 'url': 'javascript:alert(1)'}).video, isNull);
  });

  Future<void> pump(WidgetTester tester, Widget child) =>
      tester.pumpWidget(AppScope(
        state: AppState(repo: MockRepository()),
        child: MaterialApp(
          locale: const Locale('pt', 'BR'),
          supportedLocales: const [Locale('pt', 'BR')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          home: Scaffold(body: ListView(children: [child])),
        ),
      ));

  testWidgets('vídeo do YouTube só carrega depois do toque', (tester) async {
    final article = _article(_youtube);
    var playing = false;
    Uri? opened;
    await pump(
      tester,
      StatefulBuilder(
        builder: (context, setState) => ArticleVideoCard(
          article: article,
          video: article.video!,
          playing: playing,
          onPlay: () => setState(() => playing = true),
          onOpen: (url) => opened = url,
        ),
      ),
    );
    expect(find.text('Lei dos chips'), findsOneWidget);
    expect(find.text('YouTube · CNN Brasil'), findsOneWidget);
    expect(find.byKey(const ValueKey('uA8JlZrGUe4')), findsNothing);

    await tester.tap(find.byType(VideoBadge));
    await tester.pump();
    expect(find.byKey(const ValueKey('uA8JlZrGUe4')), findsOneWidget);
    expect(opened, isNull);
  });

  testWidgets('vídeo de player próprio abre no site do veículo',
      (tester) async {
    final article = _article(_link);
    Uri? opened;
    await pump(
      tester,
      ArticleVideoCard(
        article: article,
        video: article.video!,
        playing: false,
        onPlay: () => fail('não toca no app'),
        onOpen: (url) => opened = url,
      ),
    );
    expect(find.text('Assistir no site: Reuters'), findsOneWidget);
    await tester.tap(find.byType(VideoBadge));
    expect(opened, Uri.parse('https://globoplay.globo.com/v/15364543/'));
  });

  testWidgets('a lista marca a notícia que tem vídeo', (tester) async {
    await pump(tester, NewsRow(article: _article(_youtube)));
    expect(find.byType(VideoBadge), findsOneWidget);
    await pump(tester, NewsRow(article: _article(null)));
    expect(find.byType(VideoBadge), findsNothing);
  });
}
