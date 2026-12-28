import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../routes.dart';
import '../services/legal_links.dart';
import '../services/platform_services.dart';
import '../services/pro_checkout.dart';
import '../services/streak_reminder.dart';
import '../l10n/app_copy.dart';
import '../sheets/ai_consent_sheet.dart';
import '../sheets/blocked_users_sheet.dart';
import '../sheets/cancel_pro_sheet.dart';
import '../state/app_state.dart';
import '../theme/tokens.dart';
import '../widgets/charts.dart';
import '../widgets/primitives.dart';
import '../widgets/system.dart';
import '../widgets/delete_account_button.dart';
import '../widgets/sign_out_button.dart';
import 'onboarding/welcome_screen.dart';
import 'edit_profile_screen.dart';

/// 12 · Perfil e ajustes
class ProfileScreen extends StatelessWidget {
  const ProfileScreen({super.key});

  void _more(BuildContext context, AppState state) {
    showRSheet<void>(
      context,
      builder: (ctx) => Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(state.userName, style: RText.headline),
          const SizedBox(height: 16),
          RButton(
            'Refazer onboarding',
            kind: RButtonKind.secondary,
            onPressed: () {
              Navigator.of(ctx).pop();
              state.resetOnboarding();
              Navigator.of(context).pushAndRemoveUntil(
                CupertinoPageRoute<void>(builder: (_) => const WelcomeScreen()),
                (_) => false,
              );
            },
          ),
          const SizedBox(height: 8),
          RButton('Fechar',
              kind: RButtonKind.text, onPressed: () => Navigator.of(ctx).pop()),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final top = MediaQuery.paddingOf(context).top;

    return ListView(
      padding:
          EdgeInsets.fromLTRB(20, top + 8, 20, RSize.tabClearance(context)),
      children: [
        _ProfileHeader(state: state, onMore: () => _more(context, state)),
        const SizedBox(height: 22),
        Row(children: [
          Expanded(
              child: _StatTile(
                  label: 'Sequência',
                  value: state.week.streakDays,
                  fire: true)),
          const SizedBox(width: 10),
          Expanded(
              child: _StatTile(label: 'Salvos', value: state.savedIds.length)),
          const SizedBox(width: 10),
          Expanded(
              child: _StatTile(label: 'Tópicos', value: state.topics.length)),
        ]),
        const SizedBox(height: 10),
        _WeekCard(state: state),
        if (state.isAccount) ...[
          const SizedBox(height: 10),
          _ScriptsCard(pro: state.isPro),
        ],
        if (state.isAccount && !state.isPro) ...[
          const SizedBox(height: 10),
          const _ProCard(),
        ],
        const SizedBox(height: 28),
        const GroupLabel('NOTIFICAÇÕES'),
        _SettingsGroup(
          children: [
            _SettingRow(
              icon: Icons.notifications_active_outlined,
              label: 'Notícias novas',
              onTap: () => state.setNewsAlerts(!state.pushGranted),
              trailing: RToggle(
                  value: state.pushGranted,
                  label: 'Notícias novas',
                  onChanged: state.setNewsAlerts),
            ),
            // Lembrete agendado no próprio celular: o navegador não tem isso.
            if (StreakReminder.supported)
              _SettingRow(
                icon: Icons.local_fire_department_outlined,
                label: 'Lembrete da sequência',
                onTap: () => state.setStreakReminder(!state.streakReminder),
                trailing: RToggle(
                    value: state.streakReminder,
                    label: 'Lembrete da sequência',
                    onChanged: state.setStreakReminder),
              ),
            _SettingRow(
              icon: Icons.notification_important_outlined,
              label: 'Urgentes',
              onTap: () => state.setUrgentAlerts(!state.urgentAlerts),
              trailing: RToggle(
                  value: state.urgentAlerts,
                  label: 'Urgentes',
                  onChanged: state.setUrgentAlerts),
            ),
            _SettingRow(
              icon: Icons.forum_outlined,
              label: 'Avisos da Comunidade',
              onTap: () => state.setCommunityAlerts(!state.communityAlerts),
              trailing: RToggle(
                  value: state.communityAlerts,
                  label: 'Avisos da Comunidade',
                  onChanged: state.setCommunityAlerts),
            ),
            _SettingRow(
              icon: Icons.schedule,
              label: 'Resumo 8h e 19h',
              onTap: () => state.setDigest(!state.digest),
              trailing: RToggle(
                  value: state.digest,
                  label: 'Resumo 8h e 19h',
                  onChanged: state.setDigest),
            ),
            _SettingRow(
              icon: Icons.campaign_outlined,
              label: 'Rumores não confirmados',
              onTap: () => state.setShowRumors(!state.showRumors),
              trailing: RToggle(
                value: state.showRumors,
                label: 'Rumores não confirmados',
                onChanged: state.setShowRumors,
              ),
            ),
          ],
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 8, 4, 0),
          child: Text(
            context.tr(state.showRumors
                ? 'Rumores aparecem no feed com o aviso “não confirmado”.'
                : 'A velocidade não pode custar credibilidade. Rumores ficam escondidos.'),
            style: RText.caption1.withColor(RColors.textTertiary),
          ),
        ),
        const SizedBox(height: 24),
        _SettingsGroup(
          children: [
            _SettingRow(
              icon: Icons.language,
              label: 'Idioma',
              onTap: () async {
                final language = await showRSheet<AppLanguage>(
                  context,
                  builder: (sheet) => Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(sheet.tr('Idioma do app'), style: RText.title2),
                      const SizedBox(height: 12),
                      Wrap(spacing: 8, runSpacing: 8, children: [
                        for (final language in AppLanguage.values)
                          RChip(language.label,
                              active: state.language == language,
                              onTap: () => Navigator.of(sheet).pop(language)),
                      ]),
                    ],
                  ),
                );
                if (language != null && context.mounted) {
                  state.setLanguage(language);
                  if (language != AppLanguage.portuguese && !state.aiConsent) {
                    await ensureAiConsent(context);
                  }
                }
              },
              trailing: Text(state.language.label,
                  style: RText.subheadline.withColor(RColors.textSecondary)),
            ),
          ],
        ),
        const SizedBox(height: 24),
        const GroupLabel('CONTA'),
        _SettingsGroup(
          children: [
            _SettingRow(
              icon: Icons.person_outline,
              label:
                  state.isAccount ? 'Gerenciar conta' : 'Entrar ou criar conta',
              onTap: () => Routes.push(Routes.account),
              trailing:
                  const Icon(Icons.chevron_right, color: RColors.textTertiary),
            ),
            // Também aparece com o Pro vencido ou estornado: o que importa é ainda haver cobrança.
            if (state.isAccount && state.proRenews)
              _SettingRow(
                icon: Icons.workspace_premium_outlined,
                label: 'Cancelar assinatura do Pro',
                onTap: () => showCancelProSheet(context),
                trailing: const Icon(Icons.chevron_right,
                    color: RColors.textTertiary),
              )
            else if (state.isPro && state.proExpiresAt != null)
              _SettingRow(
                icon: Icons.workspace_premium_outlined,
                label: 'Pro ativo até',
                trailing: Text(
                    MaterialLocalizations.of(context)
                        .formatShortDate(state.proExpiresAt!),
                    style: RText.subheadline.withColor(RColors.textSecondary)),
              ),
            _SettingRow(
              icon: Icons.auto_awesome,
              label: 'Tópicos seguidos',
              onTap: () => Routes.push(Routes.editTopics),
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text('${state.topics.length}',
                      style: RText.body.withColor(RColors.textSecondary)),
                  const Icon(Icons.chevron_right, color: RColors.textTertiary),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: 24),
        const GroupLabel('PRIVACIDADE E SUPORTE'),
        _SettingsGroup(
          children: [
            _SettingRow(
              icon: Icons.auto_awesome_outlined,
              label: 'Recursos de IA',
              onTap: () => state.setAiConsent(!state.aiConsent),
              trailing: RToggle(
                  value: state.aiConsent,
                  label: 'Recursos de IA',
                  onChanged: state.setAiConsent),
            ),
            if (state.isAccount)
              _SettingRow(
                icon: Icons.block,
                label: 'Usuários bloqueados',
                onTap: () => showBlockedUsersSheet(context),
                trailing: const Icon(Icons.chevron_right,
                    color: RColors.textTertiary),
              ),
            const _LinkRow(
                icon: Icons.privacy_tip_outlined,
                label: 'Política de Privacidade',
                url: LegalLinks.privacy),
            const _LinkRow(
                icon: Icons.description_outlined,
                label: 'Termos de Uso',
                url: LegalLinks.terms),
            const _LinkRow(
                icon: Icons.help_outline,
                label: 'Ajuda e contato',
                url: LegalLinks.support),
          ],
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 8, 4, 0),
          child: Text(
            context.tr(
                'Bate-papo com o Bip, roteiros de vídeo, narração em áudio e tradução usam o Google Gemini. Só o texto público das matérias e o que você escreve para o Bip são enviados, nunca seus dados.'),
            style: RText.caption1.withColor(RColors.textTertiary),
          ),
        ),
        const SizedBox(height: 24),
        if (state.isAccount) ...[
          const SignOutButton(),
          const SizedBox(height: 12),
          const DeleteAccountButton(),
          const SizedBox(height: 24),
        ],
        if (kDebugMode) ...[
          const GroupLabel('PRÉVIAS (DEV)'),
          _SettingsGroup(
            children: [
              _SettingRow(
                icon: Icons.dashboard_outlined,
                label: 'Telas fora do app e pop-ups',
                onTap: () => Routes.push(Routes.previews),
                trailing: const Icon(Icons.chevron_right,
                    color: RColors.textTertiary),
              ),
            ],
          ),
        ],
      ],
    );
  }
}

