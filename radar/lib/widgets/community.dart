import 'dart:async';
import 'dart:typed_data';

import 'package:cupertino_ui/cupertino_ui.dart' show CupertinoActivityIndicator;
import 'package:flutter/services.dart' show HapticFeedback;
import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';

import '../data/models.dart';
import '../data/repository.dart';
import '../l10n/app_copy.dart';
import '../routes.dart';
import '../state/app_state.dart';
import '../theme/tokens.dart';
import 'community_photos.dart';
import 'conversation.dart';
import 'news.dart' show Thumbnail;
import 'primitives.dart';
import 'social.dart';
import 'system.dart' show showRSheet;

const communityMaxText = 500;

/// Lista paginada de publicações. Uma curtida, resposta ou exclusão feita numa
/// tela aparece em todas as listas abertas (feed, conversa e perfil).
class CommunityPosts extends ChangeNotifier {
  CommunityPosts(this._fetch) {
    _open.add(this);
  }

  final Future<CommunityPage> Function(String? cursor) _fetch;
  static final _open = <CommunityPosts>{};

  List<CommunityPost> items = const [];
  String? cursor;
  bool loaded = false;
  bool loading = false;
  String? error;
  int _generation = 0;

  /// Recomeça do topo.
  Future<void> refresh() => _load(null);

  Future<void> more() async {
    if (!loading && cursor != null) await _load(cursor);
  }

  Future<void> _load(String? from) async {
    final generation = ++_generation;
    loading = true;
    error = null;
    notifyListeners();
    try {
      final page = await _fetch(from);
      if (generation != _generation) return;
      final known = {if (from != null) ...items.map((p) => p.id)};
      items = [
        if (from != null) ...items,
        ...page.items.where((p) => !known.contains(p.id)),
      ];
      cursor = page.nextCursor;
      loaded = true;
    } on RepoException catch (e) {
      if (generation == _generation) error = e.message;
    } finally {
      if (generation == _generation) {
        loading = false;
        notifyListeners();
      }
    }
  }

  void insert(CommunityPost post, {bool end = false}) {
    if (items.any((p) => p.id == post.id)) return;
    items = end ? [...items, post] : [post, ...items];
    notifyListeners();
  }

  void _where(bool Function(CommunityPost) keep) {
    items = items.where(keep).toList();
    notifyListeners();
  }

  static void update(CommunityPost post) {
    for (final list in _open) {
      if (!list.items.any((p) => p.id == post.id)) continue;
      list.items = [for (final p in list.items) p.id == post.id ? post : p];
      list.notifyListeners();
    }
  }

  static void remove(CommunityPost post) {
    for (final list in _open) {
      list.items = [
        for (final p in list.items)
          if (p.id == post.parentId)
            p.copyWith(replyCount: p.replyCount > 0 ? p.replyCount - 1 : 0)
          else if (p.id != post.id)
            p
      ];
      list.notifyListeners();
    }
  }

  static void removeAuthor(String authorId) {
    for (final list in _open) {
      list._where((p) => p.authorId != authorId);
    }
  }

  @override
  void dispose() {
    _generation++;
    _open.remove(this);
    super.dispose();
  }
}

/// Curte na hora e desfaz se o servidor recusar.
final _liking = <String>{};
Future<void> toggleCommunityLike(
    BuildContext context, CommunityPost post) async {
  if (!_liking.add(post.id)) return;
  final state = AppScope.read(context);
  final liked = !post.liked;
  CommunityPosts.update(post.copyWith(
      liked: liked, likeCount: post.likeCount + (liked ? 1 : -1)));
  try {
    final count = await state.repo.setCommunityLike(post.id, liked);
    CommunityPosts.update(post.copyWith(liked: liked, likeCount: count));
  } on RepoException catch (e) {
    CommunityPosts.update(post);
    state.showToast(e.message);
  } finally {
    _liking.remove(post.id);
  }
}

const _blockNote =
    'Ao bloquear, vocês deixam de ver as publicações e os comentários um do outro. Dá para desbloquear em Perfil > Usuários bloqueados.';

/// Bloqueia a pessoa e tira o que ela escreveu das telas.
Future<bool> blockCommunityUser(
    BuildContext context, String id, String name) async {
  final state = AppScope.read(context);
  final done =
      context.tr('Você não verá mais publicações de {name}.', {'name': name});
  try {
    await state.repo.blockCommunityUser(id);
    CommunityPosts.removeAuthor(id);
    state.showToast(done);
    return true;
  } on RepoException catch (e) {
    state.showToast(e.message);
    return false;
  }
}

