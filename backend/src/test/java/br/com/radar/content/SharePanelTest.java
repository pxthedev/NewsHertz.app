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
