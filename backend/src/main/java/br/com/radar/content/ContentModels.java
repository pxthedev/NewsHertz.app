package br.com.radar.content;

import jakarta.validation.Valid;
import jakarta.validation.constraints.*;
import java.time.Instant;
import java.util.List;

public final class ContentModels {
  public static final int CATEGORY_COUNT = 13;
  public static final String CATEGORY =
      "ia|seguranca|bigtech|programacao|chips|startups|gadgets|games|regulacao|cripto|tech-br|espaco|dados";

  public record Source(
      @NotBlank @Size(max = 100) String name,
      @NotBlank @Pattern(regexp = "https?://[^\\s]+") String url,
      @Size(max = 2048) String logoUrl,
      @Pattern(regexp = "#[0-9a-fA-F]{6}") String color) {}

  public record Entity(
      @NotBlank @Pattern(regexp = "company|person") String type,
      @NotBlank @Pattern(regexp = "[a-z0-9-]{1,100}") String id,
      @NotBlank @Size(max = 100) String name) {}

  /** Título e resumo como o veículo estrangeiro (ou o post) publicou, no idioma dele. */
  public record Original(
      @NotBlank @Size(max = 240) String title, @Size(max = 1000) String synopsis) {}

  /**
   * Vídeo da matéria. {@code youtube} toca no app pelo player oficial ({@code id}); {@code link} é
   * de player do próprio veículo e abre em {@code url}.
   */
  public record Video(
      @NotBlank @Pattern(regexp = "youtube|link") String provider,
      @Pattern(regexp = "[A-Za-z0-9_-]{11}") String id,
      @NotBlank @Size(max = 2048) @Pattern(regexp = "https://[^\\s]+") String url,
      @Size(max = 240) String title,
      @Size(max = 100) String channel) {}

  public record Article(
      @NotBlank @Pattern(regexp = "[a-z0-9-]{1,100}") String id,
      @NotBlank @Size(max = 240) String title,
      @NotNull @Size(min = 3, max = 3) List<@NotBlank @Size(max = 1000) String> summary,
      @NotBlank @Size(max = 100000) String body,
      @NotBlank @Pattern(regexp = CATEGORY) String category,
      @Size(max = 100) String kicker,
      @Size(max = 2048) String imageUrl,
      // Segunda opção de foto, para o app tentar quando imageUrl não carregar.
      @Size(max = 2048) String imageFallbackUrl,
      @NotNull Instant detectedAt,
      @NotNull Instant publishedAt,
      @NotNull @Size(min = 1, max = 30) List<@NotNull @Valid Source> sources,
      @Min(1) int sourceCount,
      boolean firstInBrazil,
      @Min(0) Integer leadMinutes,
      @NotBlank @Pattern(regexp = "normal|important|urgent") String urgency,
      boolean confirmed,
      @Min(1) @Max(120) int readingMinutes,
      @Size(max = 2048) String audioUrl,
      @Min(1) Integer audioMinutes,
      @NotNull @Size(max = 50) List<@NotNull @Valid Entity> entities,
      @Size(max = 80) String trendingTag,
      // Rumor vindo do X ou do Bluesky que ainda pode virar furo; o app mostra o ícone de "possível
      // furo".
      Boolean possibleScoop,
      // Só em conteúdo traduzido: o app oferece "Ver original".
      @Valid Original original,
      @Valid Video video) {
    public Article(
        String id,
        String title,
        List<String> summary,
        String body,
        String category,
        String kicker,
        String imageUrl,
        String imageFallbackUrl,
        Instant detectedAt,
        Instant publishedAt,
        List<Source> sources,
        int sourceCount,
        boolean firstInBrazil,
        Integer leadMinutes,
        String urgency,
        boolean confirmed,
        int readingMinutes,
        String audioUrl,
        Integer audioMinutes,
        List<Entity> entities,
        String trendingTag) {
      this(
          id,
          title,
          summary,
          body,
          category,
          kicker,
          imageUrl,
          imageFallbackUrl,
          detectedAt,
          publishedAt,
          sources,
          sourceCount,
          firstInBrazil,
          leadMinutes,
          urgency,
          confirmed,
          readingMinutes,
          audioUrl,
          audioMinutes,
          entities,
          trendingTag,
          null,
          null,
          null);
    }

    public Article(
        String id,
        String title,
        List<String> summary,
        String body,
        String category,
        String kicker,
        String imageUrl,
        String imageFallbackUrl,
        Instant detectedAt,
        Instant publishedAt,
        List<Source> sources,
        int sourceCount,
        boolean firstInBrazil,
        Integer leadMinutes,
        String urgency,
        boolean confirmed,
        int readingMinutes,
        String audioUrl,
        Integer audioMinutes,
        List<Entity> entities,
        String trendingTag,
        Boolean possibleScoop,
        Original original) {
      this(
          id,
          title,
          summary,
          body,
          category,
          kicker,
          imageUrl,
          imageFallbackUrl,
          detectedAt,
          publishedAt,
          sources,
          sourceCount,
          firstInBrazil,
          leadMinutes,
          urgency,
          confirmed,
          readingMinutes,
          audioUrl,
          audioMinutes,
          entities,
          trendingTag,
          possibleScoop,
          original,
          null);
    }

    public Article withOriginal(Original original) {
      return new Article(
          id,
          title,
          summary,
          body,
          category,
          kicker,
          imageUrl,
          imageFallbackUrl,
          detectedAt,
          publishedAt,
          sources,
          sourceCount,
          firstInBrazil,
          leadMinutes,
          urgency,
          confirmed,
          readingMinutes,
          audioUrl,
          audioMinutes,
          entities,
          trendingTag,
          possibleScoop,
          original,
          video);
    }

    public Article {
      if (publishedAt != null)
        publishedAt = publishedAt.truncatedTo(java.time.temporal.ChronoUnit.MICROS);
      if (detectedAt != null)
        detectedAt = detectedAt.truncatedTo(java.time.temporal.ChronoUnit.MICROS);
    }
  }

  public record LiveUpdate(@NotNull Instant at, @NotBlank @Size(max = 2000) String text) {}

  public record LiveEvent(
      @NotBlank @Pattern(regexp = "[a-z0-9-]{1,100}") String id,
      @NotBlank @Size(max = 240) String title,
      @NotBlank @Size(max = 500) String headline,
      @NotNull Instant startsAt,
      @NotNull Instant endsAt,
      @NotNull @Size(max = 500) List<@NotNull @Valid LiveUpdate> updates) {}

  public record Page<T>(List<T> items, String nextCursor) {}
}