/// Cabeçalho personalizável: foto no centro com um brilho na cor de destaque,
/// nome, selo e detalhes.
class _ProfileHeader extends StatelessWidget {
  const _ProfileHeader({required this.state, required this.onMore});
  final AppState state;
  final VoidCallback onMore;

  @override
  Widget build(BuildContext context) {
    final accent = state.userAccent;
    final details = [
      if (state.userPronouns.isNotEmpty) state.userPronouns,
      if (state.userLocation.isNotEmpty) state.userLocation,
      context.tr('Leitor desde {date}', {
        'date': MaterialLocalizations.of(context)
            .formatMonthYear(state.memberSince ?? DateTime.now())
      }),
    ];
    final website = state.userWebsite;
    return Stack(
      alignment: Alignment.topCenter,
      clipBehavior: Clip.none,
      children: [
        Positioned(
          top: -90,
          child: IgnorePointer(
            child: Container(
              width: 300,
              height: 300,
              decoration: BoxDecoration(
                gradient: RadialGradient(colors: [
                  accent.color.withValues(alpha: 0.16),
                  accent.color.withValues(alpha: 0),
                ]),
              ),
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.only(top: 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              InitialsAvatar(state.initials,
                  size: 96, color: accent.color, photo: state.userAvatar),
              const SizedBox(height: 14),
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Flexible(
                    child: Semantics(
                      header: true,
                      child: Text(state.userName,
                          overflow: TextOverflow.ellipsis, style: RText.title1),
                    ),
                  ),
                  if (state.isVerified) ...[
                    const SizedBox(width: 6),
                    const VerifiedBadge(size: 22),
                  ],
                ],
              ),
              if (state.userHandle.isNotEmpty) ...[
                const SizedBox(height: 2),
                Text('@${state.userHandle}',
                    textAlign: TextAlign.center,
                    style:
                        RText.subheadline.withColor(RColors.textSecondary)),
              ],
              if (state.userHeadline.isNotEmpty) ...[
                const SizedBox(height: 2),
                Text(state.userHeadline,
                    textAlign: TextAlign.center, style: RText.subheadline),
              ],
              const SizedBox(height: 4),
              Text(details.join(' · '),
                  textAlign: TextAlign.center,
                  style: RText.footnote.withColor(RColors.textSecondary)),
              if (state.founderNumber != null) ...[
                const SizedBox(height: 10),
                FounderBadge(number: state.founderNumber!),
              ],
              if (state.userBio.isNotEmpty) ...[
                const SizedBox(height: 12),
                Text(state.userBio,
                    textAlign: TextAlign.center,
                    style: RText.subheadline.withColor(RColors.textSecondary)),
              ],
              if (website.isNotEmpty) ...[
                const SizedBox(height: 8),
                Pressable(
                  onTap: () => PlatformServices.instance.openUrl(website),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(Icons.link,
                          size: 16, color: RColors.textPrimary),
                      const SizedBox(width: 4),
                      Flexible(
                        child: Text(
                            website.replaceFirst(RegExp(r'^https?://'), ''),
                            overflow: TextOverflow.ellipsis,
                            style: RText.footnoteEmph),
                      ),
                    ],
                  ),
                ),
              ],
              if (state.isAccount) ...[
                const SizedBox(height: 16),
                RButton(
                  'Editar perfil',
                  icon: Icons.edit_outlined,
                  kind: RButtonKind.secondary,
                  expand: false,
                  height: RSize.minTap,
                  onPressed: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                        builder: (_) => const EditProfileScreen()),
                  ),
                ),
              ],
            ],
          ),
        ),
        Positioned(
          top: 0,
          right: 0,
          child: CircleButton(
              icon: Icons.more_horiz, label: 'Mais opções', onTap: onMore),
        ),
      ],
    );
  }
}

