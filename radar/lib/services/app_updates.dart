import 'dart:async';
import 'dart:convert';
import 'dart:io' show File;

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import '../app_version.dart';
import 'pwa_reload_stub.dart' if (dart.library.js_interop) 'pwa_reload_web.dart'
    as pwa;

/// Versão nova encontrada.
class AppUpdate {
  const AppUpdate({
    required this.version,
    required this.build,
    this.apkUrl,
    this.sha256,
    this.bytes,
  });

  final String version;
  final int build;

  /// Só no Android: onde baixar o APK, o hash e o tamanho esperados.
  final Uri? apkUrl;
  final String? sha256;
  final int? bytes;
}

enum UpdateStage { idle, available, downloading, installing, failed }

/// Avisa quando sai versão nova e, no Android fora da loja, baixa o APK do
/// site, confere o SHA-256 e abre o instalador do sistema (a pessoa só confirma).
/// No PWA, recarrega o app já na versão nova.
class AppUpdater extends ChangeNotifier {
  AppUpdater({
    http.Client? client,
    MethodChannel? channel,
    UpdatePlatform? platform,
    DateTime Function()? now,
    this.currentBuild = appBuild,
    Future<void> Function()? reloadWeb,
  })  : _client = client ?? http.Client(),
        _channel = channel ?? const MethodChannel(channelName),
        _platform = platform ?? UpdatePlatform.current,
        _now = now ?? DateTime.now,
        _reloadWeb = reloadWeb ?? pwa.reloadToNewVersion;

  static AppUpdater instance = AppUpdater();

  static const channelName = 'app.radar.radar/app_updates';

  /// Manifesto publicado junto com o APK no site.
  static final manifestUrl =
      Uri.parse('https://newshertz.vercel.app/downloads/app.json');

  /// Builds de loja (Play Store / App Store) atualizam pela própria loja.
  static const storeBuild = bool.fromEnvironment('STORE_BUILD');

  static const _checkEvery = Duration(hours: 3);
  static const _snooze = Duration(hours: 20);
  static const _snoozeKey = 'app_update_snooze';

  final http.Client _client;
  final MethodChannel _channel;
  final UpdatePlatform _platform;
  final DateTime Function() _now;
  final Future<void> Function() _reloadWeb;
  final int currentBuild;

  UpdateStage stage = UpdateStage.idle;
  AppUpdate? update;

  /// 0 a 1 durante o download.
  double progress = 0;
  String? error;
  DateTime? _lastCheck;
  bool _checking = false;

  bool get enabled => !storeBuild && _platform != UpdatePlatform.none;

  /// Confere se há versão nova. Chamado ao abrir e ao voltar para o app;
  /// no máximo uma vez a cada 3 horas, a não ser com [force].
  Future<void> check({bool force = false}) async {
    if (!enabled || _checking) return;
    if (stage == UpdateStage.downloading || stage == UpdateStage.installing) {
      return;
    }
    final now = _now();
    if (!force &&
        _lastCheck != null &&
        now.difference(_lastCheck!) < _checkEvery) {
      return;
    }
    _checking = true;
    _lastCheck = now;
    try {
      final found = await _fetch();
      if (found == null || found.build <= currentBuild) return;
      if (!force && await _snoozed(found.build)) return;
      update = found;
      stage = UpdateStage.available;
      error = null;
      notifyListeners();
    } on Object catch (e) {
      debugPrint('[updates] não foi possível verificar: $e');
    } finally {
      _checking = false;
    }
  }

  Future<AppUpdate?> _fetch() async {
    final bust = '${_now().millisecondsSinceEpoch}';
    if (_platform == UpdatePlatform.web) {
      // version.json fica ao lado do index.html do PWA (base /app/).
      final url = Uri.base
          .resolve('version.json')
          .replace(queryParameters: {'t': bust});
      final json = await _getJson(url);
      final build = int.tryParse('${json['build_number']}');
      if (build == null) return null;
      return AppUpdate(version: '${json['version']}', build: build);
    }
    final json =
        await _getJson(manifestUrl.replace(queryParameters: {'t': bust}));
    final android = json['android'];
    if (android is! Map) return null;
    final build = android['build'];
    final file = android['file'];
    final sha = android['sha256'];
    if (build is! int || file is! String || sha is! String) return null;
    if (!RegExp(r'^[0-9a-f]{64}$').hasMatch(sha)) return null;
    if (!RegExp(r'^[A-Za-z0-9._-]+\.apk$').hasMatch(file)) return null;
    return AppUpdate(
      version: '${android['version']}',
      build: build,
      apkUrl: manifestUrl
          .resolve(file)
          .replace(queryParameters: {'v': '$build-${sha.substring(0, 12)}'}),
      sha256: sha,
      bytes: android['bytes'] is int ? android['bytes'] as int : null,
    );
  }

