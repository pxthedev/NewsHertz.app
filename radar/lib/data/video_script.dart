import 'json.dart';

/// Formato do vídeo pedido ao Bip.
enum ScriptFormat {
  short('short', 'Vídeo curto', 'Para Reels, TikTok e Shorts, com até 1 minuto.'),
  long('long', 'Vídeo longo', 'Para o YouTube, com 3 a 5 minutos.');

  const ScriptFormat(this.code, this.label, this.description);
  final String code;
  final String label;
  final String description;

  static ScriptFormat fromCode(String? code) => code == long.code ? long : short;
}

/// Jeito de falar do roteiro.
enum ScriptTone {
  casual('descontraido', 'Descontraído'),
  news('informativo', 'Informativo'),
  analysis('analitico', 'Analítico');

  const ScriptTone(this.code, this.label);
  final String code;
  final String label;
}

/// Um bloco do vídeo: o que falar, o que mostrar e por quanto tempo.
class ScriptSection {
  const ScriptSection(
      {required this.heading,
      required this.narration,
      required this.visual,
      required this.seconds});
  final String heading;
  final String narration;
  final String visual;
  final int seconds;

  factory ScriptSection.fromJson(Json j) => ScriptSection(
        heading: j.strOrNull('heading') ?? '',
        narration: j.str('narration'),
        visual: j.strOrNull('visual') ?? '',
        seconds: j.integer('seconds', fallback: 10),
      );

  Json toJson() => {
        'heading': heading,
        'narration': narration,
        'visual': visual,
        'seconds': seconds,
      };
}

/// Roteiro de vídeo escrito pelo Bip (plano Pro). Fica guardado só no aparelho.
class VideoScript {
  const VideoScript(
      {required this.format,
      required this.title,
      required this.hook,
      required this.sections,
      required this.callToAction,
      required this.caption,
      required this.hashtags,
      required this.durationSeconds,
      required this.articles,
      required this.createdAt});

  /// Segundos que o servidor reserva para o gancho antes do primeiro bloco.
  static const hookSeconds = 3;

  final ScriptFormat format;
  final String title;
  final String hook;
  final List<ScriptSection> sections;
  final String callToAction;
  final String caption;
  final List<String> hashtags;
  final int durationSeconds;

  /// Matérias usadas; só o id e o título ficam guardados.
  final List<({String id, String title})> articles;
  final DateTime createdAt;

  factory VideoScript.fromJson(Json j) => VideoScript(
        format: ScriptFormat.fromCode(j.strOrNull('format')),
        title: j.strOrNull('title') ?? '',
        hook: j.str('hook'),
        sections: j.objects('sections').map(ScriptSection.fromJson).toList(),
        callToAction: j.strOrNull('callToAction') ?? '',
        caption: j.strOrNull('caption') ?? '',
        hashtags: j.list('hashtags').whereType<String>().toList(),
        durationSeconds: j.integer('durationSeconds', fallback: 0),
        articles: [
          for (final a in j.objects('articles'))
            (id: a.str('id'), title: a.str('title')),
        ],
        createdAt:
            j['createdAt'] == null ? DateTime.now() : j.date('createdAt'),
      );

  Json toJson() => {
        'format': format.code,
        'title': title,
        'hook': hook,
        'sections': [for (final s in sections) s.toJson()],
        'callToAction': callToAction,
        'caption': caption,
        'hashtags': hashtags,
        'durationSeconds': durationSeconds,
        'articles': [
          for (final a in articles) {'id': a.id, 'title': a.title},
        ],
        'createdAt': createdAt.toUtc().toIso8601String(),
      };

  /// Início e fim de cada bloco no vídeo, em segundos.
  List<({int start, int end})> get times {
    var at = hookSeconds;
    return [
      for (final s in sections) (start: at, end: at += s.seconds),
    ];
  }

  /// Legenda do post com as hashtags.
  String get post => [
        if (caption.isNotEmpty) caption,
        if (hashtags.isNotEmpty) hashtags.map((h) => '#$h').join(' '),
      ].join('\n\n');

  static String clock(int seconds) =>
      '${seconds ~/ 60}:${(seconds % 60).toString().padLeft(2, '0')}';
}
