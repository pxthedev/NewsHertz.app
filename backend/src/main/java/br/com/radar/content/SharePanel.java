package br.com.radar.content;

import java.awt.AlphaComposite;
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

  /** O que vai no painel, já extraído da matéria. */
  public record Content(
      String title, String category, String label, String meta, boolean firstInBrazil) {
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
          article.firstInBrazil());
    }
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
    BufferedImage image = render(content, cover, format);
    var out = new ByteArrayOutputStream(256 * 1024);
    try {
      if (!ImageIO.write(image, "png", out)) throw new IOException("sem encoder PNG");
    } catch (IOException error) {
      throw new UncheckedIOException(error);
    }
    return out.toByteArray();
  }

  public static BufferedImage render(Content content, BufferedImage cover, Format format) {
    var image = new BufferedImage(format.width, format.height, BufferedImage.TYPE_INT_RGB);
    Graphics2D g = image.createGraphics();
    try {
      g.setRenderingHint(RenderingHints.KEY_ANTIALIASING, RenderingHints.VALUE_ANTIALIAS_ON);
      g.setRenderingHint(
          RenderingHints.KEY_TEXT_ANTIALIASING, RenderingHints.VALUE_TEXT_ANTIALIAS_ON);
      g.setRenderingHint(
          RenderingHints.KEY_FRACTIONALMETRICS, RenderingHints.VALUE_FRACTIONALMETRICS_ON);
      g.setRenderingHint(RenderingHints.KEY_RENDERING, RenderingHints.VALUE_RENDER_QUALITY);
      g.setRenderingHint(
          RenderingHints.KEY_INTERPOLATION, RenderingHints.VALUE_INTERPOLATION_BICUBIC);
      if (format == Format.STORY) story(g, content, cover);
      else og(g, content, cover);
    } finally {
      g.dispose();
    }
    return image;
  }

  // ---------------------------------------------------------------- Stories 1080×1920

  private static void story(Graphics2D g, Content c, BufferedImage cover) {
    int w = Format.STORY.width;
    int h = Format.STORY.height;
    background(g, w, h, tint(c), 540, 560, 1050);

    // Marca no topo.
    brand(g, 72, 150, 76, 54);

    int cardX = 72;
    int cardW = w - 144;
    int pad = 60;
    int innerW = cardW - pad * 2;
    int mediaH = cover != null ? 600 : 300;

    Font pillFont = Fonts.bold(34);
    String pill = upper(c.label());
    int pillH = 64;
    String title = clean(c.title(), Fonts.BOLD);
    int maxLines = cover != null ? 6 : 8;
    Fitted fitted = fit(g, title, Fonts.BOLD, 78, 50, innerW, maxLines);
    Font metaFont = Fonts.regular(34);
    List<String> metaLines =
        wrap(g.getFontMetrics(metaFont), clean(c.meta(), Fonts.REGULAR), innerW, 2);
    int metaLineH = g.getFontMetrics(metaFont).getHeight();

    int titleH = fitted.lines().size() * fitted.lineHeight();
    int cardH = mediaH + pad + pillH + 40 + titleH + 36 + metaLines.size() * metaLineH + pad;

    int ctaH = 116;
    int block = cardH + 64 + ctaH + 28 + 40;
    // Fica entre a marca e a área de baixo, que o Instagram usa para o sticker do link.
    int top = Math.max(270, 270 + (1620 - 270 - block) / 2);

    var card = new RoundRectangle2D.Float(cardX, top, cardW, cardH, 64, 64);
    shadow(g, card, 40);
    g.setColor(CARD);
    g.fill(card);

    Shape mediaClip = topRounded(cardX, top, cardW, mediaH, 64);
    media(g, mediaClip, new Rectangle2D.Float(cardX, top, cardW, mediaH), cover, c, 150);

    int y = top + mediaH + pad;
    int pillW = pill(g, pill, pillFont, cardX + pad, y, pillH);
    if (c.firstInBrazil()) {
      outlinePill(g, "1º NO BRASIL", pillFont, cardX + pad + pillW + 16, y, pillH);
    }
    y += pillH + 40;

    g.setColor(TEXT);
    g.setFont(fitted.font());
    FontMetrics fm = g.getFontMetrics();
    for (String line : fitted.lines()) {
      g.drawString(line, cardX + pad, y + fm.getAscent());
      y += fitted.lineHeight();
    }
    y += 36;
    g.setColor(MUTED);
    g.setFont(metaFont);
    FontMetrics mm = g.getFontMetrics();
    for (String line : metaLines) {
      g.drawString(line, cardX + pad, y + mm.getAscent());
      y += metaLineH;
    }

    g.setColor(new Color(255, 255, 255, 22));
    g.setStroke(new BasicStroke(2f));
    g.draw(card);

    int ctaY = top + cardH + 64;
    cta(g, "Leia no NewsHertz", Fonts.bold(46), w / 2, ctaY, ctaH, true);
    g.setColor(MUTED);
    g.setFont(Fonts.regular(30));
    centered(g, SharedArticleController.HOST.replace("https://", ""), w / 2, ctaY + ctaH + 28 + 30);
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

  private static void cta(
      Graphics2D g, String text, Font font, int cx, int y, int h, boolean arrow) {
    g.setFont(font);
    FontMetrics fm = g.getFontMetrics();
    String label = arrow && font.canDisplayUpTo(text + "  →") == -1 ? text + "  →" : text;
    int w = fm.stringWidth(label) + h;
    var shape = new RoundRectangle2D.Float(cx - w / 2f, y, w, h, h, h);
    g.setColor(LIME);
    g.fill(shape);
    g.setColor(ON_LIME);
    centered(g, label, cx, y + (h + fm.getAscent() - fm.getDescent()) / 2);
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

  private static void shadow(Graphics2D g, Shape shape, int spread) {
    var old = g.getComposite();
    for (int i = spread; i > 0; i -= 8) {
      g.setComposite(AlphaComposite.getInstance(AlphaComposite.SRC_OVER, 0.05f));
      g.setColor(Color.BLACK);
      var b = shape.getBounds2D();
      g.fill(
          new RoundRectangle2D.Double(
              b.getX() - i / 2.0,
              b.getY() + i / 3.0,
              b.getWidth() + i,
              b.getHeight() + i / 2.0,
              80,
              80));
    }
    g.setComposite(old);
  }

  private static Shape topRounded(int x, int y, int w, int h, int r) {
    var area = new Area(new RoundRectangle2D.Float(x, y, w, h + r, r, r));
    area.intersect(new Area(new Rectangle2D.Float(x, y, w, h)));
    return area;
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
