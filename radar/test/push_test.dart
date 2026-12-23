import 'package:flutter_test/flutter_test.dart';
import 'package:radar/data/mock_repository.dart';
import 'package:radar/data/repository.dart';
import 'package:radar/services/platform_services.dart';

class _Repo extends MockRepository {
  _Repo() : super(latency: false);
  final tokens = <String>[];

  @override
  Future<void> registerPushToken(String token,
          {required String platform, String kind = 'token'}) async =>
      tokens.add(token);
}

class _Push extends PushProvider {
  _Push(this.allow);
  final bool allow;

  @override
  Future<bool> requestPermission() async => allow;

  @override
  Future<String?> token() async => 'tok-123';
}

/// Como o Web Push do PWA: as notificações vêm do servidor.
class _ServerPush extends PushProvider {
  _ServerPush(this.value);
  final String? value;
  bool disabled = false;

  @override
  String get identifierKind => 'webpush';

  @override
  bool get needsServer => true;

  @override
  Future<bool> requestPermission() async => true;

  @override
  Future<String?> token() async => value;

  @override
  Future<void> disable() async => disabled = true;
}

void main() {
  late _Repo repo;
  setUp(() => Repo.instance = repo = _Repo());
  tearDown(() => PlatformServices.instance.push = const NoPushProvider());

  test('sem provedor: não concede e não registra token', () async {
    expect(await PlatformServices.instance.requestPushPermission(), isFalse);
    expect(repo.tokens, isEmpty);
  });

  test('provedor aceitou: registra o token no backend', () async {
    PlatformServices.instance.push = _Push(true);
    expect(await PlatformServices.instance.requestPushPermission(), isTrue);
    expect(repo.tokens, ['tok-123']);
  });

  test('usuário recusou: não registra token', () async {
    PlatformServices.instance.push = _Push(false);
    expect(await PlatformServices.instance.requestPushPermission(), isFalse);
    expect(repo.tokens, isEmpty);
  });

  test('servidor sem push: não diz que ativou', () async {
    PlatformServices.instance.push = _ServerPush(null);
    expect(await PlatformServices.instance.requestPushPermission(), isFalse);
    expect(repo.tokens, isEmpty);
  });

  test('push do servidor: registra a inscrição e desliga', () async {
    final push = _ServerPush('inscricao');
    PlatformServices.instance.push = push;
    expect(await PlatformServices.instance.requestPushPermission(), isTrue);
    expect(repo.tokens, ['inscricao']);
    await PlatformServices.instance.disablePush();
    expect(push.disabled, isTrue);
  });
}
