import 'dart:typed_data';

import '../utils/format.dart';
import 'mock_data.dart';
import 'models.dart';
import 'repository.dart';

/// Repositório com dados mockados. Padrão quando não há `RADAR_API_URL`.
/// Simula latência, paginação, chegada de notícias novas e falta de conexão.
class MockRepository extends RadarRepository {
  MockRepository({this.latency = true}) {
    for (final a in buildMockArticles()) {
      _base.add(remember(a));
    }
  }

  /// false nos testes.
  final bool latency;

  final List<Article> _base = [];
  final DateTime _startedAt = DateTime.now();
  final List<Article> _arrived = [];
  final _alerts = buildMockAlerts();
  final _comments = <String, List<ArticleComment>>{};
  final _replies = <String, List<ArticleComment>>{};
  int _commentSequence = 0;

  @override
  Future<ArticleCommentsPage> articleComments(String id,
          {String? before, String? parentId}) async =>
      (
        items: List<ArticleComment>.of(
            (parentId == null ? _comments[id] : _replies[parentId]) ??
                const []),
        nextCursor: null
      );

  @override
  Future<ArticleComment> postArticleComment(String id, String body,
      {String? parentId}) async {
    final profile = await me();
    final comment = ArticleComment(
        '${++_commentSequence}', profile.name, body, DateTime.now(), true);
    final roots = _comments.putIfAbsent(id, () => []);
    if (parentId == null) {
      roots.insert(0, comment);
    } else {
      final index = roots.indexWhere((item) => item.id == parentId);
      if (index < 0) throw const RepoException('Comentário indisponível.');
      (_replies[parentId] ??= []).insert(0, comment);
      roots[index] =
          roots[index].copyWith(replyCount: _replies[parentId]!.length);
    }
    return comment;
  }

  @override
  Future<void> deleteArticleComment(String id, String commentId) async {
    final roots = _comments[id];
    if (roots == null) return;
    roots.removeWhere((comment) => comment.id == commentId);
    _replies.remove(commentId);
    for (var i = 0; i < roots.length; i++) {
      final replies = _replies[roots[i].id];
      if (replies == null) continue;
      replies.removeWhere((reply) => reply.id == commentId);
      roots[i] = roots[i].copyWith(replyCount: replies.length);
    }
  }

  @override
  Future<int> setArticleCommentLike(
      String id, String commentId, bool liked) async {
    final roots = _comments[id] ?? const <ArticleComment>[];
    for (final list in [
      roots,
      for (final root in roots)
        if (_replies[root.id] case final replies?) replies,
    ]) {
      final index = list.indexWhere((comment) => comment.id == commentId);
      if (index < 0) continue;
      list[index] =
          list[index].copyWith(liked: liked, likeCount: liked ? 1 : 0);
      return list[index].likeCount;
    }
    throw const RepoException('Comentário indisponível.');
  }

  // ---- Comunidade (em memória; os ids crescem com o tempo)
  final List<CommunityPost> _community = [
    CommunityPost(
        id: '3',
        authorId: 'mock-ana',
        author: 'Ana Lima',
        authorHandle: 'analima',
        authorVerified: true,
        accent: 'purple',
        body:
            'Testei o novo modelo da OpenAI no trabalho hoje. Pra revisar código melhorou demais, mas ainda erra feio em SQL. Mais alguém?',
        createdAt: DateTime.now().subtract(const Duration(minutes: 12)),
        likeCount: 8,
        replyCount: 1),
    CommunityPost(
        id: '2',
        authorId: 'mock-ana',
        author: 'Ana Lima',
        authorHandle: 'analima',
        parentId: '3',
        accent: 'purple',
        body: 'Spoiler: o JOIN continua sendo meu trabalho.',
        createdAt: DateTime.now().subtract(const Duration(minutes: 9)),
        likeCount: 2),
    CommunityPost(
        id: '1',
        authorId: 'mock-caio',
        author: 'Caio Souza',
        authorHandle: 'caio_souza',
        accent: 'teal',
        body: 'Qual placa de vídeo vocês comprariam hoje pra rodar IA em casa?',
        createdAt: DateTime.now().subtract(const Duration(hours: 1)),
        likeCount: 3),
  ];
  final _communityFollows = <String>{};
  int _communitySequence = 3;

  CommunityPage _communityPage(bool Function(CommunityPost) test) =>
      (items: _community.where(test).toList(), nextCursor: null);

  int _communityIndex(String id) {
    final index = _community.indexWhere((p) => p.id == id);
    if (index < 0) throw const RepoException('Publicação indisponível.');
    return index;
  }

