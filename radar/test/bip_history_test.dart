import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:radar/app.dart';
import 'package:radar/data/bip_history.dart';
import 'package:radar/data/credential_vault.dart';
import 'package:radar/data/local_store.dart';
import 'package:radar/data/mock_repository.dart';
import 'package:radar/data/models.dart';
import 'package:radar/data/repository.dart';
import 'package:radar/screens/bip_history_screen.dart';
import 'package:radar/screens/bip_screen.dart';
import 'package:radar/state/app_state.dart';
import 'package:radar/widgets/bip.dart';
import 'package:radar/widgets/bip_chat.dart';
import 'package:radar/widgets/system.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Vault implements CredentialVault {
  String? value;
  @override
  Future<String?> read() async => value;
  @override
  Future<void> write(String? v) async => value = v;
}

class _Account extends AppState {
  _Account(RadarRepository repo, {super.store})
      : super(repo: repo, onboarded: true) {
    aiConsentChoice = true;
  }
  @override
  bool get isAccount => true;
}

class _Repo extends MockRepository {
  _Repo() : super(latency: false);
  final sent = <List<BipChatMessage>>[];
  final articleIds = <String?>[];
  Completer<BipChatReply>? hold;
  @override
  Future<BipChatReply> bipChat(List<BipChatMessage> messages,
      {required String language,
      Set<NewsCategory> topics = const {},
      String? articleId}) async {
    sent.add(messages);
    articleIds.add(articleId);
    if (hold case final hold?) return hold.future;
    return BipChatReply('Resposta ${sent.length}', const []);
  }
}

BipConversation _conversation(String question, {String? articleId}) =>
    BipConversation(
        articleId: articleId,
        articleTitle: articleId == null ? null : 'Título da matéria',
        exchanges: [
          BipExchange(question)
            ..answer(BipMood.neutral, 'Resposta de $question', translate: false)
        ]);

