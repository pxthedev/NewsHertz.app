import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:radar/app.dart';
import 'package:radar/data/mock_repository.dart';
import 'package:radar/data/models.dart';
import 'package:radar/data/repository.dart';
import 'package:radar/routes.dart';
import 'package:radar/screens/community_post_screen.dart';
import 'package:radar/screens/community_profile_screen.dart';
import 'package:radar/screens/community_screen.dart';
import 'package:radar/screens/community_search_screen.dart';
import 'package:radar/screens/edit_profile_screen.dart';
import 'package:radar/state/app_state.dart';
import 'package:radar/theme/tokens.dart';
import 'package:radar/widgets/community.dart';
import 'package:radar/widgets/social.dart';

class _Account extends AppState {
  _Account(RadarRepository repo) : super(repo: repo, onboarded: true);
  @override
  bool get isAccount => true;

  /// O @ enviado em cada gravação do perfil.
  final handles = <String?>[];

  @override
  Future<void> updateProfile(
      {required String name,
      required String bio,
      Uint8List? avatar,
      bool removeAvatar = false,
      String? headline,
      String? pronouns,
      String? location,
      String? website,
      ProfileAccent? accent,
      String? handle}) async {
    handles.add(handle);
    if (handle == 'analima') {
      throw const RepoException('Já está em uso.', statusCode: 409);
    }
  }
}

class _FailingSearch extends MockRepository {
  _FailingSearch() : super(latency: false);
  bool failing = true;
  @override
  Future<List<CommunityProfile>> searchCommunityPeople(String query) => failing
      ? throw const RepoException('Sem conexão.')
      : super.searchCommunityPeople(query);
}

class _FailingLikes extends MockRepository {
  _FailingLikes() : super(latency: false);
  @override
  Future<int> setCommunityLike(String id, bool liked) async =>
      throw const RepoException('Não deu para curtir.');
}

Future<AppState> _open(WidgetTester tester, {MockRepository? repo}) async {
  tester.view.physicalSize = const Size(393, 852) * 3;
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  final onError = FlutterError.onError;
  FlutterError.onError = (d) {
    if (!d.toString().contains('overflowed')) onError?.call(d);
  };
  addTearDown(() => FlutterError.onError = onError);
  final r = repo ?? MockRepository(latency: false);
  Repo.instance = r;
  final state = _Account(r);
  await tester.pumpWidget(RadarApp(state: state));
  await tester.pump(const Duration(milliseconds: 100));
  // O banner urgente da demonstração cobriria os botões do topo.
  await tester.pump(const Duration(seconds: 10));
  state.dismissBanner();
  await tester.pump(const Duration(seconds: 1));
  Routes.push(Routes.community);
  await _settle(tester);
  expect(find.byType(CommunityScreen), findsOneWidget);
  return state;
}

Future<void> _settle(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 700));
  await tester.pump(const Duration(milliseconds: 100));
}

Finder _in(Type screen, Finder what) =>
    find.descendant(of: find.byType(screen), matching: what);

