import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../routes.dart';
import '../services/legal_links.dart';
import '../services/platform_services.dart';
import '../l10n/app_copy.dart';
import '../sheets/ai_consent_sheet.dart';
import '../sheets/blocked_users_sheet.dart';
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
        if (state.isAccount) ...[
          const SizedBox(height: 12),
          RButton(
            'Editar perfil',
            icon: Icons.edit_outlined,
            kind: RButtonKind.secondary,
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                  builder: (_) => const EditProfileScreen()),
            ),
          ),
        ],
        if (state.isAccount && !state.isPro) ...[
          const SizedBox(height: 12),
          _ProCard(userId: state.userId),
        ],
        const SizedBox(height: 18),
        _WeekCard(state: state),
        const SizedBox(height: 24),
        const GroupLabel('NOTIFICAÇÕES'),
        _SettingsGroup(
          children: [
            _SettingRow(
              icon: Icons.notifications_active_outlined,
              color: RColors.radar,
              label: 'Notícias novas',
              onTap: () => state.setNewsAlerts(!state.pushGranted),
              trailing: RToggle(
                  value: state.pushGranted,
                  label: 'Notícias novas',
                  onChanged: state.setNewsAlerts),
            ),
            _SettingRow(
              icon: Icons.local_fire_department_outlined,
              color: RColors.orange,
              label: 'Lembrete da sequência',
              onTap: () => state.setStreakReminder(!state.streakReminder),
              trailing: RToggle(
                  value: state.streakReminder,
                  label: 'Lembrete da sequência',
                  onChanged: state.setStreakReminder),
            ),
            _SettingRow(
              icon: Icons.notification_important_outlined,
              color: RColors.urgent,
              label: 'Urgentes',
              onTap: () => state.setUrgentAlerts(!state.urgentAlerts),
              trailing: RToggle(
                  value: state.urgentAlerts,
                  label: 'Urgentes',
                  onChanged: state.setUrgentAlerts),
            ),
            _SettingRow(
              icon: Icons.schedule,
              color: RColors.link,
              label: 'Resumo 8h e 19h',
              onTap: () => state.setDigest(!state.digest),
              trailing: RToggle(
                  value: state.digest,
                  label: 'Resumo 8h e 19h',
                  onChanged: state.setDigest),
            ),
            _SettingRow(
              icon: Icons.campaign_outlined,
              color: RColors.orange,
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
              color: RColors.radar,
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
              color: RColors.link,
              label:
                  state.isAccount ? 'Gerenciar conta' : 'Entrar ou criar conta',
              onTap: () => Routes.push(Routes.account),
              trailing:
                  const Icon(Icons.chevron_right, color: RColors.textTertiary),
            ),
            _SettingRow(
              icon: Icons.auto_awesome,
              color: RColors.radar,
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
            _SettingRow(
              icon: Icons.group_outlined,
              color: RColors.purple,
              label: 'Comunidade',
              onTap: () => Routes.push(Routes.community),
              trailing: const Icon(Icons.chevron_right,
                  color: RColors.textTertiary),
            ),
          ],
        ),
        const SizedBox(height: 24),
        const GroupLabel('PRIVACIDADE E SUPORTE'),
        _SettingsGroup(
          children: [
            _SettingRow(
              icon: Icons.auto_awesome_outlined,
              color: RColors.radar,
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
                color: RColors.textSecondary,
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
                'Bate-papo com o Bip, narração em áudio e tradução usam o Google Gemini. Só o texto público das matérias e o que você escreve para o Bip são enviados, nunca seus dados.'),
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
                color: RColors.link,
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

/// Cabeçalho personalizável: faixa na cor de destaque, foto, selo e detalhes.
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
    ];
    final website = state.userWebsite;
    return RCard(
      radius: RRadius.cardLg,
      padding: EdgeInsets.zero,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            height: 72,
            decoration: BoxDecoration(
              borderRadius: const BorderRadius.vertical(
                  top: Radius.circular(RRadius.cardLg)),
              gradient: LinearGradient(
                colors: [accent.color.withValues(alpha: 0.28), accent.color.withValues(alpha: 0.04)],
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
              ),
            ),
            alignment: Alignment.topRight,
            padding: const EdgeInsets.all(10),
            child: CircleButton(
                icon: Icons.more_horiz, label: 'Mais opções', onTap: onMore),
          ),
          Transform.translate(
            offset: const Offset(0, -32),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    padding: const EdgeInsets.all(3),
                    decoration: const BoxDecoration(
                        color: RColors.bgCard, shape: BoxShape.circle),
                    child: InitialsAvatar(state.initials,
                        size: 66, color: accent.color, photo: state.userAvatar),
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Flexible(
                        child: Semantics(
                          header: true,
                          child: Text(state.userName,
                              overflow: TextOverflow.ellipsis,
                              style: RText.title3),
                        ),
                      ),
                      if (state.isVerified) ...[
                        const SizedBox(width: 6),
                        const VerifiedBadge(size: 20),
                      ],
                    ],
                  ),
                  if (state.founderNumber != null) ...[
                    const SizedBox(height: 6),
                    FounderBadge(number: state.founderNumber!),
                  ],
                  if (state.userHeadline.isNotEmpty) ...[
                    const SizedBox(height: 2),
                    Text(state.userHeadline,
                        style: RText.subheadline.withColor(accent.color)),
                  ],
                  if (details.isNotEmpty) ...[
                    const SizedBox(height: 4),
                    Text(details.join(' · '),
                        style: RText.footnote.withColor(RColors.textSecondary)),
                  ],
                  if (website.isNotEmpty) ...[
                    const SizedBox(height: 4),
                    Pressable(
                      onTap: () => PlatformServices.instance.openUrl(website),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(Icons.link, size: 16, color: RColors.link),
                          const SizedBox(width: 4),
                          Flexible(
                            child: Text(
                                website.replaceFirst(RegExp(r'^https?://'), ''),
                                overflow: TextOverflow.ellipsis,
                                style: RText.footnote.withColor(RColors.link)),
                          ),
                        ],
                      ),
                    ),
                  ],
                  const SizedBox(height: 4),
                  Text(
                      context.tr('Leitor desde {date}', {
                        'date': MaterialLocalizations.of(context)
                            .formatMonthYear(
                                state.memberSince ?? DateTime.now())
                      }),
                      style: RText.caption1.withColor(RColors.textTertiary)),
                  if (state.userBio.isNotEmpty) ...[
                    const SizedBox(height: 10),
                    Text(state.userBio,
                        style: RText.body.withColor(RColors.textSecondary)),
                  ],
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Card da semana (índigo): furos, sequência e barras S T Q Q S S D.
/// Convite para o NewsHertz Pro, só para contas no plano grátis. Abre a página de assinatura
/// do site com o id da conta.
class _ProCard extends StatelessWidget {
  const _ProCard({required this.userId});
  final String? userId;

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
              const SizedBox(width: 6),
              const VerifiedBadge(size: 16),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            context.tr(
                'Mais conversas com o Bip, selo de verificado, perfil completo e roteiros de vídeo sobre as notícias.'),
            style: RText.footnote.withColor(RColors.textSecondary),
          ),
          const SizedBox(height: 12),
          RButton(
            'Assinar o Pro',
            icon: Icons.workspace_premium_outlined,
            onPressed: () =>
                PlatformServices.instance.openUrl(ProLinks.checkout(userId)),
          ),
        ],
      ),
    );
  }
}

