package br.com.radar.content;

import java.awt.BasicStroke;
import java.awt.Color;
import java.awt.Font;
import java.awt.FontFormatException;
import java.awt.FontMetrics;
import java.awt.GradientPaint;
import java.awt.Graphics2D;
import java.awt.RadialGradientPaint;
import java.awt.RenderingHints;
import java.awt.Shape;
import java.awt.geom.Area;
import java.awt.geom.Rectangle2D;
import java.awt.geom.RoundRectangle2D;
import java.awt.image.BufferedImage;
import java.io.ByteArrayOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.io.UncheckedIOException;
import java.time.Instant;
import java.time.ZonedDateTime;
import java.util.ArrayList;
import java.util.List;
import java.util.Map;
import javax.imageio.ImageIO;

/**
 * Painel visual da matéria (estilo widget do app) desenhado com Java2D, sem depender das fontes do
 * sistema: a Roboto vai dentro do jar, então funciona no container alpine e na Discloud.
 */
public final class SharePanel {
  public enum Format {
    /** Vertical, para os Stories do Instagram. */
    STORY(1080, 1920),
    /** Horizontal, usado como og:image nos links (WhatsApp, X, LinkedIn...). */
    OG(1200, 630);

    public final int width;
    public final int height;

    Format(int width, int height) {
      this.width = width;
      this.height = height;
    }
  }

  static final Color LIME = new Color(0xD4FF3A);
  static final Color ON_LIME = new Color(0x0D1400);
  static final Color CARD = new Color(0x1C1C1E);
  static final Color MUTED = new Color(0xA1A1AA);
  static final Color TEXT = new Color(0xF5F5F8);

  private static final Map<String, String> LABELS =
      Map.ofEntries(
          Map.entry("ia", "IA"),
          Map.entry("seguranca", "Segurança"),
          Map.entry("bigtech", "Big Techs"),
          Map.entry("programacao", "Programação"),
          Map.entry("dados", "Área de dados"),
          Map.entry("chips", "Chips"),
          Map.entry("startups", "Startups"),
          Map.entry("gadgets", "Gadgets"),
          Map.entry("games", "Games"),
          Map.entry("regulacao", "Regulação"),
          Map.entry("cripto", "Cripto"),
          Map.entry("tech-br", "Tech BR"),
          Map.entry("espaco", "Espaço"));

  // Mesmas cores de fundo das categorias no app (radar/lib/data/models.dart).
  private static final Map<String, Color> TINTS =
      Map.ofEntries(
          Map.entry("ia", new Color(0x1F5F2B)),
          Map.entry("seguranca", new Color(0x4A0E0B)),
          Map.entry("bigtech", new Color(0x5A2E00)),
          Map.entry("programacao", new Color(0x062A5C)),
          Map.entry("dados", new Color(0x062A5C)),
          Map.entry("chips", new Color(0x3A0F4F)),
          Map.entry("startups", new Color(0x1F5F2B)),
          Map.entry("gadgets", new Color(0x062A5C)),
          Map.entry("games", new Color(0x3A0F4F)),
          Map.entry("regulacao", new Color(0x5A2E00)),
          Map.entry("cripto", new Color(0x5A2E00)),
          Map.entry("tech-br", new Color(0x1F5F2B)),
          Map.entry("espaco", new Color(0x062A5C)));

  private static final String[] MONTHS = {
    "jan", "fev", "mar", "abr", "mai", "jun", "jul", "ago", "set", "out", "nov", "dez"
  };

  private SharePanel() {}

  /**
   * Modelos dos Stories, como os do Strava: o leitor desliza entre eles e escolhe um. Todos mostram
   * os números da matéria em destaque (rótulo pequeno, valor grande).
   */
  public enum Style {
    /** Capa em tela cheia, título e números por cima. */
    PHOTO("photo"),
    /** Sem foto: os números grandes são o desenho. */
    STATS("stats"),
    /** PNG transparente para colar sobre a foto ou a câmera do próprio leitor. */
    STICKER("sticker");

    public final String param;

    Style(String param) {
      this.param = param;
    }

    /** Valor do parâmetro {@code style}; ausente ou desconhecido vira {@link #PHOTO}. */
    public static Style of(String value) {
      for (Style style : values()) if (style.param.equalsIgnoreCase(value)) return style;
      return PHOTO;
    }
  }

  /** Um número da matéria: rótulo pequeno em cima, valor grande embaixo. */
  public record Stat(String label, String value) {}

