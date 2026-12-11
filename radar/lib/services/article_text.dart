import 'dart:convert';

import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html;
import 'package:http/http.dart' as http;

/// Modo leitura: baixa a página da matéria no próprio aparelho e extrai só os
/// parágrafos do texto, como o leitor do Safari. Nada é guardado no servidor do
/// app; o texto vem do veículo no momento da leitura.
class ArticleText {
  ArticleText({http.Client? client}) : _client = client ?? http.Client();

  /// Trocável nos testes (sem rede).
  static ArticleText instance = ArticleText();

  final http.Client _client;
  final _cache = <String, List<String>>{};

  /// Guarda o texto extraído por outro caminho (WebView) para a próxima vez.
  void remember(Uri url, List<String> paragraphs) =>
      _cache[url.toString()] = paragraphs;

  /// Parágrafos da matéria em [url]; lista vazia quando a página não tem um
  /// texto reconhecível (aí o app abre a página do veículo).
  Future<List<String>> fetch(Uri url) async {
    final key = url.toString();
    final cached = _cache[key];
    if (cached != null) return cached;
    final response = await _client.get(url, headers: const {
      'Accept': 'text/html',
      'User-Agent':
          'Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Mobile/15E148',
    }).timeout(const Duration(seconds: 20));
    if (response.statusCode != 200) return const [];
    final paragraphs = extract(_decode(response));
    if (paragraphs.isNotEmpty) _cache[key] = paragraphs;
    return paragraphs;
  }

  static String _decode(http.Response response) {
    final type = response.headers['content-type'] ?? '';
    final charset =
        RegExp(r'charset=([\w-]+)', caseSensitive: false).firstMatch(type);
    final encoding =
        charset == null ? null : Encoding.getByName(charset.group(1));
    if (encoding != null && encoding != utf8) {
      return encoding.decode(response.bodyBytes);
    }
    return utf8.decode(response.bodyBytes, allowMalformed: true);
  }

  /// Mesma limpeza de [extract], para rodar dentro da WebView (páginas que
  /// bloqueiam pedidos fora de um navegador). Devolve um JSON com os parágrafos.
  static String extractScript() => '''
(function () {
  var noise = 'script,style,noscript,svg,figure,figcaption,aside,nav,header,footer,form,button,iframe';
  var doc = document.cloneNode(true);
  doc.querySelectorAll(noise).forEach(function (n) { n.remove(); });
  function size(el) {
    var t = 0; el.querySelectorAll('p').forEach(function (p) { t += p.textContent.trim().length; });
    return t;
  }
  var root = null, best = 0;
  doc.querySelectorAll('article').forEach(function (a) { var n = size(a); if (n > best) { best = n; root = a; } });
  if (best < 600) root = doc.body;
  var re = new RegExp(${jsonEncode(_boilerplate.pattern)}, 'i');
  var out = [], seen = {}, total = 0, count = 0;
  if (root) root.querySelectorAll('p, h2, h3').forEach(function (el) {
    var t = el.textContent.replace(/\\s+/g, ' ').trim().replace(/\\s+([,.;:!?])/g, '\$1');
    if (total > 60000 || seen[t] || re.test(t)) return;
    if (el.tagName !== 'P') {
      // Intertítulo: só entre parágrafos, nunca dois seguidos.
      if (t.length < 4 || t.length > 120 || !count) return;
      if (out.length && out[out.length - 1].h) out.pop();
      seen[t] = true; out.push({t: t, h: true}); return;
    }
    if (t.length < 60) return;
    seen[t] = true; out.push({t: t, h: false}); total += t.length; count++;
  });
  while (out.length && out[out.length - 1].h) out.pop();
  var text = out.map(function (o) { return o.h ? ${jsonEncode(headingMark)} + o.t : o.t; });
  return JSON.stringify(count >= 3 && total >= 600 ? text : []);
})();
''';

  static final _boilerplate = RegExp(
    r'^(\W*\s*)?(leia (também|mais)|veja (também|mais)|siga o|siga a|siga as|'
    r'assine|inscreva-se|receba as|clique aqui|compartilhe|publicidade|'
    r'newsletter|participe do canal|fique por dentro|para saber tudo|'
    r'análises, entrevistas e as notícias)|todos os direitos reservados|'
    r'utilizamos cookies|'
    r'usamos cookies|[—–-]\s*(foto|imagem|reprodução)\s*:',
    caseSensitive: false,
  );

  static const _noise =
      'script, style, noscript, svg, figure, figcaption, aside, nav, header, '
      'footer, form, button, iframe';

  /// Parágrafos do texto principal: os `<p>` dentro de `<article>` (ou da
  /// página toda), sem legendas, menus e chamadas de "leia também".
  static List<String> extract(String source) {
    final document = html.parse(source);
    for (final node in document.querySelectorAll(_noise)) {
      node.remove();
    }
    final dom.Element? root = _bestArticle(document) ?? document.body;
    if (root == null) return const [];
    final blocks = <(String, bool)>[];
    final seen = <String>{};
    var length = 0;
    var count = 0;
    for (final el in root.querySelectorAll('p, h2, h3')) {
      if (length > 60000) break;
      final text = tidy(el.text);
      if (!seen.add(text) || _boilerplate.hasMatch(text)) continue;
      if (el.localName != 'p') {
        // Intertítulo: só entre parágrafos, nunca dois seguidos.
        if (text.length < 4 || text.length > 120 || count == 0) continue;
        if (blocks.isNotEmpty && blocks.last.$2) blocks.removeLast();
        blocks.add((text, true));
        continue;
      }
      if (text.length < 60) continue;
      blocks.add((text, false));
      length += text.length;
      count++;
    }
    while (blocks.isNotEmpty && blocks.last.$2) {
      blocks.removeLast();
    }
    // Menos que isso costuma ser só a chamada da matéria, não o texto.
    if (count < 3 || length < 600) return const [];
    return [
      for (final (text, heading) in blocks) heading ? '$headingMark$text' : text
    ];
  }

  /// Marca no início de um item que é intertítulo, não parágrafo. O leitor
  /// mostra como título; o texto para a IA e o áudio usa [plain].
  static const headingMark = '## ';

  static bool isHeading(String block) => block.startsWith(headingMark);

  /// O bloco sem a marca de intertítulo.
  static String plain(String block) =>
      isHeading(block) ? block.substring(headingMark.length) : block;

  /// Espaços normalizados (o \s do Dart cobre o &nbsp;) e sem espaço antes
  /// da pontuação, defeito comum no HTML dos veículos.
  static String tidy(String text) => text
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim()
      .replaceAllMapped(RegExp(r'\s+([,.;:!?])'), (m) => m[1]!);

  /// O `<article>` com mais texto em parágrafos (páginas trazem vários, como
  /// os cards de "leia também").
  static dom.Element? _bestArticle(dom.Document document) {
    dom.Element? best;
    var bestLength = 0;
    for (final article in document.querySelectorAll('article')) {
      final length = article
          .querySelectorAll('p')
          .fold<int>(0, (sum, p) => sum + p.text.trim().length);
      if (length > bestLength) {
        best = article;
        bestLength = length;
      }
    }
    return bestLength >= 600 ? best : null;
  }
}
