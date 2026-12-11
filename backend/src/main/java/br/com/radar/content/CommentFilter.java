package br.com.radar.content;

import java.text.Normalizer;
import java.util.*;
import java.util.regex.Pattern;

/**
 * Filtro de termos proibidos nos comentários: palavrões graves, insultos discriminatórios e
 * discurso de ódio, em português e inglês.
 *
 * <p>O texto é normalizado antes da comparação: minúsculas, sem acentos, leetspeak comum trocado
 * pela letra (0→o, 1→i, 3→e, 4→a, 5→s, 7→t, @→a, $→s), letras repetidas reduzidas ("caralhooo" →
 * "caralho", "fuuuck" → "fuck") e letras soltas em sequência juntadas ("p u t a", "p.u.t.a"). A
 * busca é por palavra inteira ou sequência de palavras, então "computador" não casa com "puta". O
 * plural com "s" casa com o termo no singular.
 *
 * <p>Termos com letra dobrada ("porra", "nigger") só casam com até duas letras iguais seguidas,
 * para "Níger" (o país) não virar ofensa.
 */
public final class CommentFilter {
  private CommentFilter() {}

  private static final Pattern MARKS = Pattern.compile("\\p{M}+");
  private static final Pattern NOT_WORD = Pattern.compile("[^a-z0-9]+");

  /** Termo normalizado com espaços nas bordas; [doubled] = tem letra dobrada. */
  private record Term(String padded, boolean doubled) {}

  private static final List<Term> TERMS =
      List.of(
              // Português: palavrões graves
              "caralho",
              "porra",
              "puta",
              "putaria",
              "filho da puta",
              "filha da puta",
              "filhodaputa",
              "fdp",
              "pqp",
              "vsf",
              "tnc",
              "krl",
              "foder",
              "fodase",
              "foda se",
              "fodido",
              "fodida",
              "arrombado",
              "arrombada",
              "cu",
              "cuzao",
              "cuzona",
              "buceta",
              "boceta",
              "xoxota",
              "xereca",
              "piroca",
              "punheta",
              "punheteiro",
              "vadia",
              "vagabunda",
              // Português: insultos discriminatórios e ódio
              "viado",
              "viadinho",
              "bicha",
              "bichona",
              "boiola",
              "baitola",
              "sapatao",
              "traveco",
              "crioulo",
              "macaco imundo",
              "negro imundo",
              "preto imundo",
              "judeu imundo",
              "macumbeiro",
              "retardado",
              "retardada",
              "mongoloide",
              "morte aos gays",
              "morte aos judeus",
              // Inglês: palavrões graves
              "fuck",
              "fucking",
              "fucker",
              "fucked",
              "motherfucker",
              "fck",
              "fuk",
              "cunt",
              "bitch",
              "whore",
              "slut",
              "asshole",
              "cocksucker",
              "pussy",
              "wanker",
              "twat",
              // Inglês: insultos discriminatórios e ódio
              "nigger",
              "nigga",
              "faggot",
              "fag",
              "retard",
              "retarded",
              "kike",
              "spic",
              "chink",
              "gook",
              "wetback",
              "beaner",
              "raghead",
              "towelhead",
              "paki",
              "tranny",
              "dyke",
              "kill yourself",
              "kys",
              "heil hitler",
              "sieg heil",
              "white power",
              "gas the jews",
              "1488")
          .stream()
          .map(CommentFilter::normalize)
          .distinct()
          .map(t -> new Term(" " + t + " ", !limitRuns(t, 1).equals(t)))
          .toList();

  /** true se o comentário não tem termos proibidos. */
  public static boolean allows(String text) {
    return blockedTerm(text).isEmpty();
  }

  /** O primeiro termo proibido encontrado (normalizado), se houver. */
  public static Optional<String> blockedTerm(String text) {
    if (text == null || text.isBlank()) return Optional.empty();
    String base = normalize(text);
    for (String words : List.of(base, joinLoneLetters(base))) {
      String doubled = limitRuns(words, 2), single = limitRuns(words, 1);
      var forDoubled = List.of(pad(doubled), pad(singular(doubled)));
      var forSingle = List.of(pad(single), pad(singular(single)));
      for (Term term : TERMS)
        for (String form : term.doubled() ? forDoubled : forSingle)
          if (form.contains(term.padded())) return Optional.of(term.padded().strip());
    }
    return Optional.empty();
  }

  /** Minúsculas, sem acentos, leetspeak trocado; só letras e números separados por um espaço. */
  static String normalize(String text) {
    String plain =
        MARKS
            .matcher(Normalizer.normalize(text, Normalizer.Form.NFD))
            .replaceAll("")
            .toLowerCase(Locale.ROOT);
    var out = new StringBuilder(plain.length());
    for (int i = 0; i < plain.length(); i++)
      out.append(
          switch (plain.charAt(i)) {
            case '0' -> 'o';
            case '1' -> 'i';
            case '3' -> 'e';
            case '4', '@' -> 'a';
            case '5', '$' -> 's';
            case '7' -> 't';
            case 'ß' -> 's';
            default -> plain.charAt(i);
          });
    return NOT_WORD.matcher(out).replaceAll(" ").strip();
  }

  /** Reduz sequências da mesma letra a no máximo [max] ("fuuuck" → "fuck" com max = 1). */
  private static String limitRuns(String words, int max) {
    var out = new StringBuilder(words.length());
    int run = 0;
    for (int i = 0; i < words.length(); i++) {
      run = i > 0 && words.charAt(i) == words.charAt(i - 1) ? run + 1 : 1;
      if (run <= max) out.append(words.charAt(i));
    }
    return out.toString();
  }

  /** Junta sequências de 3 ou mais letras soltas: "p u t a" → "puta". */
  private static String joinLoneLetters(String words) {
    var out = new ArrayList<String>();
    var run = new ArrayList<String>();
    for (String token : words.split(" ")) {
      if (token.length() == 1) {
        run.add(token);
        continue;
      }
      flush(out, run);
      out.add(token);
    }
    flush(out, run);
    return String.join(" ", out);
  }

  private static void flush(List<String> out, List<String> run) {
    if (run.size() >= 3) out.add(String.join("", run));
    else out.addAll(run);
    run.clear();
  }

  /** Tira o "s" final das palavras, para o plural casar com o termo no singular. */
  private static String singular(String words) {
    var out = new ArrayList<String>();
    for (String token : words.split(" "))
      out.add(
          token.length() > 3 && token.endsWith("s")
              ? token.substring(0, token.length() - 1)
              : token);
    return String.join(" ", out);
  }

  private static String pad(String words) {
    return " " + words + " ";
  }
}
