import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:radar/app.dart';
import 'package:radar/data/mock_data.dart';
import 'package:radar/data/mock_repository.dart';
import 'package:radar/data/models.dart';
import 'package:radar/data/repository.dart';
import 'package:radar/routes.dart';
import 'package:radar/screens/article_debate_screen.dart';
import 'package:radar/screens/article_screen.dart';
import 'package:radar/screens/briefing_screen.dart';
import 'package:radar/screens/community_post_screen.dart';
import 'package:radar/screens/community_profile_screen.dart';
import 'package:radar/screens/community_screen.dart';
import 'package:radar/sheets/share_sheet.dart';
import 'package:radar/state/app_state.dart';
import 'package:radar/widgets/article_debate_card.dart';
import 'package:radar/widgets/community.dart';

class _Account extends AppState {
  _Account(RadarRepository repo) : super(repo: repo, onboarded: true);
  @override
  bool get isAccount => true;
}

AlertItem _alert(String id, String type, Map<String, Object?> extra) =>
    AlertItem.fromJson({
      'id': id,
      'type': type,
      'title': 'Aviso $id',
      'subtitle': 'Detalhe',
      'at': DateTime.now().toUtc().toIso8601String(),
      'read': false,
      ...extra,
    });

class _Repo extends MockRepository {
  _Repo() : super(latency: false);
  final read = <String>[];
  String? missing;

  @override
  Future<List<AlertItem>> alerts() async => [
        _alert('like-3', 'community_like',
            {'postId': '3', 'userId': 'mock-caio'}),
        _alert('community-9', 'community_follow', {'userId': 'mock-caio'}),
        _alert('d1', 'digest', {}),
      ];

  @override
  Future<void> markAlertsRead(List<String> ids) async => read.addAll(ids);

  @override
  Future<CommunityPost> communityPost(String id) => id == missing
      ? throw const RepoException('Não encontrado.', statusCode: 404)
      : super.communityPost(id);
}

Future<void> _settle(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 700));
  await tester.pump(const Duration(milliseconds: 100));
}

Future<(_Repo, AppState)> _open(WidgetTester tester) async {
  tester.view.physicalSize = const Size(393, 852) * 3;
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  // A fonte de teste é mais larga que a do app: ignora só overflow de texto.
  final onError = FlutterError.onError;
  FlutterError.onError = (d) {
    if (!d.toString().contains('overflowed')) onError?.call(d);
  };
  addTearDown(() => FlutterError.onError = onError);
  final repo = _Repo();
  Repo.instance = repo;
  final state = _Account(repo);
  await tester.pumpWidget(RadarApp(state: state));
  // O banner urgente da demonstração cobriria os botões do topo.
  await tester.pump(const Duration(seconds: 10));
  state.dismissBanner();
  await tester.pump(const Duration(seconds: 1));
  return (repo, state);
}

