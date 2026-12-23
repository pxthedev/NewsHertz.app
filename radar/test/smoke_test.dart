import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:radar/services/article_text.dart';
import 'package:radar/app.dart';
import 'package:radar/data/mock_repository.dart';
import 'package:radar/data/models.dart';
import 'package:radar/data/repository.dart';
import 'package:radar/routes.dart';
import 'package:radar/l10n/app_copy.dart';
import 'package:radar/state/app_state.dart';
import 'package:radar/widgets/article_comments.dart';
import 'package:radar/widgets/floating_bip.dart';

/// Abre o app já depois do onboarding e passa pelas telas que carregam dados do repositório.
void main() {
  testWidgets('home, matéria, tópico e busca carregam do repositório',
      (tester) async {
    tester.view.physicalSize = const Size(1179, 2556); // iPhone 15 Pro
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);

    // A fonte de teste (Ahem) é bem mais larga que a SF Pro: ignora só avisos de overflow.
    final onError = FlutterError.onError;
    FlutterError.onError = (d) {
      if (!d.toString().contains('overflowed')) onError?.call(d);
    };
    addTearDown(() => FlutterError.onError = onError);

    final repo = _TranslationRepository();
    Repo.instance = repo;
    final state = _AuthenticatedState(repo);
    await state.refreshRemote();

    await tester.pumpWidget(RadarApp(state: state));
    await tester.pump(const Duration(milliseconds: 100));

    // Home: destaque e contador vindos de home().
    expect(
        find.textContaining('confirma nova fábrica da Nvidia'), findsWidgets);
    expect(find.text('14 furos desde ontem à noite'), findsOneWidget);
    expect(find.text('#ransomware'), findsOneWidget);
    // Explorar mora na tela Agora; "Ver tudo" abre a página completa.
    expect(find.text('Explorar', skipOffstage: false), findsOneWidget);
    unawaited(Routes.push(Routes.explore));
    await tester.pumpAndSettle();
    expect(find.text('Em alta agora'), findsOneWidget);
    expect(find.text('Comunidade'), findsNothing);
    await tester.tap(find.byIcon(Icons.chevron_left).last);
    await tester.pumpAndSettle();

    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1440, 900);
    await tester.pump();
    final hero = find.textContaining('confirma nova fábrica da Nvidia').first;
    final trending = find.text('#ransomware');
    expect(tester.getTopLeft(trending).dx,
        greaterThan(tester.getTopRight(hero).dx));

    tester.view.physicalSize = const Size(1440, 1500);
    await tester.pump();
    unawaited(Routes.openArticle('nvidia-fabrica'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Confirmado por', skipOffstage: false),
        findsOneWidget);

    final synopsis = find.text('Sinopse');
    final fullArticle = find.text('Matéria completa');
    expect(synopsis, findsOneWidget);
    expect(fullArticle, findsNothing);
    final readButton = find.text('Ler matéria completa');
    await tester.ensureVisible(readButton);
    await tester.tap(readButton);
    await tester.pumpAndSettle();
    expect(fullArticle, findsOneWidget);
    final article = repo.byId('nvidia-fabrica')!;
    expect(find.text(article.title), findsOneWidget);
    expect(find.text(article.body.split('\n\n').first.trim()), findsOneWidget);
    expect(synopsis, findsNothing);
    expect(find.text('Fontes'), findsNothing);
    await tester.tap(find.byIcon(Icons.chevron_left).last);
    await tester.pumpAndSettle();
    expect(find.textContaining(article.summary.first), findsOneWidget);
    expect(find.textContaining('Ouvir '), findsNothing);
    expect(find.text('Fontes'), findsOneWidget);
    state.setLanguage(AppLanguage.english);
    await tester.pumpAndSettle();
    // Sem a permissão de IA a matéria fica no idioma original.
    expect(find.text('Synopsis'), findsOneWidget);
    expect(find.text('Translated synopsis.'), findsNothing);
    state.setAiConsent(true);
    await tester.pumpAndSettle();
    expect(find.text('Translated synopsis.'), findsOneWidget);
    expect(find.text('Sources'), findsOneWidget);
    final readTranslated = find.text('Read full article');
    await tester.ensureVisible(readTranslated);
    await tester.tap(readTranslated);
    await tester.pumpAndSettle();
    expect(find.text('Translated title'), findsOneWidget);
    expect(find.text('Translated full story.'), findsOneWidget);
    expect(find.text('Full article'), findsOneWidget);
    await tester.tap(find.byIcon(Icons.chevron_left).last);
    await tester.pumpAndSettle();
    state.setLanguage(AppLanguage.portuguese);
    await tester.pumpAndSettle();

    // Bip flutuante: um toque abre a conversa sobre a matéria aberta, e o
    // atalho manda a pergunta junto com o id dela.
    expect(find.byType(FloatingBip), findsOneWidget);
    await tester.tap(find.byType(FloatingBip));
    await tester.pumpAndSettle();
    expect(find.text('Pergunte qualquer coisa sobre esta matéria.'),
        findsOneWidget);
    await tester.tap(find.text('Resume pra mim'));
    await tester.pumpAndSettle();
    expect(repo.bipArticle, 'nvidia-fabrica');
    expect(repo.bipFirst, startsWith('Sobre a matéria "'));
    expect(find.textContaining('Pelo que eu li:'), findsOneWidget);
    Navigator.of(tester.element(find.byType(BipArticleChat))).pop();
    await tester.pumpAndSettle();

    unawaited(Routes.openTopic(NewsCategory.ia));
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pump();
    expect(find.text('Inteligência Artificial', skipOffstage: false),
        findsOneWidget);
    expect(find.text('312', skipOffstage: false), findsOneWidget);

    unawaited(Routes.openSearch('nvidia'));
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pump();
    expect(find.text('Nvidia', skipOffstage: false), findsWidgets);

    // Sem texto guardado: o app busca o texto na página do veículo ao abrir
    // a matéria e o botão leva ao leitor do app (nunca ao site).
    ArticleText.instance = _FakeArticleText();
    unawaited(Routes.openArticle('rss-preview'));
    await tester.pumpAndSettle();
    expect(find.text('Ler matéria completa'), findsOneWidget);
    await tester.tap(find.text('Ler matéria completa'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Primeiro parágrafo extraído'), findsOneWidget);
    expect(find.textContaining('Texto publicado por'), findsOneWidget);
    Navigator.of(tester.element(find.textContaining('Texto publicado por')))
        .pop();
    await tester.pumpAndSettle();
    expect(find.text('Fontes'), findsOneWidget);

    // Desmonta pra cancelar timers (polling de notícias novas, toasts).
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 10));
    state.dispose();
  });

  testWidgets('leitor publica comentário no formulário da matéria',
      (tester) async {
    final repo = MockRepository(latency: false);
    final state = _AuthenticatedState(repo);
    await tester.pumpWidget(AppScope(
      state: state,
      child: const MaterialApp(
        locale: Locale('pt', 'BR'),
        supportedLocales: [Locale('pt', 'BR')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        home: Scaffold(
          body: SingleChildScrollView(
            child: ArticleComments(articleId: 'nvidia-fabrica'),
          ),
        ),
      ),
    ));
    await tester.pumpAndSettle();
    // Os botões do redesign são ícones: enviar (seta) e curtir (coração). O nome de cada
    // ação fica no rótulo de acessibilidade, que é o que o leitor de tela anuncia.
    final semantics = tester.ensureSemantics();
    await tester.enterText(find.byType(TextField), 'Boa análise!');
    await tester.pump();
    await tester.tap(find.bySemanticsLabel('Publicar comentário'));
    await tester.pumpAndSettle();
    expect(find.text('Boa análise!'), findsOneWidget);
    final page = await repo.articleComments('nvidia-fabrica');
    expect(page.items.single.body, 'Boa análise!');
    await tester.tap(find.bySemanticsLabel('Curtir · 0'));
    await tester.pumpAndSettle();
    expect(find.bySemanticsLabel('Descurtir · 1'), findsOneWidget);
    await tester.tap(find.bySemanticsLabel('Descurtir · 1'));
    await tester.pumpAndSettle();
    expect(find.bySemanticsLabel('Curtir · 0'), findsOneWidget);
    await tester.tap(find.text('Responder'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, 'Também concordo.');
    await tester.pump();
    final publishReply = find.bySemanticsLabel('Publicar resposta');
    await tester.ensureVisible(publishReply);
    await tester.tap(publishReply);
    await tester.pumpAndSettle();
    expect(find.text('Também concordo.'), findsOneWidget);
    final replies = await repo.articleComments('nvidia-fabrica',
        parentId: page.items.single.id);
    expect(replies.items.single.body, 'Também concordo.');
    semantics.dispose();
    await tester.pumpWidget(const SizedBox());
    state.dispose();
  });
}

void unawaited(Future<void> f) {}

class _AuthenticatedState extends AppState {
  _AuthenticatedState(RadarRepository repo)
      : super(repo: repo, onboarded: true);
  @override
  bool get isAccount => true;
}

class _FakeArticleText extends ArticleText {
  @override
  Future<List<String>> fetch(Uri url) async => const [
        'Primeiro parágrafo extraído da página do veículo para leitura.',
        'Segundo parágrafo com mais detalhes da matéria publicada.',
        'Terceiro parágrafo que fecha o texto da matéria.',
      ];
}

class _TranslationRepository extends MockRepository {
  _TranslationRepository() : super(latency: false);
  String? bipArticle;
  String? bipFirst;

  @override
  Future<BipChatReply> bipChat(List<BipChatMessage> messages,
      {required String language,
      Set<NewsCategory> topics = const {},
      String? articleId}) {
    bipArticle = articleId;
    bipFirst = messages.first.text;
    return super.bipChat(messages,
        language: language, topics: topics, articleId: articleId);
  }
  @override
  Future<Article?> article(String id) async {
    if (id != 'rss-preview') return super.article(id);
    final sample = await super.article('nvidia-fabrica');
    return Article.fromJson({...sample!.toJson(), 'id': id, 'body': ''});
  }

  @override
  Future<ArticleTranslation> translateArticle(
          String id, String language) async =>
      const ArticleTranslation(
          'Translated title', 'Translated synopsis.', 'Translated full story.');
}
