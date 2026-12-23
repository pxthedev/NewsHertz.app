import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show PlatformException;
import 'package:flutter/widgets.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:sign_in_with_apple/sign_in_with_apple.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../data/repository.dart';

/// Supabase handles social identity only. API sessions stay in CredentialVault.
class SupabaseBridge {
  /// Sign in with Apple só aparece com --dart-define=ENABLE_APPLE_SIGN_IN=true.
  /// Fica desligado enquanto o App ID e o provedor Apple do Supabase não estão
  /// configurados (e o entitlement saiu do Runner.entitlements).
  static const appleEnabled = bool.fromEnvironment('ENABLE_APPLE_SIGN_IN');

  SupabaseBridge._();
  static bool ready = false;
  static Future<void>? _googleReady;

  /// O login nativo do Google não funcionou neste aparelho: os próximos usam o
  /// navegador, que não depende da assinatura do APK cadastrada no Google.
  static bool _googleByBrowser = false;
  static Future<void> initialize() async {
    const url = String.fromEnvironment('SUPABASE_URL');
    const key = String.fromEnvironment('SUPABASE_PUBLISHABLE_KEY');
    if (url.isEmpty || key.isEmpty) return;
    final uri = Uri.parse(url);
    if (uri.scheme != 'https' &&
        !(uri.scheme == 'http' &&
            ['localhost', '127.0.0.1'].contains(uri.host))) {
      throw StateError('SUPABASE_URL deve usar HTTPS.');
    }
    await Supabase.initialize(
      url: url,
      publishableKey: key,
      debug: false,
      authOptions: const FlutterAuthClientOptions(
        authFlowType: AuthFlowType.pkce,
        persistSession: false,
        autoRefreshToken: false,
        pkceAsyncStorage: _SecurePkceStorage(),
        detectSessionInUriPredicate: _isAuthCallback,
      ),
    );
    ready = true;
  }

  static bool _isAuthCallback(Uri uri) => kIsWeb
      ? uri.queryParameters.containsKey('code') ||
          uri.queryParameters.containsKey('error')
      : uri.scheme == 'radar' && uri.host == 'auth-callback';

  static Future<String> socialToken({required bool apple}) async {
    if (!ready) {
      throw const RepoException(
          'Login Google indisponível nesta versão. Use email e senha.');
    }
    final auth = Supabase.instance.client.auth;
    if (apple && !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS) {
      return _nativeApple(auth);
    }
    if (!apple &&
        !kIsWeb &&
        _configured('web') != null &&
        (defaultTargetPlatform == TargetPlatform.android ||
            (defaultTargetPlatform == TargetPlatform.iOS &&
                _configured('ios') != null)) &&
        !_googleByBrowser) {
      try {
        return await _nativeGoogle(auth);
      } on Object catch (error) {
        // "canceled" também é o que o Android devolve quando o app não está
        // cadastrado no Google Cloud, então a próxima tentativa troca de caminho.
        final replace = browserCanReplace(error);
        _googleByBrowser = replace ||
            (error is GoogleSignInException &&
                error.code == GoogleSignInExceptionCode.canceled);
        if (!replace) rethrow;
        debugPrint('[auth] Google nativo falhou, usando o navegador: $error');
      }
    }
    return _browser(auth, apple: apple);
  }

  /// Falhas do login nativo que não são desistência nem falta de internet:
  /// vale abrir o navegador na mesma hora.
  @visibleForTesting
  static bool browserCanReplace(Object error) => switch (error) {
        GoogleSignInException(:final code, :final description) => switch (
              code) {
            GoogleSignInExceptionCode.canceled =>
              (description ?? '').toLowerCase().contains('reauth'),
            GoogleSignInExceptionCode.interrupted => false,
            _ => true,
          },
        AuthRetryableFetchException() => false,
        AuthException() || PlatformException() || RepoException() => true,
        _ => false,
      };

  static Future<String> _nativeGoogle(GoTrueClient auth) async {
      _googleReady ??= GoogleSignIn.instance.initialize(
        clientId: defaultTargetPlatform == TargetPlatform.iOS
            ? _configured('ios')
            : null,
        serverClientId: _configured('web'),
      );
      try {
        await _googleReady;
      } on Object {
        _googleReady = null;
        rethrow;
      }
      final account = await GoogleSignIn.instance.authenticate();
      final idToken = account.authentication.idToken;
      if (idToken == null) {
        throw const RepoException('Não foi possível obter o acesso do Google.');
      }
      final result = await auth.signInWithIdToken(
          provider: OAuthProvider.google, idToken: idToken);
      final token = result.session?.accessToken;
      if (token == null) {
        throw const RepoException('Não foi possível concluir o login.');
      }
      return token;
  }

