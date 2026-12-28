import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart' show ScrollDirection;
import 'package:flutter/services.dart';

import '../services/app_updates.dart';
import '../l10n/app_copy.dart';
import '../theme/tokens.dart';
import '../widgets/liquid_glass.dart';
import '../widgets/bip.dart';
import '../widgets/primitives.dart';
import '../widgets/system.dart';
import '../widgets/update_banner.dart';
import '../state/app_state.dart';
import 'account_screen.dart';
import 'bip_screen.dart';
import 'community_screen.dart';
import 'home_screen.dart';
import 'profile_screen.dart';
import 'saved_screen.dart';

/// Estrutura do app: 5 abas + tab bar flutuante de vidro.
class RootShell extends StatefulWidget {
  const RootShell({super.key, this.initialIndex = homeTab});
  final int initialIndex;

  @override
  State<RootShell> createState() => _RootShellState();
}

class _RootShellState extends State<RootShell> with WidgetsBindingObserver {
  late int _index = widget.initialIndex;

  /// A Comunidade só carrega (e conta como visitada) na primeira visita.
  late bool _communityOpened = _index == communityTab;

  /// O Bip faz quatro consultas ao carregar; fora da tela, elas disputavam a
  /// rede com a tela Agora na abertura do app.
  late bool _bipOpened = _index == bipTab;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    // Versão nova do APK (site) ou do PWA: confere ao abrir e ao voltar.
    AppUpdater.instance.check();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) return;
    AppUpdater.instance.check();
    // Quem voltou do pagamento já encontra o Pro liberado.
    AppScope.read(context).refreshPlan();
    AppScope.read(context).refreshAlerts();
  }

  void _select(int i) {
    if (i == _index) return;
    HapticFeedback.selectionClick();
    if (i == profileTab) AppScope.read(context).refreshPlan();
    setState(() {
      _index = i;
      if (i == communityTab) _communityOpened = true;
      if (i == bipTab) _bipOpened = true;
      _askVisible = true;
    });
  }

  /// "Pergunte ao Bip" sai da frente ao descer a lista e volta ao subir.
  bool _askVisible = true;
  bool _onScroll(UserScrollNotification n) {
    if (n.metrics.axis != Axis.vertical ||
        n.direction == ScrollDirection.idle) {
      return false;
    }
    final show = n.direction == ScrollDirection.forward;
    if (show != _askVisible) setState(() => _askVisible = show);
    return false;
  }

  @override
  Widget build(BuildContext context) {
    if (!AppScope.of(context).isAccount) return const AccountScreen();
    final bottom = MediaQuery.paddingOf(context).bottom;
    final top = MediaQuery.paddingOf(context).top;
    // Com o teclado aberto (bate-papo do Bip) a barra sai da frente.
    final keyboard = MediaQuery.viewInsetsOf(context).bottom > 0;
    return Scaffold(
      body: Stack(
        children: [
          Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 1120),
              child: NotificationListener<UserScrollNotification>(
                onNotification: _onScroll,
                child: _TabSwitcher(
                  index: _index,
                  children: [
                    _bipOpened ? const BipScreen() : const SizedBox.shrink(),
                    const HomeScreen(),
                    _communityOpened
                        ? const CommunityScreen(tab: true)
                        : const SizedBox.shrink(),
                    const SavedScreen(),
                    const ProfileScreen(),
                  ],
                ),
              ),
            ),
          ),
          if (!keyboard)
            Positioned(
              left: RSpace.screen,
              right: RSpace.screen,
              bottom: math.max(bottom - 6, 12),
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 440),
                  child: FloatingTabBar(index: _index, onTap: _select),
                ),
              ),
            ),
          if (!keyboard && _index == homeTab)
            Positioned(
              left: RSpace.screen,
              right: RSpace.screen,
              bottom: math.max(bottom - 6, 12) + RSize.tabBar + 8,
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 440),
                  child: IgnorePointer(
                    ignoring: !_askVisible,
                    child: AnimatedSlide(
                      offset: Offset(0, _askVisible ? 0 : 1.6),
                      duration: const Duration(milliseconds: 260),
                      curve: Curves.easeOutCubic,
                      child: AnimatedOpacity(
                        opacity: _askVisible ? 1 : 0,
                        duration: const Duration(milliseconds: 180),
                        child: Pressable(
                          onTap: () => _select(bipTab),
                          child: SizedBox(
                            height: 50,
                            child: LiquidGlass(
                              borderRadius: BorderRadius.circular(RRadius.pill),
                              blur: barGlassBlur,
                              tint: barGlassTint,
                              child: Padding(
                                padding: const EdgeInsets.fromLTRB(16, 0, 7, 0),
                                child: Row(children: [
                                  const BipGlyph(
                                      size: 24, color: RColors.radar),
                                  const SizedBox(width: 10),
                                  Expanded(
                                      child: Text(context.tr('Pergunte ao Bip'),
                                          style: RText.subheadline.withColor(
                                              const Color(0xFFD4D4D8)))),
                                  Container(
                                      width: 36,
                                      height: 36,
                                      decoration: const BoxDecoration(
                                          color: Color(0x24FFFFFF),
                                          shape: BoxShape.circle),
                                      child: const Icon(
                                          Icons.arrow_upward_rounded,
                                          size: 19,
                                          color: RColors.textPrimary)),
                                ]),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          Positioned(
            left: RSpace.screen,
            right: RSpace.screen,
            top: top + 8,
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 560),
                child: UpdateBanner(updater: AppUpdater.instance),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Troca de abas com transição: a aba nova entra com fade e um leve deslize
/// na direção escolhida, a anterior sai no sentido oposto. Cada aba continua
/// montada (rolagem e estado preservados), como no IndexedStack.
class _TabSwitcher extends StatefulWidget {
  const _TabSwitcher({required this.index, required this.children});
  final int index;
  final List<Widget> children;

  @override
  State<_TabSwitcher> createState() => _TabSwitcherState();
}

class _TabSwitcherState extends State<_TabSwitcher>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 340),
    value: 1,
  )..addStatusListener((status) {
      if (status == AnimationStatus.completed && mounted) {
        setState(() => _previous = null);
      }
    });
  int? _previous;
  bool _forward = true;

  @override
  void didUpdateWidget(_TabSwitcher old) {
    super.didUpdateWidget(old);
    if (old.index == widget.index) return;
    if (MediaQuery.disableAnimationsOf(context)) {
      _previous = null;
      _controller.value = 1;
      return;
    }
    _previous = old.index;
    _forward = widget.index > old.index;
    _controller.forward(from: 0);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final direction = _forward ? 1.0 : -1.0;
    return AnimatedBuilder(
      animation: _controller,
      builder: (context, _) {
        final t = Curves.easeOutCubic.transform(_controller.value);
        final out =
            Curves.easeIn.transform((_controller.value / 0.6).clamp(0.0, 1.0));
        return Stack(
          fit: StackFit.expand,
          children: [
            for (var i = 0; i < widget.children.length; i++)
              _layer(
                i,
                current: i == widget.index,
                leaving: i == _previous,
                t: t,
                out: out,
                direction: direction,
              ),
          ],
        );
      },
    );
  }

  Widget _layer(int i,
      {required bool current,
      required bool leaving,
      required double t,
      required double out,
      required double direction}) {
    final visible = current || leaving;
    var opacity = 1.0, dx = 0.0, scale = 1.0;
    if (current && _previous != null) {
      opacity = t;
      dx = direction * 28 * (1 - t);
      scale = 0.985 + 0.015 * t;
    } else if (leaving) {
      opacity = 1 - out;
      dx = -direction * 18 * t;
      scale = 1 - 0.015 * t;
    }
    return Offstage(
      offstage: !visible,
      child: TickerMode(
        enabled: visible,
        child: IgnorePointer(
          ignoring: !current,
          child: Opacity(
            opacity: opacity,
            child: Transform(
              alignment: Alignment.center,
              transform: Matrix4.identity()
                ..translateByDouble(dx, 0, 0, 1)
                ..scaleByDouble(scale, scale, 1, 1),
              // Cada aba na sua camada: a transição só move o que já está pintado.
              child:
                  RepaintBoundary(key: ValueKey(i), child: widget.children[i]),
            ),
          ),
        ),
      ),
    );
  }
}
