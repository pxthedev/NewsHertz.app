import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_tabler_icons/flutter_tabler_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../theme/tokens.dart';
import '../utils/format.dart';
import 'json.dart';

/// Modelos do app + leitura/escrita em JSON.
/// O formato do JSON é o contrato com o backend: ver docs/API.md.
///
/// Convenções: chaves em camelCase, datas em RFC 3339 (UTC), enums como string,
/// campos opcionais podem vir ausentes ou null.

/// Categorias do contrato com o backend (seção 6 do prompt).
/// Cada uma carrega rótulo, ícone, cor e médias usadas na estimativa do onboarding.
enum NewsCategory {
  ia(
      'ia',
      'IA',
      'Inteligência Artificial',
      'Modelos, agentes, pesquisa e regulação.',
      TablerIcons.sparkles,
      TablerIcons.robot,
      RColors.radar,
      Color(0xFF1F5F2B),
      18,
      3),
  seguranca(
      'seguranca',
      'Segurança',
      'Segurança',
      'Ataques, vazamentos, falhas e correções.',
      TablerIcons.shield_lock,
      TablerIcons.shield_lock,
      RColors.urgent,
      Color(0xFF4A0E0B),
      12,
      2),
  bigtech(
      'bigtech',
      'Big Techs',
      'Big Techs',
      'Nvidia, Apple, Google, Meta e outras gigantes, além dos bancos.',
      TablerIcons.building_skyscraper,
      TablerIcons.building_skyscraper,
      RColors.orange,
      Color(0xFF5A2E00),
      15,
      2),
  programacao(
      'programacao',
      'Programação',
      'Programação',
      'Linguagens, ferramentas e open source.',
      TablerIcons.code,
      TablerIcons.code,
      RColors.link,
      Color(0xFF062A5C),
      10,
      1),
  dados(
      'dados',
      'Área de dados',
      'Área de dados',
      'Análise de dados, SQL, BI, engenharia de dados e carreira.',
      TablerIcons.chart_bar,
      TablerIcons.chart_bar,
      RColors.link,
      Color(0xFF062A5C),
      0,
      0),
  chips(
      'chips',
      'Chips',
      'Chips e hardware',
      'GPUs, fábricas, semicondutores e data centers.',
      TablerIcons.cpu,
      TablerIcons.cpu,
      RColors.purple,
      Color(0xFF3A0F4F),
      6,
      1),
  startups(
      'startups',
      'Startups',
      'Startups',
      'Rodadas, aquisições e quem está crescendo.',
      TablerIcons.rocket,
      TablerIcons.rocket,
      RColors.radar,
      Color(0xFF1F5F2B),
      8,
      1),
  gadgets(
      'gadgets',
      'Gadgets',
      'Gadgets',
      'Celulares, wearables e lançamentos.',
      TablerIcons.device_mobile,
      TablerIcons.device_mobile,
      RColors.link,
      Color(0xFF062A5C),
      9,
      1),
  games(
      'games',
      'Games',
      'Games',
      'Consoles, estúdios e a indústria de jogos.',
      TablerIcons.device_gamepad_2,
      TablerIcons.device_gamepad_2,
      RColors.purple,
      Color(0xFF3A0F4F),
      7,
      0),
  regulacao(
      'regulacao',
      'Regulação',
      'Regulação',
      'Leis, governo e o que muda pra quem usa tecnologia.',
      TablerIcons.scale,
      TablerIcons.scale,
      RColors.orange,
      Color(0xFF5A2E00),
      5,
      1),
  cripto(
      'cripto',
      'Cripto',
      'Cripto',
      'Bitcoin, blockchain e ativos digitais.',
      TablerIcons.currency_bitcoin,
      TablerIcons.currency_bitcoin,
      RColors.orange,
      Color(0xFF5A2E00),
      6,
      1),
  techBr(
      'tech-br',
      'Tech BR',
      'Tech no Brasil',
      'Startups, governo e empresas brasileiras.',
      TablerIcons.flag,
      TablerIcons.flag,
      RColors.radar,
      Color(0xFF1F5F2B),
      7,
      2),
  espaco(
      'espaco',
      'Espaço',
      'Espaço',
      'Foguetes, satélites e exploração espacial.',
      TablerIcons.planet,
      TablerIcons.planet,
      RColors.link,
      Color(0xFF062A5C),
      4,
      0);

  const NewsCategory(
      this.slug,
      this.label,
      this.fullName,
      this.description,
      this.icon,
      this.chipIcon,
      this.color,
      this.deep,
      this.dailyAvg,
      this.scoopsAvg);

  final String slug;
  final String label;
  final String fullName;
  final String description;

  /// Ícones de categoria: Tabler, contorno com traço de 2 pt (PROMPT_RADAR.md).
  final IconData icon;

  /// Ícone usado nos chips do onboarding (IA usa o robô).
  final IconData chipIcon;
  final Color color;

  /// Tom escuro da cor, fim do gradiente das miniaturas.
  final Color deep;
  final int dailyAvg;
  final int scoopsAvg;

  static NewsCategory fromSlug(String slug) => NewsCategory.values
      .firstWhere((c) => c.slug == slug, orElse: () => NewsCategory.ia);
}

/// No JSON vem como string: "normal" | "important" | "urgent".
enum Urgency {
  normal,
  important,
  urgent;

  static Urgency fromJson(Object? v) => Urgency.values
      .firstWhere((u) => u.name == v, orElse: () => Urgency.normal);
}

/// No JSON vem como string: "urgent" | "balanced" | "realtime".
enum AlertLevel {
  urgent,
  balanced,
  realtime;

