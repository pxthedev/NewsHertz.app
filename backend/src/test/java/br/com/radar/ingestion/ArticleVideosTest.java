package br.com.radar.ingestion;

import static org.assertj.core.api.Assertions.*;

import br.com.radar.content.ContentModels.Video;
import com.fasterxml.jackson.databind.ObjectMapper;
import com.sun.net.httpserver.HttpServer;
import java.io.IOException;
import java.net.InetSocketAddress;
import java.net.URI;
import java.nio.charset.StandardCharsets;
import org.junit.jupiter.api.Test;

class ArticleVideosTest {
  private static final URI CNN = URI.create("https://www.cnnbrasil.com.br/tecnologia/materia/");
  private static final URI G1 = URI.create("https://g1.globo.com/tecnologia/noticia/a.ghtml");

  private static String id(String html) {
    var video = ArticleVideos.fromPage(html, CNN);
    return video == null ? null : video.video().id();
  }

  @Test
  void readsTheVideoThePageDeclares() {
    assertThat(
            id(
                "<head><meta property=\"og:video\""
                    + " content=\"https://youtu.be/uA8JlZrGUe4?si=8041&amp;x=1\"/></head>"))
        .isEqualTo("uA8JlZrGUe4");
    assertThat(
            id(
                "<script type=\"application/ld+json\">{\"@graph\":[{\"@type\":\"NewsArticle\","
                    + "\"video\":{\"@type\":\"VideoObject\",\"embedUrl\":"
                    + "\"https:\\/\\/www.youtube.com\\/embed\\/absO8elWJ8k\"}}]}</script>"))
        .isEqualTo("absO8elWJ8k");
  }

  @Test
  void readsAnEmbeddedPlayerButNotTheChannelPlaylistOrLooseData() {
    assertThat(id("<article><iframe width=100% src=\"//www.youtube.com/embed/LoWd09478h4\">"))
        .isEqualTo("LoWd09478h4");
    assertThat(
            id(
                "<iframe title='Recent Videos' data-src='https://www.youtube.com/embed/"
                    + "-JrvG6yKpoY?playlist=R0cAie1sC6Y'></iframe>"))
        .isNull();
    // Notícias relacionadas dentro dos dados da página (R7).
    assertThat(
            id(
                "<script>x={\"html\":\"<iframe src='https://www.youtube.com/embed/2hKeEiMj5uI'>"
                    + "</iframe>\"}</script><p>Texto</p>"))
        .isNull();
    assertThat(id("<p>Veja <a href='https://www.youtube.com/watch?v=5QM2hqcfOis'>aqui</a></p>"))
        .isNull();
  }

  @Test
  void aVideoDeepInTheTextMustBeAboutTheStory() {
    String head = "<head><meta property='og:title' content='Feriados de janeiro'></head><article>";
    String paragraph = "<p>" + "Texto corrido da matéria. ".repeat(4) + "</p>";
    String player = "<iframe src='https://www.youtube.com/embed/h8CYZQDhwt8'></iframe>";
    assertThat(ArticleVideos.fromPage(head + paragraph + player, CNN).pageTitle()).isNull();
    assertThat(ArticleVideos.fromPage(head + paragraph.repeat(3) + player, CNN).pageTitle())
        .isEqualTo("Feriados de janeiro");
  }

  @Test
  void skipsASiteThatShowsTheSameVideoOnEveryPage() {
    assertThat(
            ArticleVideos.fromPage(
                "<iframe src='https://www.youtube.com/embed/qDW_TcGWOnU'></iframe>",
                URI.create("https://cartaodevisita.r7.com/conteudo/1/a")))
        .isNull();
  }

  private static String g1(String name, String id) {
    return "<div><meta itemprop=\"name\" content=\""
        + name
        + "\"><div data-video-id=\""
        + id
        + "\"></div></div>";
  }

  @Test
  void linksTheG1VideoOnlyWhenItOpensTheStory() {
    String text = "<p class=\"content-text__container\">Parágrafo</p>";
    assertThat(
            ArticleVideos.fromPage(
                    "<article>"
                        + g1("Golpe &amp; celular", "15364543")
                        + text
                        + g1("Outro", "15300989"),
                    G1)
                .video())
        .isEqualTo(
            new Video(
                "link", null, "https://globoplay.globo.com/v/15364543/", "Golpe & celular", null));
    assertThat(ArticleVideos.fromPage("<article>" + text + g1("Antigo", "15300989"), G1)).isNull();
    assertThat(ArticleVideos.fromPage("<article>" + g1("Agora no g1", "992055") + text, G1))
        .isNull();
  }

  @Test
  void linksToThePageWhenThePublisherUsesItsOwnPlayer() {
    String page =
        "<head><meta property='og:title' content='SpaceX recupera foguete'></head>"
            + "<script type='application/ld+json'>{\"@type\":\"VideoObject\",\"name\":\"%s\","
            + "\"embedUrl\":\"https://beyond.spalla.io/player/?video=1\"}</script>";
    assertThat(ArticleVideos.fromPage(page.formatted("SpaceX recupera foguete"), CNN).video())
        .isEqualTo(new Video("link", null, CNN.toString(), "SpaceX recupera foguete", null));
    assertThat(ArticleVideos.fromPage(page.formatted("Cavalos na neve"), CNN)).isNull();
  }

  @Test
  void confirmsTheVideoOnYouTube() throws Exception {
    var status = new java.util.concurrent.atomic.AtomicInteger(200);
    var server = HttpServer.create(new InetSocketAddress("127.0.0.1", 0), 0);
    server.createContext(
        "/oembed",
        exchange -> {
          assertThat(exchange.getRequestURI().getQuery()).endsWith("watch?v=uA8JlZrGUe4");
          byte[] body =
              "{\"title\":\"Nova lei dos chips avançados\",\"author_name\":\"CNN Brasil\"}"
                  .getBytes(StandardCharsets.UTF_8);
          exchange.sendResponseHeaders(status.get(), body.length);
          exchange.getResponseBody().write(body);
          exchange.close();
        });
    server.start();
    try {
      var youtube =
          new YouTubeVideos(
              new ObjectMapper(), "http://127.0.0.1:" + server.getAddress().getPort());
      var video = ArticleVideos.youtube("uA8JlZrGUe4");
      var opening = new ArticleVideos.Found(video, null);
      assertThat(youtube.confirm(opening))
          .contains(
              new Video(
                  "youtube",
                  "uA8JlZrGUe4",
                  video.url(),
                  "Nova lei dos chips avançados",
                  "CNN Brasil"));
      assertThat(
              youtube.confirm(
                  new ArticleVideos.Found(video, "Trump assina lei de chips avançados")))
          .isPresent();
      assertThat(youtube.confirm(new ArticleVideos.Found(video, "Feriados de janeiro"))).isEmpty();
      status.set(401); // o canal não permite incorporar
      assertThat(youtube.confirm(opening)).isEmpty();
      status.set(503);
      assertThatThrownBy(() -> youtube.confirm(opening)).isInstanceOf(IOException.class);
    } finally {
      server.stop(0);
    }
  }
}
