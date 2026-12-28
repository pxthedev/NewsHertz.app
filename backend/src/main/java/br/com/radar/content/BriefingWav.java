package br.com.radar.content;

import java.io.InputStream;
import java.util.List;
import java.util.function.IntFunction;
import org.springframework.core.io.AbstractResource;

/**
 * WAV montado na hora a partir dos trechos do briefing. Só um trecho fica na memória por vez, e
 * pular para o meio (Range do player) não carrega os trechos anteriores.
 */
final class BriefingWav extends AbstractResource {
  private final byte[] header;
  private final List<Integer> sizes;
  private final IntFunction<byte[]> loader;
  private final long length;

  BriefingWav(int sampleRate, List<Integer> sizes, IntFunction<byte[]> loader) {
    int pcm = sizes.stream().mapToInt(Integer::intValue).sum();
    this.header = ArticleAudio.wavHeader(pcm, sampleRate);
    this.sizes = sizes;
    this.loader = loader;
    this.length = (long) header.length + pcm;
  }

  @Override
  public long contentLength() {
    return length;
  }

  @Override
  public boolean exists() {
    return true;
  }

  @Override
  public String getDescription() {
    return "briefing";
  }

  @Override
  public InputStream getInputStream() {
    return new Parts();
  }

  private final class Parts extends InputStream {
    /** Parte atual: 0 é o cabeçalho; as outras, os trechos. */
    private int part;

    private int offset;
    private byte[] data = header;

    private int size(int index) {
      return index == 0 ? header.length : sizes.get(index - 1);
    }

    /** Passa para a próxima parte quando a atual acabou; falso no fim do áudio. */
    private boolean available(boolean load) {
      while (part <= sizes.size() && offset >= size(part)) {
        part++;
        offset = 0;
        data = null;
      }
      if (part > sizes.size()) return false;
      if (load && data == null) {
        data = loader.apply(part - 1);
        if (data == null || data.length != size(part))
          throw new IllegalStateException("Trecho do briefing indisponível.");
      }
      return true;
    }

    @Override
    public int read() {
      if (!available(true)) return -1;
      return data[offset++] & 0xff;
    }

    @Override
    public int read(byte[] target, int at, int count) {
      if (count == 0) return 0;
      if (!available(true)) return -1;
      int n = Math.min(count, data.length - offset);
      System.arraycopy(data, offset, target, at, n);
      offset += n;
      return n;
    }

    @Override
    public long skip(long count) {
      long left = Math.max(0, count);
      while (left > 0 && available(false)) {
        int n = (int) Math.min(left, size(part) - offset);
        offset += n;
        left -= n;
      }
      return Math.max(0, count) - left;
    }
  }
}