  /** O que vai no painel, já extraído da matéria. */
  public record Content(
      String title,
      String category,
      String label,
      String meta,
      boolean firstInBrazil,
      List<Stat> stats) {
    public Content(
        String title, String category, String label, String meta, boolean firstInBrazil) {
      this(title, category, label, meta, firstInBrazil, List.of());
    }

    public static Content of(ContentModels.Article article) {
      String category = article.category();
      String label =
          article.kicker() != null && !article.kicker().isBlank()
              ? article.kicker().strip()
              : LABELS.getOrDefault(category, "Tecnologia");
      return new Content(
          article.title(),
          category,
          label,
          SharePanel.meta(article.sources(), article.sourceCount(), article.publishedAt()),
          article.firstInBrazil(),
          SharePanel.stats(article));
    }
  }

  /**
   * Até três números, na ordem do Strava (o feito primeiro): quanto tempo antes da imprensa
   * brasileira (ou a hora da publicação), quantas fontes e quanto tempo de leitura.
   */
  static List<Stat> stats(ContentModels.Article article) {
    List<Stat> stats = new ArrayList<>(3);
    Integer lead = article.leadMinutes();
    if (lead != null && lead > 0) stats.add(new Stat("Na frente", duration(lead)));
    else stats.add(new Stat("Publicado", clock(article.publishedAt())));
    int sources = Math.max(article.sourceCount(), article.sources().size());
    stats.add(new Stat(sources == 1 ? "Fonte" : "Fontes", String.valueOf(sources)));
    stats.add(new Stat("Leitura", Math.max(1, article.readingMinutes()) + " min"));
    return List.copyOf(stats);
  }

  static String duration(int minutes) {
    if (minutes < 60) return minutes + " min";
    int hours = minutes / 60;
    int rest = minutes % 60;
    return rest == 0 ? hours + "h" : hours + "h" + String.format("%02d", rest);
  }

  private static String clock(Instant at) {
    ZonedDateTime time = at.atZone(ContentService.ZONE);
    return time.getHour() + "h" + String.format("%02d", time.getMinute());
  }

  static String meta(List<ContentModels.Source> sources, int sourceCount, Instant publishedAt) {
    String source = sources.isEmpty() ? "" : sources.get(0).name().strip();
    int extra = Math.max(sourceCount, sources.size()) - 1;
    if (!source.isEmpty() && extra > 0) source += " +" + extra;
    ZonedDateTime at = publishedAt.atZone(ContentService.ZONE);
    String when =
        at.getDayOfMonth()
            + " "
            + MONTHS[at.getMonthValue() - 1]
            + " · "
            + at.getHour()
            + "h"
            + String.format("%02d", at.getMinute());
    return source.isEmpty() ? when : source + " · " + when;
  }

  public static byte[] png(Content content, BufferedImage cover, Format format) {
    return png(content, cover, format, Style.PHOTO);
  }

  public static byte[] png(Content content, BufferedImage cover, Format format, Style style) {
    BufferedImage image = render(content, cover, format, style);
    var out = new ByteArrayOutputStream(256 * 1024);
    try {
      if (!ImageIO.write(image, "png", out)) throw new IOException("sem encoder PNG");
    } catch (IOException error) {
      throw new UncheckedIOException(error);
    }
    return out.toByteArray();
  }

  public static BufferedImage render(Content content, BufferedImage cover, Format format) {
    return render(content, cover, format, Style.PHOTO);
  }

  /**
   * Desenha o painel. O og:image tem um modelo só; nos Stories vale o {@code style}. O sticker sai
   * transparente, com 1080 de largura e a altura que o conteúdo pedir.
   */
  public static BufferedImage render(
      Content content, BufferedImage cover, Format format, Style style) {
    if (format == Format.STORY && style == Style.STICKER) return sticker(content);
    var image = new BufferedImage(format.width, format.height, BufferedImage.TYPE_INT_RGB);
    Graphics2D g = image.createGraphics();
    try {
      quality(g);
      if (format == Format.OG) og(g, content, cover);
      else if (style == Style.STATS) statsStory(g, content);
      else photoStory(g, content, cover);
    } finally {
      g.dispose();
    }
    return image;
  }

