import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../json.dart';
import '../local_store.dart';
import '../repository.dart';

/// Cliente HTTP fino: base URL, token, timeout, erros padronizados.
///
/// Autenticação: na primeira chamada, se não houver token salvo, faz
/// `POST /v1/auth/anonymous` e guarda o token. 401 → renova a sessão uma vez, preservando a identidade.
class ApiClient {
  ApiClient(
      {required String baseUrl,
      required this.store,
      http.Client? client,
      this.timeout = const Duration(seconds: 15),
      this.retryDelays = const [
        Duration(milliseconds: 400),
        Duration(milliseconds: 1200)
      ]})
      : baseUrl = baseUrl.endsWith('/')
            ? baseUrl.substring(0, baseUrl.length - 1)
            : baseUrl,
        _http = client ?? http.Client();

  final String baseUrl;
  final LocalStore store;
  final Duration timeout;

  /// Pausas antes de repetir uma leitura (GET) que falhou por queda rápida da
  /// rede ou servidor reiniciando. Escritas nunca são repetidas.
  final List<Duration> retryDelays;
  final http.Client _http;
  Future<void>? _authInFlight;
  Future<void>? _refreshInFlight;

  /// Chamado quando a sessão de uma conta foi recusada pelo servidor (refresh
  /// expirado ou revogado). O app limpa a sessão e leva o leitor ao login.
  Future<void> Function()? onSessionExpired;

  /// Mensagem mostrada quando a sessão da conta não pode mais ser renovada.
  static const sessionExpiredMessage = 'Sua sessão expirou. Entre novamente.';

  /// Plataforma enviada no login anônimo e no registro do token de push.
  static String get platform => switch (defaultTargetPlatform) {
        TargetPlatform.iOS => 'ios',
        TargetPlatform.android => 'android',
        _ => 'other',
      };

  Future<dynamic> get(String path, {Map<String, Object?> query = const {}}) =>
      _send('GET', path, query: query);
  Future<dynamic> post(String path, {Object? body, Duration? timeout}) =>
      _send('POST', path, body: body, timeout: timeout);
  Future<dynamic> put(String path, {Object? body}) =>
      _send('PUT', path, body: body);
  Future<dynamic> delete(String path, {Object? body}) =>
      _send('DELETE', path, body: body);

  Uri _uri(String path, Map<String, Object?> query) {
    final q = <String, String>{
      for (final e in query.entries)
        if (e.value != null)
          e.key: e.value is DateTime
              ? (e.value as DateTime).toUtc().toIso8601String()
              : '${e.value}',
    };
    return Uri.parse('$baseUrl$path')
        .replace(queryParameters: q.isEmpty ? null : q);
  }

  Future<void> _ensureToken() async {
    if (store.token != null) return;
    _authInFlight ??= () async {
      final res = await _raw('POST', '/v1/auth/anonymous',
          body: {'platform': platform}, auth: false);
      await _saveTokens(res as Json, account: false);
    }()
        .whenComplete(() => _authInFlight = null);
    await _authInFlight;
  }

  Future<dynamic> _send(String method, String path,
      {Map<String, Object?> query = const {},
      Object? body,
      Duration? timeout,
      bool retried = false}) async {
    await _ensureToken();
    final sentToken = store.token;
    try {
      return await _raw(method, path,
          query: query, body: body, timeout: timeout);
    } on RepoException catch (e) {
      if (e.statusCode == 401 && !retried) {
        final attemptedToken = sentToken;
        _refreshInFlight ??=
            _renew(attemptedToken).whenComplete(() => _refreshInFlight = null);
        await _refreshInFlight;
        return _send(method, path,
            query: query, body: body, timeout: timeout, retried: true);
      }
      rethrow;
    }
  }

  Future<void> _saveTokens(Json result, {required bool account}) =>
      store.setCredentials(
          token: result.str('token'),
          refreshToken: result.strOrNull('refreshToken'),
          isAccount: account);