  static AlertLevel fromJson(Object? v) => AlertLevel.values
      .firstWhere((l) => l.name == v, orElse: () => AlertLevel.balanced);
}

class Source {
  const Source(this.name, this.url,
      [this.color = RColors.bgControl, this.logoUrl]);
  final String name;
  final String url;

  /// Cor do avatar da fonte (enquanto não houver logoUrl).
  final Color color;
  final String? logoUrl;

  factory Source.fromJson(Json j) {
    final name = j.str('name');
    return Source(name, j.str('url'), j.color('color') ?? colorFromText(name),
        j.strOrNull('logoUrl'));
  }

  Json toJson() => {
        'name': name,
        'url': url,
        'color': colorToHex(color),
        if (logoUrl != null) 'logoUrl': logoUrl
      };
}

class Entity {
  const Entity(this.type, this.id, this.name);
  final String type; // company | person
  final String id;
  final String name;

  factory Entity.fromJson(Json j) =>
      Entity(j.str('type'), j.str('id'), j.str('name'));
  Json toJson() => {'type': type, 'id': id, 'name': name};
}

/// Pessoa bloqueada pelo leitor: os comentários dela somem para ele.
class BlockedUser {
  const BlockedUser(this.id, this.name);
  final String id;
  final String name;

  factory BlockedUser.fromJson(Json j) =>
      BlockedUser(j['id'].toString(), j.strOrNull('name') ?? '');
}

class ArticleComment {
  const ArticleComment(
      this.id, this.author, this.body, this.createdAt, this.mine,
      {this.likeCount = 0,
      this.liked = false,
      this.replyCount = 0,
      this.authorVerified = false});

  final String id;
  final String author;
  final String body;
  final DateTime createdAt;
  final bool mine;
  final int likeCount;
  final bool liked;
  final int replyCount;
  final bool authorVerified;

  ArticleComment copyWith({int? likeCount, bool? liked, int? replyCount}) =>
      ArticleComment(id, author, body, createdAt, mine,
          likeCount: likeCount ?? this.likeCount,
          liked: liked ?? this.liked,
          replyCount: replyCount ?? this.replyCount,
          authorVerified: authorVerified);

  factory ArticleComment.fromJson(Json json) => ArticleComment(
        json.str('id'),
        json.strOrNull('author') ?? '',
        json.str('body'),
        json.date('createdAt'),
        json.boolean('mine'),
        likeCount: json.integer('likeCount', fallback: 0),
        liked: json.boolean('liked'),
        replyCount: json.integer('replyCount', fallback: 0),
        authorVerified: json.boolean('authorVerified'),
      );
}

typedef ArticleCommentsPage = ({
  List<ArticleComment> items,
  String? nextCursor
});

/// Publicação da Comunidade. Com [parentId], é resposta a outra.
/// Foto de uma publicação da Comunidade.
class CommunityImage {
  const CommunityImage(
      {required this.url, required this.width, required this.height});
  final String url;
  final int width;
  final int height;

  double get ratio => width > 0 && height > 0 ? width / height : 1;

  /// [base] é o endereço do servidor: a API manda só o caminho.
  factory CommunityImage.fromJson(Json j, String base) => CommunityImage(
      url: '$base${j.str('url')}',
      width: j.integer('width', fallback: 1),
      height: j.integer('height', fallback: 1));
}

class CommunityPost {
  const CommunityPost({
    required this.id,
    required this.authorId,
    required this.author,
    required this.body,
    required this.createdAt,
    this.parentId,
    this.authorHandle = '',
    this.authorVerified = false,
    this.accent,
    this.mine = false,
    this.likeCount = 0,
    this.liked = false,
    this.replyCount = 0,
    this.images = const [],
    this.article,
  });

  final String id;
  final String? parentId;
  final String authorId;
  final String author;

  /// @ de quem publicou, sem o "@" (vazio se ainda não tem).
  final String authorHandle;
  final bool authorVerified;

  /// Chave da cor de destaque do perfil ([ProfileAccent]).
  final String? accent;
  final String body;
  final DateTime createdAt;
  final bool mine;
  final int likeCount;
  final bool liked;
  final int replyCount;
  final List<CommunityImage> images;

  /// Matéria em debate (null se não há ou se ela saiu do ar).
  final CommunityArticle? article;

  CommunityPost copyWith({int? likeCount, bool? liked, int? replyCount}) =>
      CommunityPost(
        id: id,
        parentId: parentId,
        authorId: authorId,
        author: author,
        authorHandle: authorHandle,
        authorVerified: authorVerified,
        accent: accent,
        body: body,
        createdAt: createdAt,
        mine: mine,
        likeCount: likeCount ?? this.likeCount,
        liked: liked ?? this.liked,
        replyCount: replyCount ?? this.replyCount,
        images: images,
        article: article,
      );

  factory CommunityPost.fromJson(Json j, {String base = ''}) => CommunityPost(
        id: j.str('id'),
        parentId: j.strOrNull('parentId'),
        authorId: j.str('authorId'),
        author: j.strOrNull('author') ?? '',
        authorHandle: j.strOrNull('authorHandle') ?? '',
        authorVerified: j.boolean('authorVerified'),
        accent: j.strOrNull('authorAccent'),
        body: j.str('body'),
        createdAt: j.date('createdAt'),
        mine: j.boolean('mine'),
        likeCount: j.integer('likeCount', fallback: 0),
        liked: j.boolean('liked'),
        replyCount: j.integer('replyCount', fallback: 0),
        images: [
          if (j['images'] != null)
            for (final image in j.objects('images'))
              CommunityImage.fromJson(image, base)
        ],
        article: j['article'] is Map
            ? CommunityArticle.fromJson(j.obj('article'))
            : null,
      );
}

