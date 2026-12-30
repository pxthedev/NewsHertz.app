import '../l10n/app_copy.dart';

import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';

import '../data/models.dart';
import '../routes.dart';
import '../services/analytics.dart';
import '../services/platform_services.dart';
import '../services/story_share.dart';
import '../state/app_state.dart';
import '../theme/tokens.dart';
import '../widgets/primitives.dart';
import '../widgets/system.dart';

/// 18 · Compartilhar furo
Future<void> showShareSheet(BuildContext context, Article article) =>
    showRSheet<void>(context, builder: (_) => ShareSheet(article: article));

class ShareSheet extends StatefulWidget {
  const ShareSheet({super.key, required this.article});
  final Article article;

  @override
  State<ShareSheet> createState() => _ShareSheetState();
}

class _ShareSheetState extends State<ShareSheet> {
  final _cardKey = GlobalKey();
  final _pages = PageController(viewportFraction: 0.5);

  /// Os três modelos já começam a baixar ao abrir: deslizar entre eles é imediato.
  late final Map<StoryStyle, Future<Uint8List?>> _panels = {
    for (final style in StoryStyle.values)
      style: StoryShare.instance.fetchPanel(widget.article, style: style),
  };
  StoryStyle _style = StoryStyle.photo;
  bool _busy = false;

  @override
  void dispose() {
    _pages.dispose();
    super.dispose();
  }

  void _select(StoryStyle style) {
    setState(() => _style = style);
    if (_pages.hasClients && (_pages.page ?? 0).round() != style.index) {
      _pages.animateToPage(style.index,
          duration: const Duration(milliseconds: 260), curve: Curves.easeOut);
    }
  }

  /// O modelo escolhido; se o servidor não responder, o de foto e, por fim,
  /// o card desenhado aqui mesmo. O segundo valor diz se vai como sticker.
  Future<(Uint8List?, bool)> _panel() async {
    final chosen = await _panels[_style]!;
    if (chosen != null) return (chosen, _style == StoryStyle.sticker);
    final photo = await _panels[StoryStyle.photo]!;
    return (photo ?? await exportStoryPng(_cardKey), false);
  }

  Future<void> _shareStories() => _withPanel('stories', (png, sticker) async {
        final link = widget.article.shareUrl;
        if (png != null &&
            await StoryShare.instance
                .toInstagramStories(png, link, sticker: sticker)) {
          return 'Painel enviado pros Stories';
        }
        // Sem Instagram (ou sem App ID): a planilha do sistema também chega nos Stories.
        await PlatformServices.instance.shareImage(png, text: link);
        return 'Imagem pronta pros Stories';
      });

  Future<void> _shareImage() => _withPanel('image', (png, _) async {
        await PlatformServices.instance
            .shareImage(png, text: widget.article.shareUrl);
        return 'Imagem pronta pros Stories';
      });