Future<LocalStore> _store() => LocalStore.open(vault: _Vault());

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('conversas voltam depois de reabrir o app e somem ao sair da conta',
      () async {
    final repo = _Repo();
    final article = (await repo.feed()).items.first;
    final store = await _store();
    final state = _Account(repo, store: store);
    final c = _conversation('Oi');
    c.exchanges
      ..add(BipExchange('O que tá rolando agora?', fromAsk: true)
        ..answer(BipMood.happy, 'Separei as {n} mais quentes dos seus tópicos:',
            values: {'n': 1}, articles: [article]))
      ..add(BipExchange('sem resposta ainda'));
    state.saveBip(c, start: true);
    await Future<void>.delayed(Duration.zero);

    final again = _Account(repo, store: store)..restore();
    final restored = again.bipHistory.single;
    expect(restored.id, c.id);
    // A pergunta que ficou sem resposta não é guardada.
    expect(restored.exchanges, hasLength(2));
    expect(restored.exchanges.last.values, {'n': 1});
    expect(restored.exchanges.last.mood, BipMood.happy);
    expect(restored.exchanges.last.articles.single.id, article.id);
    expect(restored.exchanges.last.articles.single.body, isEmpty);

    await again.reloadIdentity(refresh: false);
    expect(again.bipHistory, isEmpty);
    expect(store.bipHistory(), isEmpty);
    state.dispose();
    again.dispose();
  });

  test('guarda no máximo 30 conversas, a mais recente primeiro', () {
    final state = _Account(_Repo());
    for (var i = 0; i < 35; i++) {
      state.saveBip(_conversation('$i'), start: true);
    }
    expect(state.bipHistory, hasLength(AppState.maxBipConversations));
    expect(state.bipHistory.first.exchanges.single.question, '34');
    state.dispose();
  });

  test('resposta atrasada não traz de volta uma conversa apagada', () async {
    final repo = _Repo()..hold = Completer();
    final state = _Account(repo);
    final c = _conversation('Oi');
    state.saveBip(c, start: true);
    final exchange = BipExchange('Demora?');
    c.exchanges.add(exchange);
    final answer =
        answerWithBip(state, c, exchange, const [BipChatMessage('Demora?')]);
    state.deleteBip(c);
    repo.hold!.complete(const BipChatReply('Cheguei', []));
    await answer;
    expect(exchange.text, 'Cheguei');
    expect(state.bipHistory, isEmpty);
    state.dispose();
  });

  testWidgets('a pergunta seguinte leva os títulos que o Bip mostrou',
      (tester) async {
    final article = (await _Repo().feed()).items.first;
    final c = BipConversation(exchanges: [
      BipExchange('Novidades?')
        ..answer(BipMood.happy, 'Olha só:',
            articles: [article], translate: false)
    ]);
    late List<BipChatMessage> sent;
    await tester.pumpWidget(Builder(builder: (context) {
      sent = bipMessages(context, c, 'Resume a primeira');
      return const SizedBox();
    }));
    expect(sent[1].text, 'Olha só:\n1. ${article.title}');
    expect(sent.last.text, 'Resume a primeira');
  });

  testWidgets('do histórico volta para a conversa salva e continua dela',
      (tester) async {
    tester.view.physicalSize = const Size(393, 852) * 3;
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    final onError = FlutterError.onError;
    FlutterError.onError = (d) {
      if (!d.toString().contains('overflowed')) onError?.call(d);
    };
    addTearDown(() => FlutterError.onError = onError);
    final repo = _Repo();
    Repo.instance = repo;
    final state = _Account(repo);
    state.saveBip(_conversation('Sobre o Pix', articleId: 'pix'), start: true);
    await tester.pumpWidget(RadarApp(state: state));
    await tester.pump(const Duration(milliseconds: 100));
    // O banner urgente da demonstração cobriria os botões do topo.
    await tester.pump(const Duration(seconds: 10));
    state.dismissBanner();
    await tester.pump(const Duration(seconds: 1));
    await tester.tap(find.descendant(
        of: find.byType(FloatingTabBar), matching: find.byType(BipGlyph)));
    await tester.pump(const Duration(milliseconds: 500));

    // Conversa nova.
    await tester.enterText(find.byType(TextField), 'Primeira pergunta');
    await tester.pump();
    await tester.tap(find.byIcon(Icons.arrow_upward_rounded));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.text('Resposta 1'), findsOneWidget);

    Future<void> openHistory() async {
      await tester.drag(find.byType(ListView).last, const Offset(0, 2000));
      await tester.pump(const Duration(milliseconds: 600));
      await tester.tap(find.byIcon(Icons.history_rounded));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 700));
      expect(find.byType(BipHistoryScreen), findsOneWidget);
    }

    await openHistory();
    expect(find.text('Primeira pergunta'), findsOneWidget);
    await tester.tap(find.text('Sobre o Pix'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 700));
    expect(find.byType(BipHistoryScreen), findsNothing);
    expect(find.text('Resposta de Sobre o Pix'), findsOneWidget);
    expect(find.text('Título da matéria'), findsOneWidget);
    expect(find.text('Como posso te ajudar?'), findsNothing);

    // Continua a mesma conversa, ainda ligada à matéria.
    await tester.enterText(find.byType(TextField), 'E depois?');
    await tester.pump();
    await tester.tap(find.byIcon(Icons.arrow_upward_rounded));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    expect(repo.articleIds.last, 'pix');
    expect(repo.sent.last, hasLength(3));
    expect(repo.sent.last.first.text, contains('Título da matéria'));
    expect(state.bipHistory, hasLength(2));
    expect(state.bipHistory.first.exchanges, hasLength(2));

    // Escrever no histórico começa outra conversa.
    await openHistory();
    await tester.enterText(
        find.descendant(
            of: find.byType(BipHistoryScreen), matching: find.byType(TextField)),
        'Outro assunto');
    await tester.pump();
    await tester.tap(find.descendant(
        of: find.byType(BipHistoryScreen),
        matching: find.byIcon(Icons.arrow_upward_rounded)));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 700));
    await tester.pump(const Duration(milliseconds: 700));
    expect(find.byType(BipScreen), findsOneWidget);
    expect(repo.sent.last, hasLength(1));
    expect(state.bipHistory, hasLength(3));

    // Apagar a conversa aberta deixa a aba limpa.
    await openHistory();
    await tester.tap(find.byIcon(Icons.delete_outline_rounded).first);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    await tester.tap(find.text('Excluir'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('Nenhuma conversa ainda'), findsOneWidget);
    await tester.tap(find.byIcon(Icons.chevron_left).last);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 700));
    expect(find.text('Outro assunto'), findsNothing);
    expect(find.text('Como posso te ajudar?'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });
}