typedef CommunityPage = ({List<CommunityPost> items, String? nextCursor});

/// O que estão falando de uma matéria; [total] conta todas as páginas.
typedef ArticleDebate = ({
  List<CommunityPost> items,
  String? nextCursor,
  int total
});

/// Matéria em debate: o cartão que acompanha a publicação.
class CommunityArticle {
  const CommunityArticle({
    required this.id,
    required this.title,
    required this.category,
    this.publisher = '',
    this.imageUrls = const [],
  });
  final String id;
  final String title;
  final NewsCategory category;
  final String publisher;

  /// Fotos na ordem de tentativa.
  final List<String> imageUrls;

  factory CommunityArticle.of(Article a) => CommunityArticle(
      id: a.id,
      title: a.title,
      category: a.category,
      publisher: a.sources.firstOrNull?.name ?? '',
      imageUrls: a.imageUrls);

  factory CommunityArticle.fromJson(Json j) => CommunityArticle(
        id: j.str('id'),
        title: j.str('title'),
        category: NewsCategory.fromSlug(j.str('category')),
        publisher: j.strOrNull('publisher') ?? '',
        imageUrls: [
          for (final key in const ['imageUrl', 'imageFallbackUrl'])
            if (j.strOrNull(key) case final url? when url.isNotEmpty) url
        ],
      );
}

/// Perfil público de uma pessoa na Comunidade.
class CommunityProfile {
  const CommunityProfile({
    required this.id,
    required this.name,
    this.handle = '',
    this.bio = '',
    this.avatar,
    this.accent,
    this.verified = false,
    this.founderNumber,
    this.mine = false,
    this.posts = 0,
    this.followers = 0,
    this.following = 0,
    this.followedByMe = false,
  });

  final String id;
  final String name;

  /// Sem o "@"; vazio se a pessoa ainda não tem.
  final String handle;
  final String bio;
  final Uint8List? avatar;
  final String? accent;
  final bool verified;
  final int? founderNumber;
  final bool mine;
  final int posts;
  final int followers;
  final int following;
  final bool followedByMe;

  CommunityProfile copyWith({int? followers, bool? followedByMe}) =>
      CommunityProfile(
        id: id,
        name: name,
        handle: handle,
        bio: bio,
        avatar: avatar,
        accent: accent,
        verified: verified,
        founderNumber: founderNumber,
        mine: mine,
        posts: posts,
        followers: followers ?? this.followers,
        following: following,
        followedByMe: followedByMe ?? this.followedByMe,
      );

  factory CommunityProfile.fromJson(Json j) {
    final raw = j.strOrNull('avatarBase64');
    return CommunityProfile(
      id: j.str('id'),
      name: j.str('name'),
      handle: j.strOrNull('handle') ?? '',
      bio: j.strOrNull('bio') ?? '',
      avatar: raw == null ? null : base64Decode(raw),
      accent: j.strOrNull('accentColor'),
      verified: j.boolean('verified'),
      founderNumber: j.intOrNull('founderNumber'),
      mine: j.boolean('mine'),
      posts: j.integer('posts', fallback: 0),
      followers: j.integer('followers', fallback: 0),
      following: j.integer('following', fallback: 0),
      followedByMe: j.boolean('followedByMe'),
    );
  }
}

/// Título e resumo como o veículo estrangeiro publicou, no idioma dele.
class ArticleOriginal {
  const ArticleOriginal(this.title, [this.synopsis = '']);
  final String title;
  final String synopsis;

  static ArticleOriginal? fromJson(Object? json) {
    if (json is! Map<String, dynamic>) return null;
    final title = json.strOrNull('title') ?? '';
    return title.isEmpty
        ? null
        : ArticleOriginal(title, json.strOrNull('synopsis') ?? '');
  }

  Json toJson() =>
      {'title': title, if (synopsis.isNotEmpty) 'synopsis': synopsis};
}

/// Vídeo da matéria: do YouTube, que toca no app, ou do próprio veículo, que
/// abre no site.
class ArticleVideo {
  const ArticleVideo(
      {required this.url, this.youtubeId, this.title = '', this.channel = ''});
  final Uri url;
  final String? youtubeId;
  final String title;
  final String channel;

  static final _id = RegExp(r'^[A-Za-z0-9_-]{11}$');

  static ArticleVideo? fromJson(Object? json) {
    if (json is! Map<String, dynamic>) return null;
    final url = Uri.tryParse(json.strOrNull('url') ?? '');
    if (url == null || url.scheme != 'https' || url.host.isEmpty) return null;
    final id = json.strOrNull('id') ?? '';
    final youtube = json.strOrNull('provider') == 'youtube';
    if (youtube && !_id.hasMatch(id)) return null;
    return ArticleVideo(
      url: url,
      youtubeId: youtube ? id : null,
      title: json.strOrNull('title') ?? '',
      channel: json.strOrNull('channel') ?? '',
    );
  }

  Json toJson() => {
        'provider': youtubeId == null ? 'link' : 'youtube',
        if (youtubeId != null) 'id': youtubeId,
        'url': url.toString(),
        if (title.isNotEmpty) 'title': title,
        if (channel.isNotEmpty) 'channel': channel,
      };
}

/// Endereço do player; o domínio "nocookie" não rastreia quem só abre a tela.
String youtubeEmbedUrl(String id) =>
    'https://www.youtube-nocookie.com/embed/$id?autoplay=1&playsinline=1&rel=0';

class ArticleTranslation {
  const ArticleTranslation(this.title, this.synopsis, this.body);
  final String title;
  final String synopsis;
  final String body;

