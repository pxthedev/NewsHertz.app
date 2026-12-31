import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import '../json.dart';
import '../local_store.dart';
import '../models.dart';
import '../repository.dart';
import '../video_script.dart';
import 'api_client.dart';

/// Implementação real, falando com a API em Java/Spring Boot. Endpoints e formatos em docs/API.md.
///
/// Offline: a primeira página do feed "Pra você" fica em cache (50 matérias). Sem conexão,
/// o feed devolve esse cache com `offline: true` e a matéria é buscada no cache dos salvos.
class HttpRepository extends RadarRepository {
  HttpRepository(this.api, this.store);

  final ApiClient api;
  final LocalStore store;

  final _headlineCache = <(String, String, String), Future<String?>>{};
  final _headlineQueue = <String, Map<String, Completer<String?>>>{};
  Timer? _headlineTimer;

  Future<String?> translatedHeadline(Article article, String language) {
    final key = (language, article.id, article.title);
    if (_headlineCache.length >= 400) {
      _headlineCache.remove(_headlineCache.keys.first);
    }
    return _headlineCache.putIfAbsent(key, () {
      final pending = _headlineQueue.putIfAbsent(language, () => {});
      final result = pending.putIfAbsent(article.id, Completer<String?>.new);
      _headlineTimer ??=
          Timer(const Duration(milliseconds: 35), _flushHeadlines);
      return result.future.then((translation) {
        if (translation == null) _headlineCache.remove(key);
        return translation;
      });
    });
  }

  Future<void> _flushHeadlines() async {
    _headlineTimer = null;
    final batches = Map.of(_headlineQueue);
    _headlineQueue.clear();
    for (final group in batches.entries) {
      final entries = group.value.entries.toList();
      for (var offset = 0; offset < entries.length; offset += 15) {
        final batch = entries.skip(offset).take(15).toList();
        Json? response;
        try {
          response = await _get('/v1/articles/headline-translations', {
            'ids': batch.map((entry) => entry.key).join(','),
            'language': group.key,
          });
        } on RepoException {
          // A notícia permanece legível no idioma original.
        } on TypeError {
          // Respostas inesperadas também preservam o título original.
        }
        for (final entry in batch) {
          final title = response?[entry.key];
          entry.value
              .complete(title is String && title.isNotEmpty ? title : null);
        }
      }
    }
  }

  void _checkOnline() {
    if (simulateOffline) {
      throw const RepoException(
          'Sem conexão. Mostrando as últimas notícias salvas.',
          offline: true);
    }
  }

  Future<Json> _get(String path,
      [Map<String, Object?> query = const {}]) async {
    _checkOnline();
    return await api.get(path, query: query) as Json;
  }

  @override
  Future<HomeSummary> home(
          {bool showRumors = false,
          Set<NewsCategory> topics = const {}}) async =>
      remember(HomeSummary.fromJson(await _get(
          '/v1/home', {'rumors': showRumors, 'topics': _topics(topics)})));

  /// Tópicos seguidos no formato do servidor (vazio = todos os tópicos).
  static String _topics(Set<NewsCategory> topics) =>
      (topics.map((t) => t.slug).toList()..sort()).join(',');

  @override
  Future<FeedPage> feed({
    String? cursor,
    FeedFilter filter = FeedFilter.forYou,
    Set<NewsCategory> topics = const {},
    bool showRumors = false,
  }) async {
    try {
      final page = remember(FeedPage.fromJson(await _get('/v1/feed', {
        'filter': filter.slug,
        'cursor': cursor,
        'limit': 20,
        'rumors': showRumors,
        'topics': _topics(topics),
      })));
      if (cursor == null && filter == FeedFilter.forYou) {
        await store.cacheFeed(page.items);
      }
      return page;
    } on RepoException catch (e) {
      if (!e.offline || cursor != null) rethrow;
      final cached =
          store.cachedFeed().where((a) => showRumors || a.confirmed).toList();
      return remember(FeedPage(items: cached, offline: true, slow: e.slow));
    }
  }

  static String _filters(Set<NewsCategory> topics, bool showRumors) =>
      '${_topics(topics)}|$showRumors';