void main() {
  testWidgets('a aba Comunidade só carrega quando é aberta', (tester) async {
    tester.view.physicalSize = const Size(320, 640) * 3;
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    // A fonte de teste é mais larga que a do app: ignora só overflow de texto.
    final onError = FlutterError.onError;
    FlutterError.onError = (d) {
      if (!d.toString().contains('overflowed')) onError?.call(d);
    };
    addTearDown(() => FlutterError.onError = onError);
    final r = MockRepository(latency: false);
    Repo.instance = r;
    final state = _Account(r);
    await tester.pumpWidget(RadarApp(state: state));
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.byType(CommunityScreen, skipOffstage: false), findsNothing);
    expect(state.communityJoined, isFalse);

    await tester.tap(find.byIcon(Icons.forum_outlined));
    await _settle(tester);
    expect(find.byType(CommunityScreen), findsOneWidget);
    expect(state.communityJoined, isTrue);
    expect(find.textContaining('Testei o novo modelo'), findsOneWidget);
    // É uma aba: não há para onde voltar.
    expect(_in(CommunityScreen, find.byIcon(Icons.chevron_left)), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('publica, responde, curte e exclui', (tester) async {
    final state = await _open(tester);
    expect(state.canShowCommunityTeaser, isFalse);
    expect(find.textContaining('Testei o novo modelo'), findsOneWidget);
    // Respostas não aparecem soltas no feed.
    expect(find.textContaining('Spoiler'), findsNothing);

    await tester.tap(find.byIcon(Icons.edit_outlined).last);
    await _settle(tester);
    await tester.enterText(find.byType(TextField).last, '  Minha publicação ');
    await tester.pump();
    await tester.tap(find.text('Publicar'));
    await _settle(tester);
    expect(find.byType(CommunityComposeSheet), findsNothing);
    expect(find.text('Minha publicação'), findsOneWidget);

    await tester.tap(find.byType(LikeAction).first);
    await _settle(tester);
    expect(
        tester.widget<LikeAction>(find.byType(LikeAction).first).liked, isTrue);

    await tester.tap(find.text('Minha publicação'));
    await _settle(tester);
    expect(find.byType(CommunityPostScreen), findsOneWidget);
    await tester.enterText(
        _in(CommunityPostScreen, find.byType(TextField)), 'Minha resposta');
    await tester.pump();
    await tester.tap(_in(
        CommunityPostScreen, find.byIcon(Icons.arrow_upward_rounded)));
    await _settle(tester);
    expect(find.text('Minha resposta'), findsOneWidget);
    // Curtida e contagem de respostas valem para todas as telas abertas.
    var root = tester.widget<CommunityPostTile>(
        _in(CommunityPostScreen, find.byType(CommunityPostTile)).first);
    expect(root.post.liked, isTrue);
    expect(root.post.replyCount, 1);

    // Excluir a publicação fecha a conversa e a tira do feed.
    await tester
        .tap(_in(CommunityPostScreen, find.byIcon(Icons.more_horiz)).first);
    await _settle(tester);
    expect(find.text('As respostas também serão excluídas.'), findsOneWidget);
    await tester.tap(find.text('Excluir'));
    await _settle(tester);
    await _settle(tester);
    expect(find.byType(CommunityPostScreen), findsNothing);
    expect(find.text('Minha publicação'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('segue, vê o feed de quem segue e bloqueia', (tester) async {
    await _open(tester);
    await tester.tap(find.text('Seguindo'));
    await _settle(tester);
    expect(find.text('Siga pessoas para ver as publicações delas aqui.'),
        findsOneWidget);
    await tester.tap(find.text('Pra você').last);
    await _settle(tester);

    await tester.tap(find.text('Ana Lima'));
    await _settle(tester);
    expect(find.byType(CommunityProfileScreen), findsOneWidget);
    expect(find.textContaining('41 '), findsOneWidget);
    await tester.tap(find.text('Seguir'));
    await _settle(tester);
    expect(find.textContaining('42 '), findsOneWidget);
    await tester.tap(
        _in(CommunityProfileScreen, find.byIcon(Icons.chevron_left)));
    await _settle(tester);
    await tester.tap(find.text('Seguindo'));
    await _settle(tester);
    expect(find.textContaining('Testei o novo modelo'), findsOneWidget);
    expect(find.textContaining('placa de vídeo'), findsNothing);

    await tester.tap(find.text('Ana Lima'));
    await _settle(tester);
    await tester
        .tap(_in(CommunityProfileScreen, find.byIcon(Icons.more_horiz)).first);
    await _settle(tester);
    expect(find.text('Denunciar publicação'), findsNothing);
    await tester.tap(find.text('Bloquear Ana Lima'));
    await _settle(tester);
    await _settle(tester);
    expect(find.byType(CommunityProfileScreen), findsNothing);
    expect(find.textContaining('Testei o novo modelo'), findsNothing);
    await tester.pump(const Duration(seconds: 4));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('denunciar esconde; curtida recusada volta atrás',
      (tester) async {
    await _open(tester, repo: _FailingLikes());
    await tester.tap(find.byType(LikeAction).first);
    await _settle(tester);
    final like = tester.widget<LikeAction>(find.byType(LikeAction).first);
    expect((like.liked, like.count), (false, 8));
    expect(find.text('Não deu para curtir.'), findsOneWidget);
    await tester.pump(const Duration(seconds: 4));

    await tester.tap(_in(CommunityScreen, find.byIcon(Icons.more_horiz)).first);
    await _settle(tester);
    await tester.tap(find.text('Denunciar publicação'));
    await _settle(tester);
    await tester.tap(find.text('Spam ou propaganda'));
    await _settle(tester);
    expect(find.textContaining('Testei o novo modelo'), findsNothing);
    await tester.pump(const Duration(seconds: 4));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('pesquisa pessoas pelo nome e pelo @', (tester) async {
    await _open(tester);
    expect(_in(CommunityScreen, find.text('@analima')), findsOneWidget);
    await tester.tap(_in(CommunityScreen, find.byIcon(Icons.search)));
    await _settle(tester);
    expect(find.text('Encontre pessoas'), findsOneWidget);

    Future<void> type(String text) async {
      await tester.enterText(
          _in(CommunitySearchScreen, find.byType(TextField)), text);
      await _settle(tester);
    }

    await type('@');
    expect(find.text('Encontre pessoas'), findsOneWidget);
    await type('@caio');
    expect(find.byType(CommunityPersonTile), findsOneWidget);
    expect(find.text('Caio Souza'), findsWidgets);
    await type('zzz');
    expect(find.text('Ninguém encontrado'), findsOneWidget);
    await type('lima');
    expect(find.text('@analima · 41 seguidores'), findsOneWidget);

    // Seguir no perfil aparece no resultado ao voltar.
    await tester.tap(find.byType(CommunityPersonTile));
    await _settle(tester);
    expect(_in(CommunityProfileScreen, find.text('@analima')), findsWidgets);
    await tester.tap(find.text('Seguir'));
    await _settle(tester);
    await tester
        .tap(_in(CommunityProfileScreen, find.byIcon(Icons.chevron_left)));
    await _settle(tester);
    expect(_in(CommunityPersonTile, find.text('Seguindo')), findsOneWidget);
    expect(find.text('@analima · 42 seguidores'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('sem internet, a pesquisa avisa e tenta de novo', (tester) async {
    final repo = _FailingSearch();
    await _open(tester, repo: repo);
    Routes.push(Routes.communitySearch);
    await _settle(tester);
    await tester.enterText(
        _in(CommunitySearchScreen, find.byType(TextField)), 'ana');
    await _settle(tester);
    expect(find.text('Sem conexão.'), findsOneWidget);
    repo.failing = false;
    await tester.tap(find.text('Tentar de novo'));
    await _settle(tester);
    expect(find.byType(CommunityPersonTile), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('troca o @ no perfil e avisa quando já é de alguém',
      (tester) async {
    final state = await _open(tester) as _Account;
    state.userHandle = 'pedro';
    rootNavigatorKey.currentState!.push(MaterialPageRoute<void>(
        builder: (_) => const EditProfileScreen()));
    await _settle(tester);
    final field = find.widgetWithText(TextField, 'pedro');
    await tester.enterText(field, 'P@');
    await tester.pump();
    await tester.tap(find.text('Salvar'));
    await _settle(tester);
    expect(find.textContaining('Use de 3 a 20 letras'), findsOneWidget);
    expect(state.handles, isEmpty);

    // Maiúsculas viram minúsculas e o que não vale nem entra.
    await tester.enterText(find.widgetWithText(TextField, 'p'), '@Ana Lima');
    await tester.pump();
    await tester.tap(find.text('Salvar'));
    await _settle(tester);
    expect(state.handles, ['analima']);
    expect(find.text('Já está em uso.'), findsOneWidget);
    expect(find.byType(EditProfileScreen), findsOneWidget);

    await tester.enterText(find.widgetWithText(TextField, 'analima'), 'pedro');
    await tester.pump();
    await tester.tap(find.text('Salvar'));
    await _settle(tester);
    expect(state.handles, ['analima', null]); // sem mudança, não é enviado
    expect(find.byType(EditProfileScreen), findsNothing);
    await tester.pump(const Duration(seconds: 4));
    await tester.pumpWidget(const SizedBox());
  });

  test('a lista pagina sem repetir e ignora respostas atrasadas', () async {
    CommunityPost post(int id) => CommunityPost(
        id: '$id',
        authorId: 'a',
        author: 'A',
        body: '$id',
        createdAt: DateTime(2026));
    final cursors = <String?>[];
    final posts = CommunityPosts((cursor) async {
      cursors.add(cursor);
      return cursor == null
          ? (items: [post(3), post(2)], nextCursor: '2')
          : (items: [post(2), post(1)], nextCursor: null);
    });
    await posts.refresh();
    await posts.more();
    await posts.more();
    expect(cursors, [null, '2']);
    expect(posts.items.map((p) => p.id), ['3', '2', '1']);
    // Atualizar no meio da próxima página: vale só o topo novo.
    await posts.refresh();
    final late = posts.more();
    final fresh = posts.refresh();
    await Future.wait([late, fresh]);
    expect(posts.items.map((p) => p.id), ['3', '2']);
    posts.dispose();
  });
}