  @override
  Future<CommunityPage> communityFeed(
      {bool following = false, String? before}) async {
    _checkOnline();
    return _communityPage((p) =>
        p.parentId == null &&
        (!following || p.mine || _communityFollows.contains(p.authorId)));
  }

  @override
  Future<CommunityPost> communityPost(String id) async =>
      _community[_communityIndex(id)];

  @override
  Future<CommunityPage> communityReplies(String postId,
      {String? after}) async {
    final page = _communityPage((p) => p.parentId == postId);
    return (items: page.items.reversed.toList(), nextCursor: null);
  }

  @override
  Future<CommunityPost> postCommunity(String body,
      {String? parentId,
      String? articleId,
      List<Uint8List> photos = const []}) async {
    _checkOnline();
    final article = articleId == null ? null : byId(articleId);
    final profile = await me();
    final post = CommunityPost(
        id: '${++_communitySequence}',
        parentId: parentId,
        authorId: profile.id,
        author: profile.name,
        body: body,
        createdAt: DateTime.now(),
        images: [
          for (final photo in photos)
            CommunityImage(
                url: Uri.dataFromBytes(photo, mimeType: 'image/png').toString(),
                width: 4,
                height: 3)
        ],
        article: article == null ? null : CommunityArticle.of(article),
        mine: true);
    if (parentId != null) {
      final i = _communityIndex(parentId);
      _community[i] =
          _community[i].copyWith(replyCount: _community[i].replyCount + 1);
    }
    _community.insert(0, post);
    return post;
  }

  @override
  Future<ArticleDebate> articleDebate(String articleId,
      {String? before}) async {
    _checkOnline();
    final items = _community.where((p) => p.article?.id == articleId).toList();
    return (items: items, nextCursor: null, total: items.length);
  }

  @override
  Future<void> deleteCommunityPost(String id) async {
    final post = _community[_communityIndex(id)];
    _community.removeWhere((p) => p.id == id || p.parentId == id);
    final parent = _community.indexWhere((p) => p.id == post.parentId);
    if (parent >= 0) {
      _community[parent] = _community[parent]
          .copyWith(replyCount: _community[parent].replyCount - 1);
    }
  }

  @override
  Future<int> setCommunityLike(String id, bool liked) async {
    final i = _communityIndex(id);
    final post = _community[i];
    if (post.liked != liked) {
      _community[i] = post.copyWith(
          liked: liked, likeCount: post.likeCount + (liked ? 1 : -1));
    }
    return _community[i].likeCount;
  }

  @override
  Future<void> reportCommunityPost(String id, String reason) async =>
      _community.removeAt(_communityIndex(id));

  @override
  Future<CommunityProfile> communityProfile(String userId) async {
    final profile = await me();
    final mine = userId == profile.id;
    final posts = _community.where((p) => p.authorId == userId);
    if (!mine && posts.isEmpty) {
      throw const RepoException('Perfil indisponível.', statusCode: 404);
    }
    final followed = _communityFollows.contains(userId);
    return CommunityProfile(
        id: userId,
        name: mine ? profile.name : posts.first.author,
        handle: mine ? profile.handle : posts.first.authorHandle,
        bio: mine ? '' : 'Vivo de tecnologia e café.',
        accent: mine ? null : posts.first.accent,
        verified: posts.any((p) => p.authorVerified),
        mine: mine,
        posts: posts.where((p) => p.parentId == null).length,
        followers: (mine ? 0 : 41) + (followed ? 1 : 0),
        following: mine ? _communityFollows.length : 17,
        followedByMe: followed);
  }

  @override
  Future<CommunityPage> communityUserPosts(String userId,
          {String? before}) async =>
      _communityPage((p) => p.authorId == userId && p.parentId == null);

  @override
  Future<List<CommunityProfile>> searchCommunityPeople(String query) async {
    _checkOnline();
    final q = query.trim().toLowerCase();
    final ids = {
      for (final p in _community)
        if (!p.mine &&
            (p.authorHandle.startsWith(q.replaceFirst('@', '')) ||
                ' ${p.author.toLowerCase()}'.contains(' $q')))
          p.authorId
    };
    return [for (final id in ids) await communityProfile(id)];
  }

  @override
  Future<int> setCommunityFollow(String userId, bool follow) async {
    follow ? _communityFollows.add(userId) : _communityFollows.remove(userId);
    return (await communityProfile(userId)).followers;
  }

  @override
  Future<void> blockCommunityUser(String userId) async {
    _communityFollows.remove(userId);
    _community.removeWhere((p) => p.authorId == userId);
  }