  Future<void> _withPanel(String channel,
      Future<String> Function(Uint8List? png, bool sticker) send) async {
    if (_busy) return;
    final state = AppScope.read(context);
    final nav = Navigator.of(context);
    setState(() => _busy = true);
    try {
      final (png, sticker) = await _panel();
      final toast = await send(png, sticker);
      Analytics.log('article_shared',
          {'id': widget.article.id, 'channel': channel, 'style': _style.param});
      if (!mounted) return;
      nav.pop();
      state.showToast(toast);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _shareTo(String channel) async {
    final state = AppScope.read(context);
    final nav = Navigator.of(context);
    if (channel == 'copy') {
      await Clipboard.setData(ClipboardData(text: widget.article.shareUrl));
      state.showToast('Link copiado');
    } else {
      await PlatformServices.instance.shareTo(channel, widget.article.shareUrl);
    }
    Analytics.log('article_shared', {'id': widget.article.id, 'channel': channel});
    if (mounted) nav.pop();
  }

  /// Fecha a folha e abre a Comunidade com a matéria pronta para publicar.
  void _shareAsPost() {
    Navigator.of(context).pop();
    Routes.shareAsPost(CommunityArticle.of(widget.article));
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(context.tr('Compartilhar furo'), style: RText.headline),
        const SizedBox(height: 16),
        _StylePicker(
          pages: _pages,
          panels: _panels,
          selected: _style,
          onSelect: _select,
          fallback: (context) => RepaintBoundary(
              key: _cardKey, child: ShareCard(article: widget.article)),
        ),
        const SizedBox(height: 18),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            _Shortcut(
              label: 'WhatsApp',
              color: const Color(0xFF25D366),
              icon: const Icon(Icons.chat_bubble_outline, color: Colors.white, size: 24),
              onTap: () => _shareTo('whatsapp'),
            ),
            _Shortcut(
              label: 'Stories',
              color: const Color(0xFFE1306C),
              icon: const Icon(Icons.camera_alt_outlined, color: Colors.white, size: 24),
              onTap: _busy ? null : _shareStories,
            ),
            _Shortcut(
              label: 'X',
              color: RColors.bgElevated,
              icon: Text('X', style: RText.title3),
              onTap: () => _shareTo('x'),
            ),
            _Shortcut(
              label: 'LinkedIn',
              color: const Color(0xFF0A66C2),
              icon: Text('in', style: RText.title3),
              onTap: () => _shareTo('linkedin'),
            ),
            _Shortcut(
              label: 'Copiar',
              color: RColors.bgElevated,
              icon: const Icon(Icons.link, color: Colors.white, size: 24),
              onTap: () => _shareTo('copy'),
            ),
          ],
        ),
        const SizedBox(height: 22),
        RButton(_busy ? 'Gerando imagem…' : 'Compartilhar nos Stories',
            icon: Icons.camera_alt_outlined,
            onPressed: _busy ? null : _shareStories),
        const SizedBox(height: 10),
        // Rumor não vira post com a matéria: o servidor também recusa.
        if (widget.article.confirmed) ...[
          RButton('Compartilhar como post',
              kind: RButtonKind.secondary,
              icon: Icons.forum_outlined,
              onPressed: _busy ? null : _shareAsPost),
          const SizedBox(height: 10),
        ],
        RButton('Compartilhar imagem',
            kind: RButtonKind.secondary,
            icon: Icons.ios_share,
            onPressed: _busy ? null : _shareImage),
      ],
    );
  }
}

/// Card exportado como imagem.
class ShareCard extends StatelessWidget {
  const ShareCard({super.key, required this.article});
  final Article article;

  @override
  Widget build(BuildContext context) {
    const dark = RColors.onRadar;
    final lead = article.leadMinutes;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(RRadius.card),
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [RColors.radar, Color(0xFFA9D12A)],
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const AppIcon(size: 20),
              const SizedBox(width: 6),
              Flexible(
                flex: 4,
                child: Text('NewsHertz',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: RText.headline.withColor(dark)),
              ),
              const Spacer(),
              if (article.firstInBrazil) const FirstBadge(),
            ],
          ),
          const SizedBox(height: 14),
          Text(article.title, style: RText.title2.withColor(dark)),
          const SizedBox(height: 14),
          Text(
            lead != null
                ? 'Soube $lead min antes da imprensa brasileira'
                : 'Confirmado por ${article.sourceCount} fontes',
            style: RText.footnoteEmph.withColor(dark),
          ),
        ],
      ),
    );
  }
}

/// Carrossel dos modelos dos Stories, como o do Strava: desliza e escolhe.
class _StylePicker extends StatelessWidget {
  const _StylePicker({
    required this.pages,
    required this.panels,
    required this.selected,
    required this.onSelect,
    required this.fallback,
  });

  final PageController pages;
  final Map<StoryStyle, Future<Uint8List?>> panels;
  final StoryStyle selected;
  final ValueChanged<StoryStyle> onSelect;

  /// Card desenhado no app, mostrado no lugar da foto quando o servidor não responde.
  final WidgetBuilder fallback;

  static const height = 300.0;

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        SizedBox(
          height: height,
          child: PageView(
            controller: pages,
            padEnds: true,
            onPageChanged: (i) => onSelect(StoryStyle.values[i]),
            children: [
              for (final style in StoryStyle.values)
                Center(
                  child: Pressable(
                    onTap: () => onSelect(style),
                    semanticLabel: context.tr('Modelo {nome}',
                        {'nome': context.tr(style.label)}),
                    child: AnimatedScale(
                      scale: style == selected ? 1 : 0.9,
                      duration: const Duration(milliseconds: 200),
                      child: _Preview(
                        style: style,
                        panel: panels[style]!,
                        selected: style == selected,
                        fallback: style == StoryStyle.photo ? fallback : null,
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            for (final style in StoryStyle.values)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4),
                child: Pressable(
                  onTap: () => onSelect(style),
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 200),
                    padding:
                        const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
                    decoration: BoxDecoration(
                      color: style == selected
                          ? RColors.radar
                          : RColors.bgElevated,
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Text(context.tr(style.label),
                        style: RText.footnoteEmph.withColor(style == selected
                            ? RColors.onRadar
                            : RColors.textSecondary)),
                  ),
                ),
              ),
          ],
        ),
        if (selected == StoryStyle.sticker) ...[
          const SizedBox(height: 8),
          Text(
            context.tr('Vai como sticker: ponha sua foto por baixo no Instagram.'),
            textAlign: TextAlign.center,
            style: RText.caption1.withColor(RColors.textSecondary),
          ),
        ],
      ],
    );
  }
}