  factory ArticleTranslation.fromJson(Json json) => ArticleTranslation(
        json.str('title'),
        json.str('synopsis'),
        json.str('body'),
      );
}

/// Uma fala no bate-papo com o Bip: [fromBip] = falou o Bip; senão, a pessoa.
class BipChatMessage {
  const BipChatMessage(this.text, {this.fromBip = false});
  final String text;
  final bool fromBip;

  Json toJson() => {'role': fromBip ? 'bip' : 'user', 'text': text};
}

/// Resposta do Bip e as matérias que ele citou.
class BipChatReply {
  const BipChatReply(this.text, this.articles);
  final String text;
  final List<Article> articles;

  factory BipChatReply.fromJson(Json json) => BipChatReply(
        json.str('reply'),
        json.objects('articles').map(Article.fromJson).toList(),
      );
}

class Article {
  const Article({
    required this.id,
    required this.title,
    required this.summary,
    required this.body,
    required this.category,
    this.kicker,
    this.imageUrl,
    this.imageFallbackUrl,
    required this.detectedAt,
    required this.publishedAt,
    required this.sources,
    required this.sourceCount,
    this.firstInBrazil = false,
    this.leadMinutes,
    this.urgency = Urgency.normal,
    this.confirmed = true,
    required this.readingMinutes,
    this.audioUrl,
    this.audioMinutes,
    this.entities = const [],
    this.trendingTag,
    this.possibleScoop = false,
    this.original,
    this.video,
  });

  final String id;
  final String title;
  final List<String> summary; // sempre 3 pontos
  final String body;
  final NewsCategory category;

  /// Rótulo editorial opcional no lugar da categoria (ex.: "Mercado").
  final String? kicker;
  final String? imageUrl;

  /// Segunda opção de foto, para quando [imageUrl] não carregar.
  final String? imageFallbackUrl;
  final DateTime detectedAt;
  final DateTime publishedAt;
  final List<Source> sources;
  final int sourceCount;
  final bool firstInBrazil;
  final int? leadMinutes;
  final Urgency urgency;
  final bool confirmed;
  final int readingMinutes;
  final String? audioUrl;
  final int? audioMinutes;
  final List<Entity> entities;
  final String? trendingTag;

  /// Rumor vindo do X que ainda pode virar furo (ícone "Possível furo").
  final bool possibleScoop;

  /// Só em conteúdo traduzido para o português pelo servidor.
  final ArticleOriginal? original;
  final ArticleVideo? video;

  static final _foreignHosts = RegExp(
      r'(^|\.)(techcrunch\.com|arstechnica\.com|wired\.com|theverge\.com|'
      r'technologyreview\.com|bbc\.com|bbc\.co\.uk|theguardian\.com|'
      r'nytimes\.com|cnbc\.com|9to5mac\.com|9to5google\.com|'
      r'bleepingcomputer\.com|videocardz\.com|404media\.co|engadget\.com)$');

  /// Matéria de veículo de fora: o texto completo vem em inglês.
  bool get isForeign =>
      id.startsWith('rss-') &&
      sources.any((source) =>
          _foreignHosts.hasMatch(Uri.tryParse(source.url)?.host ?? ''));

  bool get isInternationalRss =>
      id.startsWith('rss-') &&
      sources.length == 1 &&
      (Uri.tryParse(sources.single.url)?.host == 'diff.wikimedia.org' ||
          const {
            'TechCrunch',
            'Ars Technica',
            'WIRED',
            'The Verge',
            'MIT Technology Review',
            'BBC News',
            'The Guardian',
            'The New York Times',
            'dbt Labs',
            'Microsoft Power BI',
          }.contains(sources.single.name));

  String get kickerLabel => kicker ?? category.label;

  /// Fotos de capa na ordem em que o app tenta carregar.
  List<String> get imageUrls => [
        if (imageUrl != null) imageUrl!,
        if (imageFallbackUrl != null && imageFallbackUrl != imageUrl)
          imageFallbackUrl!,
      ];

  /// "The Verge, Wired +6"
  String get sourcesLabel {
    final shown = sources.take(2).toList();
    final names = shown.map((s) => s.name).join(', ');
    final extra = sourceCount - shown.length;
    return extra > 0 ? '$names +$extra' : names;
  }

  static const shareHost = 'appnewsai.discloud.app';
  String get shareUrl => Uri.https(shareHost, '/m/$id').toString();
  String get deepLink => 'radar://materia/$id';

  Article copyWith({String? id, DateTime? publishedAt, DateTime? detectedAt}) =>
      Article(
        id: id ?? this.id,
        title: title,
        summary: summary,
        body: body,
        category: category,
        kicker: kicker,
        imageUrl: imageUrl,
        imageFallbackUrl: imageFallbackUrl,
        detectedAt: detectedAt ?? this.detectedAt,
        publishedAt: publishedAt ?? this.publishedAt,
        sources: sources,
        sourceCount: sourceCount,
        firstInBrazil: firstInBrazil,
        leadMinutes: leadMinutes,
        urgency: urgency,
        confirmed: confirmed,
        readingMinutes: readingMinutes,
        audioUrl: audioUrl,
        audioMinutes: audioMinutes,
        entities: entities,
        trendingTag: trendingTag,
        possibleScoop: possibleScoop,
        original: original,
        video: video,
      );

  int remainingMinutes(double progress) =>
      math.max(1, ((1 - progress) * readingMinutes).ceil());