  @override
  HomeSnapshot? homeSnapshot(
      {Set<NewsCategory> topics = const {}, bool showRumors = false}) {
    final snapshot = store.homeSnapshot(_filters(topics, showRumors));
    if (snapshot == null) return null;
    remember(snapshot.items);
    if (snapshot.home case final home?) remember(home);
    return snapshot;
  }

  @override
  Future<void> saveHomeSnapshot(HomeSnapshot snapshot,
          {Set<NewsCategory> topics = const {}, bool showRumors = false}) =>
      store.saveHomeSnapshot(_filters(topics, showRumors), snapshot);

  @override
  Future<int> newCount({
    required DateTime since,
    FeedFilter filter = FeedFilter.forYou,
    Set<NewsCategory> topics = const {},
    bool showRumors = false,
  }) async {
    final j = await _get('/v1/feed/new-count', {
      'since': since,
      'filter': filter.slug,
      'rumors': showRumors,
      'topics': _topics(topics),
    });
    return j.integer('count');
  }

  @override
  Future<Article?> article(String id) async {
    final cached = byId(id);
    if (cached != null && cached.body.trim().isNotEmpty) return cached;
    try {
      return remember<Article>(
          Article.fromJson(await _get('/v1/articles/$id')));
    } on RepoException catch (e) {
      if (e.statusCode == 404) return null;
      if (e.offline) {
        if (cached != null) return cached;
        for (final a in [...store.savedArticles(), ...store.cachedFeed()]) {
          if (a.id == id) return remember<Article>(a);
        }
      }
      rethrow;
    }
  }

  @override
  Future<ArticleCommentsPage> articleComments(String id,
      {String? before, String? parentId}) async {
    final result = await _get(
        '/v1/articles/${Uri.encodeComponent(id)}/comments',
        {'before': before, 'parentId': parentId});
    return (
      items: result.objects('items').map(ArticleComment.fromJson).toList(),
      nextCursor: result['nextCursor'] as String?,
    );
  }

  @override
  Future<ArticleComment> postArticleComment(String id, String body,
      {String? parentId}) async {
    _checkOnline();
    return ArticleComment.fromJson(await api.post(
            '/v1/articles/${Uri.encodeComponent(id)}/comments',
            body: {'body': body, if (parentId != null) 'parentId': parentId})
        as Json);
  }

  @override
  Future<int> setArticleCommentLike(
      String id, String commentId, bool liked) async {
    _checkOnline();
    final path =
        '/v1/articles/${Uri.encodeComponent(id)}/comments/${Uri.encodeComponent(commentId)}/like';
    final result =
        (liked ? await api.put(path) : await api.delete(path)) as Json;
    return result.integer('likeCount');
  }

  @override
  Future<void> deleteArticleComment(String id, String commentId) async {
    _checkOnline();
    await api.delete(
        '/v1/articles/${Uri.encodeComponent(id)}/comments/${Uri.encodeComponent(commentId)}');
  }

  @override
  Future<void> reportArticleComment(
      String id, String commentId, String reason) async {
    _checkOnline();
    await api.post(
        '/v1/articles/${Uri.encodeComponent(id)}/comments/${Uri.encodeComponent(commentId)}/report',
        body: {'reason': reason});
  }

  @override
  Future<void> blockCommentAuthor(String id, String commentId) async {
    _checkOnline();
    await api.post(
        '/v1/articles/${Uri.encodeComponent(id)}/comments/${Uri.encodeComponent(commentId)}/block-author');
  }

  @override
  Future<List<BlockedUser>> blockedUsers() async {
    _checkOnline();
    final result = await api.get('/v1/me/blocks') as List<dynamic>;
    return [
      for (final item in result.whereType<Map<String, dynamic>>())
        BlockedUser.fromJson(item)
    ];
  }

  @override
  Future<void> unblockUser(String userId) async {
    _checkOnline();
    await api.delete('/v1/me/blocks/${Uri.encodeComponent(userId)}');
  }

  // ---- Comunidade
  static String _post(String id) =>
      '/v1/community/posts/${Uri.encodeComponent(id)}';
  static String _person(String id) =>
      '/v1/community/users/${Uri.encodeComponent(id)}';

  CommunityPost _communityPost(Json json) =>
      CommunityPost.fromJson(json, base: api.baseUrl);