/// Folha para bloquear a pessoa, sem uma publicação específica.
Future<bool> askToBlockCommunityUser(
    BuildContext context, String id, String name) async {
  final action = await showRSheet<ModerationAction>(context,
      builder: (_) =>
          ModerationSheet(name: name, report: null, blockNote: _blockNote));
  if (action != ModerationAction.block || !context.mounted) return false;
  return blockCommunityUser(context, id, name);
}

/// Excluir (a própria) ou denunciar e bloquear (as dos outros). Devolve true
/// se a publicação saiu da tela.
Future<bool> communityPostMenu(BuildContext context, CommunityPost post) async {
  final state = AppScope.read(context);
  if (post.mine) {
    final confirmed = await showRSheet<bool>(context,
        builder: (_) => DeleteSheet(
            title: 'Excluir publicação?',
            body: post.body.isEmpty ? context.tr('Foto') : post.body,
            withReplies: post.replyCount > 0));
    if (confirmed != true) return false;
    try {
      await state.repo.deleteCommunityPost(post.id);
      CommunityPosts.remove(post);
      return true;
    } on RepoException catch (e) {
      state.showToast(e.message);
      return false;
    }
  }
  final name = post.author.isEmpty ? context.tr('Leitor') : post.author;
  final action = await showRSheet<ModerationAction>(context,
      builder: (_) => ModerationSheet(
          name: name, report: 'Denunciar publicação', blockNote: _blockNote));
  if (action == null || !context.mounted) return false;
  if (action == ModerationAction.block) {
    return blockCommunityUser(context, post.authorId, name);
  }
  final reason =
      await showRSheet<String>(context, builder: (_) => const ReportSheet());
  if (reason == null || !context.mounted) return false;
  final thanks = context.tr(
      'Obrigado. A publicação foi ocultada para você e será analisada pela nossa equipe em até 24 horas.');
  try {
    await state.repo.reportCommunityPost(post.id, reason);
    CommunityPosts.remove(post);
    state.showToast(thanks);
    return true;
  } on RepoException catch (e) {
    state.showToast(e.message);
    return false;
  }
}

/// Cartão da matéria em debate. O toque abre a matéria.
class CommunityArticleCard extends StatelessWidget {
  const CommunityArticleCard(this.article, {super.key, this.opens = true});
  final CommunityArticle article;
  final bool opens;

  @override
  Widget build(BuildContext context) => Pressable(
        pressedScale: 0.98,
        onTap: opens ? () => Routes.openArticle(article.id) : null,
        child: RCard(
          color: RColors.bgElevated,
          radius: RRadius.thumb,
          padding: const EdgeInsets.all(10),
          child: Row(
            children: [
              Thumbnail(
                  category: article.category,
                  imageUrls: article.imageUrls,
                  width: 56,
                  height: 56,
                  radius: RRadius.sm),
              const SizedBox(width: RSpace.m),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(article.title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: RText.footnoteEmph),
                    const SizedBox(height: 2),
                    Text(
                        article.publisher.isEmpty
                            ? context.tr(article.category.label)
                            : article.publisher,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: RText.caption1.withColor(RColors.textSecondary)),
                  ],
                ),
              ),
            ],
          ),
        ),
      );
}

/// Uma publicação: avatar, nome, texto e ações. O toque abre a conversa.
class CommunityPostTile extends StatelessWidget {
  const CommunityPostTile(
      {super.key,
      required this.post,
      this.detail = false,
      this.openAuthor = true,
      this.showArticle = true,
      this.onRemoved});
  final CommunityPost post;

  /// false no debate da matéria, onde o cartão já está no topo.
  final bool showArticle;

