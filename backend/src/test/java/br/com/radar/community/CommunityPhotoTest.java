package br.com.radar.community;

import static org.assertj.core.api.Assertions.assertThat;
import static org.assertj.core.api.Assertions.assertThatThrownBy;

import br.com.radar.common.ApiException;
import java.awt.Color;
import java.awt.image.BufferedImage;
import java.io.ByteArrayInputStream;
import java.io.ByteArrayOutputStream;
import java.nio.charset.StandardCharsets;
import java.util.Base64;
import javax.imageio.ImageIO;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.params.ParameterizedTest;
import org.junit.jupiter.params.provider.CsvSource;

class CommunityPhotoTest {
  /** Metade esquerda vermelha e metade direita azul. */
  private static byte[] image(int width, int height, String format) throws Exception {
    var image = new BufferedImage(width, height, BufferedImage.TYPE_INT_RGB);
    var g = image.createGraphics();
    g.setColor(Color.RED);
    g.fillRect(0, 0, width / 2, height);
    g.setColor(Color.BLUE);
    g.fillRect(width / 2, 0, width - width / 2, height);
    g.dispose();
    var out = new ByteArrayOutputStream();
    ImageIO.write(image, format, out);
    return out.toByteArray();
  }

  /** O JPEG com um bloco EXIF que diz como girar e traz um texto que não pode vazar. */
  private static byte[] withExif(byte[] jpeg, int orientation) throws Exception {
    var tiff = new ByteArrayOutputStream();
    tiff.write(new byte[] {'M', 'M', 0, 42, 0, 0, 0, 8, 0, 1});
    tiff.write(new byte[] {0x01, 0x12, 0, 3, 0, 0, 0, 1, 0, (byte) orientation, 0, 0});
    tiff.write(new byte[4]);
    tiff.write("GPS-SECRETO".getBytes(StandardCharsets.US_ASCII));
    var out = new ByteArrayOutputStream();
    out.write(jpeg, 0, 2);
    int size = 2 + 6 + tiff.size();
    out.write(new byte[] {(byte) 0xff, (byte) 0xe1, (byte) (size >> 8), (byte) size});
    out.write(new byte[] {'E', 'x', 'i', 'f', 0, 0});
    out.write(tiff.toByteArray());
    out.write(jpeg, 2, jpeg.length - 2);
    return out.toByteArray();
  }

  private static CommunityPhoto read(byte[] bytes) {
    return CommunityPhoto.read(Base64.getEncoder().encodeToString(bytes));
  }

  @Test
  void shrinksAndKeepsTheProportion() throws Exception {
    var photo = read(image(3000, 1500, "png"));
    assertThat(photo.width()).isEqualTo(1280);
    assertThat(photo.height()).isEqualTo(640);
    var small = read(image(200, 100, "jpeg"));
    assertThat(small.width()).isEqualTo(200);
  }

  /** Onde o vermelho (lado esquerdo do original) tem que parar em cada orientação. */
  @ParameterizedTest
  @CsvSource({"1,left", "2,right", "3,right", "4,left", "5,top", "6,top", "7,bottom", "8,bottom"})
  void turnsPhonePhotosUprightAndDropsMetadata(int orientation, String red) throws Exception {
    var photo = read(withExif(image(200, 100, "jpeg"), orientation));
    boolean sideways = orientation >= 5;
    assertThat(photo.width()).isEqualTo(sideways ? 100 : 200);
    assertThat(photo.height()).isEqualTo(sideways ? 200 : 100);
    assertThat(new String(photo.jpeg(), StandardCharsets.ISO_8859_1))
        .doesNotContain("GPS-SECRETO")
        .doesNotContain("Exif");
    var image = ImageIO.read(new ByteArrayInputStream(photo.jpeg()));
    int w = photo.width(), h = photo.height();
    int rgb =
        switch (red) {
          case "left" -> image.getRGB(w / 4, h / 2);
          case "right" -> image.getRGB(w * 3 / 4, h / 2);
          case "top" -> image.getRGB(w / 2, h / 4);
          default -> image.getRGB(w / 2, h * 3 / 4);
        };
    assertThat(new Color(rgb).getRed()).isGreaterThan(200);
    assertThat(new Color(rgb).getBlue()).isLessThan(60);
  }

  @Test
  void refusesWhatIsNotAPhoto() throws Exception {
    assertThatThrownBy(() -> CommunityPhoto.read("não é base64")).isInstanceOf(ApiException.class);
    assertThatThrownBy(() -> read("<svg/>".getBytes(StandardCharsets.UTF_8)))
        .isInstanceOf(ApiException.class);
    byte[] gif = image(10, 10, "gif");
    assertThatThrownBy(() -> read(gif)).isInstanceOf(ApiException.class);
    byte[] cut = java.util.Arrays.copyOf(image(400, 400, "png"), 60);
    assertThatThrownBy(() -> read(cut)).isInstanceOf(ApiException.class);
    // Arquivo pequeno que abriria uma imagem gigante.
    byte[] bomb = image(5000, 4000, "png");
    assertThat(bomb.length).isLessThan(CommunityPhoto.MAX_BYTES);
    assertThatThrownBy(() -> read(bomb)).isInstanceOf(ApiException.class);
  }
}
