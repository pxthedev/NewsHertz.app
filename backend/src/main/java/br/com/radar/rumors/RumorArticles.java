package br.com.radar.rumors;

import br.com.radar.common.ApiException;
import br.com.radar.content.ArticleTextTranslation;
import br.com.radar.content.ArticleTranslation;
import br.com.radar.content.ContentModels.Article;
import br.com.radar.content.ContentModels.Original;
import br.com.radar.content.ContentModels.Source;
import br.com.radar.content.ContentRepository;
import java.time.Instant;
import java.util.List;
import java.util.regex.Pattern;
import org.springframework.stereotype.Component;

/**
 * Coloca cada rumor no feed como uma matéria comum, marcada como possível furo. Quando uma matéria
 * de veículo confirma o rumor depois, a mesma matéria passa a ser um furo: "Primeiro no Brasil",
 * com quantos minutos o post saiu antes.
 */
@Component
public class RumorArticles {
  private static final Pattern URL = Pattern.compile("https?://\\S+");
  private static final Pattern SPACES = Pattern.compile("\\s+");

  private final ContentRepository articles;
  private final ArticleTextTranslation translation;

  public RumorArticles(ContentRepository articles, ArticleTextTranslation translation) {
    this.articles = articles;
    this.translation = translation;
  }

  /** True para a matéria criada a partir de um post (não serve para confirmar outro rumor). */
  public static boolean fromRumor(Article article) {
    return article.possibleScoop() != null || article.id().matches(RumorRepository.ID);
  }

  public void publish(
      String id,
      String text,
      String url,
      String username,
      String authorImage,
      String category,
      Instant postedAt,
      String coverUrl,
      String photoSection) {
    String clean = SPACES.matcher(URL.matcher(text).replaceAll(" ")).replaceAll(" ").strip();
    if (clean.isEmpty()) clean = text.strip();
    String shown = portuguese(clean);
    String source = "@" + username + " no " + Network.of(id).label;
    articles.save(
        new Article(
            id,
            headline(shown),
            List.of(
                "Post de " + source + ", ainda sem confirmação da imprensa.",
                "Se uma matéria confirmar o assunto depois, o rumor vira furo.",
                "Trate como possível furo até a confirmação."),
            body(shown, photoSection),
            category,
            null,
            image(coverUrl),
            null,
            Instant.now(),
            postedAt,
            List.of(new Source(source, url, image(authorImage), null)),
            1,
            false,
            null,
            "normal",
            true,
            1,
            null,
            null,
            List.of(),
            null,
            true,
            shown.equalsIgnoreCase(clean)
                ? null
                : new Original(headline(clean), ArticleTranslation.shortSynopsis(clean))));
  }

  /** O post em português; se a IA estiver desligada ou falhar, o post como foi escrito. */
  private String portuguese(String text) {
    if (!translation.enabled() || ArticleTranslation.isPortuguese(text)) return text;
    try {
      return translation.translate(List.of(text), "pt").getFirst();
    } catch (ApiException e) {
      return text;
    }
  }

  /**
   * A matéria do rumor vira furo: sai o "possível", entra "Primeiro no Brasil" com a antecedência.
   */
  public void markScoop(String id, long leadMinutes) {
    Article a;
    try {
      a = articles.find(id);
    } catch (ApiException e) {
      return; // rumor antigo, de antes das matérias de rumor
    }
    articles.save(
        new Article(
            a.id(),
            a.title(),
            List.of(
                a.sources().getFirst().name() + " antecipou o assunto.",
                "Uma matéria da imprensa confirmou depois.",
                "O post saiu " + leadMinutes + " min antes."),
            a.body(),
            a.category(),
            a.kicker(),
            a.imageUrl(),
            a.imageFallbackUrl(),
            a.detectedAt(),
            a.publishedAt(),
            a.sources(),
            a.sourceCount(),
            true,
            (int) Math.min(Integer.MAX_VALUE, leadMinutes),
            a.urgency(),
            true,
            a.readingMinutes(),
            a.audioUrl(),
            a.audioMinutes(),
            a.entities(),
            a.trendingTag(),
            false,
            a.original()));
  }

  public void remove(String id) {
    try {
      articles.delete(id);
    } catch (ApiException e) {
      // já não estava no feed
    }
  }

  static String headline(String text) {
    if (text.length() <= 240) return text;
    String cut = text.substring(0, 239);
    int space = cut.lastIndexOf(' ');
    return (space > 160 ? cut.substring(0, space) : cut) + "…";
  }

  static String body(String text, String photoSection) {
    String body = photoSection == null ? text : text + photoSection;
    return body.length() > 100_000 ? body.substring(0, 100_000) : body;
  }

  /** Foto por HTTPS; HTTP só em loopback, para o teste local pelo cabo USB. */
  private static String image(String url) {
    if (url == null || url.length() > 2048) return null;
    return url.startsWith("https://") || url.startsWith("http://127.0.0.1:") ? url : null;
  }
}