  /// Na tela da conversa: texto maior, selecionável e sem abrir de novo.
  final bool detail;
  final bool openAuthor;
  final VoidCallback? onRemoved;

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final name = post.author.isEmpty ? context.tr('Leitor') : post.author;
    final author = openAuthor ? () => Routes.openPerson(post.authorId) : null;
    final opens = !detail && post.parentId == null;
    final style = detail ? RText.body : RText.callout;
    final content = Padding(
      padding: const EdgeInsets.only(top: RSpace.m),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Pressable(
            onTap: author,
            semanticLabel: context.tr('Ver o perfil de {name}', {'name': name}),
            child: PersonAvatar(
              name: name,
              size: 40,
              photo: post.mine ? state.userAvatar : null,
              color: post.mine
                  ? state.userAccent.color
                  : post.accent == null
                      ? null
                      : ProfileAccent.fromKey(post.accent).color,
            ),
          ),
          const SizedBox(width: RSpace.m),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: GestureDetector(
                        onTap: author,
                        child: Text(name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: RText.subheadlineEmph),
                      ),
                    ),
                    if (post.authorVerified) ...[
                      const SizedBox(width: RSpace.xs),
                      const VerifiedBadge(size: 14),
                    ],
                    const SizedBox(width: 6),
                    Text('· ${context.newsTime(post.createdAt)}',
                        maxLines: 1,
                        style: RText.footnote.withColor(RColors.textTertiary)),
                  ],
                ),
                if (post.authorHandle.isNotEmpty)
                  Text('@${post.authorHandle}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: RText.footnote.withColor(RColors.textTertiary)),
                const SizedBox(height: 2),
                if (post.body.isEmpty)
                  const SizedBox.shrink()
                else if (detail)
                  SelectableText(post.body, style: style.copyWith(height: 1.4))
                else
                  Text(post.body, style: style.copyWith(height: 1.4)),
                if (post.images.isNotEmpty) ...[
                  const SizedBox(height: RSpace.s),
                  CommunityPhotos(post.images),
                ],
                if (post.article case final article? when showArticle) ...[
                  const SizedBox(height: RSpace.s),
                  CommunityArticleCard(article),
                ],
                Row(
                  children: [
                    LikeAction(
                        liked: post.liked,
                        count: post.likeCount,
                        onTap: () => toggleCommunityLike(context, post)),
                    if (post.parentId == null)
                      TextAction(
                        icon: Icons.chat_bubble_outline_rounded,
                        label: post.replyCount > 0
                            ? '${post.replyCount}'
                            : 'Responder',
                        onTap: opens ? () => Routes.openPost(post) : null,
                      ),
                    const Spacer(),
                    Pressable(
                      onTap: () async {
                        if (await communityPostMenu(context, post)) {
                          onRemoved?.call();
                        }
                      },
                      pressedScale: 0.9,
                      semanticLabel: context.tr(post.mine
                          ? 'Excluir publicação'
                          : 'Denunciar ou bloquear'),
                      child: const SizedBox(
                        width: RSize.minTap,
                        height: RSize.minTap,
                        child: Align(
                          alignment: Alignment.centerRight,
                          child: Icon(Icons.more_horiz,
                              size: 20, color: RColors.textTertiary),
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
    if (!opens) return content;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => Routes.openPost(post),
      child: content,
    );
  }
}

/// Publicações em sliver, com carregamento da próxima página ao chegar no fim.
class CommunityPostsSliver extends StatelessWidget {
  const CommunityPostsSliver(
      {super.key,
      required this.posts,
      required this.empty,
      this.openAuthor = true,
      this.showArticle = true});
  final CommunityPosts posts;
  final Widget empty;
  final bool openAuthor;
  final bool showArticle;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: posts,
        builder: (context, _) {
          final items = posts.items;
          if (items.isEmpty) {
            return SliverToBoxAdapter(
              child: posts.loaded
                  ? empty
                  : posts.error != null
                      ? ErrorLine(
                          message: posts.error!, onRetry: posts.refresh)
                      : const Padding(
                          padding: EdgeInsets.all(RSpace.xl),
                          child: Center(child: CupertinoActivityIndicator())),
            );
          }
          return SliverList.builder(
            itemCount: items.length + 1,
            itemBuilder: (context, i) {
              if (i < items.length) {
                return Column(
                  key: ValueKey(items[i].id),
                  children: [
                    CommunityPostTile(
                        post: items[i],
                        openAuthor: openAuthor,
                        showArticle: showArticle),
                    const HairlineDivider(),
                  ],
                );
              }
              if (posts.error case final error?) {
                return ErrorLine(
                    message: error,
                    onRetry: posts.cursor == null ? posts.refresh : posts.more);
              }
              if (posts.cursor == null) return const SizedBox(height: RSpace.l);
              // Último item montado: busca a próxima página.
              if (!posts.loading) scheduleMicrotask(posts.more);
              return const Padding(
                padding: EdgeInsets.all(RSpace.l),
                child: Center(child: CupertinoActivityIndicator()),
              );
            },
          );
        },
      );
}

/// Folha de nova publicação. Se o envio falhar, o texto continua lá.
class CommunityComposeSheet extends StatefulWidget {
  const CommunityComposeSheet({super.key, this.article});

  /// Matéria em debate, que vai junto como cartão.
  final CommunityArticle? article;

  @override
  State<CommunityComposeSheet> createState() => _CommunityComposeSheetState();
}

class _CommunityComposeSheetState extends State<CommunityComposeSheet> {
  final _text = TextEditingController();
  final List<Uint8List> _photos = [];
  bool _picking = false;
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  int get _room => RadarRepository.maxCommunityPhotos - _photos.length;

  Future<void> _addPhotos() async {
    if (_picking || _busy || _room <= 0) return;
    setState(() {
      _picking = true;
      _error = null;
    });
    try {
      final picker = ImagePicker();
      // A galeria só aceita limite a partir de duas fotos.
      final files = _room == 1
          ? [
              if (await picker.pickImage(
                  source: ImageSource.gallery,
                  maxWidth: 1600,
                  maxHeight: 1600,
                  imageQuality: 85,
                  requestFullMetadata: false)
                  case final file?)
                file
            ]
          : await picker.pickMultiImage(
              maxWidth: 1600,
              maxHeight: 1600,
              imageQuality: 85,
              limit: _room,
              requestFullMetadata: false);
      final read = <Uint8List>[];
      var refused = false;
      for (final file in files.take(_room)) {
        final bytes = await file.readAsBytes();
        isSupportedPhoto(bytes) ? read.add(bytes) : refused = true;
      }
      if (!mounted) return;
      setState(() {
        _photos.addAll(read);
        if (refused) {
          _error = 'Escolha fotos JPG ou PNG de até 4 MB.';
        } else if (files.length > read.length) {
          _error = 'Cada publicação aceita até 4 fotos.';
        }
      });
    } on Exception {
      if (mounted) setState(() => _error = 'Não foi possível abrir a galeria.');
    } finally {
      if (mounted) setState(() => _picking = false);
    }
  }

  Future<void> _publish() async {
    final body = _text.text.trim();
    if ((body.isEmpty && _photos.isEmpty) || _busy || _picking) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final post = await AppScope.read(context).repo
          .postCommunity(body,
              articleId: widget.article?.id, photos: List.of(_photos));
      HapticFeedback.lightImpact();
      if (mounted) Navigator.of(context).pop(post);
    } on RepoException catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = e.message;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Semantics(
              header: true,
              child:
                  Text(context.tr('Nova publicação'), style: RText.title2)),
          const SizedBox(height: RSpace.l),
          RTextField(
            controller: _text,
            hint: widget.article == null
                ? 'O que está acontecendo na tecnologia?'
                : 'O que você achou da notícia?',
            minLines: 4,
            maxLines: 9,
            maxLength: communityMaxText,
            autofocus: true,
            enabled: !_busy,
            color: RColors.bgElevated,
            keyboardType: TextInputType.multiline,
          ),
          const SizedBox(height: RSpace.m),
          if (widget.article case final article?) ...[
            CommunityArticleCard(article, opens: false),
            const SizedBox(height: RSpace.s),
          ],
          if (_photos.isNotEmpty) ...[
            PhotoDrafts(
                photos: _photos,
                onRemove: _busy
                    ? null
                    : (i) => setState(() {
                          _photos.removeAt(i);
                          _error = null;
                        })),
            const SizedBox(height: RSpace.s),
          ],
          Align(
            alignment: Alignment.centerLeft,
            child: TextAction(
              icon: Icons.add_photo_alternate_outlined,
              label: _photos.isEmpty
                  ? 'Adicionar fotos'
                  : context.tr('{n} de {max} fotos', {
                      'n': _photos.length,
                      'max': RadarRepository.maxCommunityPhotos
                    }),
              onTap: _busy || _picking || _room <= 0 ? null : _addPhotos,
            ),
          ),
          if (_error case final error?) ...[
            const SizedBox(height: RSpace.s),
            ErrorLine(message: context.tr(error)),
          ],
          const SizedBox(height: RSpace.l),
          ListenableBuilder(
            listenable: _text,
            builder: (context, _) => RButton(
                _busy && _photos.isNotEmpty ? 'Enviando fotos…' : 'Publicar',
                onPressed: _busy ||
                        _picking ||
                        (_text.text.trim().isEmpty && _photos.isEmpty)
                    ? null
                    : _publish),
          ),
        ],
      ),
    );
  }
}