  Future<void> _renew(String? failedToken) async {
    if (store.token != failedToken) return;
    final refresh = store.refreshToken;
    if (refresh != null) {
      // Rede/5xx não apagam a sessão. Um refresh revogado também não troca a identidade silenciosamente.
      final Json result;
      try {
        result = await _raw('POST', '/v1/auth/refresh',
            body: {'refreshToken': refresh}, auth: false) as Json;
      } on RepoException catch (e) {
        if (e.statusCode == 401 &&
            store.isAccount &&
            store.token == failedToken) {
          await _expireAccount();
        }
        rethrow;
      }
      if (store.token == failedToken) {
        await _saveTokens(result, account: store.isAccount);
      }
      return;
    }
    if (store.isAccount) {
      await _expireAccount();
    }
    // Migração de instalações antigas que possuíam somente access token.
    await store.setToken(null);
    await _ensureToken();
  }

  /// Token da conta cuja expiração já foi avisada (evita avisos repetidos).
  String? _expiryNotifiedFor;

  /// A sessão guardada é de uma conta que o servidor já recusou: o leitor
  /// precisa entrar de novo (ao entrar, o token muda e isto volta a false).
  bool get sessionExpired =>
      _expiryNotifiedFor != null && _expiryNotifiedFor == store.token;

  /// A conta não tem mais sessão válida. As credenciais ficam guardadas (nada
  /// vira anônimo em silêncio); o app só é avisado para levar o leitor ao
  /// login, onde entrar de novo substitui a sessão.
  Future<void> _expireAccount() async {
    final token = store.token;
    if (_expiryNotifiedFor != token) {
      _expiryNotifiedFor = token;
      try {
        await onSessionExpired?.call();
      } on Object catch (e) {
        debugPrint('[api] falha ao tratar sessão expirada: $e');
      }
    }
    throw const RepoException(sessionExpiredMessage, statusCode: 401);
  }

  Future<void> signIn(String email, String password) async {
    await _ensureToken();
    Json result;
    try {
      result = await post('/v1/auth/login',
          body: {'email': email.trim(), 'password': password}) as Json;
    } on RepoException catch (e) {
      if (e.statusCode != 401) rethrow;
      // Uma sessão expirada não pode impedir login com novas credenciais.
      try {
        result = await _raw('POST', '/v1/auth/login',
            body: {'email': email.trim(), 'password': password},
            auth: false) as Json;
      } on RepoException catch (e) {
        if (e.statusCode != 401) rethrow;
        // O servidor responde o mesmo texto de sessão vencida, que não ajuda
        // quem errou a senha.
        throw const RepoException(
            'Email ou senha não conferem. Tente de novo ou crie uma nova senha.',
            statusCode: 401);
      }
    }
    await _saveTokens(result, account: true);
  }

  Future<void> signUp(String name, String email, String password) async {
    final body = {
      'name': name.trim(),
      'email': email.trim(),
      'password': password
    };
    // Cadastro converte a sessão anônima. Uma sessão de conta guardada (por
    // exemplo, expirada) não serve de base: começa de uma anônima nova.
    if (store.isAccount) await store.setToken(null);
    Json result;
    try {
      result = await post('/v1/auth/upgrade', body: body) as Json;
    } on RepoException catch (e) {
      if (e.statusCode != 401) rethrow;
      // A sessão guardada expirou: a conta nova nasce de uma sessão anônima limpa,
      // em vez de mostrar "sessão expirou" para quem só quer se cadastrar.
      await store.setToken(null);
      await _ensureToken();
      result = await _raw('POST', '/v1/auth/upgrade', body: body) as Json;
    }
    await _saveTokens(result, account: true);
  }

