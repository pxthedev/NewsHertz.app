package br.com.radar.content;

import java.util.regex.Pattern;

/**
 * Veículos de fora do Brasil que o feed pode exibir: só título e sinopse próprios, escritos em
 * português, com link para a matéria original. O texto deles nunca é guardado.
 */
public final class ForeignPublishers {
  public static final String URL_PATTERN =
      "^https?://([a-z0-9-]+\\.)*(techcrunch\\.com|arstechnica\\.com|wired\\.com|theverge\\.com"
          + "|technologyreview\\.com|bbc\\.com|bbc\\.co\\.uk|theguardian\\.com|nytimes\\.com"
          + "|cnbc\\.com|9to5mac\\.com|9to5google\\.com|bleepingcomputer\\.com|videocardz\\.com"
          + "|404media\\.co|engadget\\.com)([/?#]|$)";
  private static final Pattern URL = Pattern.compile(URL_PATTERN, Pattern.CASE_INSENSITIVE);

  private ForeignPublishers() {}

  public static boolean contains(String url) {
    return URL.matcher(url).find();
  }
}
