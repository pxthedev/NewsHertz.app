import 'package:material_ui/material_ui.dart';

/// Entrada suave (fade e leve subida), uma vez só. Usa transições que não
/// refazem o conteúdo a cada quadro.
class Appear extends StatefulWidget {
  const Appear({super.key, required this.child, this.animate = true});
  final Widget child;
  final bool animate;

  @override
  State<Appear> createState() => _AppearState();
}

class _AppearState extends State<Appear> with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 280),
      value: widget.animate ? 0 : 1);
  late final Animation<double> _curve =
      CurvedAnimation(parent: _controller, curve: Curves.easeOutCubic);
  late final Animation<Offset> _slide =
      Tween(begin: const Offset(0, 0.12), end: Offset.zero).animate(_curve);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) {
      _controller.value = 1;
    } else if (_controller.isDismissed) {
      _controller.forward();
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => FadeTransition(
      opacity: _curve,
      child: SlideTransition(position: _slide, child: widget.child));
}
