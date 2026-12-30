import 'package:cupertino_ui/cupertino_ui.dart';

import 'data/models.dart';
import 'screens/alerts_screen.dart';
import 'screens/account_screen.dart';
import 'screens/article_screen.dart';
import 'screens/article_debate_screen.dart';
import 'screens/article_list_screen.dart';
import 'screens/briefing_screen.dart';
import 'screens/community_post_screen.dart';
import 'screens/community_profile_screen.dart';
import 'screens/community_screen.dart';
import 'screens/community_search_screen.dart';
import 'screens/explore_screen.dart';
import 'screens/onboarding/topics_screen.dart';
import 'screens/previews/dynamic_island_preview.dart';
import 'screens/previews/home_widgets_preview.dart';
import 'screens/previews/live_activity_preview.dart';
import 'screens/previews/lock_screen_preview.dart';
import 'screens/previews/previews_screen.dart';
import 'screens/scripts_screen.dart';
import 'screens/search_screen.dart';
import 'screens/topic_screen.dart';
import 'services/analytics.dart';
import 'state/app_state.dart';
import 'widgets/account_gate.dart';

final rootNavigatorKey = GlobalKey<NavigatorState>();

class ArticleArgs {
  const ArticleArgs(this.id, {this.source = 'feed'});
  final String id;
  final String source; // feed | push | widget | live
}

class ListArgs {
  const ListArgs(this.title, this.articles);
  final String title;
  final List<Article> articles;
}

/// Rotas nomeadas + deep links: radar://materia/{id}, radar://topico/{slug},
/// radar://alertas, radar://briefing, radar://comunidade/publicacao/{id} e
/// radar://comunidade/perfil/{id}.
abstract final class Routes {
  static const account = '/conta';
  static const resetPassword = '/recuperar-senha';
  static const article = '/materia';
  static const topic = '/topico';
  static const alerts = '/alertas';
  static const search = '/busca';
  static const explore = '/explorar';
  static const list = '/lista';
  static const editTopics = '/topicos';
  static const community = '/comunidade';
  static const communityPost = '/comunidade/publicacao';
  static const person = '/comunidade/pessoa';
  static const communitySearch = '/comunidade/pesquisa';
  static const debate = '/comunidade/materia';
  static const briefing = '/briefing';
  static const scripts = '/roteiros';
  static const previews = '/previas';
  static const lockScreen = '/previas/bloqueio';
  static const liveActivity = '/previas/live-activity';
  static const dynamicIsland = '/previas/dynamic-island';
  static const homeWidgets = '/previas/widgets';

  static Route<dynamic>? generate(RouteSettings s) {
    final args = s.arguments;
    final Widget? page = switch (s.name) {
      Routes.account => const AccountScreen(),
      Routes.resetPassword => AccountScreen(resetToken: args as String),
      Routes.article => ArticleScreen(
          articleId: args is ArticleArgs ? args.id : args as String),
      Routes.topic => TopicScreen(
          category: args is NewsCategory
              ? args
              : NewsCategory.fromSlug(args as String)),
      Routes.alerts => const AlertsScreen(),
      Routes.search => SearchScreen(initialQuery: args is String ? args : ''),
      Routes.explore => const ExploreScreen(),
      Routes.list => ArticleListScreen(args: args as ListArgs),
      Routes.editTopics => const TopicsScreen(editing: true),
      Routes.community =>
        CommunityScreen(share: args is CommunityArticle ? args : null),
      // Na web, recarregar a página perde o argumento: volta para o feed.
      Routes.communityPost => switch (args) {
          CommunityPost post => CommunityPostScreen(postId: post.id, post: post),
          String id => CommunityPostScreen(postId: id),
          _ => const CommunityScreen(),
        },
      Routes.debate => args is CommunityArticle
          ? ArticleDebateScreen(article: args)
          : const CommunityScreen(),
      Routes.briefing => const BriefingScreen(),
      Routes.person => args is String
          ? CommunityProfileScreen(userId: args)
          : const CommunityScreen(),
      Routes.communitySearch => const CommunitySearchScreen(),
      Routes.scripts => const ScriptsScreen(),
      Routes.previews => const PreviewsScreen(),
      Routes.lockScreen => const LockScreenPreview(),
      Routes.liveActivity => const LiveActivityPreview(),
      Routes.dynamicIsland => const DynamicIslandPreview(),
      Routes.homeWidgets => const HomeWidgetsPreview(),
      _ => null,
    };
    if (page == null) return null;
    return CupertinoPageRoute<dynamic>(
        builder: (_) => s.name == resetPassword || s.name == account
            ? page
            : AccountGate(child: page),
        settings: s);
  }

  static NavigatorState get _nav => rootNavigatorKey.currentState!;

