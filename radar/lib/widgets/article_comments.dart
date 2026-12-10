import 'package:cupertino_ui/cupertino_ui.dart' show CupertinoActivityIndicator;
import 'package:flutter/services.dart' show Uint8List;
import 'package:material_ui/material_ui.dart';

import '../data/models.dart';
import '../data/repository.dart';
import '../l10n/app_copy.dart';
import '../state/app_state.dart';
import '../theme/tokens.dart';
import 'conversation.dart';
import 'primitives.dart';
import 'system.dart' show showRSheet;

class ArticleComments extends StatefulWidget {
  const ArticleComments({super.key, required this.articleId});

  final String articleId;

  @override
  State<ArticleComments> createState() => _ArticleCommentsState();
}

class _ArticleCommentsState extends State<ArticleComments> {
  final _draft = TextEditingController();
  final _replyDraft = TextEditingController();
  final _comments = <ArticleComment>[];
  final _replies = <String, List<ArticleComment>>{};
  final _replyCursors = <String, String?>{};
  final _expanded = <String>{};
  String? _replyTo;
  String? _cursor;
  String? _error;
  bool _busy = false;
  bool _loaded = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _draft.dispose();
    _replyDraft.dispose();
    super.dispose();
  }

  Future<void> _run(Future<void> Function() action, String error) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await action();
    } on RepoException catch (e) {
      // 422 = o servidor recusou o texto (filtro de conteúdo): mostra o motivo.
      if (mounted) setState(() => _error = e.statusCode == 422 ? e.message : error);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _load() => _run(() async {
        final page = await AppScope.read(context)
            .repo
            .articleComments(widget.articleId, before: _cursor);
        if (!mounted) return;
        _comments.addAll(page.items);
        _cursor = page.nextCursor;
        _loaded = true;
      }, 'Não foi possível carregar os comentários.');

  Future<void> _publish({ArticleComment? parent}) async {
    final draft = parent == null ? _draft : _replyDraft;
    final body = draft.text.trim();
    if (body.isEmpty || body.length > 1000) return;
    await _run(() async {
      final comment = await AppScope.read(context)
          .repo
          .postArticleComment(widget.articleId, body, parentId: parent?.id);
      if (!mounted) return;
      draft.clear();
      FocusScope.of(context).unfocus();
      if (parent == null) {
        _comments.insert(0, comment);
      } else {
        _replies[parent.id]!.insert(0, comment);
        _replace(_comments, parent.copyWith(replyCount: parent.replyCount + 1));
        _replyTo = null;
      }
    }, 'Não foi possível publicar o comentário.');
  }

  void _replace(List<ArticleComment> list, ArticleComment comment) {
    final index = list.indexWhere((item) => item.id == comment.id);
    if (index >= 0) list[index] = comment;
  }

  Future<void> _loadReplies(ArticleComment parent, {bool compose = false}) =>
      _run(() async {
        if (!_replies.containsKey(parent.id) ||
            (!compose && _expanded.contains(parent.id))) {
          final page = await AppScope.read(context).repo.articleComments(
              widget.articleId,
              parentId: parent.id,
              before: _replyCursors[parent.id]);
          if (!mounted) return;
          (_replies[parent.id] ??= []).addAll(page.items);
          _replyCursors[parent.id] = page.nextCursor;
        }
        _expanded.add(parent.id);
        if (compose && _replyTo != parent.id) {
          _replyDraft.clear();
          _replyTo = parent.id;
        }
      }, 'Não foi possível carregar as respostas.');

  Future<void> _like(ArticleComment comment, ArticleComment? parent) =>
      _run(() async {
        final liked = !comment.liked;
        final count = await AppScope.read(context)
            .repo
            .setArticleCommentLike(widget.articleId, comment.id, liked);
        if (!mounted) return;
        _replace(parent == null ? _comments : _replies[parent.id]!,
            comment.copyWith(likeCount: count, liked: liked));
      }, 'Não foi possível atualizar a curtida.');

  Future<void> _delete(ArticleComment comment, {ArticleComment? parent}) async {
    final confirmed = await showRSheet<bool>(
      context,
      builder: (sheet) => _DeleteSheet(comment: comment),
    );
    if (!mounted || confirmed != true) return;
    await _run(() async {
      await AppScope.read(context)
          .repo
          .deleteArticleComment(widget.articleId, comment.id);
      if (!mounted) return;
      if (parent == null) {
        _comments.remove(comment);
        _replies.remove(comment.id);
        _replyCursors.remove(comment.id);
        _expanded.remove(comment.id);
        if (_replyTo == comment.id) {
          _replyTo = null;
          _replyDraft.clear();
        }
      } else {
        _replies[parent.id]?.remove(comment);
        _replace(_comments, parent.copyWith(replyCount: parent.replyCount - 1));
      }
    }, 'Não foi possível excluir o comentário.');
  }

  /// Denunciar ou bloquear quem escreveu (App Store, regra 1.2).
  Future<void> _moderate(ArticleComment comment, String name,
      {ArticleComment? parent}) async {
    final action = await showRSheet<_Moderation>(
      context,
      builder: (sheet) => _ModerationSheet(name: name),
    );
    if (!mounted || action == null) return;
    final state = AppScope.read(context);
    if (action == _Moderation.block) {
      await _run(() async {
        await state.repo.blockCommentAuthor(widget.articleId, comment.id);
        if (!mounted) return;
        state.showToast(context.tr(
            'Você não verá mais comentários de {name}.', {'name': name}));
        _comments.clear();
        _replies.clear();
        _replyCursors.clear();
        _expanded.clear();
        _replyTo = null;
        _cursor = null;
        _loaded = false;
      }, 'Não foi possível bloquear. Tente novamente.');
      if (mounted && !_loaded) await _load();
      return;
    }
    final reason = await showRSheet<String>(
      context,
      builder: (sheet) => const _ReportSheet(),
    );
    if (!mounted || reason == null) return;
    await _run(() async {
      await state.repo
          .reportArticleComment(widget.articleId, comment.id, reason);
      if (!mounted) return;
      if (parent == null) {
        _comments.remove(comment);
      } else {
        _replies[parent.id]?.remove(comment);
      }
      state.showToast(context.tr(
          'Obrigado. O comentário foi ocultado e será analisado pela nossa equipe em até 24 horas.'));
    }, 'Não foi possível enviar a denúncia. Tente novamente.');
  }

  void _toggleReplies(ArticleComment comment) {
    if (_busy) return;
    if (_expanded.contains(comment.id)) {
      setState(() {
        _expanded.remove(comment.id);
        if (_replyTo == comment.id) _replyTo = null;
      });
    } else {
      _loadReplies(comment);
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final account = state.isAccount;
    final me = state.userName;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Semantics(
          header: true,
          child: Text(context.tr('Comentários'), style: RText.title2),
        ),
        const SizedBox(height: RSpace.l),
        if (account && _loaded)
          ListenableBuilder(
            listenable: _draft,
            builder: (context, _) => _Composer(
              controller: _draft,
              name: me,
              photo: state.userAvatar,
              color: state.userAccent.color,
              hint: 'O que você achou da notícia?',
              sendLabel: 'Publicar comentário',
              enabled: !_busy,
              onSend: _busy ||
                      _draft.text.trim().isEmpty ||
                      _draft.text.trim().length > 1000
                  ? null
                  : _publish,
            ),
          )
        else if (!account && _comments.isNotEmpty)
          const _SignInHint(),
        if (_error case final error?) ...[
          const SizedBox(height: RSpace.m),
          _ErrorLine(
            message: error,
            onRetry: _loaded ? null : _load,
          ),
        ],
        if (!_loaded && _busy)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: RSpace.xl),
            child: Center(child: CupertinoActivityIndicator()),
          ),
        if (_loaded && _comments.isEmpty) ...[
          if (account) const SizedBox(height: RSpace.l),
          _EmptyComments(account: account),
        ],
        if (_comments.isNotEmpty) const SizedBox(height: RSpace.s),
        for (var i = 0; i < _comments.length; i++) ...[
          if (i > 0) const HairlineDivider(indent: _avatar + RSpace.m),
          _thread(context, _comments[i], account),
        ],
        if (_loaded && _cursor != null)
          Padding(
            padding: const EdgeInsets.only(top: RSpace.s),
            child: Center(
              child: _busy
                  ? const SizedBox(
                      height: RSize.minTap,
                      child: CupertinoActivityIndicator())
                  : RButton('Ver mais comentários',
                      kind: RButtonKind.secondary,
                      expand: false,
                      height: RSize.minTap,
                      onPressed: _load),
            ),
          ),
      ],
    );
  }

  /// Comentário com as respostas logo abaixo, recuadas até o texto do pai.
  Widget _thread(BuildContext context, ArticleComment comment, bool account) {
    final expanded = _expanded.contains(comment.id);
    final replies = _replies[comment.id] ?? const <ArticleComment>[];
    final state = AppScope.of(context);
    return Padding(
      key: ValueKey(comment.id),
      padding: const EdgeInsets.symmetric(vertical: RSpace.m),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _tile(context, comment, account),
          Padding(
            padding: const EdgeInsets.only(left: _avatar + RSpace.m),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (comment.replyCount > 0 || expanded)
                  _ThreadToggle(
                    label: expanded
                        ? context.tr('Ocultar respostas')
                        : context.tr(
                            'Ver respostas ({n})', {'n': comment.replyCount}),
                    onTap: _busy ? null : () => _toggleReplies(comment),
                  ),
                if (expanded) ...[
                  if (_replyTo == comment.id)
                    Padding(
                      padding: const EdgeInsets.only(
                          top: RSpace.xs, bottom: RSpace.s),
                      child: ListenableBuilder(
                        listenable: _replyDraft,
                        builder: (context, _) => _Composer(
                          controller: _replyDraft,
                          name: state.userName,
                          photo: state.userAvatar,
                          color: state.userAccent.color,
                          avatarSize: _replyAvatar,
                          hint: 'Sua resposta',
                          sendLabel: 'Publicar resposta',
                          autofocus: true,
                          enabled: !_busy,
                          onSend: _busy || _replyDraft.text.trim().isEmpty
                              ? null
                              : () => _publish(parent: comment),
                        ),
                      ),
                    ),
                  for (final reply in replies)
                    Padding(
                      key: ValueKey(reply.id),
                      padding: const EdgeInsets.only(top: RSpace.s),
                      child: _tile(context, reply, account, parent: comment),
                    ),
                  if (_replyCursors[comment.id] != null)
                    _ThreadToggle(
                      label: context.tr('Ver mais respostas'),
                      onTap: _busy ? null : () => _loadReplies(comment),
                    ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _tile(BuildContext context, ArticleComment comment, bool account,
      {ArticleComment? parent}) {
    final state = AppScope.of(context);
    final mine = comment.mine && account;
    final name =
        comment.author.isEmpty ? context.tr('Leitor') : comment.author;
    return _CommentTile(
      comment: comment,
      name: name,
      avatar: PersonAvatar(
        name: name,
        size: parent == null ? _avatar : _replyAvatar,
        photo: mine ? state.userAvatar : null,
        color: mine ? state.userAccent.color : null,
      ),
      onLike: account && !_busy ? () => _like(comment, parent) : null,
      onReply: parent == null && account && !_busy
          ? () => _loadReplies(comment, compose: true)
          : null,
      mine: mine,
      onMore: !account || _busy
          ? null
          : mine
              ? () => _delete(comment, parent: parent)
              : () => _moderate(comment, name, parent: parent),
    );
  }
}

const _avatar = 36.0;
const _replyAvatar = 28.0;

/// Avatar de quem escreve + campo com o botão de enviar dentro.
class _Composer extends StatelessWidget {
  const _Composer({
    required this.controller,
    required this.name,
    required this.photo,
    required this.color,
    required this.hint,
    required this.sendLabel,
    required this.onSend,
    this.enabled = true,
    this.autofocus = false,
    this.avatarSize = _avatar,
  });

  final TextEditingController controller;
  final String name;
  final Uint8List? photo;
  final Color color;
  final String hint;
  final String sendLabel;
  final VoidCallback? onSend;
  final bool enabled;
  final bool autofocus;
  final double avatarSize;

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          // Centraliza o avatar na primeira linha do campo (44 de altura).
          padding: EdgeInsets.only(top: (RSize.minTap - avatarSize) / 2),
          child: PersonAvatar(
              name: name, size: avatarSize, photo: photo, color: color),
        ),
        const SizedBox(width: RSpace.m),
        Expanded(
          child: RTextField(
            controller: controller,
            hint: hint,
            maxLength: 1000,
            enabled: enabled,
            autofocus: autofocus,
            trailing: SendButton(label: sendLabel, onPressed: onSend),
          ),
        ),
      ],
    );
  }
}

