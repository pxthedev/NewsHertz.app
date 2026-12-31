import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:radar/data/mock_repository.dart';
import 'package:radar/data/models.dart';
import 'package:radar/data/repository.dart';
import 'package:radar/screens/article_screen.dart';
import 'package:radar/services/article_text.dart';
import 'package:radar/state/app_state.dart';

const _english = [
  'First paragraph taken from the publisher page for reading in the app.',
  '## What changes',
  'Second paragraph with more details about the story.',
];

class _Text extends ArticleText {
  @override
  Future<List<String>> fetch(Uri url) async => _english;
}

class _Repo extends MockRepository {
  _Repo() : super(latency: false);
  bool fail = false;
  final asked = <List<String>>[];

  @override
  Future<Article?> article(String id) async {
    final sample = await super.article('nvidia-fabrica');
    return Article.fromJson({
      ...sample!.toJson(),
      'id': id,
      'title': 'Histórias de segurança',
      'summary': ['Resumo em português.'],
      'body': '',
      'sources': [
        {'name': '9to5Mac', 'url': 'https://9to5mac.com/x/'}
      ],
      'sourceCount': 1,
      'original': {'title': 'Security stories', 'synopsis': 'English intro.'},
    });
  }

  @override
  Future<List<String>> translateText(
      String id, List<String> paragraphs, String language) async {
    asked.add(paragraphs);
    if (fail) throw const RepoException('falhou');
    return ['Primeiro parágrafo.', 'O que muda', 'Segundo parágrafo.'];
  }
}

void main() {
  test('o original vai e volta do cache do aparelho', () async {
    final article = (await _Repo().article('rss-x'))!;
    expect(article.isForeign, isTrue);
    final again = Article.fromJson(article.toJson());
    expect(again.original?.title, 'Security stories');
    expect(again.original?.synopsis, 'English intro.');
  });

  Future<(_Repo, AppState)> open(WidgetTester tester) async {
    // Tela alta: tudo visível, sem rolar para baixo dos botões fixos.
    tester.view.physicalSize = const Size(1200, 6000);
    addTearDown(tester.view.reset);
    ArticleText.instance = _Text();
    final repo = _Repo();
    Repo.instance = repo;
    final state = AppState(repo: repo, onboarded: true);
    await tester.pumpWidget(AppScope(
      state: state,
      child: const MaterialApp(
        locale: Locale('pt', 'BR'),
        supportedLocales: [Locale('pt', 'BR')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        home: ArticleScreen(articleId: 'rss-x'),
      ),
    ));
    await tester.pumpAndSettle();
    return (repo, state);
  }

  Future<void> tapText(WidgetTester tester, String text) async {
    await tester.tap(find.text(text).last);
    await tester.pumpAndSettle();
  }

  Future<void> close(WidgetTester tester, AppState state) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 10));
    state.dispose();
  }

  testWidgets('alterna entre a tradução e o original', (tester) async {
    final (repo, state) = await open(tester);
    expect(find.text('Histórias de segurança'), findsOneWidget);
    await tapText(tester, 'Ver original');
    expect(find.text('Security stories'), findsOneWidget);
    expect(find.text('English intro.'), findsOneWidget);
    expect(find.text('Resumo em português.'), findsNothing);
    await tapText(tester, 'Ver traduzida');
    expect(find.text('Resumo em português.'), findsOneWidget);

    // O texto completo abre traduzido, sem a marca de intertítulo na IA.
    await tapText(tester, 'Ler matéria completa');
    expect(find.text('Primeiro parágrafo.'), findsOneWidget);
    expect(find.text('O que muda'), findsOneWidget);
    expect(repo.asked.single[1], 'What changes');
    await tapText(tester, 'Ver original');
    expect(find.text(_english.first), findsOneWidget);
    expect(find.text('Security stories'), findsOneWidget);
    await tapText(tester, 'Ver traduzida');
    expect(find.text('Segundo parágrafo.'), findsOneWidget);
    expect(repo.asked, hasLength(1));
    await close(tester, state);
  });

  testWidgets('se a tradução falha, mostra o original e tenta de novo',
      (tester) async {
    final (repo, state) = await open(tester);
    repo.fail = true;
    await tapText(tester, 'Ler matéria completa');
    expect(find.text(_english.first), findsOneWidget);
    expect(find.text('Tradução indisponível. Exibindo o original.'),
        findsOneWidget);
    repo.fail = false;
    await tapText(tester, 'Ver traduzida');
    expect(find.text('Primeiro parágrafo.'), findsOneWidget);
    await close(tester, state);
  });
}
