import '../../l10n/app_copy.dart';

import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:material_ui/material_ui.dart';

import '../../theme/tokens.dart';
import '../../routes.dart';
import '../../widgets/account_widgets.dart';
import '../../widgets/bip.dart';
import '../../widgets/primitives.dart';
import '../../widgets/system.dart';
import '../account_auth.dart';
import '../account_screen.dart';
import '../../state/app_state.dart';
import 'topics_screen.dart';

/// 01 · Boas-vindas: as manchetes ao fundo e o acesso num painel com o Bip.
class WelcomeScreen extends StatefulWidget {
  const WelcomeScreen({super.key});

  @override
  State<WelcomeScreen> createState() => _WelcomeScreenState();
}

class _WelcomeScreenState extends State<WelcomeScreen>
    with AccountAuth<WelcomeScreen> {
  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Stack(
        children: [
          const Positioned.fill(
              child: RadialGlow(
                  alignment: Alignment(0, -0.45), opacity: 0.22, radius: 1.0)),
          SafeArea(
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 480),
                child: FillScrollView(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  child: Column(
                    children: [
                      const SizedBox(height: 24),
                      const Padding(
                          padding: EdgeInsets.symmetric(horizontal: 8),
                          child: _NotificationStack()),
                      const Spacer(),
                      const SizedBox(height: 16),
                      _panel(context),
                      const SizedBox(height: 12),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _panel(BuildContext context) {
    final account = AppScope.of(context).isAccount;
    return Stack(
      clipBehavior: Clip.none,
      children: [
        Container(
          margin: const EdgeInsets.only(top: 44),
          padding: const EdgeInsets.fromLTRB(20, 84, 20, 16),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(RRadius.sheet),
            border: Border.all(color: Colors.white.withValues(alpha: 0.16)),
            gradient: const LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [Color(0xEB3A3E2C), Color(0xF5151518)],
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Semantics(
                  header: true,
                  child: Text(context.tr('Tecnologia, antes de todo mundo.'),
                      style: RText.largeTitle)),
              const SizedBox(height: 8),
              Text(
                  context.tr(
                      'Crie sua conta e o Bip separa o que importa pra você.'),
                  style: RText.callout.withColor(RColors.textSecondary)),
              const SizedBox(height: 20),
              if (account)
                RButton('Continuar',
                    onPressed: () => _open(const TopicsScreen()))
              else ...[
                if (offersApple) ...[
                  AppleButton(
                      onPressed: busy ? null : () => social(true, ready: true)),
                  const SizedBox(height: 10),
                ],
                GoogleButton(
                    onPressed: busy ? null : () => social(false, ready: true)),
                const SizedBox(height: 10),
                RButton('Continuar com email',
                    kind: RButtonKind.secondary,
                    onPressed: busy
                        ? null
                        : () => _open(const AccountScreen(register: true))),
                if (error != null || message != null) ...[
                  const SizedBox(height: 12),
                  AccountNotice(text: error ?? message!, error: error != null),
                ],
                RButton('Já tenho conta',
                    kind: RButtonKind.text,
                    onPressed: busy ? null : () => Routes.push(Routes.account)),
                const LegalNotice(),
              ],
            ],
          ),
        ),
        Positioned(
            top: 0,
            left: 12,
            child: BipAvatar(
                size: 144,
                mood: error != null ? BipMood.alert : BipMood.happy,
                idleLoops: 3)),
      ],
    );
  }

  void _open(Widget screen) => Navigator.of(context)
      .push(CupertinoPageRoute<void>(builder: (_) => screen));
}

/// Pilha de 3 notificações: as de trás mais estreitas e transparentes.
class _NotificationStack extends StatelessWidget {
  const _NotificationStack();

  @override
  Widget build(BuildContext context) {
    return const ExcludeSemantics(
      child: SizedBox(
        height: 186,
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            Positioned(
              top: 0,
              left: 28,
              right: 28,
              child: Opacity(
                opacity: 0.45,
                child: NotificationCard(
                  title: 'Nvidia anuncia fábrica de US\$ 12 bi',
                  body: 'Jensen Huang confirmou em Taipé.',
                  time: '',
                  maxBodyLines: 1,
                ),
              ),
            ),
            Positioned(
              top: 48,
              left: 14,
              right: 14,
              child: Opacity(
                opacity: 0.72,
                child: NotificationCard(
                  title: 'OpenAI lança novo modelo de raciocínio',
                  body: 'Disponível hoje na API e no app.',
                  time: '9:12',
                  maxBodyLines: 1,
                ),
              ),
            ),
            Positioned(
              top: 96,
              left: 0,
              right: 0,
              child: NotificationCard(
                title: 'Urgente · Ataque hacker atinge banco',
                body:
                    'Dados de 2 milhões de clientes expostos. Primeiro no Brasil.',
                time: 'agora',
              ),
            ),
          ],
        ),
      ),
    );
  }
}