  factory Article.fromJson(Json j) => Article(
        id: j.str('id'),
        title: j.str('title'),
        summary: j.list('summary').cast<String>(),
        body: j.str('body'),
        category: NewsCategory.fromSlug(j.str('category')),
        kicker: j.strOrNull('kicker'),
        imageUrl: j.strOrNull('imageUrl'),
        imageFallbackUrl: j.strOrNull('imageFallbackUrl'),
        detectedAt: j.date('detectedAt'),
        publishedAt: j.date('publishedAt'),
        sources: j.objects('sources').map(Source.fromJson).toList(),
        sourceCount: j.integer('sourceCount'),
        firstInBrazil: j.boolean('firstInBrazil'),
        leadMinutes: j.intOrNull('leadMinutes'),
        urgency: Urgency.fromJson(j['urgency']),
        confirmed: j.boolean('confirmed', fallback: true),
        readingMinutes: j.integer('readingMinutes', fallback: 1),
        audioUrl: j.strOrNull('audioUrl'),
        audioMinutes: j.intOrNull('audioMinutes'),
        entities: j.objects('entities').map(Entity.fromJson).toList(),
        trendingTag: j.strOrNull('trendingTag'),
        possibleScoop: j.boolean('possibleScoop'),
        original: ArticleOriginal.fromJson(j['original']),
        video: ArticleVideo.fromJson(j['video']),
      );

  Json toJson() => {
        'id': id,
        'title': title,
        'summary': summary,
        'body': body,
        'category': category.slug,
        if (kicker != null) 'kicker': kicker,
        if (imageUrl != null) 'imageUrl': imageUrl,
        if (imageFallbackUrl != null) 'imageFallbackUrl': imageFallbackUrl,
        'detectedAt': detectedAt.toUtc().toIso8601String(),
        'publishedAt': publishedAt.toUtc().toIso8601String(),
        'sources': [for (final s in sources) s.toJson()],
        'sourceCount': sourceCount,
        'firstInBrazil': firstInBrazil,
        if (leadMinutes != null) 'leadMinutes': leadMinutes,
        'urgency': urgency.name,
        'confirmed': confirmed,
        'readingMinutes': readingMinutes,
        if (audioUrl != null) 'audioUrl': audioUrl,
        if (audioMinutes != null) 'audioMinutes': audioMinutes,
        'entities': [for (final e in entities) e.toJson()],
        if (possibleScoop) 'possibleScoop': true,
        if (original != null) 'original': original!.toJson(),
        if (video != null) 'video': video!.toJson(),
        if (trendingTag != null) 'trendingTag': trendingTag,
      };
}

class LiveUpdate {
  const LiveUpdate(this.at, this.text);
  final DateTime at;
  final String text;

  factory LiveUpdate.fromJson(Json j) =>
      LiveUpdate(j.date('at'), j.str('text'));
}

class LiveEvent {
  const LiveEvent({
    required this.id,
    required this.title,
    required this.headline,
    required this.startsAt,
    required this.endsAt,
    required this.updates,
  });
  final String id;
  final String title;
  final String headline;
  final DateTime startsAt;
  final DateTime endsAt;
  final List<LiveUpdate> updates;

  factory LiveEvent.fromJson(Json j) => LiveEvent(
        id: j.str('id'),
        title: j.str('title'),
        headline: j.str('headline'),
        startsAt: j.date('startsAt'),
        endsAt: j.date('endsAt'),
        updates: j.objects('updates').map(LiveUpdate.fromJson).toList(),
      );
}

class WeeklyStats {
  const WeeklyStats(
      {required this.scoops,
      required this.streakDays,
      required this.avgLeadMinutes,
      required this.perDay});
  final int scoops;
  final int streakDays;
  final int avgLeadMinutes;
  final List<int> perDay; // 7 valores, seg→dom

  factory WeeklyStats.fromJson(Json j) => WeeklyStats(
        scoops: j.integer('scoops'),
        streakDays: j.integer('streakDays'),
        avgLeadMinutes: j.integer('avgLeadMinutes'),
        perDay: j.list('perDay').map((v) => (v as num).toInt()).toList(),
      );

  Json toJson() => {
        'scoops': scoops,
        'streakDays': streakDays,
        'avgLeadMinutes': avgLeadMinutes,
        'perDay': perDay
      };
}

/// Resposta de POST /v1/me/reads/{id}/confirm.
class ReadConfirmation {
  const ReadConfirmation(
      {required this.alreadyRead, required this.scoop, this.stats});
  final bool alreadyRead;

  /// A matéria era um furo (o leitor soube antes da imprensa BR).
  final bool scoop;
  final WeeklyStats? stats;

  factory ReadConfirmation.fromJson(Json j) => ReadConfirmation(
        alreadyRead: j.boolean('alreadyRead'),
        scoop: j.boolean('scoop'),
        stats: j['stats'] is Map ? WeeklyStats.fromJson(j.obj('stats')) : null,
      );
}

class AlertItem {
  AlertItem({
    required this.id,
    required this.title,
    required this.subtitle,
    required this.at,
    required this.icon,
    required this.color,
    this.unread = false,
    this.articleId,
    this.postId,
    this.userId,
    this.opensBriefing = false,
  });
  final String id;
  final String title;
  final String subtitle;
  final DateTime at;
  final IconData icon;
  final Color color;
  bool unread;
  final String? articleId;

  /// Publicação da Comunidade que o toque abre (sempre a principal).
  final String? postId;

  /// Pessoa que respondeu, curtiu ou começou a seguir.
  final String? userId;

  /// O resumo do dia leva ao briefing em áudio.
  final bool opensBriefing;

