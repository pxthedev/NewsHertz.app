import 'package:flutter/foundation.dart';

import '../utils/format.dart';
import 'mock_repository.dart';
import 'models.dart';
import 'video_script.dart';

/// Filtro do feed da home. No query string: `for-you` | `urgent` | `following`.
enum FeedFilter {
  forYou('for-you'),
  urgent('urgent'),
  following('following');

  const FeedFilter(this.slug);
  final String slug;
}

/// Falha de rede ou de servidor. [message] já vem pronta pra mostrar ao usuário.
class RepoException implements Exception {
  const RepoException(this.message,
      {this.offline = false, this.slow = false, this.statusCode});
  final String message;

  /// O servidor não respondeu: vale usar o que está guardado no aparelho.
  final bool offline;

  /// A rede existe, mas a resposta não chegou a tempo.
  final bool slow;
  final int? statusCode;
  @override
  String toString() => 'RepoException($statusCode): $message';
}

/// Tudo que as telas pedem ao backend. Duas implementações:
/// - [MockRepository]: dados mockados em pt-BR (padrão, roda sem servidor).
/// - `HttpRepository`: fala com a API em Java/Spring Boot (ver docs/API.md).
///
/// Toda matéria que passa por aqui fica num cache em memória, pra [byId] responder na hora
/// (ex.: abrir a matéria a partir do feed sem nova chamada).
abstract class RadarRepository {
  final Map<String, Article> _cache = {};

  /// Liga pela tela de prévias pra testar o estado sem conexão.
  bool simulateOffline = false;

  /// Último resumo da home recebido (usado pelas prévias).
  HomeSummary? lastHome;

  Article? byId(String id) => _cache[id];
  void resetCache() {
    _cache.clear();
    lastHome = null;
  }

  /// Leitor confirmou que leu a matéria. Só isso conta para sequência e furos.
  /// Sem backend, o app calcula localmente (stats nulo).
  Future<ReadConfirmation> confirmRead(String articleId) async =>
      ReadConfirmation(
          alreadyRead: false, scoop: byId(articleId)?.firstInBrazil ?? false);

  /// Se a leitura dessa matéria já foi confirmada (em qualquer dia).
  Future<bool> readConfirmed(String articleId) async => false;

  /// Áudio-notícia (narração da matéria inteira). Com [request], pede ao
  /// backend para gerar se ainda não existir; [fullText] é o texto completo que
  /// o app leu no site do veículo. Sem backend, não há narração.
  Future<ArticleAudio> articleAudio(String articleId,
          {bool request = false, String? fullText}) async =>
      const ArticleAudio(AudioState.unavailable);

  /// Playlist de áudio-notícias, da mais nova para a mais antiga.
  Future<List<PlaylistItem>> audioPlaylist() async => const [];

  /// Guarda na playlist e pede a narração, se a matéria ainda não tem.
  Future<ArticleAudio> addToPlaylist(String articleId,
          {String? fullText}) async =>
      const ArticleAudio(AudioState.unavailable);

  Future<void> removeFromPlaylist(String articleId) async {}

  /// Briefing de hoje. Com [request], pede ao backend para narrar (a pessoa
  /// tocou em ouvir). Sem backend, não há narração.
  Future<Briefing> briefing({bool request = false}) async =>
      const Briefing(BriefingState.unavailable);

  @protected
  T remember<T>(T value) {
    switch (value) {
      case Article a:
        _cache[a.id] = a;
      case FeedPage p:
        p.items.forEach(remember);
      case HomeSummary h:
        remember(h.hero);
        lastHome = h;
      case TopicPage t:
        remember(t.feed);
      case SearchResult s:
        s.articles.forEach(remember);
      case List<Article> l:
        l.forEach(remember);
    }
    return value;
  }

  /// O que a tela Agora mostrou por último com esses filtros. Aparece na hora
  /// em que o app abre, enquanto as notícias novas chegam.
  HomeSnapshot? homeSnapshot(
          {Set<NewsCategory> topics = const {}, bool showRumors = false}) =>
      null;

  Future<void> saveHomeSnapshot(HomeSnapshot snapshot,
      {Set<NewsCategory> topics = const {}, bool showRumors = false}) async {}

  // ---- Leitura
  /// [topics] = tópicos seguidos; o destaque sai deles (vazio = todos).
  Future<HomeSummary> home(
      {bool showRumors = false, Set<NewsCategory> topics = const {}});

  /// [cursor] null = primeira página. [topics] = tópicos seguidos: "Para você"
  /// e "Urgente" mostram só esses tópicos (vazio = todos).
  Future<FeedPage> feed({
    String? cursor,
    FeedFilter filter = FeedFilter.forYou,
    Set<NewsCategory> topics = const {},
    bool showRumors = false,
  });

  /// Quantas matérias novas desde [since] (pílula "↑ 3 novas").
  Future<int> newCount({
    required DateTime since,
    FeedFilter filter = FeedFilter.forYou,
    Set<NewsCategory> topics = const {},
    bool showRumors = false,
  });

  /// Cache primeiro; se não tiver, busca. null = matéria não existe (404).
  Future<Article?> article(String id);