  private static void quality(Graphics2D g) {
    g.setRenderingHint(RenderingHints.KEY_ANTIALIASING, RenderingHints.VALUE_ANTIALIAS_ON);
    g.setRenderingHint(
        RenderingHints.KEY_TEXT_ANTIALIASING, RenderingHints.VALUE_TEXT_ANTIALIAS_ON);
    g.setRenderingHint(
        RenderingHints.KEY_FRACTIONALMETRICS, RenderingHints.VALUE_FRACTIONALMETRICS_ON);
    g.setRenderingHint(RenderingHints.KEY_RENDERING, RenderingHints.VALUE_RENDER_QUALITY);
    g.setRenderingHint(
        RenderingHints.KEY_INTERPOLATION, RenderingHints.VALUE_INTERPOLATION_BICUBIC);
  }

  // ---------------------------------------------------------------- Stories 1080×1920

  /** Onde o conteúdo dos Stories termina: abaixo fica o espaço do sticker de link do Instagram. */
  static final int STORY_BOTTOM = 1690;

  private static final int SIDE = 80;

  /** Modelo "foto": capa em tela cheia, como a foto do treino no Strava, e tudo embaixo. */
  private static void photoStory(Graphics2D g, Content c, BufferedImage cover) {
    int w = Format.STORY.width;
    int h = Format.STORY.height;
    if (cover != null) {
      cover(g, cover, new Rectangle2D.Float(0, 0, w, h));
    } else {
      background(g, w, h, tint(c), 540, 620, 1100);
      // Sem foto: o nome da editoria, gigante e translúcido, ocupa o lugar dela.
      g.setFont(Fonts.bold(230));
      g.setColor(new Color(0xD4, 0xFF, 0x3A, 34));
      FontMetrics fm = g.getFontMetrics();
      int y = 200 + fm.getAscent();
      for (String line : wrap(fm, clean(c.label(), Fonts.BOLD), w - SIDE, 3)) {
        g.drawString(line, SIDE - 12, y);
        y += Math.round(230 * 0.95f);
      }
    }
    int innerW = w - SIDE * 2;
    String title = clean(c.title(), Fonts.BOLD);
    Fitted fitted = fit(g, title, Fonts.BOLD, 84, 54, innerW, 5);
    int statsH = statsHeight(c);
    int brandH = 56;
    int titleH = fitted.lines().size() * fitted.lineHeight();
    int kickerH = 58;
    int y = STORY_BOTTOM - brandH - 64 - statsH - 60 - titleH - 28 - kickerH;

    // Escurece o topo de leve e, a partir de um pouco acima do texto, bastante: o branco lê em
    // qualquer foto, até nas claras.
    g.setPaint(new GradientPaint(0, 0, new Color(0, 0, 0, 120), 0, 340, new Color(0, 0, 0, 0)));
    g.fillRect(0, 0, w, 340);
    int fade = Math.max(360, y - 420);
    int solid = y + 120;
    g.setPaint(
        new GradientPaint(0, fade, new Color(0, 0, 0, 0), 0, solid, new Color(0, 0, 0, 215)));
    g.fillRect(0, fade, w, solid - fade);
    g.setColor(new Color(0, 0, 0, 215));
    g.fillRect(0, solid, w, h - solid);

    kicker(g, c, SIDE, y, kickerH);
    y += kickerH + 28;
    drawLines(g, fitted, TEXT, SIDE, y, false);
    y += titleH + 60;
    divider(g, SIDE, y - 30, innerW);
    statsRow(g, c.stats(), SIDE, y, innerW, false);
    y += statsH + 64;
    brand(g, SIDE, y, brandH, 38);
  }

  /** Modelo "números": sem foto, os números grandes empilhados são o desenho. */
  private static void statsStory(Graphics2D g, Content c) {
    int w = Format.STORY.width;
    int h = Format.STORY.height;
    background(g, w, h, tint(c), 900, 260, 900);
    int innerW = w - SIDE * 2;

    brand(g, SIDE, 150, 64, 44);

    int y = 300;
    kicker(g, c, SIDE, y, 58);
    y += 58 + 28;
    Fitted fitted = fit(g, clean(c.title(), Fonts.BOLD), Fonts.BOLD, 64, 44, innerW, 4);
    drawLines(g, fitted, TEXT, SIDE, y, false);
    y += fitted.lines().size() * fitted.lineHeight();

    // Os números ocupam o espaço que sobra, centralizados nele.
    List<Stat> stats = c.stats();
    Font label = tracked(Fonts.regular(34), 0.12f);
    int labelH = g.getFontMetrics(label).getAscent();
    int valueSize = 150;
    int block = labelH + 14 + Math.round(valueSize * 0.86f);
    int gap = 54;
    int total = stats.size() * block + Math.max(0, stats.size() - 1) * gap;
    int top = Math.max(y + 90, y + 90 + (STORY_BOTTOM - 40 - (y + 90) - total) / 2);
    for (int i = 0; i < stats.size(); i++) {
      Stat stat = stats.get(i);
      int sy = top + i * (block + gap);
      if (i > 0) divider(g, SIDE, sy - gap / 2, innerW);
      g.setFont(label);
      g.setColor(MUTED);
      g.drawString(upper(stat.label()), SIDE, sy + labelH);
      Font value = fitFont(g, stat.value(), Fonts.BOLD, valueSize, 80, innerW);
      g.setFont(value);
      // O feito (o primeiro número) vai em lima, como o recorde pessoal no Strava.
      g.setColor(i == 0 ? LIME : TEXT);
      g.drawString(stat.value(), SIDE - 6, sy + labelH + 14 + Math.round(valueSize * 0.74f));
    }

    g.setColor(MUTED);
    g.setFont(Fonts.regular(32));
    g.drawString(
        SharedArticleController.HOST.replace("https://", ""),
        SIDE,
        STORY_BOTTOM + g.getFontMetrics().getAscent());
  }