  Future<CommunityPage> _communityPage(
      String path, Map<String, Object?> query) async {
    final result = await _get(path, query);
    return (
      items: result.objects('items').map(_communityPost).toList(),
      nextCursor: result.strOrNull('nextCursor'),
    );
  }

  @override
  Future<CommunityPage> communityFeed(
          {bool following = false, String? before}) =>
      _communityPage('/v1/community/posts',
          {'feed': following ? 'following' : 'all', 'before': before});

  @override
  Future<CommunityPost> communityPost(String id) async =>
      _communityPost(await _get(_post(id)));

  @override
  Future<CommunityPage> communityReplies(String postId, {String? after}) =>
      _communityPage('${_post(postId)}/replies', {'after': after});

  @override
  Future<CommunityPost> postCommunity(String body,
      {String? parentId,
      String? articleId,
      List<Uint8List> photos = const []}) async {
    _checkOnline();
    return _communityPost(await api.post('/v1/community/posts',
        body: {
          'body': body,
          if (parentId != null) 'parentId': parentId,
          if (articleId != null) 'articleId': articleId,
          if (photos.isNotEmpty) 'photos': photos.map(base64Encode).toList(),
        },
        // Fotos numa rede de celular lenta demoram mais que o tempo normal.
        timeout: photos.isEmpty ? null : const Duration(seconds: 90)) as Json);
  }

  @override
  Future<ArticleDebate> articleDebate(String articleId,
      {String? before}) async {
    final result = await _get(
        '/v1/community/articles/${Uri.encodeComponent(articleId)}/posts',
        {'before': before});
    return (
      items: result.objects('items').map(_communityPost).toList(),
      nextCursor: result.strOrNull('nextCursor'),
      total: result.integer('total'),
    );
  }

  @override
  Future<void> deleteCommunityPost(String id) async {
    _checkOnline();
    await api.delete(_post(id));
  }

  @override
  Future<int> setCommunityLike(String id, bool liked) async {
    _checkOnline();
    final path = '${_post(id)}/like';
    final result =
        (liked ? await api.put(path) : await api.delete(path)) as Json;
    return result.integer('likeCount');
  }

  @override
  Future<void> reportCommunityPost(String id, String reason) async {
    _checkOnline();
    await api.post('${_post(id)}/report', body: {'reason': reason});
  }

  @override
  Future<CommunityProfile> communityProfile(String userId) async =>
      CommunityProfile.fromJson(await _get(_person(userId)));

  @override
  Future<CommunityPage> communityUserPosts(String userId, {String? before}) =>
      _communityPage('${_person(userId)}/posts', {'before': before});

  @override
  Future<List<CommunityProfile>> searchCommunityPeople(String query) async =>
      (await _get('/v1/community/users', {'q': query}))
          .objects('items')
          .map(CommunityProfile.fromJson)
          .toList();

  @override
  Future<int> setCommunityFollow(String userId, bool follow) async {
    _checkOnline();
    final path = '${_person(userId)}/follow';
    final result =
        (follow ? await api.put(path) : await api.delete(path)) as Json;
    return result.integer('followers');
  }

  @override
  Future<void> blockCommunityUser(String userId) async {
    _checkOnline();
    await api.post('${_person(userId)}/block');
  }

  @override
  Future<ArticleTranslation> translateArticle(
          String id, String language) async =>
      ArticleTranslation.fromJson(await _get(
        '/v1/articles/${Uri.encodeComponent(id)}/translation',
        {'language': language},
      ));

  @override
  Future<List<String>> translateText(
      String id, List<String> paragraphs, String language) async {
    _checkOnline();
    final json = await api.post(
        '/v1/articles/${Uri.encodeComponent(id)}/text-translation',
        body: {'language': language, 'paragraphs': paragraphs},
        // Texto longo: a IA traduz em blocos.
        timeout: const Duration(seconds: 90)) as Json;
    final translated = json.list('paragraphs').whereType<String>().toList();
    if (translated.length != paragraphs.length) {
      throw const RepoException('Tradução indisponível.');
    }
    return translated;
  }