class _Preview extends StatelessWidget {
  const _Preview({
    required this.style,
    required this.panel,
    required this.selected,
    this.fallback,
  });

  final StoryStyle style;
  final Future<Uint8List?> panel;
  final bool selected;
  final WidgetBuilder? fallback;

  @override
  Widget build(BuildContext context) {
    const width = _StylePicker.height * 9 / 16;
    return Container(
      width: width,
      height: _StylePicker.height,
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
            color: selected ? RColors.radar : Colors.transparent, width: 2),
        // O sticker é transparente: aparece sobre um fundo que lembra uma foto.
        gradient: style == StoryStyle.sticker
            ? const LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [Color(0xFF3A5A78), Color(0xFF8A6A3A)])
            : null,
        color: style == StoryStyle.sticker ? null : RColors.bgElevated,
      ),
      child: FutureBuilder<Uint8List?>(
        future: panel,
        builder: (context, snapshot) {
          if (snapshot.connectionState != ConnectionState.done) {
            return const Center(
              child: SizedBox(
                width: 20,
                height: 20,
                child: CircularProgressIndicator(
                    strokeWidth: 2, color: RColors.radar),
              ),
            );
          }
          final png = snapshot.data;
          if (png != null) {
            return Image.memory(png,
                fit: style == StoryStyle.sticker ? BoxFit.contain : BoxFit.cover,
                gaplessPlayback: true);
          }
          final card = fallback;
          if (card != null) {
            return Center(
              child: Padding(
                padding: const EdgeInsets.all(8),
                child: FittedBox(
                  child: SizedBox(width: 430, child: card(context)),
                ),
              ),
            );
          }
          return Center(
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Text(context.tr('Sem conexão para este modelo'),
                  textAlign: TextAlign.center,
                  style: RText.caption1.withColor(RColors.textSecondary)),
            ),
          );
        },
      ),
    );
  }
}

class _Shortcut extends StatelessWidget {
  const _Shortcut({required this.label, required this.color, required this.icon, required this.onTap});
  final String label;
  final Color color;
  final Widget icon;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return Pressable(
      onTap: onTap,
      semanticLabel: 'Compartilhar no $label',
      child: ExcludeSemantics(
        child: Column(
          children: [
            Container(
              width: 56,
              height: 56,
              alignment: Alignment.center,
              decoration: BoxDecoration(color: color, shape: BoxShape.circle),
              child: icon,
            ),
            const SizedBox(height: 6),
            Text(label, style: RText.caption1.withColor(RColors.textSecondary)),
          ],
        ),
      ),
    );
  }
}

/// Renderiza o card num PNG 1080×1920 (formato Stories) com fundo preto e brilho índigo.
Future<Uint8List?> exportStoryPng(GlobalKey boundaryKey) async {
  final boundary = boundaryKey.currentContext?.findRenderObject() as RenderRepaintBoundary?;
  if (boundary == null) return null;
  const w = 1080.0;
  const h = 1920.0;
  const margin = 72.0;
  final ratio = (w - margin * 2) / boundary.size.width;
  final card = await boundary.toImage(pixelRatio: ratio);

  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder, const Rect.fromLTWH(0, 0, w, h));
  canvas.drawRect(const Rect.fromLTWH(0, 0, w, h), Paint()..color = RColors.bgBase);
  canvas.drawRect(
    const Rect.fromLTWH(0, 0, w, h),
    Paint()
      ..shader = ui.Gradient.radial(
        const Offset(w / 2, h * 0.32),
        w * 0.95,
        [RColors.radar.withValues(alpha: 0.32), RColors.radar.withValues(alpha: 0)],
      ),
  );
  canvas.drawImage(card, Offset(margin, (h - card.height) / 2), Paint());

  final image = await recorder.endRecording().toImage(w.toInt(), h.toInt());
  final data = await image.toByteData(format: ui.ImageByteFormat.png);
  return data?.buffer.asUint8List();
}