  /// O backend manda o tipo do alerta; ícone e cor são decididos aqui.
  /// type: "urgent" | "scoop" | "digest" | "article" (este usa a cor da `category`)
  /// | "community_reply" | "community_like" | "community_follow".
  factory AlertItem.fromJson(Json j) {
    final category = j.strOrNull('category');
    final (icon, color) = switch (j.str('type')) {
      'urgent' => (Icons.notification_important_outlined, RColors.urgent),
      'scoop' => (Icons.bolt, RColors.radar),
      'digest' => (Icons.auto_awesome, RColors.link),
      'community_reply' => (Icons.chat_bubble_outline_rounded, RColors.teal),
      'community_like' => (Icons.favorite_border, RColors.pink),
      'community_follow' => (Icons.person_add_alt, RColors.purple),
      _ when category != null => (
          NewsCategory.fromSlug(category).icon,
          NewsCategory.fromSlug(category).color
        ),
      _ => (Icons.notifications_none, RColors.textSecondary),
    };
    return AlertItem(
      id: j.str('id'),
      title: j.str('title'),
      subtitle: j.str('subtitle'),
      at: j.date('at'),
      icon: icon,
      color: color,
      unread: !j.boolean('read'),
      articleId: j.strOrNull('articleId'),
      postId: j.strOrNull('postId'),
      userId: j.strOrNull('userId'),
      opensBriefing:
          j.str('type') == 'digest' && j.strOrNull('articleId') == null,
    );
  }
}

class EntityInfo {
  const EntityInfo({
    required this.id,
    required this.name,
    required this.kind,
    required this.color,
    required this.articleCount,
    required this.scoopsToday,
  });
  final String id;
  final String name;
  final String kind; // "Empresa" | "Pessoa"
  final Color color;
  final int articleCount;
  final int scoopsToday;

  /// JSON: { id, type: "company" | "person", name, color?, articleCount, scoopsToday }
  factory EntityInfo.fromJson(Json j) {
    final name = j.str('name');
    return EntityInfo(
      id: j.str('id'),
      name: name,
      kind: j.str('type') == 'person' ? 'Pessoa' : 'Empresa',
      color: j.color('color') ?? colorFromText(name),
      articleCount: j.integer('articleCount'),
      scoopsToday: j.integer('scoopsToday'),
    );
  }
}

class Person {
  const Person(this.initials, this.shortName, this.fullName, this.color);
  final String initials;
  final String shortName;
  final String fullName;
  final Color color;

  /// JSON: { id, name: "Jensen Huang", shortName?: "J. Huang", color? }
  factory Person.fromJson(Json j) {
    final name = j.str('name');
    final parts = name.split(' ').where((p) => p.isNotEmpty).toList();
    final initials = parts.take(2).map((p) => p[0].toUpperCase()).join();
    final short = parts.length > 1 ? '${parts.first[0]}. ${parts.last}' : name;
    return Person(initials, j.strOrNull('shortName') ?? short, name,
        j.color('color') ?? colorFromText(name));
  }
}

class TopicStat {
  const TopicStat(this.category, this.delta, this.today);
  final NewsCategory category;
  final String delta;
  final int today;

  /// JSON: { category: "ia", deltaPercent: 12, today: 48 }
  factory TopicStat.fromJson(Json j) {
    final d = j.integer('deltaPercent');
    final sign = d >= 0 ? '+' : '';
    return TopicStat(NewsCategory.fromSlug(j.str('category')), '$sign$d%',
        j.integer('today'));
  }
}

class TrendingItem {
  const TrendingItem(this.articleId, this.title, this.readers);
  final String articleId;
  final String title;
  final String readers;

  /// JSON: { articleId, title, readers: 12400 } → "12,4 mil lendo"
  factory TrendingItem.fromJson(Json j) => TrendingItem(j.str('articleId'),
      j.str('title'), '${compactCount(j.integer('readers'))} lendo');
}

class RecentSearch {
  const RecentSearch(this.text, {this.trending = false});
  final String text;
  final bool trending;

  factory RecentSearch.fromJson(Json j) =>
      RecentSearch(j.str('text'), trending: j.boolean('trending'));
  Json toJson() => {'text': text, 'trending': trending};
}

// ---------------------------------------------------------------------------
// Respostas da API (ver docs/API.md). Agrupam o que cada tela precisa numa chamada.

/// Página do feed. `nextCursor == null` = acabou.
class FeedPage {
  const FeedPage(
      {required this.items,
      this.nextCursor,
      this.offline = false,
      this.slow = false});
  final List<Article> items;
  final String? nextCursor;

  /// true quando veio do cache local por falta de conexão.
  final bool offline;

  /// Com [offline]: a rede existe, mas a resposta não chegou a tempo.
  final bool slow;
  bool get hasMore => nextCursor != null;

  factory FeedPage.fromJson(Json j) => FeedPage(
      items: j.objects('items').map(Article.fromJson).toList(),
      nextCursor: j.strOrNull('nextCursor'));
}

/// "Em alta hoje" da home: tag, total de matérias e 7 barras.
class TrendingTag {
  const TrendingTag(
      {required this.tag, required this.count, required this.perDay});
  final String tag;
  final int count;
  final List<int> perDay;

  Json toJson() => {'tag': tag, 'count': count, 'perDay': perDay};
  factory TrendingTag.fromJson(Json j) => TrendingTag(
        tag: j.str('tag'),
        count: j.integer('count'),
        perDay: j.list('perDay').map((v) => (v as num).toInt()).toList(),
      );
}

/// Topo da home (05): card de destaque, contador de furos e "Em alta hoje".
class HomeSummary {
  const HomeSummary(
      {required this.hero,
      required this.scoopsSinceLastNight,
      required this.trending});
  final Article? hero;
  final int scoopsSinceLastNight;
  final TrendingTag trending;