  @override
  Future<BipChatReply> bipChat(List<BipChatMessage> messages,
      {required String language,
      Set<NewsCategory> topics = const {},
      String? articleId}) async {
    _checkOnline();
    final reply = BipChatReply.fromJson(await api.post('/v1/bip/chat', body: {
      'messages': [for (final m in messages) m.toJson()],
      'language': language,
      'topics': topics.map((t) => t.slug).join(','),
      if (articleId != null) 'articleId': articleId,
    }) as Json);
    remember(reply.articles);
    return reply;
  }

  @override
  Future<VideoScript> videoScript(List<String> articleIds,
      {required ScriptFormat format,
      required ScriptTone tone,
      required String language}) async {
    _checkOnline();
    // O servidor espera a IA por até 20 s e pode tentar um segundo modelo. Desistir antes
    // gastaria a cota da pessoa sem entregar o roteiro.
    return VideoScript.fromJson(await api.post('/v1/bip/script',
        body: {
          'articleIds': articleIds,
          'format': format.code,
          'tone': tone.code,
          'language': language,
        },
        timeout: const Duration(seconds: 50)) as Json);
  }

  @override
  Future<List<Article>> articles(List<String> ids) async {
    final missing = ids.where((id) => byId(id) == null).toList();
    if (missing.isNotEmpty) {
      try {
        for (var offset = 0; offset < missing.length; offset += 100) {
          final batch = missing.sublist(offset,
              (offset + 100 < missing.length ? offset + 100 : missing.length));
          final j = await _get('/v1/articles', {'ids': batch.join(',')});
          remember(j.objects('items').map(Article.fromJson).toList());
        }
      } on RepoException catch (e) {
        if (!e.offline) rethrow;
        remember(store
            .savedArticles()
            .where((a) => missing.contains(a.id))
            .toList());
      }
    }
    return ids.map(byId).whereType<Article>().toList();
  }

  @override
  Future<TopicPage> topic(NewsCategory c,
          {String? company, String? cursor, bool showRumors = false}) async =>
      remember(TopicPage.fromJson(await _get('/v1/topics/${c.slug}',
          {'company': company, 'cursor': cursor, 'rumors': showRumors})));

  @override
  Future<ExploreData> explore() async =>
      ExploreData.fromJson(await _get('/v1/explore'));

  @override
  Future<SearchResult> search(String query, {bool showRumors = false}) async {
    if (query.trim().isEmpty) return SearchResult.empty;
    return remember(SearchResult.fromJson(
        await _get('/v1/search', {'q': query.trim(), 'rumors': showRumors})));
  }

  @override
  Future<LiveEvent?> liveEvent(String id) async {
    try {
      return LiveEvent.fromJson(await _get('/v1/live/$id'));
    } on RepoException catch (e) {
      if (e.statusCode == 404) return null;
      rethrow;
    }
  }

  // ---- Usuário

  Future<UserProfile> updateProfile(
      {required String name,
      required String bio,
      Uint8List? avatar,
      bool removeAvatar = false,
      String? headline,
      String? pronouns,
      String? location,
      String? website,
      String? accentColor,
      String? handle}) async {
    _checkOnline();
    return UserProfile.fromJson(await api.put('/v1/me', body: {
      'name': name,
      'bio': bio,
      if (headline != null) 'headline': headline,
      if (pronouns != null) 'pronouns': pronouns,
      if (location != null) 'location': location,
      if (website != null) 'website': website,
      if (accentColor != null) 'accentColor': accentColor,
      if (handle != null) 'handle': handle,
      if (avatar != null) 'avatarBase64': base64Encode(avatar),
      if (removeAvatar) 'removeAvatar': true,
    }) as Json);
  }

  @override
  Future<UserProfile> me() async => UserProfile.fromJson(await _get('/v1/me'));

  @override
  Future<WeeklyStats> weeklyStats() async =>
      WeeklyStats.fromJson(await _get('/v1/me/stats/weekly'));

  @override
  Future<UserPrefs?> prefs() async {
    try {
      return UserPrefs.fromJson(await _get('/v1/me/prefs'));
    } on RepoException catch (e) {
      if (e.statusCode == 404) return null;
      rethrow;
    }
  }

  @override
  Future<void> savePrefs(UserPrefs prefs) =>
      api.put('/v1/me/prefs', body: prefs.toJson());

