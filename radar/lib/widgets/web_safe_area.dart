import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import '../services/safe_area_stub.dart'
    if (dart.library.js_interop) '../services/safe_area_web.dart';

/// Entrega ao app as margens do notch e da barra inferior no PWA, para
/// `SafeArea` e `MediaQuery.paddingOf` valerem como no app nativo.
class WebSafeArea extends StatelessWidget {
  WebSafeArea(
      {super.key, required this.child, ValueListenable<EdgeInsets>? insets})
      : insets = insets ?? browserSafeArea();

  final Widget child;
  final ValueListenable<EdgeInsets>? insets;

  @override
  Widget build(BuildContext context) {
    final insets = this.insets;
    if (insets == null) return child;
    return ValueListenableBuilder<EdgeInsets>(
      valueListenable: insets,
      child: child,
      builder: (context, safe, child) {
        final media = MediaQuery.of(context);
        return MediaQuery(
          data: media.copyWith(
            viewPadding: safe,
            // Com o teclado aberto, a barra inferior fica atrás dele.
            padding: safe.copyWith(
                bottom: math.max(0, safe.bottom - media.viewInsets.bottom)),
          ),
          child: child!,
        );
      },
    );
  }
}