/// Um comentário: avatar, nome + selo + tempo, texto e ações discretas.
class _CommentTile extends StatelessWidget {
  const _CommentTile({
    required this.comment,
    required this.name,
    required this.avatar,
    required this.onLike,
    required this.onReply,
    required this.onMore,
    this.mine = false,
  });

  final ArticleComment comment;
  final String name;
  final Widget avatar;
  final VoidCallback? onLike;
  final VoidCallback? onReply;
  final VoidCallback? onMore;
  final bool mine;

  @override
  Widget build(BuildContext context) {
    final time = context.newsTime(comment.createdAt);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        avatar,
        const SizedBox(width: RSpace.m),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Flexible(
                    child: Text(name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: RText.subheadlineEmph),
                  ),
                  if (comment.authorVerified) ...[
                    const SizedBox(width: RSpace.xs),
                    const VerifiedBadge(size: 14),
                  ],
                  const SizedBox(width: 6),
                  Text('· $time',
                      maxLines: 1,
                      style: RText.footnote.withColor(RColors.textTertiary)),
                ],
              ),
              const SizedBox(height: 2),
              SelectableText(comment.body,
                  style: RText.callout.copyWith(height: 1.4)),
              Row(
                children: [
                  _LikeAction(comment: comment, onTap: onLike),
                  if (onReply != null)
                    _TextAction(
                      icon: Icons.chat_bubble_outline_rounded,
                      label: 'Responder',
                      onTap: onReply,
                    ),
                  const Spacer(),
                  if (onMore != null)
                    Pressable(
                      onTap: onMore,
                      pressedScale: 0.9,
                      semanticLabel: context.tr(mine
                          ? 'Excluir comentário'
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
    );
  }
}

/// Coração + contagem. Curtido fica rosa e dá um pulinho.
class _LikeAction extends StatelessWidget {
  const _LikeAction({required this.comment, required this.onTap});

  final ArticleComment comment;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final liked = comment.liked;
    final color = liked ? RColors.pink : RColors.textSecondary;
    final action = context.tr(liked ? 'Descurtir' : 'Curtir');
    return Pressable(
      onTap: onTap,
      pressedScale: 0.9,
      haptic: true,
      selected: liked,
      semanticLabel: '$action · ${comment.likeCount}',
      child: ExcludeSemantics(
        child: SizedBox(
          height: RSize.minTap,
          child: Padding(
            padding: const EdgeInsets.only(right: RSpace.l),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                AnimatedSwitcher(
                  duration: const Duration(milliseconds: 260),
                  switchInCurve: Curves.easeOutBack,
                  transitionBuilder: (child, anim) =>
                      ScaleTransition(scale: anim, child: child),
                  child: Icon(
                    liked
                        ? Icons.favorite_rounded
                        : Icons.favorite_border_rounded,
                    key: ValueKey(liked),
                    size: 18,
                    color: color,
                  ),
                ),
                const SizedBox(width: 5),
                Text(
                  comment.likeCount > 0 ? '${comment.likeCount}' : action,
                  style: RText.footnoteEmph.withColor(color),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _TextAction extends StatelessWidget {
  const _TextAction(
      {required this.icon, required this.label, required this.onTap});

  final IconData icon;
  final String label;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return Pressable(
      onTap: onTap,
      pressedScale: 0.94,
      semanticLabel: context.tr(label),
      child: ExcludeSemantics(
        child: SizedBox(
          height: RSize.minTap,
          child: Padding(
            padding: const EdgeInsets.only(right: RSpace.l),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(icon, size: 17, color: RColors.textSecondary),
                const SizedBox(width: 5),
                Text(context.tr(label),
                    style: RText.footnoteEmph.withColor(RColors.textSecondary)),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// "—— Ver respostas (3)": fio curto que liga as respostas ao comentário.
class _ThreadToggle extends StatelessWidget {
  const _ThreadToggle({required this.label, required this.onTap});

  final String label;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return Pressable(
      onTap: onTap,
      pressedScale: 0.97,
      semanticLabel: label,
      child: ExcludeSemantics(
        child: SizedBox(
          height: RSize.minTap,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(width: 24, height: 1, color: RColors.separator),
              const SizedBox(width: RSpace.s),
              Text(label,
                  style: RText.footnoteEmph.withColor(RColors.textSecondary)),
            ],
          ),
        ),
      ),
    );
  }
}

/// Sem comentários ainda: convite, não pedido de desculpas.
class _EmptyComments extends StatelessWidget {
  const _EmptyComments({required this.account});

  final bool account;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(
          horizontal: RSpace.xl, vertical: RSpace.xl + RSpace.s),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(RRadius.card),
        border: Border.all(color: RColors.separator),
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [RColors.tint(RColors.radar, 0.06), RColors.tint(RColors.radar, 0)],
        ),
      ),
      child: Column(
        children: [
          const IconTile(
              icon: Icons.forum_outlined, color: RColors.radar, size: 52),
          const SizedBox(height: RSpace.l),
          Text(context.tr('Ainda não há comentários.'),
              style: RText.headline, textAlign: TextAlign.center),
          const SizedBox(height: RSpace.xs),
          Text(
            context.tr(account
                ? 'Comece a conversa: conte o que achou da notícia.'
                : 'Entre com uma conta para comentar.'),
            style: RText.subheadline.withColor(RColors.textSecondary),
            textAlign: TextAlign.center,
          ),
        ],
      ),
    );
  }
}

/// Visitante numa conversa que já existe.
class _SignInHint extends StatelessWidget {
  const _SignInHint();

  @override
  Widget build(BuildContext context) {
    return RCard(
      padding: const EdgeInsets.all(RSpace.m),
      radius: RRadius.field,
      child: Row(
        children: [
          const IconTile(
              icon: Icons.person_outline_rounded,
              color: RColors.radar,
              size: 32),
          const SizedBox(width: RSpace.m),
          Expanded(
            child: Text(context.tr('Entre com uma conta para comentar.'),
                style: RText.subheadline.withColor(RColors.textSecondary)),
          ),
        ],
      ),
    );
  }
}

class _ErrorLine extends StatelessWidget {
  const _ErrorLine({required this.message, this.onRetry});

  final String message;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      liveRegion: true,
      child: Row(
        children: [
          const Icon(Icons.error_outline_rounded,
              size: 18, color: RColors.orange),
          const SizedBox(width: RSpace.s),
          Expanded(
            child: Text(context.tr(message),
                style: RText.footnote.withColor(RColors.textSecondary)),
          ),
          if (onRetry != null)
            Pressable(
              onTap: onRetry,
              child: SizedBox(
                height: RSize.minTap,
                child: Center(
                  child: Text(context.tr('Tentar de novo'),
                      style: RText.footnoteEmph.withColor(RColors.radar)),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// Confirmação de exclusão no padrão de sheet do app.
class _DeleteSheet extends StatelessWidget {
  const _DeleteSheet({required this.comment});

  final ArticleComment comment;

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        const IconTile(
            icon: Icons.delete_outline_rounded,
            color: RColors.urgent,
            size: 52),
        const SizedBox(height: RSpace.l),
        Semantics(
          header: true,
          child: Text(context.tr('Excluir comentário?'),
              style: RText.title3, textAlign: TextAlign.center),
        ),
        const SizedBox(height: RSpace.s),
        Text(
          comment.body,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          textAlign: TextAlign.center,
          style: RText.subheadline.withColor(RColors.textSecondary),
        ),
        if (comment.replyCount > 0) ...[
          const SizedBox(height: RSpace.s),
          Text(context.tr('As respostas também serão excluídas.'),
              textAlign: TextAlign.center,
              style: RText.footnoteEmph.withColor(RColors.orange)),
        ],
        const SizedBox(height: RSpace.xl),
        Pressable(
          onTap: () => Navigator.of(context).pop(true),
          haptic: true,
          child: Container(
            height: RSize.button,
            width: double.infinity,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: RColors.tint(RColors.urgent, 0.18),
              borderRadius: BorderRadius.circular(RRadius.pill),
            ),
            child: Text(context.tr('Excluir'),
                style: RText.headline.withColor(RColors.urgent)),
          ),
        ),
        const SizedBox(height: RSpace.s),
        RButton('Cancelar',
            kind: RButtonKind.text,
            onPressed: () => Navigator.of(context).pop(false)),
      ],
    );
  }
}

enum _Moderation { report, block }

/// Opções para o comentário de outra pessoa.
class _ModerationSheet extends StatelessWidget {
  const _ModerationSheet({required this.name});
  final String name;

  @override
  Widget build(BuildContext context) {
    Widget option(_Moderation value, IconData icon, String label, Color color) =>
        Pressable(
          onTap: () => Navigator.of(context).pop(value),
          child: SizedBox(
            height: RSize.button,
            child: Row(children: [
              Icon(icon, color: color),
              const SizedBox(width: RSpace.m),
              Expanded(
                  child: Text(label, style: RText.headline.withColor(color))),
            ]),
          ),
        );
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        option(_Moderation.report, Icons.flag_outlined,
            context.tr('Denunciar comentário'), RColors.urgent),
        const HairlineDivider(),
        option(_Moderation.block, Icons.block,
            context.tr('Bloquear {name}', {'name': name}), RColors.textPrimary),
        const SizedBox(height: RSpace.s),
        Text(
            context.tr(
                'Ao bloquear, você deixa de ver os comentários dessa pessoa. Dá para desbloquear em Perfil > Usuários bloqueados.'),
            style: RText.footnote.withColor(RColors.textTertiary)),
        const SizedBox(height: RSpace.s),
        RButton('Cancelar',
            kind: RButtonKind.text,
            onPressed: () => Navigator.of(context).pop()),
      ],
    );
  }
}

/// Motivo da denúncia; o valor vai para o servidor.
class _ReportSheet extends StatelessWidget {
  const _ReportSheet();

  static const _reasons = [
    ('spam', 'Spam ou propaganda'),
    ('ofensivo', 'Conteúdo ofensivo ou discurso de ódio'),
    ('assedio', 'Assédio ou ameaça'),
    ('outro', 'Outro motivo'),
  ];

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Semantics(
          header: true,
          child: Text(context.tr('Por que você está denunciando?'),
              style: RText.title3),
        ),
        const SizedBox(height: RSpace.s),
        for (final (value, label) in _reasons)
          Pressable(
            onTap: () => Navigator.of(context).pop(value),
            child: SizedBox(
              height: RSize.button,
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text(context.tr(label), style: RText.body),
              ),
            ),
          ),
        RButton('Cancelar',
            kind: RButtonKind.text,
            onPressed: () => Navigator.of(context).pop()),
      ],
    );
  }
}