/// Um número do leitor: sequência, salvos ou tópicos.
class _StatTile extends StatelessWidget {
  const _StatTile(
      {required this.label, required this.value, this.fire = false});
  final String label;
  final int value;
  final bool fire;

  @override
  Widget build(BuildContext context) => MergeSemantics(
        child: RCard(
          padding: const EdgeInsets.fromLTRB(14, 12, 10, 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(context.tr(label),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: RText.footnote.withColor(RColors.textSecondary)),
              const SizedBox(height: 4),
              Row(children: [
                Text('$value', style: RText.title1),
                if (fire) ...[
                  const SizedBox(width: 4),
                  const Icon(Icons.local_fire_department_outlined,
                      size: 20, color: RColors.orange),
                ],
              ]),
            ],
          ),
        ),
      );
}

/// Entrada dos roteiros de vídeo. No plano grátis, a tela explica que é do Pro.
class _ScriptsCard extends StatelessWidget {
  const _ScriptsCard({required this.pro});
  final bool pro;

  @override
  Widget build(BuildContext context) => MergeSemantics(
        child: Pressable(
          pressedScale: 0.98,
          onTap: () => Routes.push(Routes.scripts),
          child: RCard(
            radius: RRadius.cardLg,
            child: Row(children: [
              const Icon(Icons.movie_creation_outlined,
                  color: RColors.radar, size: 24),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(context.tr('Roteiros de vídeo'),
                        style: RText.headline),
                    const SizedBox(height: 2),
                    Text(
                        context
                            .tr('O Bip transforma notícias em vídeos seus.'),
                        style:
                            RText.footnote.withColor(RColors.textSecondary)),
                  ],
                ),
              ),
              const SizedBox(width: 10),
              if (!pro)
                Text('Pro',
                    style: RText.footnoteEmph.withColor(RColors.radar)),
              const Icon(Icons.chevron_right, color: RColors.textTertiary),
            ]),
          ),
        ),
      );
}

