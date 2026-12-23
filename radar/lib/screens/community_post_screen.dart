import 'package:flutter/services.dart' show HapticFeedback;
import 'package:material_ui/material_ui.dart';

import '../data/models.dart';
import '../data/repository.dart';
import '../l10n/app_copy.dart';
import '../state/app_state.dart';
import '../theme/tokens.dart';
import '../widgets/community.dart';
import '../widgets/conversation.dart';
import '../widgets/primitives.dart';
import '../widgets/social.dart';

/// Uma publicação e as respostas dela, com o campo de responder embaixo.
class CommunityPostScreen extends StatefulWidget {
  const CommunityPostScreen({super.key, required this.post});
  final CommunityPost post;

  @override
  State<CommunityPostScreen> createState() => _CommunityPostScreenState();
}

class _CommunityPostScreenState extends State<CommunityPostScreen> {
  late final AppState _state = AppScope.read(context);

  /// Lista de um item só: recebe as mudanças feitas nas outras telas.
  late final _root = CommunityPosts((_) async => (
        items: [await _state.repo.communityPost(widget.post.id)],
        nextCursor: null
      ))
    ..items = [widget.post]
    ..loaded = true;
  late final _replies = CommunityPosts((cursor) =>
      _state.repo.communityReplies(widget.post.id, after: cursor));
  final _draft = TextEditingController();
  final _scroll = ScrollController();
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _root.refresh();
    _replies.refresh();
  }

  @override
  void dispose() {
    _root.dispose();
    _replies.dispose();
    _draft.dispose();
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _reply() async {
    final body = _draft.text.trim();
    if (body.isEmpty || _busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final reply =
          await _state.repo.postCommunity(body, parentId: widget.post.id);
      HapticFeedback.lightImpact();
      if (!mounted) return;
      _draft.clear();
      FocusScope.of(context).unfocus();
      // Com mais páginas por vir, a resposta nova chega na última delas.
      if (_replies.cursor == null) _replies.insert(reply, end: true);
      final root = _root.items.firstOrNull;
      if (root != null) {
        CommunityPosts.update(root.copyWith(replyCount: root.replyCount + 1));
      }
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _scroll.hasClients) {
          _scroll.animateTo(_scroll.position.maxScrollExtent,
              duration: const Duration(milliseconds: 320),
              curve: Curves.easeOutCubic);
        }
      });
    } on RepoException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 680),
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(18, 4, 20, 4),
                  child: Row(
                    children: [
                      CircleButton(
                          icon: Icons.chevron_left,
                          label: context.tr('Voltar'),
                          onTap: () => Navigator.of(context).pop()),
                      const SizedBox(width: RSpace.s),
                      Semantics(
                          header: true,
                          child: Text(context.tr('Publicação'),
                              style: RText.title2)),
                    ],
                  ),
                ),
                Expanded(
                  child: CustomScrollView(
                    controller: _scroll,
                    keyboardDismissBehavior:
                        ScrollViewKeyboardDismissBehavior.onDrag,
                    slivers: [
                      SliverPadding(
                        padding: const EdgeInsets.symmetric(horizontal: 20),
                        sliver: SliverToBoxAdapter(
                          child: ListenableBuilder(
                            listenable: _root,
                            builder: (context, _) => Column(
                              children: [
                                for (final post in _root.items)
                                  CommunityPostTile(
                                      post: post,
                                      detail: true,
                                      onRemoved: () {
                                        if (mounted) {
                                          Navigator.of(context).pop();
                                        }
                                      }),
                                if (_root.items.isEmpty)
                                  const EmptyState(
                                      icon: Icons.forum_outlined,
                                      title: 'Publicação indisponível'),
                                const HairlineDivider(),
                              ],
                            ),
                          ),
                        ),
                      ),
                      SliverPadding(
                        padding: const EdgeInsets.symmetric(horizontal: 20),
                        sliver: CommunityPostsSliver(
                          posts: _replies,
                          empty: Padding(
                            padding: const EdgeInsets.all(RSpace.xl),
                            child: Text(
                                context.tr(
                                    'Ainda não há respostas. Que tal começar?'),
                                textAlign: TextAlign.center,
                                style: RText.subheadline
                                    .withColor(RColors.textSecondary)),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 6, 20, 12),
                  child: Column(
                    children: [
                      if (_error case final error?) ErrorLine(message: error),
                      ListenableBuilder(
                        listenable: _draft,
                        builder: (context, _) => RTextField(
                          controller: _draft,
                          hint: 'Sua resposta',
                          maxLength: communityMaxText,
                          enabled: !_busy,
                          trailing: SendButton(
                              label: 'Publicar resposta',
                              onPressed: _busy || _draft.text.trim().isEmpty
                                  ? null
                                  : _reply),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