  factory HomeSummary.fromJson(Json j) => HomeSummary(
        hero: j['hero'] == null ? null : Article.fromJson(j.obj('hero')),
        scoopsSinceLastNight: j.integer('scoopsSinceLastNight'),
        trending: TrendingTag.fromJson(j.obj('trending')),
      );
  Json toJson() => {
        if (hero != null) 'hero': hero!.toJson(),
        'scoopsSinceLastNight': scoopsSinceLastNight,
        'trending': trending.toJson(),
      };
}

/// Última tela Agora ("Pra você") guardada no aparelho.
class HomeSnapshot {
  const HomeSnapshot(
      {required this.items,
      required this.savedAt,
      this.nextCursor,
      this.home});
  final List<Article> items;
  final DateTime savedAt;
  final String? nextCursor;
  final HomeSummary? home;

  factory HomeSnapshot.fromJson(Json j) => HomeSnapshot(
        items: j.objects('items').map(Article.fromJson).toList(),
        savedAt: DateTime.parse(j.str('savedAt')).toLocal(),
        nextCursor: j.strOrNull('nextCursor'),
        home: j['home'] == null ? null : HomeSummary.fromJson(j.obj('home')),
      );
  Json toJson() => {
        'items': [for (final a in items) a.toJson()],
        'savedAt': savedAt.toUtc().toIso8601String(),
        if (nextCursor != null) 'nextCursor': nextCursor,
        if (home != null) 'home': home!.toJson(),
      };
}

/// Página de tópico (08).
class TopicPage {
  const TopicPage({
    required this.today,
    required this.week,
    required this.scoops,
    required this.companies,
    required this.feed,
  });
  final int today;
  final int week;
  final int scoops;

  /// Nomes pros chips de filtro ("OpenAI", "Anthropic"...). "Tudo" é adicionado no app.
  final List<String> companies;
  final FeedPage feed;

  factory TopicPage.fromJson(Json j) => TopicPage(
        today: j.integer('today'),
        week: j.integer('week'),
        scoops: j.integer('scoops'),
        companies: j.list('companies').cast<String>(),
        feed: FeedPage.fromJson(j.obj('feed')),
      );
}

/// Explorar (07).
class ExploreData {
  const ExploreData(
      {required this.topics, required this.trending, required this.people});
  final List<TopicStat> topics;
  final List<TrendingItem> trending;
  final List<Person> people;

  factory ExploreData.fromJson(Json j) => ExploreData(
        topics: j.objects('topics').map(TopicStat.fromJson).toList(),
        trending: j.objects('trending').map(TrendingItem.fromJson).toList(),
        people: j.objects('people').map(Person.fromJson).toList(),
      );
}

/// Busca (09). Tópicos são resolvidos no app (lista fixa de categorias).
class SearchResult {
  const SearchResult(
      {this.articles = const [], this.entity, this.people = const []});
  final List<Article> articles;
  final EntityInfo? entity;
  final List<Person> people;

  static const empty = SearchResult();

  factory SearchResult.fromJson(Json j) => SearchResult(
        articles: j.objects('articles').map(Article.fromJson).toList(),
        entity:
            j['entity'] == null ? null : EntityInfo.fromJson(j.obj('entity')),
        people: j.objects('people').map(Person.fromJson).toList(),
      );
}

/// GET /me
class UserProfile {
  const UserProfile({
    required this.id,
    required this.name,
    required this.createdAt,
    this.email,
    this.handle = '',
    this.bio = '',
    this.avatar,
    this.headline = '',
    this.pronouns = '',
    this.location = '',
    this.website = '',
    this.accentColor,
    this.admin = false,
    this.verified = false,
    this.founderNumber,
    this.pro = false,
    this.proRenews = false,
    this.proExpiresAt,
  });
  final String id;
  final String name;
  final DateTime createdAt;
  final String? email;

  /// @ da pessoa na Comunidade, sem o "@".
  final String handle;
  final String bio;
  final Uint8List? avatar;
  final String headline;
  final String pronouns;
  final String location;
  final String website;
  final String? accentColor;
  final bool admin;

  /// Selo verde de conta verificada.
  final bool verified;

  /// Número do selo de fundador (lista de espera da Comunidade), se houver.
  final int? founderNumber;

  /// Assinante do NewsHertz Pro (`plan.id == "pro"`; admins também).
  final bool pro;

  /// Há assinatura ativa: o Pro é cobrado de novo todo mês até a pessoa cancelar.
  final bool proRenews;

  /// Fim do Pro já pago; nulo no plano grátis ou sem data de fim.
  final DateTime? proExpiresAt;

  factory UserProfile.fromJson(Json j) {
    final plan = j['plan'] is Map ? j.obj('plan') : const <String, dynamic>{};
    final raw = j.strOrNull('avatarBase64');
    return UserProfile(
      id: j.str('id'),
      name: j.str('name'),
      createdAt: j.date('createdAt'),
      email: j.strOrNull('email'),
      handle: j.strOrNull('handle') ?? '',
      bio: j.strOrNull('bio') ?? '',
      avatar: raw == null ? null : base64Decode(raw),
      headline: j.strOrNull('headline') ?? '',
      pronouns: j.strOrNull('pronouns') ?? '',
      location: j.strOrNull('location') ?? '',
      website: j.strOrNull('website') ?? '',
      accentColor: j.strOrNull('accentColor'),
      admin: j.boolean('admin'),
      verified: j.boolean('verified'),
      founderNumber: j.boolean('founder') ? j.intOrNull('founderNumber') : null,
      pro: plan.strOrNull('id') == 'pro',
      proRenews: plan.boolean('renews'),
      proExpiresAt:
          plan.strOrNull('expiresAt') == null ? null : plan.date('expiresAt'),
    );
  }
}