  final Map<String, SavedEntry> _saved = {
    for (final (i, id) in mockSavedIds.indexed)
      id: SavedEntry(
        articleId: id,
        savedAt: DateTime.now().subtract(Duration(hours: i * 5)),
        progress: mockReadProgress[id] ?? 0,
      ),
  };
  UserPrefs? _prefs;

  static const heroId = 'nvidia-fabrica';
  static const maxPages = 4;

  Future<void> _wait(int ms) => latency
      ? Future<void>.delayed(Duration(milliseconds: ms))
      : Future.value();

  void _checkOnline() {
    if (simulateOffline) {
      throw const RepoException('Sem conexão.', offline: true);
    }
  }

  List<Article> _visible({required bool showRumors}) {
    final list = [..._arrived, ..._base]
        .where((a) => a.id != heroId && (showRumors || a.confirmed))
        .toList()
      ..sort((a, b) => b.publishedAt.compareTo(a.publishedAt));
    return list;
  }

  List<Article> _filtered(
      FeedFilter filter, Set<NewsCategory> topics, bool showRumors) {
    final list = _visible(showRumors: showRumors);
    return switch (filter) {
      FeedFilter.forYou => topics.isEmpty
          ? list
          : list.where((a) => topics.contains(a.category)).toList(),
      FeedFilter.urgent => list
          .where((a) =>
              a.urgency != Urgency.normal &&
              (topics.isEmpty || topics.contains(a.category)))
          .toList(),
      FeedFilter.following =>
        list.where((a) => topics.contains(a.category)).toList(),
    };
  }

  @override
  Future<HomeSummary> home(
      {bool showRumors = false, Set<NewsCategory> topics = const {}}) async {
    await _wait(300);
    return remember(HomeSummary(
      hero: byId(heroId)!,
      scoopsSinceLastNight: 14,
      trending: const TrendingTag(
          tag: 'ransomware', count: 231, perDay: [3, 4, 2, 6, 5, 7, 10]),
    ));
  }

  @override
  Future<FeedPage> feed({
    String? cursor,
    FeedFilter filter = FeedFilter.forYou,
    Set<NewsCategory> topics = const {},
    bool showRumors = false,
  }) async {
    final page = int.tryParse(cursor ?? '') ?? 0;
    await _wait(page == 0 ? 700 : 500);
    final list = _filtered(filter, topics, showRumors);
    if (simulateOffline) {
      // Igual ao HttpRepository: cache das últimas matérias + aviso.
      return FeedPage(
          items: page == 0 ? list.take(6).toList() : const [], offline: true);
    }
    if (page == 0) {
      return FeedPage(items: list, nextCursor: list.isEmpty ? null : '1');
    }
    final older = [for (final a in list) _olderCopy(a, page)];
    return remember(FeedPage(
        items: older, nextCursor: page < maxPages ? '${page + 1}' : null));
  }

  Article _olderCopy(Article a, int page) {
    final shift = Duration(hours: 10 * page);
    return a.copyWith(
      id: '${a.id}~$page',
      publishedAt: a.publishedAt.subtract(shift),
      detectedAt: a.detectedAt.subtract(shift),
    );
  }

  /// Depois de 12 s com o app aberto, "chegam" 3 notícias.
  @override
  Future<int> newCount({
    required DateTime since,
    FeedFilter filter = FeedFilter.forYou,
    Set<NewsCategory> topics = const {},
    bool showRumors = false,
  }) async {
    if (DateTime.now().difference(_startedAt).inSeconds < 12) return 0;
    if (_arrived.isEmpty) {
      final now = DateTime.now();
      for (final a in buildNewArrivals(1)) {
        _arrived.add(remember(a.copyWith(publishedAt: now, detectedAt: now)));
      }
    }
    return _arrived.where((a) => a.publishedAt.isAfter(since)).length;
  }

  @override
  Future<Article?> article(String id) async {
    final cached = byId(id);
    if (cached != null) return cached;
    await _wait(300);
    _checkOnline();
    return null;
  }

  @override
  Future<List<Article>> articles(List<String> ids) async =>
      ids.map(byId).whereType<Article>().toList();

  @override
  Future<TopicPage> topic(NewsCategory c,
      {String? company, String? cursor, bool showRumors = false}) async {
    await _wait(250);
    _checkOnline();
    final items = _visible(showRumors: showRumors).where((a) {
      if (a.category != c &&
          !(c == NewsCategory.ia && a.title.contains('IA'))) {
        return false;
      }
      if (company == null) return true;
      return a.entities.any((e) => e.name == company) ||
          a.title.contains(company);
    }).toList();
    final (today, week, scoops) = _statsFor(c);
    return remember(TopicPage(
      today: today,
      week: week,
      scoops: scoops,
      companies: companiesByCategory[c] ?? const [],
      feed: FeedPage(items: items),
    ));
  }