  Future<Map<String, dynamic>> _getJson(Uri url) async {
    final response = await _client.get(url, headers: const {
      'Cache-Control': 'no-cache'
    }).timeout(const Duration(seconds: 15));
    if (response.statusCode != 200) {
      throw Exception('HTTP ${response.statusCode}');
    }
    final body = jsonDecode(utf8.decode(response.bodyBytes));
    if (body is! Map<String, dynamic>) throw const FormatException('json');
    return body;
  }

  /// "Agora não": esconde o aviso desta versão por algumas horas.
  Future<void> later() async {
    final found = update;
    stage = UpdateStage.idle;
    notifyListeners();
    if (found == null) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_snoozeKey,
          '${found.build}:${_now().add(_snooze).millisecondsSinceEpoch}');
    } on Object {
      // Sem armazenamento: o aviso volta na próxima abertura.
    }
  }

  Future<bool> _snoozed(int build) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final parts = (prefs.getString(_snoozeKey) ?? '').split(':');
      if (parts.length != 2 || int.tryParse(parts[0]) != build) return false;
      final until = int.tryParse(parts[1]) ?? 0;
      return _now().millisecondsSinceEpoch < until;
    } on Object {
      return false;
    }
  }

  /// Toque em "Atualizar".
  Future<void> apply() async {
    final found = update;
    if (found == null) return;
    if (_platform == UpdatePlatform.web) {
      stage = UpdateStage.installing;
      notifyListeners();
      await _reloadWeb();
      return;
    }
    await _downloadAndInstall(found);
  }

  Future<void> _downloadAndInstall(AppUpdate found) async {
    stage = UpdateStage.downloading;
    progress = 0;
    error = null;
    notifyListeners();
    try {
      final dir = await _channel.invokeMethod<String>('updateDir');
      if (dir == null) throw Exception('sem pasta');
      final file = File('$dir/NewsHertz-${found.build}.apk');
      if (!await _verified(file, found.sha256!)) {
        await _download(found, file);
        if (!await _verified(file, found.sha256!)) {
          await file.delete().catchError((_) => file);
          throw Exception('hash');
        }
      }
      stage = UpdateStage.installing;
      notifyListeners();
      final result =
          await _channel.invokeMethod<String>('install', {'path': file.path});
      if (result == 'permission') {
        // O Android abriu a tela para liberar instalações deste app; ao voltar,
        // a pessoa toca em Atualizar de novo.
        stage = UpdateStage.available;
        error = 'Libere "Instalar apps desconhecidos" para o NewsHertz e '
            'toque em Atualizar de novo.';
      } else if (result != 'started') {
        throw Exception('instalador: $result');
      } else {
        stage = UpdateStage.available;
      }
    } on Object catch (e) {
      debugPrint('[updates] falha ao atualizar: $e');
      stage = UpdateStage.failed;
      error = 'Não deu para baixar a atualização. Tenta de novo?';
    }
    notifyListeners();
  }

  Future<void> _download(AppUpdate found, File file) async {
    final request = http.Request('GET', found.apkUrl!);
    final response =
        await _client.send(request).timeout(const Duration(seconds: 30));
    if (response.statusCode != 200) {
      throw Exception('HTTP ${response.statusCode}');
    }
    final total = response.contentLength ?? found.bytes ?? 0;
    final sink = file.openWrite();
    var received = 0;
    var lastNotified = 0.0;
    try {
      await for (final chunk
          in response.stream.timeout(const Duration(seconds: 30))) {
        sink.add(chunk);
        received += chunk.length;
        if (total > 0) {
          progress = (received / total).clamp(0.0, 1.0);
          if (progress - lastNotified >= 0.01) {
            lastNotified = progress;
            notifyListeners();
          }
        }
      }
    } finally {
      await sink.close();
    }
  }

  static Future<bool> _verified(File file, String expected) async {
    if (!await file.exists()) return false;
    final digest = await sha256.bind(file.openRead()).first;
    return digest.toString() == expected;
  }
}

enum UpdatePlatform {
  android,
  web,
  none;

  static UpdatePlatform get current {
    if (kIsWeb) return UpdatePlatform.web;
    return defaultTargetPlatform == TargetPlatform.android
        ? UpdatePlatform.android
        : UpdatePlatform.none;
  }
}