  @override
  Future<List<AlertItem>> alerts() async => (await _get('/v1/me/alerts'))
      .objects('items')
      .map(AlertItem.fromJson)
      .toList();

  @override
  Future<void> markAlertsRead(List<String> ids) =>
      api.post('/v1/me/alerts/read', body: {'ids': ids});

  @override
  Future<List<SavedEntry>> saved() async => (await _get('/v1/me/saved'))
      .objects('items')
      .map(SavedEntry.fromJson)
      .toList();

  @override
  Future<void> setSaved(String articleId,
          {required bool saved, double? progress, bool? archived}) =>
      saved
          ? api.put('/v1/me/saved/$articleId', body: {
              if (progress != null) 'progress': progress,
              if (archived != null) 'archived': archived,
            })
          : api.delete('/v1/me/saved/$articleId');

  @override
  Future<void> setFollowing(String entityId, {required bool following}) =>
      following
          ? api.put('/v1/me/following/$entityId')
          : api.delete('/v1/me/following/$entityId');

  @override
  Future<void> registerWidgetDevice(String deviceId) =>
      api.post('/v1/me/widget-device', body: {'deviceId': deviceId});

  @override
  Future<ReadConfirmation> confirmRead(String articleId) async {
    _checkOnline();
    return ReadConfirmation.fromJson(
        await api.post('/v1/me/reads/$articleId/confirm') as Json);
  }

  @override
  Future<ArticleAudio> articleAudio(String articleId,
      {bool request = false, String? fullText}) async {
    _checkOnline();
    final path = '/v1/articles/${Uri.encodeComponent(articleId)}/audio';
    return _playable(ArticleAudio.fromJson((request
        ? await api.post(path, body: _narrationText(fullText))
        : await api.get(path)) as Json));
  }

  static Json _narrationText(String? fullText) => {
        if (fullText != null && fullText.isNotEmpty)
          'text':
              fullText.length > 60000 ? fullText.substring(0, 60000) : fullText,
      };

  @override
  Future<List<PlaylistItem>> audioPlaylist() async => [
        for (final j in (await _get('/v1/me/playlist')).objects('items'))
          if (PlaylistItem.fromJson(j) case final item)
            PlaylistItem(item.articleId, _playable(item.audio)),
      ];

  @override
  Future<ArticleAudio> addToPlaylist(String articleId,
      {String? fullText}) async {
    _checkOnline();
    return _playable(ArticleAudio.fromJson(await api.put(
        '/v1/me/playlist/${Uri.encodeComponent(articleId)}',
        body: _narrationText(fullText)) as Json));
  }

  @override
  Future<void> removeFromPlaylist(String articleId) =>
      api.delete('/v1/me/playlist/${Uri.encodeComponent(articleId)}');

  ArticleAudio _playable(ArticleAudio audio) {
    final url = audio.url;
    if (url == null || !url.startsWith('/')) return audio;
    return ArticleAudio(audio.state,
        url: _onApi(url), durationSeconds: audio.durationSeconds);
  }

  /// O backend devolve o caminho; no app ele fica no mesmo host da API.
  String _onApi(String path) =>
      (api.baseUrl.isEmpty ? Uri.base : Uri.parse(api.baseUrl))
          .resolve(path)
          .toString();

  @override
  Future<Briefing> briefing({bool request = false}) async {
    _checkOnline();
    const path = '/v1/me/briefing';
    final briefing = Briefing.fromJson(
        (request ? await api.post(path) : await api.get(path)) as Json);
    final url = briefing.url;
    return url == null || !url.startsWith('/')
        ? briefing
        : briefing.at(_onApi(url));
  }

  @override
  Future<bool> readConfirmed(String articleId) async =>
      (await _get('/v1/me/reads/$articleId')).boolean('confirmed');

  @override
  Future<void> registerPushToken(String token,
          {required String platform, String kind = 'token'}) =>
      api.post('/v1/me/push-tokens',
          body: {'token': token, 'platform': platform, 'kind': kind});

  @override
  Future<void> removePushToken(String token) =>
      api.delete('/v1/me/push-tokens', body: {'token': token});

  @override
  Future<String?> webPushKey() async {
    final key = (await _get('/v1/push/web-key')).str('publicKey');
    return key.isEmpty ? null : key;
  }
}
