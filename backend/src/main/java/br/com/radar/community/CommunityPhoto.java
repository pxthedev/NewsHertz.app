package br.com.radar.community;

import br.com.radar.common.ApiException;
import java.awt.Color;
import java.awt.RenderingHints;
import java.awt.geom.AffineTransform;
import java.awt.image.BufferedImage;
import java.io.ByteArrayInputStream;
import java.io.ByteArrayOutputStream;
import java.io.IOException;
import java.util.Base64;
import java.util.List;
import java.util.Locale;
import java.util.Set;
import java.util.concurrent.Semaphore;
import javax.imageio.IIOImage;
import javax.imageio.ImageIO;
import javax.imageio.ImageWriteParam;
import javax.imageio.stream.MemoryCacheImageInputStream;
import javax.imageio.stream.MemoryCacheImageOutputStream;

/**
 * Foto de uma publicação, pronta para guardar. A imagem enviada nunca é guardada como veio: ela é
 * desenhada de novo em JPEG, o que reduz o tamanho e apaga os metadados (como o local da foto).
 */
public record CommunityPhoto(byte[] jpeg, int width, int height) {
  public static final int MAX_PER_POST = 4;

  /** Limite de cada foto recebida. O app já manda reduzida; sobra espaço para um PNG. */
  static final int MAX_BYTES = 4 * 1024 * 1024;

  /** Tamanho de cada foto em Base64, para recusar antes de decodificar. */
  static final int MAX_BASE64 = MAX_BYTES / 3 * 4 + 4;

  static final int MAX_SIDE = 1280;
  private static final int MAX_PIXELS = 13_000_000;
  private static final float QUALITY = 0.8f;

  /** Abrir uma imagem ocupa memória: poucas de cada vez no servidor inteiro. */
  private static final Semaphore SLOTS = new Semaphore(2);

  static List<CommunityPhoto> readAll(List<String> photos) {
    if (photos == null || photos.isEmpty()) return List.of();
    return photos.stream().map(CommunityPhoto::read).toList();
  }

  static CommunityPhoto read(String base64) {
    byte[] bytes;
    try {
      bytes = Base64.getDecoder().decode(base64);
    } catch (IllegalArgumentException e) {
      throw invalid();
    }
    if (bytes.length == 0 || bytes.length > MAX_BYTES) throw invalid();
    SLOTS.acquireUninterruptibly();
    try {
      return encode(draw(decode(bytes), orientation(bytes)));
    } catch (IOException | RuntimeException e) {
      throw invalid();
    } finally {
      SLOTS.release();
    }
  }

  private static BufferedImage decode(byte[] bytes) throws IOException {
    try (var input = new MemoryCacheImageInputStream(new ByteArrayInputStream(bytes))) {
      var readers = ImageIO.getImageReaders(input);
      if (!readers.hasNext()) throw invalid();
      var reader = readers.next();
      try {
        if (!Set.of("jpeg", "png").contains(reader.getFormatName().toLowerCase(Locale.ROOT)))
          throw invalid();
        reader.setInput(input, true, true);
        long pixels = (long) reader.getWidth(0) * reader.getHeight(0);
        if (pixels < 1 || pixels > MAX_PIXELS) throw invalid();
        return reader.read(0);
      } finally {
        reader.dispose();
      }
    }
  }

  /** Reduz e gira a imagem para a posição certa, sobre fundo branco (PNG transparente). */
  private static BufferedImage draw(BufferedImage source, int orientation) {
    boolean sideways = orientation >= 5;
    int w = source.getWidth(), h = source.getHeight();
    double scale = Math.min(1, MAX_SIDE / (double) Math.max(w, h));
    // Reduções grandes de uma vez só perdem detalhe: vai pela metade até chegar perto.
    while (scale < 0.5) {
      source = resize(source, Math.max(1, w / 2), Math.max(1, h / 2));
      w = source.getWidth();
      h = source.getHeight();
      scale = Math.min(1, MAX_SIDE / (double) Math.max(w, h));
    }
    int width = Math.max(1, (int) Math.round(w * scale));
    int height = Math.max(1, (int) Math.round(h * scale));
    var upright =
        new BufferedImage(
            sideways ? height : width, sideways ? width : height, BufferedImage.TYPE_INT_RGB);
    var g = upright.createGraphics();
    try {
      g.setColor(Color.WHITE);
      g.fillRect(0, 0, upright.getWidth(), upright.getHeight());
      g.setRenderingHint(
          RenderingHints.KEY_INTERPOLATION, RenderingHints.VALUE_INTERPOLATION_BILINEAR);
      g.setRenderingHint(RenderingHints.KEY_RENDERING, RenderingHints.VALUE_RENDER_QUALITY);
      g.transform(turn(orientation, width, height));
      g.drawImage(source, 0, 0, width, height, null);
    } finally {
      g.dispose();
    }
    return upright;
  }

