import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';

import '../data/repository.dart';
import '../l10n/app_copy.dart';
import '../state/app_state.dart';
import '../theme/tokens.dart';
import '../widgets/conversation.dart';
import '../widgets/primitives.dart';
import '../widgets/system.dart' show showRSheet;

/// Editar perfil: foto grande com a ação de trocar, campos agrupados no
/// padrão [RTextField] e o botão de salvar fixo no rodapé.
class EditProfileScreen extends StatefulWidget {
  const EditProfileScreen({super.key});

  @override
  State<EditProfileScreen> createState() => _EditProfileScreenState();
}

enum _PhotoAction { pick, remove }

class _EditProfileScreenState extends State<EditProfileScreen> {
  late final TextEditingController _name;
  late final TextEditingController _handle;
  late final TextEditingController _bio;
  late final TextEditingController _headline;
  late final TextEditingController _pronouns;
  late final TextEditingController _location;
  late final TextEditingController _website;
  late ProfileAccent _accent;
  Uint8List? _newPhoto;
  bool _removePhoto = false;
  bool _picking = false;
  bool _saving = false;
  String? _error;
  String? _nameError;
  String? _handleError;
  String? _websiteError;

  bool get _busy => _picking || _saving;

  @override
  void initState() {
    super.initState();
    final state = AppScope.read(context);
    _name = TextEditingController(text: state.userName)
      ..addListener(() {
        if (_nameError != null) setState(() => _nameError = null);
      });
    _handle = TextEditingController(text: state.userHandle)
      ..addListener(() {
        if (_handleError != null) setState(() => _handleError = null);
      });
    _bio = TextEditingController(text: state.userBio);
    _headline = TextEditingController(text: state.userHeadline);
    _pronouns = TextEditingController(text: state.userPronouns);
    _location = TextEditingController(text: state.userLocation);
    _website = TextEditingController(text: state.userWebsite)
      ..addListener(() {
        if (_websiteError != null) setState(() => _websiteError = null);
      });
    _accent = state.userAccent;
  }

  @override
  void dispose() {
    _name.dispose();
    _handle.dispose();
    _bio.dispose();
    _headline.dispose();
    _pronouns.dispose();
    _location.dispose();
    _website.dispose();
    super.dispose();
  }

  String? _validateName() =>
      _name.text.trim().isEmpty ? 'Informe seu nome.' : null;

  /// Só confere quando a pessoa mudou o @; vazio, para quem já tinha, não vale.
  String? _validateHandle() {
    final handle = _handle.text;
    if (handle == AppScope.read(context).userHandle) return null;
    return RegExp(r'^(?=.*[a-z])[a-z0-9_]{3,20}$').hasMatch(handle)
        ? null
        : 'Use de 3 a 20 letras sem acento, números ou _, com pelo menos uma letra.';
  }

  String? _validateWebsite() {
    final v = _website.text.trim();
    if (v.isEmpty) return null;
    final uri = Uri.tryParse(v.contains('://') ? v : 'https://$v');
    final ok = uri != null &&
        (uri.scheme == 'http' || uri.scheme == 'https') &&
        uri.host.contains('.');
    return ok ? null : 'Informe um site válido.';
  }

  /// Sem foto, abre a galeria direto; com foto, oferece trocar ou remover.
  Future<void> _photoOptions(Uint8List? picture) async {
    if (picture == null) return _pickPhoto();
    final typed = _name.text.trim();
    final action = await showRSheet<_PhotoAction>(
      context,
      builder: (_) => _PhotoSheet(
        name: typed.isEmpty ? AppScope.read(context).userName : typed,
        photo: picture,
        color: _accent.color,
      ),
    );
    if (!mounted) return;
    switch (action) {
      case _PhotoAction.pick:
        await _pickPhoto();
      case _PhotoAction.remove:
        setState(() {
          _newPhoto = null;
          _removePhoto = true;
          _error = null;
        });
      case null:
        break;
    }
  }

