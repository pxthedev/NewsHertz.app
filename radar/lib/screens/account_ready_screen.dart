import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:material_ui/material_ui.dart';

import '../l10n/app_copy.dart';
import '../state/app_state.dart';
import '../theme/tokens.dart';
import '../widgets/bip.dart';
import '../widgets/primitives.dart';
import 'onboarding/topics_screen.dart';

/// Conta pronta: o Bip comemora e leva para a escolha dos tópicos.
class AccountReadyScreen extends StatelessWidget {
  const AccountReadyScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final name = AppScope.of(context).userName.trim();
    return Scaffold(
      body: Stack(children: [
        const Positioned(
            top: 0,
            left: 0,
            right: 0,
            height: 420,
            child: RadialGlow(
                alignment: Alignment(-0.7, -1), opacity: 0.16, radius: 1.1)),
        SafeArea(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 480),
              child: FillScrollView(
                padding: const EdgeInsets.fromLTRB(20, 60, 20, 16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const BipAvatar(
                        size: 150, mood: BipMood.happy, idleLoops: 3),
                    const SizedBox(height: 16),
                    Semantics(
                      header: true,
                      child: Text(
                          name.isEmpty
                              ? context.tr('Pronto!')
                              : context.tr('Pronto, {name}!', {'name': name}),
                          style: RText.largeTitle),
                    ),
                    const SizedBox(height: 8),
                    Text(
                        context.tr(
                            'Sua conta está pronta. Agora escolha os assuntos que você quer acompanhar.'),
                        style: RText.callout.withColor(RColors.textSecondary)),
                    const Spacer(),
                    const SizedBox(height: 24),
                    RButton('Escolher meus tópicos',
                        onPressed: () => Navigator.of(context).pushReplacement(
                            CupertinoPageRoute<void>(
                                builder: (_) => const TopicsScreen()))),
                  ],
                ),
              ),
            ),
          ),
        ),
      ]),
    );
  }
}