  /**
   * Modelo "sticker": só a marca, o título e os números, em branco com sombra e fundo transparente.
   * O leitor cola por cima da foto ou da câmera dele, como o sticker do Strava.
   */
  private static BufferedImage sticker(Content c) {
    int w = Format.STORY.width;
    int pad = 72;
    int innerW = w - pad * 2;
    var scratch = new BufferedImage(1, 1, BufferedImage.TYPE_INT_ARGB);
    Graphics2D m = scratch.createGraphics();
    quality(m);
    Fitted fitted = fit(m, clean(c.title(), Fonts.BOLD), Fonts.BOLD, 68, 46, innerW, 4);
    m.dispose();
    int brandH = 56;
    int kickerH = 58;
    int titleH = fitted.lines().size() * fitted.lineHeight();
    int statsH = statsHeight(c);
    int h = pad + brandH + 44 + kickerH + 28 + titleH + 64 + statsH + pad;

    var layer = new BufferedImage(w, h, BufferedImage.TYPE_INT_ARGB);
    Graphics2D g = layer.createGraphics();
    try {
      quality(g);
      int y = pad;
      brandCentered(g, w / 2, y, brandH, 38);
      y += brandH + 44;
      kickerCentered(g, c, w / 2, y, kickerH);
      y += kickerH + 28;
      drawLines(g, fitted, Color.WHITE, w / 2, y, true);
      y += titleH + 64;
      statsRow(g, c.stats(), pad, y, innerW, true);
    } finally {
      g.dispose();
    }
    return withShadow(layer);
  }

  // ---------------------------------------------------------------- og:image 1200×630

  private static void og(Graphics2D g, Content c, BufferedImage cover) {
    int w = Format.OG.width;
    int h = Format.OG.height;
    background(g, w, h, tint(c), 900, 80, 760);

    int m = 36;
    var card = new RoundRectangle2D.Float(m, m, w - m * 2, h - m * 2, 44, 44);
    g.setColor(CARD);
    g.fill(card);

    int mediaW = 430;
    Shape mediaClip = leftRounded(m, m, mediaW, h - m * 2, 44);
    media(g, mediaClip, new Rectangle2D.Float(m, m, mediaW, h - m * 2), cover, c, 64);

    int x = m + mediaW + 48;
    int innerW = w - m - 48 - x;
    int top = m + 40;

    brand(g, x, top, 48, 32);

    int y = top + 48 + 30;
    Font pillFont = Fonts.bold(22);
    pill(g, upper(c.label()), pillFont, x, y, 42);
    y += 42 + 22;

    int bottom = h - m - 40;
    int ctaH = 64;
    Font metaFont = Fonts.regular(24);
    int metaH = g.getFontMetrics(metaFont).getHeight();
    int titleSpace = bottom - ctaH - 28 - metaH - 18 - y;

    String title = clean(c.title(), Fonts.BOLD);
    Fitted fitted = null;
    for (int lines = 4; lines >= 1 && fitted == null; lines--) {
      Fitted attempt = fit(g, title, Fonts.BOLD, 50, 32, innerW, lines);
      if (attempt.lines().size() * attempt.lineHeight() <= titleSpace) fitted = attempt;
    }
    if (fitted == null) fitted = fit(g, title, Fonts.BOLD, 32, 32, innerW, 1);
    g.setColor(TEXT);
    g.setFont(fitted.font());
    FontMetrics fm = g.getFontMetrics();
    for (String line : fitted.lines()) {
      g.drawString(line, x, y + fm.getAscent());
      y += fitted.lineHeight();
    }
    y += 18;
    g.setColor(MUTED);
    g.setFont(metaFont);
    List<String> meta = wrap(g.getFontMetrics(), clean(c.meta(), Fonts.REGULAR), innerW, 1);
    if (!meta.isEmpty()) g.drawString(meta.get(0), x, y + g.getFontMetrics().getAscent());

    ctaLeft(g, "Leia no NewsHertz", Fonts.bold(26), x, bottom - ctaH, ctaH);

    g.setColor(new Color(255, 255, 255, 22));
    g.setStroke(new BasicStroke(2f));
    g.draw(card);
  }