  Future<ArticleCommentsPage> articleComments(String id,
      {String? before, String? parentId});
  Future<ArticleComment> postArticleComment(String id, String body,
      {String? parentId});
  Future<int> setArticleCommentLike(String id, String commentId, bool liked);
  Future<void> deleteArticleComment(String id, String commentId);

  /// Moderação (App Store, regra 1.2): denunciar, bloquear e desbloquear.
  /// [reason]: spam, ofensivo, assedio ou outro.
  Future<void> reportArticleComment(
      String id, String commentId, String reason) async {}
  Future<void> blockCommentAuthor(String id, String commentId) async {}
  Future<List<BlockedUser>> blockedUsers() async => const [];
  Future<void> unblockUser(String userId) async {}

  // ---- Comunidade
  Future<CommunityPage> communityFeed({bool following = false, String? before});
  Future<CommunityPost> communityPost(String id);
  Future<CommunityPage> communityReplies(String postId, {String? after});
  /// Fotos por publicação.
  static const maxCommunityPhotos = 4;

  /// Publica o texto, as fotos (JPG ou PNG) ou os dois. [articleId] é a
  /// matéria em debate, só na publicação principal.
  Future<CommunityPost> postCommunity(String body,
      {String? parentId,
      String? articleId,
      List<Uint8List> photos = const []});

  /// O que estão falando de uma matéria.
  Future<ArticleDebate> articleDebate(String articleId, {String? before});
  Future<void> deleteCommunityPost(String id);
  Future<int> setCommunityLike(String id, bool liked);

  /// [reason]: spam, ofensivo, assedio ou outro.
  Future<void> reportCommunityPost(String id, String reason);
  Future<CommunityProfile> communityProfile(String userId);
  Future<CommunityPage> communityUserPosts(String userId, {String? before});

  /// Pessoas pelo nome ou pelo @ (sem foto nem bio).
  Future<List<CommunityProfile>> searchCommunityPeople(String query);

  /// Devolve quantas pessoas seguem [userId] depois da mudança.
  Future<int> setCommunityFollow(String userId, bool follow);
  Future<void> blockCommunityUser(String userId);

  Future<ArticleTranslation> translateArticle(
          String id, String language) async =>
      throw const RepoException('Tradução indisponível.');

  /// Texto completo de uma matéria estrangeira no idioma pedido: um parágrafo
  /// por entrada, na mesma ordem.
  Future<List<String>> translateText(
          String id, List<String> paragraphs, String language) async =>
      throw const RepoException('Tradução indisponível.');

  /// Bate-papo com o Bip (Gemini no servidor). [messages] = a conversa até
  /// aqui, terminando na fala da pessoa; o servidor aceita até 12.
  /// [articleId] = a matéria aberta na tela, quando a conversa é sobre ela.
  Future<BipChatReply> bipChat(List<BipChatMessage> messages,
          {required String language,
          Set<NewsCategory> topics = const {},
          String? articleId}) async =>
      throw const RepoException('O Bip não pode conversar agora.');

  /// Roteiro de vídeo sobre 1 a [maxScriptArticles] matérias (plano Pro). Conta como uma
  /// conversa com o Bip na cota do dia.
  static const maxScriptArticles = 5;
  Future<VideoScript> videoScript(List<String> articleIds,
          {required ScriptFormat format,
          required ScriptTone tone,
          required String language}) async =>
      throw const RepoException('Roteiros indisponíveis agora.');

  /// Várias matérias de uma vez (salvos, ranking). Ids inexistentes são ignorados.
  Future<List<Article>> articles(List<String> ids);

  Future<TopicPage> topic(NewsCategory c,
      {String? company, String? cursor, bool showRumors = false});
  Future<ExploreData> explore();
  Future<SearchResult> search(String query, {bool showRumors = false});
  Future<LiveEvent?> liveEvent(String id);

  /// Tópicos vêm de uma lista fixa, então a busca deles é local.
  List<NewsCategory> findTopics(String query) {
    final q = fold(query.trim());
    if (q.length < 2) return const [];
    return NewsCategory.values
        .where((c) => fold(c.label).contains(q) || fold(c.fullName).contains(q))
        .toList();
  }

  // ---- Usuário
  Future<UserProfile> me();
  Future<WeeklyStats> weeklyStats();
  Future<UserPrefs?> prefs();
  Future<void> savePrefs(UserPrefs prefs);
  Future<List<AlertItem>> alerts();
  Future<void> markAlertsRead(List<String> ids);
  Future<List<SavedEntry>> saved();
  Future<void> setSaved(String articleId,
      {required bool saved, double? progress, bool? archived});
  Future<void> setFollowing(String entityId, {required bool following});
  /// Liga o aparelho (identifierForVendor do iPhone) à conta, para o widget
  /// da sequência buscar os números sem login.
  Future<void> registerWidgetDevice(String deviceId);

  /// Token do APNs/FCM. Chamar depois que o usuário aceitar as notificações.
  Future<void> registerPushToken(String token,
      {required String platform, String kind = 'token'});

  /// O aparelho não quer mais notificações.
  Future<void> removePushToken(String token);

  /// Chave pública do servidor para o Web Push do PWA (null se desligado).
  Future<String?> webPushKey();
}

/// Ponto único de acesso. Trocado em `main.dart` conforme `--dart-define=RADAR_API_URL`.
abstract final class Repo {
  static RadarRepository instance = MockRepository();
}