  (int, int, int) _statsFor(NewsCategory c) {
    if (c == NewsCategory.ia) return (48, 312, 6);
    final today = c.dailyAvg * 2 + 4;
    return (today, today * 6 + 7, c.scoopsAvg * 2);
  }

  @override
  Future<ExploreData> explore() async {
    await _wait(250);
    _checkOnline();
    return const ExploreData(
        topics: mockTopicStats, trending: mockTrending, people: mockPeople);
  }

  /// Sem servidor o Bip não usa IA: procura palavras da pergunta nos títulos.
  @override
  Future<BipChatReply> bipChat(List<BipChatMessage> messages,
      {required String language,
      Set<NewsCategory> topics = const {},
      String? articleId}) async {
    await _wait(300);
    // Sobre a matéria aberta, sem IA: o Bip repete o resumo dela.
    final open = articleId == null ? null : byId(articleId);
    if (open != null && open.summary.any((s) => s.trim().isNotEmpty)) {
      _checkOnline();
      return BipChatReply(
          'Pelo que eu li: ${open.summary.firstWhere((s) => s.trim().isNotEmpty).trim()}',
          const []);
    }
    _checkOnline();
    final words = fold(messages.last.text)
        .split(RegExp(r'[^a-z0-9]+'))
        .where((w) => w.length >= 4)
        .toList();
    final found = _visible(showRumors: false)
        .where((a) => words.any(fold('${a.title} ${a.kickerLabel}').contains))
        .take(2)
        .toList();
    return found.isEmpty
        ? const BipChatReply(
            'Ainda não vi notícia sobre isso. Tenta buscar na lupa da tela Agora!',
            [])
        : BipChatReply('Achei isso aqui sobre o assunto:', found);
  }

  @override
  Future<SearchResult> search(String query, {bool showRumors = false}) async {
    final q = fold(query.trim());
    if (q.isEmpty) return SearchResult.empty;
    await _wait(150);
    _checkOnline();
    final all = [byId(heroId)!, ..._visible(showRumors: showRumors)];
    final words = q.split(' ').where((w) => w.isNotEmpty);
    final articles = all.where((a) {
      final hay = fold(
          '${a.title} ${a.kickerLabel} ${a.entities.map((e) => e.name).join(' ')}');
      return words.every(hay.contains);
    }).toList();
    EntityInfo? entity;
    if (q.length >= 2) {
      for (final e in mockEntities) {
        final name = fold(e.name);
        if (name.startsWith(q) || q.startsWith(name)) {
          entity = e;
          break;
        }
      }
    }
    final people = mockPeople
        .where((p) =>
            fold(p.fullName).contains(q) || fold(p.shortName).contains(q))
        .toList();
    return SearchResult(articles: articles, entity: entity, people: people);
  }

  @override
  Future<LiveEvent?> liveEvent(String id) async => buildMockLiveEvent();

  @override
  Future<UserProfile> me() async => UserProfile(
      id: 'mock-user',
      name: 'João Guilherme',
      createdAt: DateTime(2026, 10, 3));

  @override
  Future<WeeklyStats> weeklyStats() async => mockWeek;

  @override
  Future<UserPrefs?> prefs() async => _prefs;

  @override
  Future<void> savePrefs(UserPrefs prefs) async => _prefs = prefs;

  @override
  Future<List<AlertItem>> alerts() async => _alerts;

  @override
  Future<void> markAlertsRead(List<String> ids) async {
    for (final a in _alerts) {
      if (ids.contains(a.id)) a.unread = false;
    }
  }

  @override
  Future<List<SavedEntry>> saved() async => _saved.values.toList();

  @override
  Future<void> setSaved(String articleId,
      {required bool saved, double? progress, bool? archived}) async {
    if (!saved) {
      _saved.remove(articleId);
      return;
    }
    final old = _saved[articleId];
    _saved[articleId] = SavedEntry(
      articleId: articleId,
      savedAt: old?.savedAt ?? DateTime.now(),
      progress: progress ?? old?.progress ?? 0,
      archived: archived ?? old?.archived ?? false,
    );
  }

  @override
  Future<void> setFollowing(String entityId, {required bool following}) async {}

  @override
  Future<void> registerWidgetDevice(String deviceId) async {}

  @override
  Future<void> registerPushToken(String token,
      {required String platform, String kind = 'token'}) async {}

  @override
  Future<void> removePushToken(String token) async {}

  @override
  Future<String?> webPushKey() async => null;
}