  // ---------------------------------------------------------------- peças

  private static Color tint(Content c) {
    return TINTS.getOrDefault(c.category(), new Color(0x062A5C));
  }

  private static void background(
      Graphics2D g, int w, int h, Color tint, float cx, float cy, float radius) {
    g.setColor(Color.BLACK);
    g.fillRect(0, 0, w, h);
    g.setPaint(
        new RadialGradientPaint(
            cx,
            cy,
            radius,
            new float[] {0f, 1f},
            new Color[] {new Color(0xD4, 0xFF, 0x3A, 70), new Color(0xD4, 0xFF, 0x3A, 0)}));
    g.fillRect(0, 0, w, h);
    g.setPaint(
        new RadialGradientPaint(
            w * 0.15f,
            h * 0.95f,
            Math.max(w, h) * 0.6f,
            new float[] {0f, 1f},
            new Color[] {withAlpha(tint, 150), withAlpha(tint, 0)}));
    g.fillRect(0, 0, w, h);
  }

  private static void brand(Graphics2D g, int x, int y, int size, int fontSize) {
    BufferedImage icon = Fonts.ICON;
    Shape clip = new RoundRectangle2D.Float(x, y, size, size, size * 0.48f, size * 0.48f);
    if (icon != null) {
      Shape old = g.getClip();
      g.clip(clip);
      g.drawImage(icon, x, y, size, size, null);
      g.setClip(old);
    } else {
      g.setColor(CARD);
      g.fill(clip);
    }
    g.setColor(TEXT);
    g.setFont(Fonts.bold(fontSize));
    FontMetrics fm = g.getFontMetrics();
    g.drawString(
        "NewsHertz", x + size + size / 4, y + (size + fm.getAscent() - fm.getDescent()) / 2);
  }

  /** Foto de capa cortada para preencher, ou um bloco na cor da categoria quando não há foto. */
  private static void media(
      Graphics2D g,
      Shape clip,
      Rectangle2D.Float box,
      BufferedImage cover,
      Content c,
      int labelSize) {
    Shape old = g.getClip();
    g.clip(clip);
    if (cover != null) {
      double scale =
          Math.max(box.width / cover.getWidth(), box.height / (double) cover.getHeight());
      int dw = (int) Math.ceil(cover.getWidth() * scale);
      int dh = (int) Math.ceil(cover.getHeight() * scale);
      int dx = (int) (box.x + (box.width - dw) / 2);
      int dy = (int) (box.y + (box.height - dh) / 2);
      g.drawImage(cover, dx, dy, dw, dh, null);
      // Escurece a base para a foto não brigar com o cartão.
      g.setPaint(
          new GradientPaint(
              0,
              box.y + box.height * 0.55f,
              new Color(0, 0, 0, 0),
              0,
              box.y + box.height,
              new Color(0x1C, 0x1C, 0x1E, 170)));
      g.fill(box);
    } else {
      Color tint = tint(c);
      g.setPaint(
          new GradientPaint(
              box.x, box.y, tint.brighter(), box.x + box.width, box.y + box.height, tint.darker()));
      g.fill(box);
      // Rótulo grande e translúcido, como nos cards sem foto do app.
      g.setFont(Fonts.bold(labelSize));
      g.setColor(new Color(0xD4, 0xFF, 0x3A, 60));
      String label = clean(c.label(), Fonts.BOLD);
      FontMetrics fm = g.getFontMetrics();
      List<String> lines = wrap(fm, label, (int) box.width - 60, 2);
      int y =
          (int) (box.y + box.height - 40 - (lines.size() - 1) * fm.getHeight() - fm.getDescent());
      for (String line : lines) {
        g.drawString(line, box.x + 40, y);
        y += fm.getHeight();
      }
    }
    g.setClip(old);
  }