  Future<void> socialSignIn(String accessToken) async {
    await _ensureToken();
    Json result;
    try {
      result =
          await post('/v1/auth/supabase', body: {'accessToken': accessToken})
              as Json;
    } on RepoException catch (e) {
      if (e.statusCode != 401) rethrow;
      result = await _raw('POST', '/v1/auth/supabase',
          body: {'accessToken': accessToken}, auth: false) as Json;
    }
    await _saveTokens(result, account: true);
  }

  Future<void> linkSocial(String accessToken) async {
    await post('/v1/auth/link/supabase', body: {'accessToken': accessToken});
  }

  Future<void> forgotPassword(String email) async {
    await _raw('POST', '/v1/auth/forgot-password',
        body: {'email': email.trim()}, auth: false);
  }

  Future<void> resetPassword(String token, String password) async {
    await _raw('POST', '/v1/auth/reset-password',
        body: {'token': token, 'password': password}, auth: false);
  }

  Future<void> signOut() async {
    if (store.token != null) {
      try {
        await post('/v1/auth/logout');
      } on RepoException catch (e) {
        if (e.statusCode != 401) rethrow;
      }
    }
    await store.setToken(null);
    await store.clearUserData();
  }

  /// Exclui a conta e todos os dados dela no servidor (exigência da App Store,
  /// regra 5.1.1(v)). Só limpa a sessão local depois que o servidor confirma.
  Future<void> deleteAccount() async {
    await delete('/v1/me');
    await store.setToken(null);
    await store.clearUserData();
  }

  Future<dynamic> _raw(String method, String path,
      {Map<String, Object?> query = const {},
      Object? body,
      Duration? timeout,
      bool auth = true}) async {
    for (var attempt = 0;; attempt++) {
      try {
        return await _once(method, path,
            query: query, body: body, timeout: timeout, auth: auth);
      } on RepoException catch (e) {
        // Lentidão não se repete aqui: a pessoa já esperou o tempo inteiro.
        final passing = (e.offline && !e.slow) ||
            const {502, 503, 504}.contains(e.statusCode);
        if (method != 'GET' || !passing || attempt >= retryDelays.length) {
          rethrow;
        }
        await Future<void>.delayed(retryDelays[attempt]);
      }
    }
  }

  Future<dynamic> _once(String method, String path,
      {required Map<String, Object?> query,
      required Object? body,
      required Duration? timeout,
      required bool auth}) async {
    final req = http.Request(method, _uri(path, query))
      ..headers.addAll({
        'Accept': 'application/json',
        'Accept-Language': 'pt-BR',
        if (auth && store.token != null)
          'Authorization': 'Bearer ${store.token}',
      });
    if (body != null) {
      req.headers['Content-Type'] = 'application/json; charset=utf-8';
      req.body = jsonEncode(body);
    }

    final http.Response res;
    try {
      res = await _http
          .send(req)
          .then(http.Response.fromStream)
          .timeout(timeout ?? this.timeout);
    } on TimeoutException {
      throw const RepoException(
          'A conexão está lenta. Tente de novo em instantes.',
          offline: true,
          slow: true);
    } on Exception {
      // ClientException e também falhas de TLS, que o pacote http não embrulha.
      throw const RepoException(
          'Sem conexão. Mostrando as últimas notícias salvas.',
          offline: true);
    }

    final text = utf8.decode(res.bodyBytes);
    if (res.statusCode >= 400) {
      throw RepoException(_errorMessage(text, res.statusCode),
          statusCode: res.statusCode);
    }
    if (text.isEmpty) return null;
    return jsonDecode(text);
  }

  /// Formato de erro da API: `{"error": {"code": "...", "message": "..."}}`.
  String _errorMessage(String body, int status) {
    try {
      final msg =
          ((jsonDecode(body) as Json)['error'] as Json?)?['message'] as String?;
      if (msg != null && msg.isNotEmpty) return msg;
    } on Object {
      // corpo não é JSON
    }
    return status >= 500
        ? 'O NewsHertz está instável agora. Tente de novo em instantes.'
        : 'Não deu certo. Tente de novo.';
  }
}
