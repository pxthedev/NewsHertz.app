import 'dart:js_interop';

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';
import 'package:web/web.dart' as web;

/// Notch e barra inferior do iPhone, lidos do CSS `env(safe-area-inset-*)`.
/// O Flutter web sempre informa zero.
ValueListenable<EdgeInsets>? browserSafeArea() => _insets ??= _observe();

ValueNotifier<EdgeInsets>? _insets;

ValueNotifier<EdgeInsets> _observe() {
  // Elemento invisível cujo padding são as margens: quando elas mudam
  // (rotação, por exemplo), ele muda de tamanho e o observador avisa.
  final probe = web.HTMLDivElement()
    ..id = 'safe-area'
    ..style.cssText = 'position:fixed;top:0;left:0;width:0;height:0;'
        'visibility:hidden;pointer-events:none;'
        'padding:env(safe-area-inset-top) env(safe-area-inset-right) '
        'env(safe-area-inset-bottom) env(safe-area-inset-left)';
  web.document.body!.append(probe);

  EdgeInsets read() {
    final style = web.window.getComputedStyle(probe);
    double px(String value) => double.tryParse(value.replaceAll('px', '')) ?? 0;
    return EdgeInsets.fromLTRB(px(style.paddingLeft), px(style.paddingTop),
        px(style.paddingRight), px(style.paddingBottom));
  }

  final insets = ValueNotifier(read());
  void update(JSAny entries, JSAny observer) => insets.value = read();
  web.ResizeObserver(update.toJS)
      .observe(probe, web.ResizeObserverOptions(box: 'border-box'));
  return insets;
}