  private static BufferedImage resize(BufferedImage source, int width, int height) {
    var result = new BufferedImage(width, height, BufferedImage.TYPE_INT_ARGB);
    var g = result.createGraphics();
    try {
      g.setRenderingHint(
          RenderingHints.KEY_INTERPOLATION, RenderingHints.VALUE_INTERPOLATION_BILINEAR);
      g.drawImage(source, 0, 0, width, height, null);
    } finally {
      g.dispose();
    }
    return result;
  }

  /** Transformação de cada valor da orientação EXIF (1 a 8). */
  private static AffineTransform turn(int orientation, int w, int h) {
    return switch (orientation) {
      case 2 -> new AffineTransform(-1, 0, 0, 1, w, 0);
      case 3 -> new AffineTransform(-1, 0, 0, -1, w, h);
      case 4 -> new AffineTransform(1, 0, 0, -1, 0, h);
      case 5 -> new AffineTransform(0, 1, 1, 0, 0, 0);
      case 6 -> new AffineTransform(0, 1, -1, 0, h, 0);
      case 7 -> new AffineTransform(0, -1, -1, 0, h, w);
      case 8 -> new AffineTransform(0, -1, 1, 0, 0, w);
      default -> new AffineTransform();
    };
  }

  private static CommunityPhoto encode(BufferedImage image) throws IOException {
    var writer = ImageIO.getImageWritersByFormatName("jpeg").next();
    var bytes = new ByteArrayOutputStream();
    try (var output = new MemoryCacheImageOutputStream(bytes)) {
      writer.setOutput(output);
      var params = writer.getDefaultWriteParam();
      params.setCompressionMode(ImageWriteParam.MODE_EXPLICIT);
      params.setCompressionQuality(QUALITY);
      writer.write(null, new IIOImage(image, null, null), params);
    } finally {
      writer.dispose();
    }
    return new CommunityPhoto(bytes.toByteArray(), image.getWidth(), image.getHeight());
  }

  /** Orientação EXIF de um JPEG: celulares guardam a foto deitada e só anotam como girar. */
  static int orientation(byte[] b) {
    if (b.length < 4 || u8(b, 0) != 0xff || u8(b, 1) != 0xd8) return 1;
    int at = 2;
    while (at + 4 <= b.length && u8(b, at) == 0xff) {
      int marker = u8(b, at + 1);
      int size = u8(b, at + 2) << 8 | u8(b, at + 3);
      if (marker == 0xda || size < 2) return 1;
      int start = at + 4, end = Math.min(b.length, at + 2 + size);
      if (marker == 0xe1 && end - start >= 14 && b[start] == 'E' && b[start + 1] == 'x')
        return orientation(b, start + 6, end);
      at += 2 + size;
    }
    return 1;
  }

  private static int orientation(byte[] b, int tiff, int end) {
    boolean little = b[tiff] == 'I';
    long directory = tiff + number(b, tiff + 4, 4, little);
    if (directory + 2 > end) return 1;
    int entries = (int) number(b, (int) directory, 2, little);
    for (int i = 0; i < entries; i++) {
      long entry = directory + 2 + i * 12L;
      if (entry + 12 > end) return 1;
      if (number(b, (int) entry, 2, little) == 0x0112) {
        int value = (int) number(b, (int) entry + 8, 2, little);
        return value >= 1 && value <= 8 ? value : 1;
      }
    }
    return 1;
  }

  private static long number(byte[] b, int at, int size, boolean little) {
    long value = 0;
    for (int i = 0; i < size; i++) value = value << 8 | u8(b, little ? at + size - 1 - i : at + i);
    return value;
  }

  private static int u8(byte[] b, int at) {
    return b[at] & 0xff;
  }

  private static ApiException invalid() {
    return ApiException.invalid("Não consegui ler uma das fotos. Escolha imagens JPG ou PNG.");
  }
}
