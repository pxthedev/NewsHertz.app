import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:radar/data/api/api_client.dart';
import 'package:radar/data/api/http_repository.dart';
import 'package:radar/data/credential_vault.dart';
import 'package:radar/data/local_store.dart';
import 'package:radar/data/mock_repository.dart';
import 'package:radar/data/models.dart';
import 'package:radar/data/repository.dart';
import 'package:radar/l10n/app_copy.dart';
import 'package:radar/state/app_state.dart';
import 'package:radar/theme/app_theme.dart';
import 'package:radar/widgets/community.dart';
import 'package:radar/widgets/community_photos.dart';
// ignore: depend_on_referenced_packages
import 'package:image_picker_platform_interface/image_picker_platform_interface.dart';
import 'package:shared_preferences/shared_preferences.dart';

final _png = base64Decode(
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==');

class _Gallery extends ImagePickerPlatform {
  List<XFile> files = [];
  final limits = <int?>[];

  @override
  Future<List<XFile>> getMultiImageWithOptions(
      {MultiImagePickerOptions options =
          const MultiImagePickerOptions()}) async {
    limits.add(options.limit);
    return files;
  }

  @override
  Future<XFile?> getImageFromSource(
      {required ImageSource source,
      ImagePickerOptions options = const ImagePickerOptions()}) async {
    limits.add(1);
    return files.firstOrNull;
  }
}

class _Repo extends MockRepository {
  _Repo() : super(latency: false);
  final sent = <(String, int)>[];
  bool fail = false;

  @override
  Future<CommunityPost> postCommunity(String body,
      {String? parentId,
      String? articleId,
      List<Uint8List> photos = const []}) async {
    sent.add((body, photos.length));
    if (fail) throw const RepoException('A conexão está lenta.');
    return super.postCommunity(body,
        parentId: parentId, articleId: articleId, photos: photos);
  }
}

void main() {
  late _Gallery gallery;
  late _Repo repo;

  XFile photo([List<int>? bytes]) =>
      XFile.fromData(Uint8List.fromList(bytes ?? _png), name: 'f.png');

  Future<void> show(WidgetTester tester, Widget child,
      {Size size = const Size(390, 844)}) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    gallery = _Gallery();
    ImagePickerPlatform.instance = gallery;
    repo = _Repo();
    Repo.instance = repo;
    await tester.pumpWidget(AppScope(
      state: AppState(repo: repo, onboarded: true),
      child: MaterialApp(
          theme: buildRadarTheme(),
          locale: AppLanguage.portuguese.locale,
          supportedLocales: [AppLanguage.portuguese.locale],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          home: Scaffold(body: SingleChildScrollView(child: child))),
    ));
    await tester.pump();
  }

  Future<void> tapAdd(WidgetTester tester) async {
    await tester.tap(find.byIcon(Icons.add_photo_alternate_outlined));
    await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)));
    for (var i = 0; i < 6; i++) {
      await tester.pump();
    }
  }

  testWidgets('publica só com fotos, até quatro, e deixa tirar uma',
      (tester) async {
    await show(tester, const CommunityComposeSheet());
    gallery.files = [photo(), photo(), photo()];
    await tapAdd(tester);
    expect(find.text('3 de 4 fotos'), findsOneWidget);

    // Falta uma: a galeria é aberta para uma foto só.
    await tapAdd(tester);
    expect(gallery.limits, [4, 1]);
    expect(find.text('4 de 4 fotos'), findsOneWidget);
    await tapAdd(tester);
    expect(gallery.limits, hasLength(2));

    expect(find.bySemanticsLabel('Remover foto 1'), findsOneWidget);
    await tester.tap(find.byIcon(Icons.close).first);
    await tester.pump();
    expect(find.text('3 de 4 fotos'), findsOneWidget);

    await tester.tap(find.text('Publicar'));
    await tester.pump();
    expect(repo.sent, [('', 3)]);
  });

  testWidgets('recusa o que não é foto e mantém tudo se o envio falhar',
      (tester) async {
    await show(tester, const CommunityComposeSheet());
    gallery.files = [photo(utf8.encode('isto não é uma foto')), photo()];
    await tapAdd(tester);
    expect(find.text('1 de 4 fotos'), findsOneWidget);
    expect(find.text('Escolha fotos JPG ou PNG de até 4 MB.'), findsOneWidget);

    repo.fail = true;
    await tester.enterText(find.byType(TextField), 'Olha isso');
    await tester.pump();
    await tester.tap(find.text('Publicar'));
    await tester.pump();
    await tester.pump();
    expect(repo.sent, [('Olha isso', 1)]);
    expect(find.text('A conexão está lenta.'), findsOneWidget);
    expect(find.text('1 de 4 fotos'), findsOneWidget);
    expect(find.text('Olha isso'), findsOneWidget);
  });

  for (var count = 1; count <= 4; count++) {
    testWidgets('mostra $count foto(s) e abre em tela cheia', (tester) async {
      final images = [
        for (var i = 0; i < count; i++)
          CommunityImage(
              url: 'https://example.test/$i', width: 400, height: 3000)
      ];
      await show(tester, CommunityPhotos(images), size: const Size(320, 640));
      expect(find.byType(Image), findsNWidgets(count));
      expect(tester.getSize(find.byType(CommunityPhotos)).height,
          lessThanOrEqualTo(420));
      await tester
          .tap(find.bySemanticsLabel('Foto $count de $count'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.byType(PhotoViewer), findsOneWidget);
      if (count > 1) expect(find.text('$count/$count'), findsOneWidget);
      await tester.tap(find.byIcon(Icons.close));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.byType(PhotoViewer), findsNothing);
      // As fotos de teste não existem na rede: o erro é tratado na tela.
      while (tester.takeException() != null) {}
    });
  }

  test('envia as fotos em Base64 e completa o endereço das imagens', () async {
    SharedPreferences.setMockInitialValues({});
    final store = await LocalStore.open(vault: MemoryCredentialVault());
    await store.setCredentials(
        token: 'account', refreshToken: 'refresh', isAccount: true);
    Map<String, dynamic>? body;
    final api = ApiClient(
        baseUrl: 'https://example.test',
        store: store,
        client: MockClient((request) async {
          body = jsonDecode(request.body) as Map<String, dynamic>;
          return http.Response(
              jsonEncode({
                'id': '7',
                'authorId': 'ana',
                'body': '',
                'createdAt': '2026-12-23T10:00:00Z',
                'images': [
                  {
                    'url': '/v1/community/images/abc',
                    'width': 1280,
                    'height': 640
                  }
                ],
              }),
              201);
        }));
    final post =
        await HttpRepository(api, store).postCommunity('', photos: [_png]);
    expect(body, {
      'body': '',
      'photos': [base64Encode(_png)]
    });
    expect(post.images.single.url,
        'https://example.test/v1/community/images/abc');
    expect(post.images.single.ratio, 2);
    // Curtir não pode apagar as fotos da publicação.
    expect(post.copyWith(liked: true).images, hasLength(1));
  });
}
