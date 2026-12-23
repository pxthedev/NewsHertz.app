import 'package:flutter/foundation.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sign_in_with_apple/sign_in_with_apple.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show AuthException;

import '../data/api/api_client.dart';
import '../data/api/http_repository.dart';
import '../data/repository.dart';
import '../services/supabase_bridge.dart';
import '../state/app_state.dart';
import 'account_ready_screen.dart';
import 'onboarding/topics_screen.dart';
import 'root_shell.dart';

/// Acesso à conta compartilhado pela tela inicial e pela de login/cadastro:
/// chamadas, mensagens de erro e para onde ir depois de entrar.
mixin AccountAuth<W extends StatefulWidget> on State<W> {
  bool busy = false;
  String? error;
  String? message;

  ApiClient? get api {
    final repo = AppScope.read(context).repo;
    return repo is HttpRepository ? repo.api : null;
  }

  Future<void> runAccount(Future<void> Function() task) async {
    if (busy) return;
    setState(() {
      busy = true;
      error = null;
      message = null;
    });
    try {
      await task();
    } on GoogleSignInException catch (e) {
      if (mounted) {
        setState(() => e.code == GoogleSignInExceptionCode.canceled
            ? message =
                'O login com o Google não foi concluído. Toque de novo para entrar pelo navegador.'
            : error = 'Não foi possível entrar com Google. Tente novamente.');
      }
    } on SignInWithAppleAuthorizationException catch (e) {
      if (mounted && e.code != AuthorizationErrorCode.canceled) {
        setState(() =>
            error = 'Não foi possível entrar com a Apple. Tente novamente.');
      }
    } on AuthException catch (e) {
      if (mounted && e.code != 'flow_state_not_found') {
        setState(() =>
            error = 'Não foi possível autenticar sua conta. Tente novamente.');
      }
    } on RepoException catch (e) {
      if (mounted) setState(() => error = e.message);
    } on Object {
      if (mounted) {
        setState(() => error = 'Não foi possível concluir. Tente novamente.');
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  /// Vai para o app ou, se faltam os tópicos, para a escolha deles. Com
  /// [ready], o Bip dá as boas-vindas antes.
  Future<void> finishAccount({bool ready = false}) async {
    final state = AppScope.read(context);
    await state.reloadIdentity();
    if (!mounted) return;
    Navigator.of(context).pushAndRemoveUntil(
      MaterialPageRoute<void>(
          builder: (_) => state.onboarded
              ? const RootShell()
              : ready
                  ? const AccountReadyScreen()
                  : const TopicsScreen()),
      (_) => false,
    );
  }

  void requireApi() {
    if (api == null) {
      throw const RepoException(
          'O acesso à conta está indisponível nesta versão. Conecte o aplicativo ao servidor e tente novamente.');
    }
  }

  /// "Continuar com Apple" aparece ao lado do Google (App Store, regra 4.8).
  /// No iPhone usa a folha nativa; na web e no Android, o fluxo do Supabase.
  /// Desligado até o Sign In with Apple estar configurado na Apple e no
  /// Supabase: ligue com --dart-define=ENABLE_APPLE_SIGN_IN=true.
  bool get offersApple =>
      SupabaseBridge.appleEnabled &&
      (kIsWeb ||
          defaultTargetPlatform == TargetPlatform.iOS ||
          defaultTargetPlatform == TargetPlatform.android);

  Future<void> social(bool apple, {bool ready = false}) => runAccount(() async {
        requireApi();
        if (!SupabaseBridge.ready) {
          throw const RepoException(
              'O login social ainda não está disponível nesta versão. Use email e senha.');
        }
        final token = await SupabaseBridge.socialToken(apple: apple);
        await api!.socialSignIn(token);
        await finishAccount(ready: ready);
      });
}
