import '../widgets/bip.dart' show BipMood;
import 'json.dart';
import 'models.dart';

/// Uma pergunta e a resposta do Bip. Textos dos atalhos ficam em português e
/// são traduzidos na hora de mostrar; o que a pessoa escreve e o que o Gemini
/// responde aparecem como vieram.
class BipExchange {
  BipExchange(this.question, {this.fromAsk = false});
  final String question;
  final bool fromAsk;
  BipMood mood = BipMood.thinking;
  String text = '';
  bool translate = true;
  Map<String, Object?> values = const {};
  List<Article> articles = const [];
  List<String> tips = const [];
  bool pending = true;
  bool failed = false;

  /// Ainda não apareceu na tela: entra com animação uma única vez.
  bool fresh = true;

  bool get done => !pending && !failed;

  void answer(BipMood mood, String text,
      {Map<String, Object?> values = const {},
      List<Article> articles = const [],
      List<String> tips = const [],
      bool translate = true}) {
    this.mood = mood;
    this.text = text;
    this.values = values;
    this.articles = articles;
    this.tips = tips;
    this.translate = translate;
    pending = false;
  }

  Json toJson() => {
        'question': question,
        'fromAsk': fromAsk,
        'mood': mood.name,
        'text': text,
        'translate': translate,
        'values': values,
        'tips': tips,
        // Sem o corpo: a matéria é buscada de novo quando a pessoa abre.
        'articles': [for (final a in articles) a.toJson()..['body'] = ''],
      };

  factory BipExchange.fromJson(Json j) =>
      BipExchange(j.str('question'), fromAsk: j.boolean('fromAsk'))
        ..fresh = false
        ..answer(
          BipMood.values.asNameMap()[j.strOrNull('mood')] ?? BipMood.neutral,
          j.str('text'),
          values: (j['values'] as Map?)?.cast<String, Object?>() ?? const {},
          articles: j.objects('articles').map(Article.fromJson).toList(),
          tips: j.list('tips').cast<String>(),
          translate: j.boolean('translate'),
        );
}

/// Conversa com o Bip, da aba dele ou sobre uma matéria. Fica guardada só no
/// aparelho.
class BipConversation {
  BipConversation(
      {String? id,
      DateTime? updatedAt,
      this.articleId,
      this.articleTitle,
      List<BipExchange>? exchanges})
      : id = id ?? '${DateTime.now().microsecondsSinceEpoch}',
        updatedAt = updatedAt ?? DateTime.now(),
        exchanges = exchanges ?? [];

  /// Trocas guardadas por conversa (as mais recentes).
  static const maxExchanges = 40;

  final String id;
  DateTime updatedAt;
  final String? articleId;
  final String? articleTitle;
  final List<BipExchange> exchanges;

  bool get hasAnswer => exchanges.any((e) => e.done);
  bool get waiting => exchanges.isNotEmpty && exchanges.last.pending;

  Json toJson() {
    final done = exchanges.where((e) => e.done).toList();
    return {
      'id': id,
      'updatedAt': updatedAt.toUtc().toIso8601String(),
      'articleId': articleId,
      'articleTitle': articleTitle,
      'exchanges': [
        for (final e in done.skip(
            done.length > maxExchanges ? done.length - maxExchanges : 0))
          e.toJson()
      ],
    };
  }

  factory BipConversation.fromJson(Json j) => BipConversation(
        id: j.str('id'),
        updatedAt: j.date('updatedAt'),
        articleId: j.strOrNull('articleId'),
        articleTitle: j.strOrNull('articleTitle'),
        exchanges: j.objects('exchanges').map(BipExchange.fromJson).toList(),
      );
}