/// Convite para o NewsHertz Pro, só para contas no plano grátis. Abre a página de assinatura
/// do site com o id da conta.
class _ProCard extends StatelessWidget {
  const _ProCard();

  @override
  Widget build(BuildContext context) {
    return RCard(
      radius: RRadius.cardLg,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const Icon(Icons.workspace_premium_outlined,
                  color: RColors.radar, size: 22),
              const SizedBox(width: 8),
              Text('NewsHertz Pro', style: RText.headline),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            context.tr(
                'Mais conversas com o Bip, briefing completo em áudio, selo de verificado, perfil completo e roteiros de vídeo sobre as notícias.'),
            style: RText.footnote.withColor(RColors.textSecondary),
          ),
          const SizedBox(height: 12),
          RButton(
            'Assinar o Pro',
            height: 46,
            onPressed: () => openProCheckout(context),
          ),
        ],
      ),
    );
  }
}

/// Card da semana: furos e barras S T Q Q S S D.
class _WeekCard extends StatelessWidget {
  const _WeekCard({required this.state});
  final AppState state;

  @override
  Widget build(BuildContext context) {
    final w = state.week;
    final today = DateTime.now().weekday - 1;
    return Semantics(
      label:
          'Sua semana: ${w.scoops} furos antes de todo mundo. Sequência de ${w.streakDays} dias.',
      child: ExcludeSemantics(
        child: Container(
          padding: const EdgeInsets.all(18),
          decoration: BoxDecoration(
              color: RColors.bgCard,
              border: Border.all(color: const Color(0x14FFFFFF)),
              borderRadius: BorderRadius.circular(RRadius.cardLg)),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(context.tr('Sua semana'),
                  style: RText.footnote.withColor(RColors.textSecondary)),
              const SizedBox(height: 6),
              Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('${w.scoops}', style: RText.display),
                        Text(context.tr('furos antes de todo mundo'),
                            style: RText.footnote
                                .withColor(RColors.textSecondary)),
                      ],
                    ),
                  ),
                  const SizedBox(width: 16),
                  SizedBox(
                    width: 164,
                    child: MiniBars(
                      values: w.perDay,
                      highlight: today,
                      height: 56,
                      color: RColors.bgControl,
                      highlightColor: RColors.radar,
                      labels: const ['S', 'T', 'Q', 'Q', 'S', 'S', 'D'],
                      labelColor: RColors.textSecondary,
                      gap: 7,
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SettingsGroup extends StatelessWidget {
  const _SettingsGroup({required this.children});
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return RCard(
      radius: RRadius.cardLg,
      padding: EdgeInsets.zero,
      child: Column(
        children: [
          for (var i = 0; i < children.length; i++) ...[
            children[i],
            if (i < children.length - 1) const HairlineDivider(indent: 51),
          ],
        ],
      ),
    );
  }
}

class _LinkRow extends StatelessWidget {
  const _LinkRow({required this.icon, required this.label, required this.url});
  final IconData icon;
  final String label;
  final String url;

  @override
  Widget build(BuildContext context) => _SettingRow(
        icon: icon,
        label: label,
        onTap: () => PlatformServices.instance.openUrl(url),
        trailing: const Icon(Icons.open_in_new,
            size: 18, color: RColors.textTertiary),
      );
}

class _SettingRow extends StatelessWidget {
  const _SettingRow({
    required this.icon,
    required this.label,
    required this.trailing,
    this.onTap,
  });

  final IconData icon;
  final String label;
  final Widget trailing;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return Pressable(
      pressedScale: 0.99,
      onTap: onTap,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 52),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
          child: Row(
            children: [
              Icon(icon, size: 21, color: RColors.textSecondary),
              const SizedBox(width: 14),
              Expanded(child: Text(context.tr(label), style: RText.body)),
              trailing,
            ],
          ),
        ),
      ),
    );
  }
}