  /** Foto cortada para preencher a caixa inteira. */
  private static void cover(Graphics2D g, BufferedImage cover, Rectangle2D.Float box) {
    double scale = Math.max(box.width / cover.getWidth(), box.height / (double) cover.getHeight());
    int dw = (int) Math.ceil(cover.getWidth() * scale);
    int dh = (int) Math.ceil(cover.getHeight() * scale);
    g.drawImage(
        cover,
        (int) (box.x + (box.width - dw) / 2),
        (int) (box.y + (box.height - dh) / 2),
        dw,
        dh,
        null);
  }

  /** Editoria em lima e, se for o caso, o selo "1º no Brasil" (a medalha do Strava). */
  private static void kicker(Graphics2D g, Content c, int x, int y, int h) {
    Font font = tracked(Fonts.bold(32), 0.06f);
    int width = pill(g, upper(c.label()), font, x, y, h);
    if (c.firstInBrazil()) outlinePill(g, "1º NO BRASIL", font, x + width + 16, y, h);
  }

  private static void kickerCentered(Graphics2D g, Content c, int cx, int y, int h) {
    Font font = tracked(Fonts.bold(32), 0.06f);
    FontMetrics fm = g.getFontMetrics(font);
    String label = upper(c.label());
    int first = Math.min(fm.stringWidth(label) + h, 700);
    int total = first + (c.firstInBrazil() ? 16 + fm.stringWidth("1º NO BRASIL") + h : 0);
    int x = cx - total / 2;
    pill(g, label, font, x, y, h);
    if (c.firstInBrazil()) outlinePill(g, "1º NO BRASIL", font, x + first + 16, y, h);
  }

  private static void drawLines(
      Graphics2D g, Fitted fitted, Color color, int x, int y, boolean centered) {
    g.setColor(color);
    g.setFont(fitted.font());
    FontMetrics fm = g.getFontMetrics();
    for (String line : fitted.lines()) {
      if (centered) centered(g, line, x, y + fm.getAscent());
      else g.drawString(line, x, y + fm.getAscent());
      y += fitted.lineHeight();
    }
  }

  private static void divider(Graphics2D g, int x, int y, int width) {
    g.setColor(new Color(255, 255, 255, 40));
    g.fillRect(x, y, width, 2);
  }

  private static final int STAT_LABEL = 28;
  private static final int STAT_VALUE = 72;

  private static int statsHeight(Content c) {
    return c.stats().isEmpty() ? 0 : STAT_LABEL + 14 + Math.round(STAT_VALUE * 0.86f);
  }

  /** Números lado a lado, rótulo pequeno em cima e valor grande embaixo, como no Strava. */
  private static void statsRow(
      Graphics2D g, List<Stat> stats, int x, int y, int width, boolean centered) {
    if (stats.isEmpty()) return;
    int col = width / stats.size();
    // No sticker o rótulo é negrito: precisa ler sobre a foto do leitor.
    Font label =
        tracked((centered ? Fonts.BOLD : Fonts.REGULAR).deriveFont((float) STAT_LABEL), 0.12f);
    int labelAscent = g.getFontMetrics(label).getAscent();
    for (int i = 0; i < stats.size(); i++) {
      Stat stat = stats.get(i);
      int left = x + i * col;
      int cx = left + col / 2;
      g.setFont(label);
      g.setColor(centered ? new Color(255, 255, 255, 210) : MUTED);
      String text = upper(stat.label());
      if (centered) centered(g, text, cx, y + labelAscent);
      else g.drawString(text, left, y + labelAscent);
      Font value = fitFont(g, stat.value(), Fonts.BOLD, STAT_VALUE, 40, col - 24);
      g.setFont(value);
      g.setColor(Color.WHITE);
      int baseline = y + labelAscent + 14 + Math.round(STAT_VALUE * 0.74f);
      if (centered) centered(g, stat.value(), cx, baseline);
      else g.drawString(stat.value(), left, baseline);
    }
  }

  /** Maior tamanho (de max até min) em que o texto cabe numa linha de {@code width}. */
  private static Font fitFont(Graphics2D g, String text, Font base, int max, int min, int width) {
    for (int size = max; size > min; size -= 2) {
      Font font = base.deriveFont((float) size);
      if (g.getFontMetrics(font).stringWidth(text) <= width) return font;
    }
    return base.deriveFont((float) min);
  }

  private static Font tracked(Font font, float tracking) {
    return font.deriveFont(Map.of(java.awt.font.TextAttribute.TRACKING, tracking));
  }