  Future<void> _pickPhoto() async {
    setState(() {
      _picking = true;
      _error = null;
    });
    try {
      final file = await ImagePicker().pickImage(
        source: ImageSource.gallery,
        maxWidth: 512,
        maxHeight: 512,
        imageQuality: 75,
        requestFullMetadata: false,
      );
      if (file == null || !mounted) return;
      if (await file.length() > 256 * 1024) {
        throw const RepoException(
            'Escolha uma imagem JPG ou PNG de até 256 KB.');
      }
      final bytes = await file.readAsBytes();
      final jpeg = bytes.length >= 3 &&
          bytes[0] == 0xff &&
          bytes[1] == 0xd8 &&
          bytes[2] == 0xff;
      final png = bytes.length >= 8 &&
          bytes[0] == 0x89 &&
          bytes[1] == 0x50 &&
          bytes[2] == 0x4e &&
          bytes[3] == 0x47;
      if (!jpeg && !png) {
        throw const RepoException(
            'Escolha uma imagem JPG ou PNG de até 256 KB.');
      }
      if (!mounted) return;
      setState(() {
        _newPhoto = bytes;
        _removePhoto = false;
      });
    } on RepoException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } on Exception {
      if (mounted) setState(() => _error = 'Não foi possível abrir a galeria.');
    } finally {
      if (mounted) setState(() => _picking = false);
    }
  }

  Future<void> _save() async {
    final nameError = _validateName();
    final handleError = _validateHandle();
    final websiteError = _validateWebsite();
    if (nameError != null || handleError != null || websiteError != null) {
      setState(() {
        _nameError = nameError;
        _handleError = handleError;
        _websiteError = websiteError;
      });
      return;
    }
    FocusScope.of(context).unfocus();
    final state = AppScope.read(context);
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await state.updateProfile(
        name: _name.text.trim(),
        bio: _bio.text.trim(),
        avatar: _newPhoto,
        removeAvatar: _removePhoto,
        headline: _headline.text.trim(),
        pronouns: _pronouns.text.trim(),
        location: _location.text.trim(),
        website: _website.text.trim(),
        accent: _accent,
        handle: _handle.text == state.userHandle ? null : _handle.text,
      );
      if (!mounted) return;
      state.showToast(context.tr('Perfil atualizado.'));
      Navigator.of(context).pop();
    } on RepoException catch (e) {
      // 409: o @ já é de outra pessoa.
      if (mounted) {
        setState(() =>
            e.statusCode == 409 ? _handleError = e.message : _error = e.message);
      }
    } on Exception {
      if (mounted) setState(() => _error = 'Não foi possível salvar o perfil.');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final picture = _removePhoto ? null : (_newPhoto ?? state.userAvatar);
    return Scaffold(
      backgroundColor: RColors.bgBase,
      appBar: AppBar(
        backgroundColor: RColors.bgBase,
        surfaceTintColor: Colors.transparent,
        scrolledUnderElevation: 0,
        centerTitle: true,
        title: Text(context.tr('Editar perfil'), style: RText.headline),
      ),
      body: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 520),
          child: Column(
            children: [
              Expanded(
                child: ListView(
                  keyboardDismissBehavior:
                      ScrollViewKeyboardDismissBehavior.onDrag,
                  padding: const EdgeInsets.fromLTRB(
                      RSpace.screen, RSpace.s, RSpace.screen, RSpace.xl),
                  children: [
                    _PhotoHeader(
                      name: _name,
                      headline: _headline,
                      fallbackName: state.userName,
                      photo: picture,
                      accent: _accent,
                      picking: _picking,
                      onTap: _busy ? null : () => _photoOptions(picture),
                    ),
                    const SizedBox(height: RSpace.xl + RSpace.s),
                    const GroupLabel('PERFIL'),
                    _Field(
                      label: 'Nome',
                      error: _nameError,
                      child: RTextField(
                        controller: _name,
                        hint: 'Como você quer aparecer',
                        enabled: !_busy,
                        maxLines: 1,
                        maxLength: 80,
                        counterWhenLeft: 15,
                        hasError: _nameError != null,
                        textCapitalization: TextCapitalization.words,
                      ),
                    ),
                    const SizedBox(height: RSpace.l),
                    _Field(
                      label: 'Nome de usuário',
                      error: _handleError,
                      child: RTextField(
                        controller: _handle,
                        hint: 'seu_nome',
                        prefix: '@',
                        enabled: !_busy,
                        maxLines: 1,
                        maxLength: 20,
                        counterWhenLeft: 5,
                        hasError: _handleError != null,
                        textCapitalization: TextCapitalization.none,
                        autocorrect: false,
                        inputFormatters: [
                          TextInputFormatter.withFunction((_, now) =>
                              now.copyWith(text: now.text.toLowerCase())),
                          FilteringTextInputFormatter.allow(
                              RegExp('[a-z0-9_]')),
                        ],
                      ),
                    ),
                    const SizedBox(height: RSpace.l),
                    _Field(
                      label: 'Título',
                      child: RTextField(
                        controller: _headline,
                        hint: 'Ex.: Dev mobile, Jornalista',
                        enabled: !_busy,
                        maxLines: 1,
                        maxLength: 60,
                        counterWhenLeft: 12,
                      ),
                    ),
                    const SizedBox(height: RSpace.l),
                    _Field(
                      label: 'Sobre você',
                      child: RTextField(
                        controller: _bio,
                        hint:
                            'Conte em poucas palavras o que você faz ou acompanha.',
                        enabled: !_busy,
                        minLines: 3,
                        maxLines: 5,
                        maxLength: 160,
                        counterWhenLeft: 40,
                      ),
                    ),
                    const SizedBox(height: RSpace.xl + RSpace.s),
                    const GroupLabel('DETALHES'),
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          child: _Field(
                            label: 'Pronomes',
                            child: RTextField(
                              controller: _pronouns,
                              hint: 'ele/dele',
                              enabled: !_busy,
                              maxLines: 1,
                              maxLength: 30,
                              counterWhenLeft: 6,
                              textCapitalization: TextCapitalization.none,
                              autocorrect: false,
                            ),
                          ),
                        ),
                        const SizedBox(width: RSpace.m),
                        Expanded(
                          child: _Field(
                            label: 'Localização',
                            child: RTextField(
                              controller: _location,
                              hint: 'Cidade, estado',
                              enabled: !_busy,
                              maxLines: 1,
                              maxLength: 60,
                              counterWhenLeft: 12,
                              textCapitalization: TextCapitalization.words,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: RSpace.l),
                    _Field(
                      label: 'Site ou link',
                      error: _websiteError,
                      child: RTextField(
                        controller: _website,
                        hint: 'https://',
                        enabled: !_busy,
                        maxLines: 1,
                        maxLength: 120,
                        counterWhenLeft: 20,
                        hasError: _websiteError != null,
                        keyboardType: TextInputType.url,
                        textCapitalization: TextCapitalization.none,
                        autocorrect: false,
                      ),
                    ),
                    const SizedBox(height: RSpace.xl + RSpace.s),
                    const GroupLabel('COR DE DESTAQUE'),
                    _AccentPicker(
                      value: _accent,
                      onChanged: _busy
                          ? null
                          : (accent) => setState(() => _accent = accent),
                    ),
                  ],
                ),
              ),
              _SaveBar(
                error: _error,
                saving: _saving,
                onSave: _busy ? null : _save,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Foto

/// Foto grande com anel na cor de destaque, selo de câmera e prévia ao vivo
/// do nome e do título.
class _PhotoHeader extends StatelessWidget {
  const _PhotoHeader({
    required this.name,
    required this.headline,
    required this.fallbackName,
    required this.photo,
    required this.accent,
    required this.picking,
    required this.onTap,
  });

  static const _size = 112.0;

  final TextEditingController name;
  final TextEditingController headline;
  final String fallbackName;
  final Uint8List? photo;
  final ProfileAccent accent;
  final bool picking;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final action = photo == null ? 'Adicionar foto' : 'Trocar foto';
    final actionColor = onTap == null ? RColors.textTertiary : RColors.radar;
    return ListenableBuilder(
      listenable: Listenable.merge([name, headline]),
      builder: (context, _) {
        final typed = name.text.trim();
        final title = headline.text.trim();
        return Column(
          children: [
            // O toque na foto repete a ação "Trocar foto" logo abaixo, que é
            // o alvo para leitores de tela.
            ExcludeSemantics(
              child: Pressable(
                onTap: onTap,
                pressedScale: 0.96,
                child: Stack(
                  clipBehavior: Clip.none,
                  children: [
                    AnimatedContainer(
                      duration: const Duration(milliseconds: 220),
                      curve: Curves.easeOut,
                      padding: const EdgeInsets.all(RSpace.xs),
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        border: Border.all(color: accent.color, width: 2),
                      ),
                      child: Stack(
                        children: [
                          PersonAvatar(
                            name: typed.isEmpty ? fallbackName : typed,
                            size: _size,
                            photo: photo,
                            color: accent.color,
                          ),
                          if (picking)
                            Positioned.fill(
                              child: DecoratedBox(
                                decoration: BoxDecoration(
                                  shape: BoxShape.circle,
                                  color: RColors.bgBase.withValues(alpha: 0.6),
                                ),
                                child: const Center(
                                  child: SizedBox(
                                    width: 28,
                                    height: 28,
                                    child: CircularProgressIndicator(
                                        strokeWidth: 2.5,
                                        color: RColors.radar),
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                    Positioned(
                      right: 2,
                      bottom: 2,
                      child: Container(
                        width: 36,
                        height: 36,
                        decoration: BoxDecoration(
                          color: RColors.radar,
                          shape: BoxShape.circle,
                          border: Border.all(color: RColors.bgBase, width: 3),
                        ),
                        child: const Icon(Icons.photo_camera_rounded,
                            size: 17, color: RColors.onRadar),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: RSpace.l),
            Text(
              typed.isEmpty ? context.tr('Seu nome') : typed,
              textAlign: TextAlign.center,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: RText.title2.withColor(
                  typed.isEmpty ? RColors.textTertiary : RColors.textPrimary),
            ),
            if (title.isNotEmpty) ...[
              const SizedBox(height: 2),
              AnimatedDefaultTextStyle(
                duration: const Duration(milliseconds: 220),
                style: RText.subheadline.withColor(accent.color),
                child: Text(title,
                    textAlign: TextAlign.center,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis),
              ),
            ],
            const SizedBox(height: RSpace.xs),
            Pressable(
              onTap: onTap,
              semanticLabel: context.tr(action),
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: RSize.minTap),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: RSpace.m),
                  child: ExcludeSemantics(
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                            photo == null
                                ? Icons.add_a_photo_outlined
                                : Icons.photo_library_outlined,
                            size: 18,
                            color: actionColor),
                        const SizedBox(width: 6),
                        Text(context.tr(action),
                            style: RText.subheadlineEmph.withColor(actionColor)),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            Text(context.tr('JPG ou PNG de até 256 KB.'),
                style: RText.caption1.withColor(RColors.textTertiary)),
          ],
        );
      },
    );
  }
}

/// Opções da foto no padrão de sheet do app: trocar, remover ou cancelar.
class _PhotoSheet extends StatelessWidget {
  const _PhotoSheet({
    required this.name,
    required this.photo,
    required this.color,
  });

  final String name;
  final Uint8List photo;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        PersonAvatar(name: name, size: 72, photo: photo, color: color),
        const SizedBox(height: RSpace.l),
        Semantics(
          header: true,
          child: Text(context.tr('Foto do perfil'),
              style: RText.title3, textAlign: TextAlign.center),
        ),
        const SizedBox(height: RSpace.xs),
        Text(
          context.tr('A mudança vale quando você salvar.'),
          textAlign: TextAlign.center,
          style: RText.subheadline.withColor(RColors.textSecondary),
        ),
        const SizedBox(height: RSpace.xl),
        RButton(
          'Escolher outra foto',
          icon: Icons.photo_library_outlined,
          kind: RButtonKind.secondary,
          onPressed: () => Navigator.of(context).pop(_PhotoAction.pick),
        ),
        const SizedBox(height: RSpace.s),
        Pressable(
          onTap: () => Navigator.of(context).pop(_PhotoAction.remove),
          haptic: true,
          child: Container(
            height: RSize.button,
            width: double.infinity,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: RColors.tint(RColors.urgent, 0.18),
              borderRadius: BorderRadius.circular(RRadius.pill),
            ),
            child: Text(context.tr('Remover foto'),
                style: RText.headline.withColor(RColors.urgent)),
          ),
        ),
        const SizedBox(height: RSpace.s),
        RButton('Cancelar',
            kind: RButtonKind.text,
            onPressed: () => Navigator.of(context).pop()),
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// Campos

/// Rótulo acima do campo e, quando houver, o erro logo abaixo. O rótulo e o
/// erro são lidos junto com o campo pelo leitor de tela.
class _Field extends StatelessWidget {
  const _Field({required this.label, required this.child, this.error});

  final String label;
  final Widget child;
  final String? error;

  @override
  Widget build(BuildContext context) {
    final error = this.error;
    return MergeSemantics(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.only(left: 2, bottom: 6),
            child: Text(context.tr(label),
                style: RText.footnoteEmph.withColor(RColors.textSecondary)),
          ),
          child,
          AnimatedSize(
            duration: const Duration(milliseconds: 180),
            curve: Curves.easeOut,
            alignment: Alignment.topLeft,
            child: error == null
                ? const SizedBox(width: double.infinity)
                : Semantics(
                    liveRegion: true,
                    child: Padding(
                      padding: const EdgeInsets.only(left: 2, top: 6),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Padding(
                            padding: EdgeInsets.only(top: 1),
                            child: Icon(Icons.error_outline_rounded,
                                size: 14, color: RColors.urgent),
                          ),
                          const SizedBox(width: RSpace.xs),
                          Expanded(
                            child: Text(context.tr(error),
                                style:
                                    RText.caption1.withColor(RColors.urgent)),
                          ),
                        ],
                      ),
                    ),
                  ),
          ),
        ],
      ),
    );
  }
}

/// Bolinhas de cor de destaque, com alvo de toque de 44.
class _AccentPicker extends StatelessWidget {
  const _AccentPicker({required this.value, required this.onChanged});

  final ProfileAccent value;
  final ValueChanged<ProfileAccent>? onChanged;

  static const slot = RSize.minTap;

  @override
  Widget build(BuildContext context) {
    final count = ProfileAccent.values.length;
    return LayoutBuilder(
      builder: (context, box) {
        final gap = ((box.maxWidth - count * slot) / (count - 1))
            .clamp(RSpace.xs, RSpace.l)
            .toDouble();
        return Wrap(
          spacing: gap,
          runSpacing: RSpace.s,
          children: [
            for (final accent in ProfileAccent.values)
              _Swatch(
                accent: accent,
                selected: accent == value,
                onTap: onChanged == null ? null : () => onChanged!(accent),
              ),
          ],
        );
      },
    );
  }
}

class _Swatch extends StatelessWidget {
  const _Swatch({
    required this.accent,
    required this.selected,
    required this.onTap,
  });

  final ProfileAccent accent;
  final bool selected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return Pressable(
      onTap: onTap,
      haptic: true,
      pressedScale: 0.9,
      selected: selected,
      semanticLabel: context.tr(accent.label),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        curve: Curves.easeOut,
        width: _AccentPicker.slot,
        height: _AccentPicker.slot,
        padding: const EdgeInsets.all(RSpace.xs),
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          border: Border.all(
              color: selected ? accent.color : RColors.tint(accent.color, 0),
              width: 2),
        ),
        child: DecoratedBox(
          decoration:
              BoxDecoration(color: accent.color, shape: BoxShape.circle),
          child: AnimatedOpacity(
            duration: const Duration(milliseconds: 180),
            opacity: selected ? 1 : 0,
            child: Icon(Icons.check_rounded, size: 18, color: accent.onColor),
          ),
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Rodapé

/// Rodapé fixo: o erro (quando houver) logo acima do botão de salvar.
class _SaveBar extends StatelessWidget {
  const _SaveBar({
    required this.error,
    required this.saving,
    required this.onSave,
  });

  final String? error;
  final bool saving;
  final VoidCallback? onSave;

  @override
  Widget build(BuildContext context) {
    final error = this.error;
    return DecoratedBox(
      decoration: const BoxDecoration(
        color: RColors.bgBase,
        border: Border(top: BorderSide(color: RColors.separator, width: 0.5)),
      ),
      child: SafeArea(
        top: false,
        minimum: const EdgeInsets.only(bottom: RSpace.m),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(
              RSpace.screen, RSpace.m, RSpace.screen, 0),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              AnimatedSize(
                duration: const Duration(milliseconds: 200),
                curve: Curves.easeOut,
                child: error == null
                    ? const SizedBox(width: double.infinity)
                    : Padding(
                        padding: const EdgeInsets.only(bottom: RSpace.m),
                        child: _ErrorBanner(message: error),
                      ),
              ),
              _SaveButton(saving: saving, onPressed: onSave),
            ],
          ),
        ),
      ),
    );
  }
}

class _ErrorBanner extends StatelessWidget {
  const _ErrorBanner({required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      liveRegion: true,
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(
            horizontal: RSpace.m + 2, vertical: RSpace.m),
        decoration: BoxDecoration(
          color: RColors.tint(RColors.urgent, 0.14),
          borderRadius: BorderRadius.circular(RRadius.field),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Icon(Icons.error_outline_rounded,
                size: 18, color: RColors.urgent),
            const SizedBox(width: RSpace.s),
            Expanded(
              child: Text(context.tr(message),
                  style: RText.footnote.withColor(RColors.textPrimary)),
            ),
          ],
        ),
      ),
    );
  }
}

/// Botão primário de salvar; enquanto salva, mostra o progresso sem apagar.
class _SaveButton extends StatelessWidget {
  const _SaveButton({required this.saving, required this.onPressed});

  final bool saving;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final label = context.tr(saving ? 'Salvando…' : 'Salvar');
    return AnimatedOpacity(
      duration: const Duration(milliseconds: 180),
      opacity: onPressed == null && !saving ? 0.4 : 1,
      child: Pressable(
        onTap: onPressed,
        haptic: true,
        semanticLabel: label,
        child: Container(
          height: RSize.button,
          width: double.infinity,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: RColors.radar,
            borderRadius: BorderRadius.circular(RRadius.pill),
          ),
          child: ExcludeSemantics(
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (saving) ...[
                  const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(
                        strokeWidth: 2.2, color: RColors.onRadar),
                  ),
                  const SizedBox(width: RSpace.s + 2),
                ],
                Text(label, style: RText.headline.withColor(RColors.onRadar)),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
