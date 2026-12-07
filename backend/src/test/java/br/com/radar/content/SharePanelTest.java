package br.com.radar.content;

import static org.assertj.core.api.Assertions.assertThat;
import static org.mockito.Mockito.mock;
import static org.mockito.Mockito.when;

import java.awt.Color;
import java.awt.image.BufferedImage;
import java.io.ByteArrayInputStream;
import java.io.IOException;
import java.time.Instant;
import java.util.List;
import javax.imageio.ImageIO;
import org.junit.jupiter.api.Test;
import org.springframework.http.HttpStatus;
import org.springframework.http.MediaType;

class SharePanelTest {
  private static final Instant PUBLISHED = Instant.parse("2026-12-06T17:30:00Z");

  @Test
  void rendersStoryAndOgAsPngsWithTheRightSize() throws IOException {
    var content = SharePanel.Content.of(article("Título curto", "ia", null, true));
    assertPng(SharePanel.png(content, null, SharePanel.Format.STORY), 1080, 1920);
    assertPng(SharePanel.png(content, null, SharePanel.Format.OG), 1200, 630);
  }

  @Test
  void survivesLongAccentedTitlesEmojiAndACover() throws IOException {
    String title =
        "Ação inédita: São Paulo e Brasília anunciam regulação da inteligência artificial 🚀 com"
            + " exigências de transparência, auditoria independente, relatórios trimestrais e"
            + " multas que podem chegar a 2% do faturamento — Supercalifragilisticexpialidocious"
            + "PalavraSemEspaçoNenhumQueNãoCabeNaLinha";
    var cover = new BufferedImage(1600, 900, BufferedImage.TYPE_INT_RGB);
    var g = cover.createGraphics();
    g.setColor(Color.ORANGE);
    g.fillRect(0, 0, 1600, 900);
    g.dispose();
    var content = SharePanel.Content.of(article(title, "regulacao", "Mercado", false));
    assertPng(SharePanel.png(content, cover, SharePanel.Format.STORY), 1080, 1920);
    assertPng(SharePanel.png(content, cover, SharePanel.Format.OG), 1200, 630);
    // A foto aparece no topo do cartão dos Stories.
    var story = SharePanel.render(content, cover, SharePanel.Format.STORY);
    var pixel = new Color(story.getRGB(540, 420));
    assertThat(pixel.getRed()).isGreaterThan(180);
  }

  @Test
  void everyStoryStyleRendersAndTheStickerIsTransparent() throws IOException {
    var content = SharePanel.Content.of(article("Título curto", "ia", null, true));
    for (var style : SharePanel.Style.values()) {
      var cover = new BufferedImage(800, 600, BufferedImage.TYPE_INT_RGB);
      byte[] png = SharePanel.png(content, cover, SharePanel.Format.STORY, style);
      BufferedImage image = ImageIO.read(new ByteArrayInputStream(png));
      assertThat(image.getWidth()).isEqualTo(1080);
      if (style == SharePanel.Style.STICKER) {
        // Altura sob medida e cantos transparentes, para colar sobre a foto do leitor.
        assertThat(image.getHeight()).isBetween(400, 1200);
        assertThat(image.getColorModel().hasAlpha()).isTrue();
        assertThat(image.getRGB(0, 0) >>> 24).isZero();
        assertThat(image.getRGB(1079, image.getHeight() - 1) >>> 24).isZero();
      } else {
        assertThat(image.getHeight()).isEqualTo(1920);
      }
    }
    assertThat(SharePanel.Style.of("STICKER")).isEqualTo(SharePanel.Style.STICKER);
    assertThat(SharePanel.Style.of("qualquer")).isEqualTo(SharePanel.Style.PHOTO);
    assertThat(SharePanel.Style.of(null)).isEqualTo(SharePanel.Style.PHOTO);
  }

  @Test
  void statsComeInStravaOrderWithTheLeadFirst() {
    assertThat(SharePanel.Content.of(article("T", "ia", null, true)).stats())
        .containsExactly(
            new SharePanel.Stat("Publicado", "14h30"),
            new SharePanel.Stat("Fontes", "2"),
            new SharePanel.Stat("Leitura", "1 min"));
    var ahead = withLead(article("T", "ia", null, true), 83);
    assertThat(SharePanel.Content.of(ahead).stats().get(0))
        .isEqualTo(new SharePanel.Stat("Na frente", "1h23"));
    assertThat(SharePanel.duration(42)).isEqualTo("42 min");
    assertThat(SharePanel.duration(120)).isEqualTo("2h");
  }