/// Item salvo. O progresso de leitura vai de 0 a 1.
class SavedEntry {
  const SavedEntry(
      {required this.articleId,
      required this.savedAt,
      this.progress = 0,
      this.archived = false});
  final String articleId;
  final DateTime savedAt;
  final double progress;
  final bool archived;

  factory SavedEntry.fromJson(Json j) => SavedEntry(
        articleId: j.str('articleId'),
        savedAt: j.date('savedAt'),
        progress: j.number('progress'),
        archived: j.boolean('archived'),
      );
}

/// Preferências do usuário (seção 6 do prompt + `urgentAlerts`, que o Perfil precisa).
class UserPrefs {
  const UserPrefs({
    required this.topics,
    required this.alertLevel,
    required this.digestTimes,
    this.quietHours,
    required this.showRumors,
    required this.urgentAlerts,
    this.communityAlerts = true,
    required this.followedEntities,
  });
  final List<NewsCategory> topics;
  final AlertLevel alertLevel;

  /// ["08:00", "19:00"] ou vazio quando o resumo está desligado.
  final List<String> digestTimes;
  final ({String from, String to})? quietHours;
  final bool showRumors;
  final bool urgentAlerts;

  /// Notificações de respostas, curtidas e seguidores na Comunidade.
  final bool communityAlerts;
  final List<String> followedEntities;

  factory UserPrefs.fromJson(Json j) {
    final q = j['quietHours'];
    return UserPrefs(
      topics:
          j.list('topics').cast<String>().map(NewsCategory.fromSlug).toList(),
      alertLevel: AlertLevel.fromJson(j['alertLevel']),
      digestTimes: j.list('digestTimes').cast<String>(),
      quietHours:
          q is Map ? (from: q['from'] as String, to: q['to'] as String) : null,
      showRumors: j.boolean('showRumors'),
      urgentAlerts: j.boolean('urgentAlerts', fallback: true),
      communityAlerts: j.boolean('communityAlerts', fallback: true),
      followedEntities: j.list('followedEntities').cast<String>(),
    );
  }

  Json toJson() => {
        'topics': [for (final t in topics) t.slug],
        'alertLevel': alertLevel.name,
        'digestTimes': digestTimes,
        'quietHours': quietHours == null
            ? null
            : {'from': quietHours!.from, 'to': quietHours!.to},
        'showRumors': showRumors,
        'urgentAlerts': urgentAlerts,
        'communityAlerts': communityAlerts,
        'followedEntities': followedEntities,
      };
}

/// Situação da áudio-notícia (narração da matéria gerada por IA).
enum AudioState { none, generating, ready, failed, noText, unavailable }

class ArticleAudio {
  const ArticleAudio(this.state, {this.url, this.durationSeconds});
  final AudioState state;

  /// Endereço do WAV; pode ser relativo ao backend (/m/{id}/audio.wav).
  final String? url;
  final int? durationSeconds;

  factory ArticleAudio.fromJson(Json j) => ArticleAudio(
        switch (j.strOrNull('status')) {
          'no_text' => AudioState.noText,
          final status => AudioState.values.firstWhere((s) => s.name == status,
              orElse: () => AudioState.unavailable),
        },
        url: j.strOrNull('url'),
        durationSeconds: j.intOrNull('durationSeconds'),
      );
}

/// Áudio-notícia guardada na playlist (aba Salvos). A narração é feita uma
/// vez e fica no backend: tocar de novo não gera nem gasta a cota.
class PlaylistItem {
  const PlaylistItem(this.articleId, this.audio);
  final String articleId;
  final ArticleAudio audio;

  factory PlaylistItem.fromJson(Json j) => PlaylistItem(
      j.str('articleId'), ArticleAudio.fromJson(j.obj('audio')));
}

enum BriefingState { none, generating, ready, failed, empty, unavailable }

/// Onde uma notícia começa dentro do áudio do briefing.
class BriefingChapter {
  const BriefingChapter({
    required this.articleId,
    required this.title,
    required this.category,
    this.imageUrl,
    required this.start,
  });
  final String articleId;
  final String title;
  final NewsCategory category;
  final String? imageUrl;
  final Duration start;

  factory BriefingChapter.fromJson(Json j) => BriefingChapter(
        articleId: j.str('articleId'),
        title: j.str('title'),
        category: NewsCategory.fromSlug(j.str('category')),
        imageUrl: j.strOrNull('imageUrl'),
        start: Duration(milliseconds: (j.number('startSeconds') * 1000).round()),
      );
}

/// Briefing do Bip: um áudio por dia com as principais notícias dos tópicos.
class Briefing {
  const Briefing(this.state,
      {this.pro = false,
      this.stories = 0,
      this.url,
      this.durationSeconds,
      this.chapters = const []});
  final BriefingState state;

  /// Montado no tamanho do plano Pro.
  final bool pro;
  final int stories;

  /// Endereço do WAV; o backend devolve só o caminho.
  final String? url;
  final int? durationSeconds;
  final List<BriefingChapter> chapters;

  factory Briefing.fromJson(Json j) => Briefing(
        BriefingState.values.firstWhere((s) => s.name == j.strOrNull('status'),
            orElse: () => BriefingState.unavailable),
        pro: j.strOrNull('plan') == 'pro',
        stories: j.integer('stories', fallback: 0),
        url: j.strOrNull('url'),
        durationSeconds: j.intOrNull('durationSeconds'),
        chapters: j.objects('chapters').map(BriefingChapter.fromJson).toList(),
      );

  Briefing at(String url) => Briefing(state,
      pro: pro,
      stories: stories,
      url: url,
      durationSeconds: durationSeconds,
      chapters: chapters);
}
