import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import '../data/models.dart';
import '../l10n/app_copy.dart';
import '../theme/tokens.dart';
import 'primitives.dart';

/// JPG ou PNG dentro do limite que o servidor aceita.
bool isSupportedPhoto(Uint8List b) {
  if (b.length < 8 || b.length > 4 * 1024 * 1024) return false;
  final jpeg = b[0] == 0xff && b[1] == 0xd8 && b[2] == 0xff;
  final png = b[0] == 0x89 && b[1] == 0x50 && b[2] == 0x4e && b[3] == 0x47;
  return jpeg || png;
}

/// Fotos de uma publicação: uma inteira ou de duas a quatro em mosaico. O toque abre a foto.
class CommunityPhotos extends StatelessWidget {
  const CommunityPhotos(this.images, {super.key});
  final List<CommunityImage> images;

  static const _gap = 3.0;

  @override
  Widget build(BuildContext context) {
    final Widget grid;
    // Fotos muito altas ou muito largas são cortadas só na lista.
    final ratio = images.length == 1
        ? images.first.ratio.clamp(0.8, 1.91).toDouble()
        : images.length == 2
            ? 1.6
            : 1.3;
    if (images.length == 1) {
      grid = _photo(context, 0);
    } else if (images.length == 2) {
      grid = _row([_photo(context, 0), _photo(context, 1)]);
    } else if (images.length == 3) {
      grid = _row([
        _photo(context, 0),
        _column([_photo(context, 1), _photo(context, 2)]),
      ]);
    } else {
      grid = _column([
        _row([_photo(context, 0), _photo(context, 1)]),
        _row([_photo(context, 2), _photo(context, 3)]),
      ]);
    }
    return ConstrainedBox(
      constraints: const BoxConstraints(maxHeight: 420),
      child: AspectRatio(
        aspectRatio: ratio,
        child: ClipRRect(
            borderRadius: BorderRadius.circular(RRadius.sm), child: grid),
      ),
    );
  }

  Widget _row(List<Widget> children) => Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: _gap,
      children: [for (final c in children) Expanded(child: c)]);

  Widget _column(List<Widget> children) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: _gap,
      children: [for (final c in children) Expanded(child: c)]);

  Widget _photo(BuildContext context, int i) => Semantics(
        button: true,
        image: true,
        label: context
            .tr('Foto {n} de {total}', {'n': i + 1, 'total': images.length}),
        child: GestureDetector(
          onTap: () => PhotoViewer.open(context, images, i),
          child: _NetworkPhoto(images[i].url, fit: BoxFit.cover),
        ),
      );
}

class _NetworkPhoto extends StatelessWidget {
  const _NetworkPhoto(this.url, {required this.fit});
  final String url;
  final BoxFit fit;

  @override
  Widget build(BuildContext context) => Image.network(
        url,
        fit: fit,
        excludeFromSemantics: true,
        frameBuilder: (context, child, frame, sync) =>
            frame == null && !sync
                ? const ColoredBox(color: RColors.bgElevated)
                : child,
        errorBuilder: (_, __, ___) => const ColoredBox(
          color: RColors.bgElevated,
          child: Center(
              child: Icon(Icons.broken_image_outlined,
                  color: RColors.textTertiary)),
        ),
      );
}

/// Fotos em tela cheia: arrastar troca de foto, pinça amplia.
class PhotoViewer extends StatefulWidget {
  const PhotoViewer({super.key, required this.images, required this.initial});
  final List<CommunityImage> images;
  final int initial;

  static Future<void> open(
          BuildContext context, List<CommunityImage> images, int initial) =>
      Navigator.of(context, rootNavigator: true).push(PageRouteBuilder<void>(
        transitionDuration: const Duration(milliseconds: 180),
        reverseTransitionDuration: const Duration(milliseconds: 140),
        pageBuilder: (_, __, ___) =>
            PhotoViewer(images: images, initial: initial),
        transitionsBuilder: (_, animation, __, child) =>
            FadeTransition(opacity: animation, child: child),
      ));

  @override
  State<PhotoViewer> createState() => _PhotoViewerState();
}

class _PhotoViewerState extends State<PhotoViewer> {
  late final _pages = PageController(initialPage: widget.initial);
  late int _index = widget.initial;

  @override
  void dispose() {
    _pages.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final total = widget.images.length;
    return Scaffold(
      backgroundColor: Colors.black,
      body: Stack(
        children: [
          PageView.builder(
            controller: _pages,
            itemCount: total,
            onPageChanged: (i) => setState(() => _index = i),
            itemBuilder: (context, i) => Semantics(
              image: true,
              label:
                  context.tr('Foto {n} de {total}', {'n': i + 1, 'total': total}),
              child: InteractiveViewer(
                maxScale: 4,
                child: SizedBox.expand(
                    child: _NetworkPhoto(widget.images[i].url,
                        fit: BoxFit.contain)),
              ),
            ),
          ),
          SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(18, 4, 18, 0),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  CircleButton(
                      icon: Icons.close,
                      label: context.tr('Fechar'),
                      onTap: () => Navigator.of(context).pop()),
                  if (total > 1)
                    ExcludeSemantics(
                        child: Text('${_index + 1}/$total',
                            style: RText.subheadlineEmph)),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Fotos escolhidas, antes de publicar, com um botão para tirar cada uma.
class PhotoDrafts extends StatelessWidget {
  const PhotoDrafts({super.key, required this.photos, required this.onRemove});
  final List<Uint8List> photos;
  final ValueChanged<int>? onRemove;

  @override
  Widget build(BuildContext context) => SizedBox(
        height: 88,
        child: ListView.separated(
          scrollDirection: Axis.horizontal,
          itemCount: photos.length,
          separatorBuilder: (_, __) => const SizedBox(width: RSpace.s),
          itemBuilder: (context, i) => SizedBox(
            width: 88,
            child: Stack(
              fit: StackFit.expand,
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(RRadius.sm),
                  child: Image.memory(photos[i],
                      fit: BoxFit.cover, cacheWidth: 264, gaplessPlayback: true),
                ),
                Positioned(
                  top: 0,
                  right: 0,
                  child: Pressable(
                    onTap: onRemove == null ? null : () => onRemove!(i),
                    semanticLabel:
                        context.tr('Remover foto {n}', {'n': i + 1}),
                    child: const SizedBox(
                      width: RSize.minTap,
                      height: RSize.minTap,
                      child: Align(
                        alignment: Alignment.topRight,
                        child: Padding(
                          padding: EdgeInsets.all(5),
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                                color: Colors.black87, shape: BoxShape.circle),
                            child: Padding(
                              padding: EdgeInsets.all(4),
                              child: Icon(Icons.close,
                                  size: 16, color: Colors.white),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
}