  /// Login pelo navegador, com retorno para o app.
  static Future<String> _browser(GoTrueClient auth,
      {required bool apple}) async {
    final completer = Completer<String>();
    final previous = auth.currentSession?.accessToken;
    final subscription = auth.onAuthStateChange.listen((event) {
      final token = event.session?.accessToken;
      if (event.event == AuthChangeEvent.signedIn &&
          token != null &&
          token != previous &&
          !completer.isCompleted) {
        completer.complete(token);
      }
    }, onError: (Object error) {
      if (!completer.isCompleted) {
        completer.completeError(error);
      }
    });
    // Se a pessoa voltar ao app sem concluir (fechou o navegador), não fica
    // carregando para sempre: dá alguns segundos para o retorno do login chegar.
    Timer? giveUp;
    final lifecycle = kIsWeb
        ? null
        : AppLifecycleListener(onResume: () {
            giveUp?.cancel();
            giveUp = Timer(const Duration(seconds: 10), () {
              if (!completer.isCompleted) {
                completer.completeError(const RepoException(
                    'O login não foi concluído. Tente novamente.'));
              }
            });
          });
    try {
      final launched = await auth.signInWithOAuth(
        apple ? OAuthProvider.apple : OAuthProvider.google,
        // Na web, volta para o endereço onde o app está (ex.: /app/ na Discloud).
        redirectTo:
            kIsWeb ? Uri.base.origin + Uri.base.path : 'radar://auth-callback',
        // No iOS a aba embutida (SFSafariViewController) não segue o retorno
        // para radar:// e fica carregando para sempre: usa o Safari.
        authScreenLaunchMode:
            !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS
                ? LaunchMode.externalApplication
                : LaunchMode.platformDefault,
      );
      if (!launched) {
        throw const RepoException('Não foi possível abrir o login.');
      }
      return await completer.future.timeout(const Duration(minutes: 3),
          onTimeout: () => throw const RepoException(
              'O login não foi concluído. Tente novamente.'));
    } finally {
      giveUp?.cancel();
      lifecycle?.dispose();
      await subscription.cancel();
    }
  }

  /// Sign in with Apple nativo (folha do sistema, sem sair do app), exigido
  /// pela App Store. O nonce cru vai para o Supabase; o Apple recebe o hash.
  static Future<String> _nativeApple(GoTrueClient auth) async {
    final random = Random.secure();
    final rawNonce = base64Url
        .encode(List<int>.generate(32, (_) => random.nextInt(256)))
        .replaceAll('=', '');
    final credential = await SignInWithApple.getAppleIDCredential(
      scopes: [
        AppleIDAuthorizationScopes.email,
        AppleIDAuthorizationScopes.fullName,
      ],
      nonce: sha256.convert(utf8.encode(rawNonce)).toString(),
    );
    final idToken = credential.identityToken;
    if (idToken == null) {
      throw const RepoException('Não foi possível obter o acesso da Apple.');
    }
    final result = await auth.signInWithIdToken(
        provider: OAuthProvider.apple, idToken: idToken, nonce: rawNonce);
    var session = result.session;
    // A Apple só manda o nome no primeiro login: guarda no perfil do Supabase,
    // de onde o backend lê o nome da conta.
    final name = [credential.givenName, credential.familyName]
        .whereType<String>()
        .where((part) => part.trim().isNotEmpty)
        .join(' ');
    if (name.isNotEmpty) {
      try {
        await auth.updateUser(UserAttributes(data: {'full_name': name}));
        session = auth.currentSession ?? session;
      } on Object {
        // Sem o nome, a conta nasce como "Leitor" e pode ser editada no perfil.
      }
    }
    final token = session?.accessToken;
    if (token == null) {
      throw const RepoException('Não foi possível concluir o login.');
    }
    return token;
  }

  static Future<String> redirectedToken() async {
    final auth = Supabase.instance.client.auth;
    final current = auth.currentSession?.accessToken;
    if (current != null) return current;
    final event = await auth.onAuthStateChange
        .firstWhere((event) =>
            event.event == AuthChangeEvent.signedIn && event.session != null)
        .timeout(const Duration(seconds: 30));
    return event.session!.accessToken;
  }

  static String? _configured(String kind) {
    const web = String.fromEnvironment('GOOGLE_WEB_CLIENT_ID');
    const ios = String.fromEnvironment('GOOGLE_IOS_CLIENT_ID');
    final value = kind == 'ios' ? ios : web;
    return value.isEmpty ? null : value;
  }

  static Future<void> signOut() async {
    if (ready) {
      await Supabase.instance.client.auth.signOut(scope: SignOutScope.local);
    }
    if (!kIsWeb && _googleReady != null) await GoogleSignIn.instance.signOut();
  }
}

/// The PKCE verifier is private; it must not be stored in plain preferences.
class _SecurePkceStorage extends GotrueAsyncStorage {
  const _SecurePkceStorage();
  static const _storage = FlutterSecureStorage();
  String _key(String key) => 'fionova.supabase.pkce.$key';
  @override
  Future<String?> getItem({required String key}) =>
      _storage.read(key: _key(key));
  @override
  Future<void> setItem({required String key, required String value}) =>
      _storage.write(key: _key(key), value: value);
  @override
  Future<void> removeItem({required String key}) =>
      _storage.delete(key: _key(key));
}