void main() {
  testWidgets('o aviso abre a publicação, o perfil ou o briefing',
      (tester) async {
    final (repo, _) = await _open(tester);
    Routes.openAlerts();
    await _settle(tester);

    for (final (title, screen) in [
      ('Aviso like-3', CommunityPostScreen),
      ('Aviso community-9', CommunityProfileScreen),
      ('Aviso d1', BriefingScreen),
    ]) {
      await tester.tap(find.text(title));
      await _settle(tester);
      expect(find.byType(screen), findsOneWidget, reason: title);
      if (screen == CommunityPostScreen) {
        expect(find.textContaining('Testei o novo modelo'), findsOneWidget);
        expect(find.textContaining('Spoiler'), findsOneWidget);
      }
      rootNavigatorKey.currentState!.pop();
      await _settle(tester);
    }
    expect(repo.read, ['like-3', 'community-9', 'd1']);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('publicação apagada depois do aviso', (tester) async {
    final (repo, _) = await _open(tester);
    repo.missing = '99';
    Routes.openPostId('99');
    await _settle(tester);
    expect(find.text('Publicação indisponível'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('compartilha a notícia como post na Comunidade', (tester) async {
    final (repo, _) = await _open(tester);
    final article = repo.byId('nvidia-fabrica')!;
    Routes.openArticle(article.id);
    await _settle(tester);
    await tester.tap(find.bySemanticsLabel('Compartilhar').last);
    await _settle(tester);
    await tester.ensureVisible(find.text('Compartilhar como post'));
    await _settle(tester);
    await tester.tap(find.text('Compartilhar como post'));
    await _settle(tester);
    await _settle(tester);

    // A folha de compartilhar sai e a publicação abre com a matéria anexada.
    expect(find.byType(ShareSheet), findsNothing);
    expect(find.byType(CommunityScreen), findsOneWidget);
    final sheet = find.byType(CommunityComposeSheet);
    expect(sheet, findsOneWidget);
    expect(
        find.descendant(of: sheet, matching: find.text(article.title)),
        findsOneWidget);

    await tester.enterText(find.byType(TextField).last, 'Olha essa notícia');
    await tester.pump();
    await tester.tap(
        find.descendant(of: sheet, matching: find.text('Publicar')));
    await _settle(tester);
    expect(sheet, findsNothing);
    expect(find.text('Olha essa notícia'), findsOneWidget);
    final feed = await repo.communityFeed();
    expect(feed.items.first.article?.id, article.id);

    // Voltar leva de novo para a notícia.
    rootNavigatorKey.currentState!.pop();
    await _settle(tester);
    expect(find.byType(ArticleScreen), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('rumor não oferece compartilhar como post', (tester) async {
    final rumor = buildMockArticles().firstWhere((a) => !a.confirmed);
    final (_, _) = await _open(tester);
    showShareSheet(rootNavigatorKey.currentContext!, rumor);
    await _settle(tester);
    expect(find.text('Compartilhar imagem'), findsOneWidget);
    expect(find.text('Compartilhar como post'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('debate a matéria e o cartão abre a notícia', (tester) async {
    final (repo, _) = await _open(tester);
    final article = repo.byId('nvidia-fabrica')!;
    Routes.openArticle(article.id);
    await _settle(tester);
    await tester.dragUntilVisible(find.text('Debater na Comunidade'),
        find.byType(CustomScrollView).last, const Offset(0, -250));
    await _settle(tester);
    expect(find.text('Seja a primeira pessoa a publicar'), findsOneWidget);
    await tester.ensureVisible(find.byType(ArticleDebateCard));
    await _settle(tester);
    await tester.tap(find.text('Debater na Comunidade'));
    await _settle(tester);
    expect(find.byType(ArticleDebateScreen), findsOneWidget);

    await tester.tap(find.text('Publicar sobre a matéria'));
    await _settle(tester);
    await tester.enterText(find.byType(TextField).last, 'Isso muda tudo');
    await tester.pump();
    await tester.tap(find.text('Publicar'));
    await _settle(tester);
    expect(find.byType(CommunityComposeSheet), findsNothing);
    expect(find.text('Isso muda tudo'), findsOneWidget);
    // Só o cartão do topo: ele não se repete em cada publicação.
    expect(find.byType(CommunityArticleCard), findsOneWidget);

    rootNavigatorKey.currentState!.pop();
    await _settle(tester);
    expect(find.text('1 publicação sobre esta matéria'), findsOneWidget);

    // No feed, a publicação leva o cartão e ele abre a matéria.
    Routes.push(Routes.community);
    await _settle(tester);
    await tester.tap(find.byType(CommunityArticleCard));
    await _settle(tester);
    expect(find.byType(ArticleScreen), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  test('links das notificações', () {
    RouteSettings? open(String link) => Routes.fromUri(Uri.parse(link));
    expect(open('radar://comunidade/publicacao/12')!.arguments, '12');
    expect(open('radar://comunidade/publicacao/12')!.name, Routes.communityPost);
    expect(open('radar://comunidade/perfil/ab-1')!.name, Routes.person);
    expect(open('radar://briefing')!.name, Routes.briefing);
    expect(open('radar://comunidade/publicacao/x'), isNull);
    expect(open('radar://comunidade/perfil/a%2Fb'), isNull);

    expect('${Routes.fromLaunch({'materia': 'abc'})}',
        'radar://materia/abc?source=push');
    expect(
        Routes.fromUri(
                Routes.fromLaunch({'abrir': 'comunidade/publicacao/7'})!)!
            .arguments,
        '7');
    expect(Routes.fromLaunch({'code': 'x'}), isNull);
  });

  test('preferência dos avisos: ligada quando o servidor não manda', () {
    final prefs = UserPrefs.fromJson({'alertLevel': 'balanced'});
    expect(prefs.communityAlerts, isTrue);
    expect(prefs.toJson()['communityAlerts'], isTrue);
    expect(
        UserPrefs.fromJson(
                {'alertLevel': 'balanced', 'communityAlerts': false})
            .communityAlerts,
        isFalse);
  });
}
