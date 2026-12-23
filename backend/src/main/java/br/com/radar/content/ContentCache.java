package br.com.radar.content;

import com.github.benmanes.caffeine.cache.Cache;
import com.github.benmanes.caffeine.cache.Caffeine;
import java.time.Duration;
import java.util.List;
import java.util.Optional;
import java.util.function.Supplier;
import org.springframework.beans.factory.annotation.Value;
import org.springframework.stereotype.Component;
import org.springframework.transaction.support.TransactionSynchronization;
import org.springframework.transaction.support.TransactionSynchronizationManager;

/**
 * Cache curto dos agregados de conteúdo (home, tópicos, Explorar, destaque). Eles são iguais para
 * todos os leitores e varrem a semana de matérias a cada chamada; com muitos leitores ao mesmo
 * tempo, uma única consulta atende todos dentro da janela. Pedidos simultâneos da mesma chave
 * esperam a mesma consulta em vez de repeti-la. Salvar ou apagar matéria limpa o cache.
 *
 * <p>{@code radar.cache.content-seconds=0} desliga o cache.
 */
@Component
public class ContentCache {
  private final Cache<String, Optional<Object>> cache;

  /** Topo do feed por combinação de tópicos. Guarda matérias inteiras, por isso o limite baixo. */
  private final Cache<String, List<ContentModels.Article>> feeds;

  public ContentCache(@Value("${radar.cache.content-seconds:60}") long seconds) {
    cache =
        seconds <= 0
            ? null
            : Caffeine.newBuilder()
                .expireAfterWrite(Duration.ofSeconds(seconds))
                .maximumSize(2_000)
                .build();
    feeds =
        seconds <= 0
            ? null
            : Caffeine.newBuilder()
                .expireAfterWrite(Duration.ofSeconds(seconds))
                .maximumSize(64)
                .build();
  }

  @SuppressWarnings("unchecked")
  public <T> T get(String key, Supplier<T> loader) {
    if (cache == null) return loader.get();
    return (T) cache.get(key, k -> Optional.ofNullable(loader.get())).orElse(null);
  }

  public List<ContentModels.Article> feed(
      String key, Supplier<List<ContentModels.Article>> loader) {
    return feeds == null ? loader.get() : feeds.get(key, k -> loader.get());
  }

  /**
   * Limpa tudo. Dentro de uma transação, limpa de novo depois do commit: até lá, outra leitura
   * poderia guardar de novo a versão antiga.
   */
  public void invalidateAll() {
    clear();
    if (TransactionSynchronizationManager.isSynchronizationActive())
      TransactionSynchronizationManager.registerSynchronization(
          new TransactionSynchronization() {
            @Override
            public void afterCommit() {
              clear();
            }
          });
  }

  private void clear() {
    if (cache != null) cache.invalidateAll();
    if (feeds != null) feeds.invalidateAll();
  }
}