  @Test
  void dropsGlyphsTheFontCannotDrawAndKeepsAccents() {
    assertThat(SharePanel.clean("Olá 🚀 ação\u0007\nnova", SharePanel.Fonts.BOLD))
        .isEqualTo("Olá ação nova");
  }

  @Test
  void wrapsLongTextIntoTheLineLimitWithEllipsis() {
    var image = new BufferedImage(10, 10, BufferedImage.TYPE_INT_RGB);
    var g = image.createGraphics();
    var fitted = SharePanel.fit(g, "palavra ".repeat(200), SharePanel.Fonts.BOLD, 78, 50, 800, 6);
    g.dispose();
    assertThat(fitted.lines()).hasSize(6);
    assertThat(fitted.lines().get(5)).endsWith("…");
    assertThat(fitted.font().getSize()).isEqualTo(50);
  }

  @Test
  void metaLineShowsSourceExtraCountAndBrasiliaTime() {
    assertThat(
            SharePanel.meta(
                List.of(
                    new ContentModels.Source("TechCrunch", "https://techcrunch.com", null, null)),
                3,
                PUBLISHED))
        .isEqualTo("TechCrunch +2 · 6 dez · 14h30");
  }

  @Test
  void controllerServesCachedPublicPngsAndHidesUnpublishedArticles() throws IOException {
    var repository = mock(ContentRepository.class);
    when(repository.find("example")).thenReturn(article("Título", "chips", null, true));
    var controller = new SharePanelController(repository, url -> null);

    var story = controller.story("example");
    assertThat(story.getStatusCode()).isEqualTo(HttpStatus.OK);
    assertThat(story.getHeaders().getContentType()).isEqualTo(MediaType.IMAGE_PNG);
    assertThat(story.getHeaders().getCacheControl()).contains("public", "max-age=3600");
    assertPng(story.getBody(), 1080, 1920);
    assertPng(controller.og("example").getBody(), 1200, 630);
    assertPng(controller.story("example", "stats").getBody(), 1080, 1920);
    BufferedImage sticker =
        ImageIO.read(new ByteArrayInputStream(controller.story("example", "sticker").getBody()));
    assertThat(sticker.getColorModel().hasAlpha()).isTrue();

    assertThat(controller.og("Inválido!").getStatusCode()).isEqualTo(HttpStatus.NOT_FOUND);
    when(repository.find("example")).thenReturn(article("Título", "chips", null, false));
    assertThat(controller.story("example").getStatusCode()).isEqualTo(HttpStatus.NOT_FOUND);
  }

  @Test
  void refusesCoverUrlsThatAreNotPublicHttp() {
    assertThat(SharePanelController.safeUrl("file:///etc/passwd")).isNull();
    assertThat(SharePanelController.safeUrl("https://user:pw@example.com/a.png")).isNull();
    assertThat(SharePanelController.safeUrl("https://example.com/a.png")).isNotNull();
    assertThat(SharePanelController.downloadCover("http://127.0.0.1:1/a.png")).isNull();
  }

  private static void assertPng(byte[] png, int width, int height) throws IOException {
    assertThat(png[0]).isEqualTo((byte) 0x89);
    assertThat(new String(png, 1, 3, java.nio.charset.StandardCharsets.US_ASCII)).isEqualTo("PNG");
    BufferedImage image = ImageIO.read(new ByteArrayInputStream(png));
    assertThat(image.getWidth()).isEqualTo(width);
    assertThat(image.getHeight()).isEqualTo(height);
  }

  static ContentModels.Article withLead(ContentModels.Article a, int minutes) {
    return new ContentModels.Article(
        a.id(),
        a.title(),
        a.summary(),
        a.body(),
        a.category(),
        a.kicker(),
        a.imageUrl(),
        a.imageFallbackUrl(),
        a.detectedAt(),
        a.publishedAt(),
        a.sources(),
        a.sourceCount(),
        a.firstInBrazil(),
        minutes,
        a.urgency(),
        a.confirmed(),
        a.readingMinutes(),
        a.audioUrl(),
        a.audioMinutes(),
        a.entities(),
        a.trendingTag());
  }

  static ContentModels.Article article(
      String title, String category, String kicker, boolean confirmed) {
    return new ContentModels.Article(
        "example",
        title,
        List.of("Sinopse", "", ""),
        "Conteúdo",
        category,
        kicker,
        null,
        null,
        PUBLISHED,
        PUBLISHED,
        List.of(new ContentModels.Source("Veículo", "https://example.com", null, null)),
        2,
        true,
        null,
        "normal",
        confirmed,
        1,
        null,
        null,
        List.of(),
        null);
  }
}
