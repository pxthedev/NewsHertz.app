import 'package:cupertino_ui/cupertino_ui.dart' show CupertinoActivityIndicator;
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
import 'edit_profile_screen.dart';

/// Perfil público na Comunidade: quem é, quantos seguem, seguir e publicações.
class CommunityProfileScreen extends StatefulWidget {
  const CommunityProfileScreen({super.key, required this.userId});
  final String userId;

  @override
  State<CommunityProfileScreen> createState() => _CommunityProfileScreenState();
}

class _CommunityProfileScreenState extends State<CommunityProfileScreen> {
  late final AppState _state = AppScope.read(context);
  late final _posts = CommunityPosts((cursor) =>
      _state.repo.communityUserPosts(widget.userId, before: cursor));
  CommunityProfile? _profile;
  String? _error;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  @override
  void dispose() {
    _posts.dispose();
    super.dispose();
  }

  Future<void> _refresh() async {
    setState(() => _error = null);
    try {
      final profile = await _state.repo.communityProfile(widget.userId);
      if (!mounted) return;
      setState(() => _profile = profile);
      await _posts.refresh();
    } on RepoException catch (e) {
      if (mounted) {
        setState(() => _error =
            e.statusCode == 404 ? 'Este perfil não está disponível.' : e.message);
      }
    }
  }

  Future<void> _follow(CommunityProfile profile) async {
    if (_busy) return;
    final follow = !profile.followedByMe;
    setState(() {
      _busy = true;
      _profile = profile.copyWith(
          followedByMe: follow,
          followers: profile.followers + (follow ? 1 : -1));
    });
    try {
      final followers =
          await _state.repo.setCommunityFollow(profile.id, follow);
      if (mounted) {
        setState(() => _profile =
            profile.copyWith(followedByMe: follow, followers: followers));
      }
    } on RepoException catch (e) {
      if (mounted) setState(() => _profile = profile);
      _state.showToast(e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _edit() async {
    await Navigator.of(context).push(MaterialPageRoute<void>(
        builder: (_) => const EditProfileScreen()));
    if (mounted) await _refresh();
  }

  @override
  Widget build(BuildContext context) {
    final profile = _profile;
    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 680),
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(18, 4, 18, 4),
                  child: Row(
                    children: [
                      CircleButton(
                          icon: Icons.chevron_left,
                          label: context.tr('Voltar'),
                          onTap: () => Navigator.of(context).pop()),
                      const Spacer(),
                      if (profile != null && !profile.mine)
                        CircleButton(
                          icon: Icons.more_horiz,
                          label: context.tr('Mais opções'),
                          onTap: () async {
                            if (await askToBlockCommunityUser(
                                    context, profile.id, profile.name) &&
                                context.mounted) {
                              Navigator.of(context).pop();
                            }
                          },
                        ),
                    ],
                  ),
                ),
                Expanded(
                  child: RefreshIndicator(
                    color: RColors.radar,
                    backgroundColor: RColors.bgElevated,
                    onRefresh: _refresh,
                    child: CustomScrollView(
                      physics: const AlwaysScrollableScrollPhysics(),
                      slivers: [
                        SliverPadding(
                          padding: const EdgeInsets.symmetric(horizontal: 20),
                          sliver: SliverToBoxAdapter(
                            child: _error != null
                                ? ErrorLine(message: _error!, onRetry: _refresh)
                                : profile == null
                                    ? const Padding(
                                        padding: EdgeInsets.all(RSpace.xl),
                                        child: Center(
                                            child:
                                                CupertinoActivityIndicator()))
                                    : _Header(
                                        profile: profile,
                                        onAction: profile.mine
                                            ? _edit
                                            : () => _follow(profile)),
                          ),
                        ),
                        if (profile != null && _error == null)
                          SliverPadding(
                            padding: EdgeInsets.fromLTRB(20, 0, 20,
                                MediaQuery.paddingOf(context).bottom + 24),
                            sliver: CommunityPostsSliver(
                              posts: _posts,
                              openAuthor: false,
                              empty: const EmptyState(
                                  icon: Icons.forum_outlined,
                                  title: 'Nenhuma publicação ainda'),
                            ),
                          ),
                      ],
                    ),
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

class _Header extends StatelessWidget {
  const _Header({required this.profile, required this.onAction});
  final CommunityProfile profile;
  final VoidCallback onAction;

  @override
  Widget build(BuildContext context) {
    Widget count(int n, String one, String many) => Text.rich(TextSpan(
          children: [
            TextSpan(text: '$n ', style: RText.subheadlineEmph),
            TextSpan(
                text: context.tr(n == 1 ? one : many),
                style: RText.subheadline.withColor(RColors.textSecondary)),
          ],
        ));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: RSpace.s),
        Row(
          children: [
            PersonAvatar(
                name: profile.name,
                size: 76,
                photo: profile.avatar,
                color: ProfileAccent.fromKey(profile.accent).color),
            const Spacer(),
            RButton(
              profile.mine
                  ? 'Editar perfil'
                  : profile.followedByMe
                      ? 'Seguindo'
                      : 'Seguir',
              kind: profile.mine || profile.followedByMe
                  ? RButtonKind.secondary
                  : RButtonKind.primary,
              expand: false,
              height: RSize.minTap,
              onPressed: onAction,
            ),
          ],
        ),
        const SizedBox(height: RSpace.m),
        Row(
          children: [
            Flexible(
              child: Semantics(
                  header: true, child: Text(profile.name, style: RText.title2)),
            ),
            if (profile.verified) ...[
              const SizedBox(width: 6),
              const VerifiedBadge(),
            ],
          ],
        ),
        if (profile.handle.isNotEmpty) ...[
          const SizedBox(height: 2),
          Text('@${profile.handle}',
              style: RText.subheadline.withColor(RColors.textSecondary)),
        ],
        if (profile.founderNumber case final number?) ...[
          const SizedBox(height: RSpace.s),
          FounderBadge(number: number),
        ],
        if (profile.bio.isNotEmpty) ...[
          const SizedBox(height: RSpace.s),
          Text(profile.bio, style: RText.callout.copyWith(height: 1.4)),
        ],
        const SizedBox(height: RSpace.m),
        Wrap(
          spacing: RSpace.l,
          runSpacing: RSpace.xs,
          children: [
            count(profile.posts, 'publicação', 'publicações'),
            count(profile.followers, 'seguidor', 'seguidores'),
            count(profile.following, 'seguindo', 'seguindo'),
          ],
        ),
        const SizedBox(height: RSpace.l),
        const HairlineDivider(),
      ],
    );
  }
}
