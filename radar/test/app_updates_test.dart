import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:radar/app_version.dart';
import 'package:radar/l10n/app_copy.dart';
import 'package:radar/services/app_updates.dart';
import 'package:radar/widgets/update_banner.dart';
import 'package:shared_preferences/shared_preferences.dart';

final _apk = utf8.encode('apk de teste do NewsHertz');
final _sha = sha256.convert(_apk).toString();

String _manifest({int build = 26, String? sha}) => jsonEncode({
      'name': 'NewsHertz',
      'android': {
        'version': '0.7.13',
        'build': build,
        'file': 'NewsHertz.apk',
        'bytes': _apk.length,
        'sha256': sha ?? _sha,
      },
      'web': {'version': '0.7.13'},
    });

MockClient _client({String? manifest, List<int>? apk, List<Uri>? seen}) =>
    MockClient((request) async {
      seen?.add(request.url);
      if (request.url.path.endsWith('app.json')) {
        return http.Response(manifest ?? _manifest(), 200);
      }
      if (request.url.path.endsWith('version.json')) {
        return http.Response(
            '{"app_name":"radar","version":"0.7.13","build_number":"26"}', 200);
      }
      if (request.url.path.endsWith('.apk')) {
        return http.Response.bytes(apk ?? _apk, 200);
      }
      return http.Response('', 404);
    });

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel(AppUpdater.channelName);
  late Directory dir;
  late List<MethodCall> calls;
  String installResult = 'started';

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    dir = await Directory.systemTemp.createTemp('updates');
    calls = [];
    installResult = 'started';
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return switch (call.method) {
        'updateDir' => dir.path,
        'install' => installResult,
        _ => null,
      };
    });
  });

  tearDown(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
    await dir.delete(recursive: true);
  });

  test('a versão do app_version.dart é a mesma do pubspec.yaml', () {
    final pubspec = File('pubspec.yaml').readAsStringSync();
    final match =
        RegExp(r'^version: (\S+)\+(\d+)', multiLine: true).firstMatch(pubspec)!;
    expect(appVersion, match[1]);
    expect(appBuild, int.parse(match[2]!));
  });

  test('Android: acha build novo no app.json do site', () async {
    final seen = <Uri>[];
    final updater = AppUpdater(
        client: _client(seen: seen),
        platform: UpdatePlatform.android,
        currentBuild: 25);
    await updater.check();
    expect(updater.stage, UpdateStage.available);
    expect(updater.update!.version, '0.7.13');
    expect(updater.update!.apkUrl.toString(),
        'https://newshertz.vercel.app/downloads/NewsHertz.apk?v=26-${_sha.substring(0, 12)}');
    expect(seen.single.host, 'newshertz.vercel.app');
  });

  test('não avisa quando o build é o mesmo ou o manifesto é inválido',
      () async {
    final same = AppUpdater(
        client: _client(manifest: _manifest(build: 25)),
        platform: UpdatePlatform.android,
        currentBuild: 25);
    await same.check();
    expect(same.stage, UpdateStage.idle);

    final badHash = AppUpdater(
        client: _client(manifest: _manifest(sha: 'x')),
        platform: UpdatePlatform.android,
        currentBuild: 25);
    await badHash.check();
    expect(badHash.stage, UpdateStage.idle);
  });

  test('"Agora não" esconde a mesma versão na próxima checagem', () async {
    var now = DateTime(2026, 12, 16, 10);
    final updater = AppUpdater(
        client: _client(),
        platform: UpdatePlatform.android,
        currentBuild: 25,
        now: () => now);
    await updater.check();
    await updater.later();
    expect(updater.stage, UpdateStage.idle);
    now = now.add(const Duration(hours: 4));
    await updater.check();
    expect(updater.stage, UpdateStage.idle);
    now = now.add(const Duration(hours: 20));
    await updater.check();
    expect(updater.stage, UpdateStage.available);
  });

  test('baixa, confere o SHA-256 e abre o instalador', () async {
    final updater = AppUpdater(
        client: _client(), platform: UpdatePlatform.android, currentBuild: 25);
    await updater.check();
    await updater.apply();
    final install = calls.singleWhere((c) => c.method == 'install');
    final path = (install.arguments as Map)['path'] as String;
    expect(File(path).readAsBytesSync(), _apk);
    expect(updater.stage, UpdateStage.available);
    expect(updater.error, isNull);
  });

  test('sem permissão de instalar, pede para liberar e tentar de novo',
      () async {
    installResult = 'permission';
    final updater = AppUpdater(
        client: _client(), platform: UpdatePlatform.android, currentBuild: 25);
    await updater.check();
    await updater.apply();
    expect(updater.stage, UpdateStage.available);
    expect(updater.error, contains('Instalar apps desconhecidos'));
  });

  test('APK com hash diferente não é instalado', () async {
    final updater = AppUpdater(
        client: _client(apk: utf8.encode('adulterado')),
        platform: UpdatePlatform.android,
        currentBuild: 25);
    await updater.check();
    await updater.apply();
    expect(calls.where((c) => c.method == 'install'), isEmpty);
    expect(updater.stage, UpdateStage.failed);
    expect(dir.listSync(), isEmpty);
  });

  test('PWA: lê o version.json e recarrega na versão nova', () async {
    var reloaded = false;
    final updater = AppUpdater(
        client: _client(),
        platform: UpdatePlatform.web,
        currentBuild: 25,
        reloadWeb: () async => reloaded = true);
    await updater.check();
    expect(updater.stage, UpdateStage.available);
    expect(updater.update!.version, '0.7.13');
    await updater.apply();
    expect(reloaded, isTrue);
  });

  testWidgets('o aviso aparece com a versão e o botão Atualizar',
      (tester) async {
    final updater = AppUpdater(
        client: _client(), platform: UpdatePlatform.web, currentBuild: 25);
    await tester.pumpWidget(MaterialApp(
        locale: AppLanguage.portuguese.locale,
        supportedLocales: AppLanguage.values.map((value) => value.locale),
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        home: Scaffold(body: UpdateBanner(updater: updater))));
    expect(find.text('Atualizar'), findsNothing);
    await tester.runAsync(updater.check);
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('Versão 0.7.13 disponível'), findsOneWidget);
    expect(find.text('Atualizar'), findsOneWidget);
  });
}