  static Future<void> openArticle(String id, {String source = 'feed'}) {
    Analytics.log('article_opened', {'id': id, 'source': source});
    return _nav.pushNamed(article, arguments: ArticleArgs(id, source: source));
  }

  static Future<void> openTopic(NewsCategory c) =>
      _nav.pushNamed(topic, arguments: c);
  static Future<void> openAlerts() => _nav.pushNamed(alerts);
  static Future<void> openSearch([String query = '']) =>
      _nav.pushNamed(search, arguments: query);
  static Future<void> openList(String title, List<Article> articles) =>
      _nav.pushNamed(list, arguments: ListArgs(title, articles));
  static Future<void> openPost(CommunityPost post) =>
      _nav.pushNamed(communityPost, arguments: post);

  /// Publicação que ainda não está em memória (alerta ou notificação).
  static Future<void> openPostId(String id) =>
      _nav.pushNamed(communityPost, arguments: id);
  static Future<void> openDebate(CommunityArticle article) =>
      _nav.pushNamed(debate, arguments: article);

  /// Comunidade com a nova publicação aberta e a matéria anexada.
  static Future<void> shareAsPost(CommunityArticle article) =>
      _nav.pushNamed(community, arguments: article);
  static Future<void> openPerson(String userId) =>
      _nav.pushNamed(person, arguments: userId);
  static Future<void> push(String name) => _nav.pushNamed(name);

  /// Volta tudo para a tela de login (sessão expirada ou saída da conta).
  static Future<void> resetToAccount() async {
    final nav = rootNavigatorKey.currentState;
    if (nav == null) return;
    await nav.pushNamedAndRemoveUntil(account, (_) => false);
  }

  /// Converte um deep link em rota. Ligue no pacote app_links:
  /// `AppLinks().uriLinkStream.listen(Routes.handleDeepLink);`
  static RouteSettings? fromUri(Uri uri) {
    final seg = uri.pathSegments;
    if (uri.scheme == 'https' &&
        uri.host == Article.shareHost &&
        uri.userInfo.isEmpty &&
        uri.port == 443 &&
        seg.length == 2 &&
        seg.first == 'm' &&
        _validArticleId(seg.last)) {
      return RouteSettings(
          name: article, arguments: ArticleArgs(seg.last, source: 'share'));
    }
    if (uri.scheme != 'radar') return null;
    return switch (uri.host) {
      'materia' when seg.length == 1 && _validArticleId(seg.first) =>
        RouteSettings(
            name: article,
            arguments: ArticleArgs(seg.first,
                source: uri.queryParameters['source'] ?? 'push')),
      'topico' when seg.isNotEmpty =>
        RouteSettings(name: topic, arguments: NewsCategory.fromSlug(seg.first)),
      'alertas' => const RouteSettings(name: alerts),
      'briefing' => const RouteSettings(name: briefing),
      'comunidade'
          when seg.length == 2 &&
              seg.first == 'publicacao' &&
              RegExp(r'^[0-9]{1,18}$').hasMatch(seg.last) =>
        RouteSettings(name: communityPost, arguments: seg.last),
      'comunidade'
          when seg.length == 2 &&
              seg.first == 'perfil' &&
              RegExp(r'^[A-Za-z0-9-]{1,64}$').hasMatch(seg.last) =>
        RouteSettings(name: person, arguments: seg.last),
      'recuperar-senha'
          when (uri.queryParameters['token']?.length ?? 0) >= 32 =>
        RouteSettings(
            name: resetPassword, arguments: uri.queryParameters['token']),
      _ => null,
    };
  }

  /// Notificação do PWA que abriu o app: `?materia={id}` ou `?abrir={destino}`,
  /// em que o destino é o deep link sem o `radar://`.
  static Uri? fromLaunch(Map<String, String> query) {
    if (query['materia'] case final id?) {
      return Uri(
          scheme: 'radar', host: 'materia', path: '/$id', query: 'source=push');
    }
    final target = query['abrir'];
    return target == null ? null : Uri.tryParse('radar://$target');
  }

  static bool _validArticleId(String id) =>
      RegExp(r'^[a-z0-9-]{1,100}$').hasMatch(id);

  static void handleDeepLink(Uri uri) {
    final s = fromUri(uri);
    if (s == null) return;
    if (s.arguments is ArticleArgs) {
      final a = s.arguments as ArticleArgs;
      final state = AppScope.read(_nav.context);
      if (a.source == 'share' && !state.isAccount) {
        state.pendingSharedArticle = a.id;
        _nav.pushNamed(account);
        return;
      }
      openArticle(a.id, source: a.source);
      return;
    }
    _nav.pushNamed(s.name!, arguments: s.arguments);
  }
}