  private static void brandCentered(Graphics2D g, int cx, int y, int size, int fontSize) {
    FontMetrics fm = g.getFontMetrics(Fonts.bold(fontSize));
    int total = size + size / 4 + fm.stringWidth("NewsHertz");
    brand(g, cx - total / 2, y, size, fontSize);
  }

  /** Sombra suave atrás do sticker, para o branco ler sobre foto clara ou escura. */
  private static BufferedImage withShadow(BufferedImage layer) {
    int w = layer.getWidth();
    int h = layer.getHeight();
    int[] pixels = layer.getRGB(0, 0, w, h, null, 0, w);
    for (int i = 0; i < pixels.length; i++) pixels[i] = pixels[i] >>> 24;
    int[] shadow = boxBlur(boxBlur(pixels, w, h, 10), w, h, 10);
    for (int i = 0; i < shadow.length; i++) shadow[i] = Math.min(255, shadow[i] * 9 / 10) << 24;
    var out = new BufferedImage(w, h, BufferedImage.TYPE_INT_ARGB);
    out.setRGB(0, 0, w, h, shadow, 0, w);
    Graphics2D g = out.createGraphics();
    g.drawImage(layer, 0, 0, null);
    g.dispose();
    return out;
  }

  /** Desfoque em caixa separável (horizontal e depois vertical) sobre um canal só. */
  static int[] boxBlur(int[] src, int w, int h, int r) {
    int[] tmp = new int[src.length];
    int[] out = new int[src.length];
    int span = r * 2 + 1;
    for (int y = 0; y < h; y++) {
      int sum = 0;
      for (int x = -r; x <= r; x++) sum += src[y * w + Math.min(w - 1, Math.max(0, x))];
      for (int x = 0; x < w; x++) {
        tmp[y * w + x] = sum / span;
        sum += src[y * w + Math.min(w - 1, x + r + 1)] - src[y * w + Math.max(0, x - r)];
      }
    }
    for (int x = 0; x < w; x++) {
      int sum = 0;
      for (int y = -r; y <= r; y++) sum += tmp[Math.min(h - 1, Math.max(0, y)) * w + x];
      for (int y = 0; y < h; y++) {
        out[y * w + x] = sum / span;
        sum += tmp[Math.min(h - 1, y + r + 1) * w + x] - tmp[Math.max(0, y - r) * w + x];
      }
    }
    return out;
  }

  private static int pill(Graphics2D g, String text, Font font, int x, int y, int h) {
    g.setFont(font);
    FontMetrics fm = g.getFontMetrics();
    int pad = h / 2;
    int w = Math.min(fm.stringWidth(text) + pad * 2, 700);
    g.setColor(LIME);
    g.fill(new RoundRectangle2D.Float(x, y, w, h, h, h));
    g.setColor(ON_LIME);
    g.drawString(
        fitWidth(fm, text, w - pad * 2), x + pad, y + (h + fm.getAscent() - fm.getDescent()) / 2);
    return w;
  }

  private static void outlinePill(Graphics2D g, String text, Font font, int x, int y, int h) {
    g.setFont(font);
    FontMetrics fm = g.getFontMetrics();
    int pad = h / 2;
    int w = fm.stringWidth(text) + pad * 2;
    g.setColor(LIME);
    g.setStroke(new BasicStroke(3f));
    g.draw(new RoundRectangle2D.Float(x + 1.5f, y + 1.5f, w - 3, h - 3, h, h));
    g.drawString(text, x + pad, y + (h + fm.getAscent() - fm.getDescent()) / 2);
  }

  private static void ctaLeft(Graphics2D g, String text, Font font, int x, int y, int h) {
    g.setFont(font);
    FontMetrics fm = g.getFontMetrics();
    String label = font.canDisplayUpTo(text + "  →") == -1 ? text + "  →" : text;
    int w = fm.stringWidth(label) + h;
    g.setColor(LIME);
    g.fill(new RoundRectangle2D.Float(x, y, w, h, h, h));
    g.setColor(ON_LIME);
    g.drawString(label, x + h / 2, y + (h + fm.getAscent() - fm.getDescent()) / 2);
  }

  private static void centered(Graphics2D g, String text, int cx, int baseline) {
    g.drawString(text, cx - g.getFontMetrics().stringWidth(text) / 2, baseline);
  }

  private static Shape leftRounded(int x, int y, int w, int h, int r) {
    var area = new Area(new RoundRectangle2D.Float(x, y, w + r, h, r, r));
    area.intersect(new Area(new Rectangle2D.Float(x, y, w, h)));
    return area;
  }

