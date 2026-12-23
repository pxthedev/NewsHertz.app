import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../data/video_script.dart';
import '../l10n/app_copy.dart';
import '../routes.dart';
import '../services/platform_services.dart';
import '../state/app_state.dart';
import '../theme/tokens.dart';
import '../widgets/primitives.dart';

/// Um roteiro pronto: fala, imagens sugeridas e tempo de cada bloco, para ler gravando.
class ScriptScreen extends StatelessWidget {
  const ScriptScreen({super.key, required this.script});
  final VideoScript script;

  /// O roteiro inteiro em texto, para colar em outro app.
  static String plain(BuildContext context, VideoScript s) {
    final times = s.times;
    return [
      if (s.title.isNotEmpty) s.title,
      '${context.tr('Gancho')} (0:00)\n${s.hook}',
      for (final (i, section) in s.sections.indexed)
        [
          '${section.heading.isEmpty ? '${i + 1}' : section.heading} '
              '(${_range(times[i])})',
          section.narration,
          if (section.visual.isNotEmpty)
            '${context.tr('Imagens')}: ${section.visual}',
        ].join('\n'),
      if (s.callToAction.isNotEmpty)
        '${context.tr('Chamada final')}\n${s.callToAction}',
      if (s.post.isNotEmpty) '${context.tr('Legenda do post')}\n${s.post}',
    ].join('\n\n');
  }

  static String _range(({int start, int end}) t) =>
      '${VideoScript.clock(t.start)} – ${VideoScript.clock(t.end)}';

  Future<void> _copy(BuildContext context, String text, String done) async {
    final state = AppScope.read(context);
    await Clipboard.setData(ClipboardData(text: text));
    state.showToast(done);
  }

  @override
  Widget build(BuildContext context) {
    final s = script;
    final times = s.times;
    final last = times.isEmpty ? VideoScript.hookSeconds : times.last.end;
    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 720),
            child: Column(children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(18, 4, 18, 0),
                child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      CircleButton(
                          icon: Icons.chevron_left,
                          label: 'Voltar',
                          onTap: () => Navigator.of(context).pop()),
                      CircleButton(
                          icon: Icons.delete_outline,
                          label: context.tr('Excluir roteiro'),
                          onTap: () {
                            AppScope.read(context).deleteScript(s);
                            Navigator.of(context).pop();
                          }),
                    ]),
              ),
              Expanded(
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(20, 8, 20, 32),
                  children: [
                    if (s.title.isNotEmpty)
                      Semantics(
                          header: true,
                          child: Text(s.title, style: RText.title1)),
                    const SizedBox(height: 6),
                    Text(
                        '${context.tr(s.format.label)} · ${VideoScript.clock(s.durationSeconds)}',
                        style: RText.subheadline
                            .withColor(RColors.textSecondary)),
                    const SizedBox(height: 24),
                    _Block(
                        time: VideoScript.clock(0),
                        heading: context.tr('Gancho'),
                        narration: s.hook),
                    for (final (i, section) in s.sections.indexed)
                      _Block(
                          time: VideoScript.clock(times[i].start),
                          heading: section.heading,
                          narration: section.narration,
                          visual: section.visual),
                    if (s.callToAction.isNotEmpty)
                      _Block(
                          time: VideoScript.clock(last),
                          heading: context.tr('Chamada final'),
                          narration: s.callToAction),
                    if (s.post.isNotEmpty) ...[
                      const SizedBox(height: 4),
                      RCard(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Row(children: [
                              Expanded(
                                  child: Text(context.tr('Legenda do post'),
                                      style: RText.headline)),
                              Pressable(
                                onTap: () => _copy(
                                    context, s.post, 'Legenda copiada.'),
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                      vertical: 11, horizontal: 4),
                                  child: Text(context.tr('Copiar'),
                                      style: RText.subheadlineEmph
                                          .withColor(RColors.radar)),
                                ),
                              ),
                            ]),
                            if (s.caption.isNotEmpty)
                              SelectableText(s.caption, style: RText.callout),
                            if (s.hashtags.isNotEmpty) ...[
                              const SizedBox(height: 10),
                              Text(s.hashtags.map((h) => '#$h').join(' '),
                                  style: RText.subheadline
                                      .withColor(RColors.textSecondary)),
                            ],
                          ],
                        ),
                      ),
                    ],
                    if (s.articles.isNotEmpty) ...[
                      const SizedBox(height: 28),
                      Text(context.tr('Baseado em'), style: RText.headline),
                      for (final a in s.articles)
                        Pressable(
                          pressedScale: 0.99,
                          onTap: () => Routes.openArticle(a.id),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(vertical: 13),
                            child: Row(children: [
                              Expanded(
                                  child: Text(a.title,
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                      style: RText.subheadline)),
                              const SizedBox(width: 12),
                              const Icon(Icons.chevron_right,
                                  color: RColors.textTertiary),
                            ]),
                          ),
                        ),
                    ],
                    const SizedBox(height: 16),
                    Text(
                        context.tr(
                            'Escrito por inteligência artificial. Confira os fatos nas matérias antes de publicar.'),
                        style:
                            RText.footnote.withColor(RColors.textSecondary)),
                  ],
                ),
              ),
              Container(
                padding: EdgeInsets.fromLTRB(
                    20, 12, 20, 12 + MediaQuery.paddingOf(context).bottom),
                decoration: const BoxDecoration(
                  color: RColors.bgBase,
                  border: Border(
                      top: BorderSide(color: RColors.separator, width: 0.5)),
                ),
                child: Row(children: [
                  Expanded(
                    child: RButton('Copiar roteiro',
                        onPressed: () => _copy(
                            context, plain(context, s), 'Roteiro copiado.')),
                  ),
                  const SizedBox(width: 10),
                  CircleButton(
                      icon: Icons.ios_share,
                      label: context.tr('Compartilhar'),
                      size: 44,
                      onTap: () => PlatformServices.instance
                          .shareText(plain(context, s))),
                ]),
              ),
            ]),
          ),
        ),
      ),
    );
  }
}

/// Um trecho do vídeo: o tempo à esquerda, a fala em destaque e a sugestão de imagem.
class _Block extends StatelessWidget {
  const _Block(
      {required this.time,
      required this.heading,
      required this.narration,
      this.visual = ''});
  final String time;
  final String heading;
  final String narration;
  final String visual;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 26),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              width: 46,
              child: Padding(
                padding: const EdgeInsets.only(top: 1),
                child: Text(time,
                    style: RText.footnoteEmph
                        .withColor(RColors.radar)
                        .copyWith(fontFeatures: const [
                      FontFeature.tabularFigures()
                    ])),
              ),
            ),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (heading.isNotEmpty) ...[
                    Text(heading,
                        style: RText.footnoteEmph
                            .withColor(RColors.textSecondary)),
                    const SizedBox(height: 5),
                  ],
                  SelectableText(narration,
                      style: RText.body.copyWith(height: 1.45)),
                  if (visual.isNotEmpty) ...[
                    const SizedBox(height: 10),
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Icon(Icons.videocam_outlined,
                            size: 18,
                            color: RColors.textSecondary,
                            semanticLabel: context.tr('Imagens')),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(visual,
                              style: RText.footnote
                                  .withColor(RColors.textSecondary)),
                        ),
                      ],
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      );
}