class _WeekCard extends StatelessWidget {
  const _WeekCard({required this.state});
  final AppState state;

  @override
  Widget build(BuildContext context) {
    const dark = RColors.textPrimary;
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
              Row(
                children: [
                  Text(context.tr('Sua semana'),
                      style: RText.footnoteEmph.withColor(dark)),
                  const Spacer(),
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                    decoration: BoxDecoration(
                        color: RColors.bgElevated,
                        borderRadius: BorderRadius.circular(RRadius.pill)),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(Icons.local_fire_department_outlined,
                            size: 14, color: RColors.orange),
                        const SizedBox(width: 4),
                        Text(context.tr('{n} dias', {'n': w.streakDays}),
                            style: RText.caption1Emph),
                      ],
                    ),
                  ),
                ],
              ),
              Row(
                children: [
                  Text('${w.scoops}', style: RText.display.withColor(dark)),
                  const SizedBox(width: 10),
                  Expanded(
                      child: Text(context.tr('furos antes de todo mundo'),
                          style: RText.subheadline.withColor(dark))),
                ],
              ),
              const SizedBox(height: 10),
              MiniBars(
                values: w.perDay,
                highlight: today,
                height: 56,
                color: RColors.bgControl,
                highlightColor: RColors.radar,
                labels: const ['S', 'T', 'Q', 'Q', 'S', 'S', 'D'],
                labelColor: RColors.textSecondary,
                gap: 10,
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
      radius: 20,
      padding: EdgeInsets.zero,
      child: Column(
        children: [
          for (var i = 0; i < children.length; i++) ...[
            children[i],
            if (i < children.length - 1) const HairlineDivider(indent: 56),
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
        color: RColors.textSecondary,
        label: label,
        onTap: () => PlatformServices.instance.openUrl(url),
        trailing: const Icon(Icons.open_in_new,
            size: 18, color: RColors.textTertiary),
      );
}

class _SettingRow extends StatelessWidget {
  const _SettingRow({
    required this.icon,
    required this.color,
    required this.label,
    required this.trailing,
    this.onTap,
  });

  final IconData icon;
  final Color color;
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
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
          child: Row(
            children: [
              IconTile(icon: icon, color: color, size: 30),
              const SizedBox(width: 12),
              Expanded(child: Text(context.tr(label), style: RText.body)),
              trailing,
            ],
          ),
        ),
      ),
    );
  }
}