  private static Color withAlpha(Color c, int alpha) {
    return new Color(c.getRed(), c.getGreen(), c.getBlue(), alpha);
  }

  // ---------------------------------------------------------------- texto

  record Fitted(Font font, List<String> lines, int lineHeight) {}

  /** Maior fonte (de max até min) em que o texto cabe em maxLines; no mínimo, corta com "…". */
  static Fitted fit(
      Graphics2D g, String text, Font base, int max, int min, int width, int maxLines) {
    for (int size = max; size >= min; size -= 2) {
      Font font = base.deriveFont((float) size);
      FontMetrics fm = g.getFontMetrics(font);
      List<String> lines = wrap(fm, text, width, Integer.MAX_VALUE);
      if (lines.size() <= maxLines) return new Fitted(font, lines, lineHeight(size));
    }
    Font font = base.deriveFont((float) min);
    return new Fitted(font, wrap(g.getFontMetrics(font), text, width, maxLines), lineHeight(min));
  }

  private static int lineHeight(int size) {
    return Math.round(size * 1.16f);
  }

  /**
   * Quebra por palavras; palavra maior que a linha é partida. Passou de maxLines, termina em "…".
   */
  static List<String> wrap(FontMetrics fm, String text, int width, int maxLines) {
    List<String> lines = new ArrayList<>();
    StringBuilder line = new StringBuilder();
    for (String word : text.strip().split("\\s+")) {
      if (word.isEmpty()) continue;
      String candidate = line.isEmpty() ? word : line + " " + word;
      if (fm.stringWidth(candidate) <= width) {
        line.setLength(0);
        line.append(candidate);
        continue;
      }
      if (!line.isEmpty()) {
        lines.add(line.toString());
        line.setLength(0);
      }
      while (word.length() > 1 && fm.stringWidth(word) > width) {
        int cut = word.length() - 1;
        while (cut > 1 && fm.stringWidth(word.substring(0, cut)) > width) cut--;
        lines.add(word.substring(0, cut));
        word = word.substring(cut);
      }
      line.append(word);
    }
    if (!line.isEmpty()) lines.add(line.toString());
    if (lines.size() <= maxLines) return lines;
    List<String> kept = new ArrayList<>(lines.subList(0, maxLines));
    kept.set(maxLines - 1, ellipsize(fm, kept.get(maxLines - 1), width));
    return kept;
  }

  private static String ellipsize(FontMetrics fm, String line, int width) {
    String text = line;
    while (!text.isEmpty() && fm.stringWidth(text + "…") > width) {
      text = text.substring(0, text.length() - 1);
    }
    return text.stripTrailing() + "…";
  }

  private static String fitWidth(FontMetrics fm, String text, int width) {
    return fm.stringWidth(text) <= width ? text : ellipsize(fm, text, width);
  }

  private static String upper(String text) {
    return text.toUpperCase(java.util.Locale.forLanguageTag("pt-BR"));
  }

  /**
   * Tira controles e o que a fonte não desenha (emoji, por exemplo), para não virar quadradinho.
   */
  static String clean(String text, Font font) {
    if (text == null) return "";
    var out = new StringBuilder(text.length());
    text.codePoints()
        .forEach(
            cp -> {
              if (Character.isWhitespace(cp) || Character.isISOControl(cp)) out.append(' ');
              else if (font.canDisplay(cp)) out.appendCodePoint(cp);
            });
    return out.toString().replaceAll("\\s+", " ").strip();
  }

  // ---------------------------------------------------------------- recursos

  static final class Fonts {
    static final Font BOLD = load("/fonts/roboto-bold.ttf");
    static final Font REGULAR = load("/fonts/roboto-regular.ttf");
    static final BufferedImage ICON = icon();

    static Font bold(int size) {
      return BOLD.deriveFont((float) size);
    }

    static Font regular(int size) {
      return REGULAR.deriveFont((float) size);
    }

    private static Font load(String path) {
      try (InputStream in = SharePanel.class.getResourceAsStream(path)) {
        if (in == null) throw new IllegalStateException("Fonte não encontrada: " + path);
        return Font.createFont(Font.TRUETYPE_FONT, in);
      } catch (IOException | FontFormatException error) {
        throw new IllegalStateException("Fonte inválida: " + path, error);
      }
    }

    private static BufferedImage icon() {
      try (InputStream in = SharePanel.class.getResourceAsStream("/share/app-icon.png")) {
        return in == null ? null : ImageIO.read(in);
      } catch (IOException error) {
        return null;
      }
    }
  }
}
