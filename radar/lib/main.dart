import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter/foundation.dart';
import 'package:app_links/app_links.dart';

import 'app.dart';
import 'routes.dart';
import 'screens/onboarding/topics_screen.dart';
import 'screens/root_shell.dart';
import 'data/api/api_client.dart';
import 'data/api/http_repository.dart';
import 'data/local_store.dart';
import 'data/repository.dart';
import 'services/news_alerts.dart';
import 'services/platform_services.dart';
import 'services/supabase_bridge.dart';
import 'services/web_push_stub.dart'
    if (dart.library.js_interop) 'services/web_push_web.dart';
import 'state/app_state.dart';

/// URL da API Java. Vazio = usa os dados mockados.
///   flutter run --dart-define=RADAR_API_URL=http://localhost:8080
const apiUrl = String.fromEnvironment('RADAR_API_URL');

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  SystemChrome.setSystemUIOverlayStyle(
    SystemUiOverlayStyle.light.copyWith(statusBarColor: Colors.transparent),
  );

  final store = await LocalStore.open();
  if (apiUrl.isNotEmpty) {
    final baseUrl = kIsWeb ? Uri.base.resolve(apiUrl).toString() : apiUrl;
    Repo.instance =
        HttpRepository(ApiClient(baseUrl: baseUrl, store: store), store);
  }

  if (kIsWeb) PlatformServices.instance.push = const WebPushProvider();
  final state = AppState(repo: Repo.instance, store: store)..restore();
  final repo = Repo.instance;
  if (repo is HttpRepository) {
    repo.api.onSessionExpired = () async {
      state.handleSessionExpired();
      // Sem await: a tela de login fica aberta até o leitor entrar de novo.
      unawaited(Routes.resetToAccount());
    };
  }
  runApp(RadarApp(state: state));

  try {
    final initialLink = kIsWeb ? null : await AppLinks().getInitialLink();
    final socialCallback = kIsWeb
        ? Uri.base.queryParameters.containsKey('code')
        : initialLink?.scheme == 'radar' &&
            initialLink?.host == 'auth-callback';
    await SupabaseBridge.initialize();
    if (socialCallback &&
        SupabaseBridge.ready &&
        Repo.instance is HttpRepository) {
      final token = await SupabaseBridge.redirectedToken();
      await (Repo.instance as HttpRepository).api.socialSignIn(token);
      await state.reloadIdentity();
      rootNavigatorKey.currentState?.pushAndRemoveUntil(
          MaterialPageRoute<void>(
              builder: (_) =>
                  state.onboarded ? const RootShell() : const TopicsScreen()),
          (_) => false);
    }
  } on Object {
    debugPrint(
        '[supabase] Serviços indisponíveis; login por email continua disponível.');
  }
  state.refreshRemote();
  PlatformServices.instance.listenDeepLinks();
  kIsWeb ? await _startWebPush(state) : await _startNewsAlerts(state);
}

/// Notificações do PWA: abre a matéria tocada e renova a inscrição, que o
/// navegador pode trocar sozinho.
Future<void> _startWebPush(AppState state) async {
  void open(String id) => PlatformServices.instance.openDeepLink(Uri(
      scheme: 'radar', host: 'materia', path: '/$id', query: 'source=push'));
  WebPush.listen(open);
  final launched = WebPush.takeLaunchArticle();
  if (launched != null) open(launched);
  if (!state.pushGranted) return;
  try {
    if (WebPush.permitted && await PlatformServices.instance.registerPush()) {
      return;
    }
  } on Object catch (e) {
    // Sem rede: mantém ligado e tenta de novo na próxima abertura.
    debugPrint('[web-push] não foi possível renovar: $e');
    return;
  }
  // Permissão retirada nos ajustes ou servidor sem push: a chave do perfil
  // mostra o que vale de verdade.
  state.setPushGranted(false);
}

/// Notificações de notícias novas (checagem no próprio celular) e widgets.
Future<void> _startNewsAlerts(AppState state) async {
  if (!NewsAlerts.supported) return;
  try {
    PlatformServices.instance.push = const NewsAlertsPushProvider();
    void open(String id) => PlatformServices.instance
        .openDeepLink(Uri.parse('radar://materia/$id?source=push'));
    await NewsAlerts.init(onOpen: open);
    final launched = await NewsAlerts.launchArticleId();
    if (launched != null) open(launched);
    await NewsAlerts.saveTopics(state.topics.map((t) => t.slug));
    await NewsAlerts.resume();
    state.rescheduleStreakReminder();
  } on Object catch (e) {
    debugPrint('[news-alerts] não foi possível iniciar: $e');
  }
}
