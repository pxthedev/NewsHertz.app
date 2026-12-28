package br.com.radar.content;

import jakarta.annotation.PreDestroy;
import java.time.Duration;
import java.util.Comparator;
import java.util.List;
import java.util.Map;
import java.util.concurrent.ConcurrentHashMap;
import java.util.concurrent.Executors;
import java.util.concurrent.ScheduledExecutorService;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.atomic.AtomicBoolean;
import java.util.concurrent.atomic.AtomicLong;
import java.util.concurrent.locks.ReentrantLock;
import java.util.function.Supplier;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.beans.factory.annotation.Value;
import org.springframework.stereotype.Component;
import org.springframework.transaction.support.TransactionSynchronization;
import org.springframework.transaction.support.TransactionSynchronizationManager;

/**
 * Cache curto dos agregados de conteúdo (home, tópicos, Explorar, destaque). Eles são iguais para
 * todos os leitores e varrem a semana de matérias a cada chamada. Pedidos simultâneos da mesma
 * chave esperam a mesma consulta em vez de repeti-la.
 *
 * <p>Quem abre o app não espera a renovação: passada a validade, ou com matéria nova da coleta, a
 * versão guardada é entregue e a nova é buscada em segundo plano. As chaves usadas no último dia
 * ficam sempre prontas. Edição e exclusão ({@link #invalidateAll}) descartam o que está guardado.
 *
 * <p>A consulta roda fora de {@code synchronized} (inclusive o do ConcurrentHashMap, usado pelo
 * Caffeine): no Java 21 ele prende a thread do sistema, e uma virtual thread presa esperando o pool
 * de conexões pode travar o servidor inteiro.
 *
 * <p>{@code radar.cache.content-seconds=0} desliga o cache.
 */
@Component
public class ContentCache {
  private static final Logger log = LoggerFactory.getLogger(ContentCache.class);

  /** Idade máxima do que é entregue sem esperar; só passa disso se a renovação estiver falhando. */
  private static final Duration MAX_STALE = Duration.ofMinutes(10);

  private static final Duration KEEP_WARM = Duration.ofHours(24);
  private static final int MAX_WARM = 30;

  private final long ttl;
  private final Region values = new Region(500);

  /** Topo do feed por combinação de tópicos. Guarda matérias inteiras, por isso o limite baixo. */
  private final Region feeds = new Region(64);

  /** Sobe a cada mudança; o que foi lido antes de {@code discarded} não é mais entregue. */
  private final AtomicLong version = new AtomicLong();

  private final AtomicLong discarded = new AtomicLong();
  private final AtomicBoolean warming = new AtomicBoolean();
  private final ScheduledExecutorService refresher;

  public ContentCache(@Value("${radar.cache.content-seconds:60}") long seconds) {
    ttl = Duration.ofSeconds(seconds).toNanos();
    if (seconds <= 0) {
      refresher = null;
      return;
    }
    refresher =
        Executors.newScheduledThreadPool(
            2, Thread.ofPlatform().daemon().name("content-cache-", 0).factory());
    refresher.scheduleWithFixedDelay(this::warm, 60, 60, TimeUnit.SECONDS);
  }

  @PreDestroy
  void close() {
    if (refresher != null) refresher.shutdownNow();
  }

  public <T> T get(String key, Supplier<T> loader) {
    return refresher == null ? loader.get() : values.get(key, loader);
  }

  public List<ContentModels.Article> feed(
      String key, Supplier<List<ContentModels.Article>> loader) {
    return refresher == null ? loader.get() : feeds.get(key, loader);
  }

  /**
   * Descarta tudo: a próxima leitura já vê a mudança. Dentro de uma transação, descarta de novo
   * depois do commit: até lá, outra leitura poderia guardar de novo a versão antiga.
   */
  public void invalidateAll() {
    afterCommitToo(
        () -> {
          discarded.set(version.incrementAndGet());
          if (refresher != null && warming.compareAndSet(false, true))
            refresher.schedule(this::warmAfterChange, 1, TimeUnit.SECONDS);
        });
  }

  /** Matéria nova ou completada pela coleta: renova em segundo plano, sem esvaziar o cache. */
  public void markChanged() {
    afterCommitToo(version::incrementAndGet);
  }

  private static void afterCommitToo(Runnable change) {
    change.run();
    if (TransactionSynchronizationManager.isSynchronizationActive())
      TransactionSynchronizationManager.registerSynchronization(
          new TransactionSynchronization() {
            @Override
            public void afterCommit() {
              change.run();
            }
          });
  }

  private void warmAfterChange() {
    warming.set(false);
    warm();
  }

  /** Renova o que foi usado há pouco, para a primeira abertura depois de horas não esperar. */
  void warm() {
    values.warm();
    feeds.warm();
  }

  private record Loaded(Object value, long at, long version) {}

  private static final class Slot {
    final ReentrantLock loading = new ReentrantLock();
    final AtomicBoolean refreshing = new AtomicBoolean();
    volatile Supplier<?> loader;
    volatile Loaded loaded;
    volatile long usedAt = System.nanoTime();
  }

  private final class Region {
    final Map<String, Slot> slots = new ConcurrentHashMap<>();
    final int limit;

    Region(int limit) {
      this.limit = limit;
    }

    @SuppressWarnings("unchecked")
    <T> T get(String key, Supplier<T> loader) {
      var slot = slots.get(key);
      if (slot == null) {
        slot = slots.computeIfAbsent(key, k -> new Slot());
        if (slots.size() > limit) evict(slot);
      }
      slot.usedAt = System.nanoTime();
      slot.loader = loader;
      var loaded = slot.loaded;
      if (!deliverable(loaded)) return (T) load(slot, false).value();
      if (!fresh(loaded)) refreshLater(slot);
      return (T) loaded.value();
    }

    private void evict(Slot keep) {
      slots.entrySet().stream()
          .filter(e -> e.getValue() != keep)
          .min(Comparator.comparingLong(e -> e.getValue().usedAt - System.nanoTime()))
          .ifPresent(oldest -> slots.remove(oldest.getKey(), oldest.getValue()));
    }

    private void warm() {
      long now = System.nanoTime();
      slots.values().removeIf(slot -> now - slot.usedAt > KEEP_WARM.toNanos());
      slots.values().stream()
          .sorted(Comparator.comparingLong(slot -> now - slot.usedAt))
          .limit(MAX_WARM)
          .filter(slot -> slot.loader != null && !fresh(slot.loaded))
          .forEach(ContentCache.this::refresh);
    }
  }

  private boolean deliverable(Loaded loaded) {
    return loaded != null
        && loaded.version() >= discarded.get()
        && System.nanoTime() - loaded.at() < Math.max(ttl, MAX_STALE.toNanos());
  }

  private boolean fresh(Loaded loaded) {
    return deliverable(loaded)
        && loaded.version() == version.get()
        && System.nanoTime() - loaded.at() < ttl;
  }

  private Loaded load(Slot slot, boolean refresh) {
    slot.loading.lock();
    try {
      var current = slot.loaded;
      if (refresh ? fresh(current) : deliverable(current)) return current;
      long before = version.get();
      var loaded = new Loaded(slot.loader.get(), System.nanoTime(), before);
      slot.loaded = loaded;
      return loaded;
    } finally {
      slot.loading.unlock();
    }
  }

  private void refreshLater(Slot slot) {
    if (!slot.refreshing.compareAndSet(false, true)) return;
    try {
      refresher.execute(
          () -> {
            slot.refreshing.set(false);
            refresh(slot);
          });
    } catch (java.util.concurrent.RejectedExecutionException e) {
      slot.refreshing.set(false); // aplicação encerrando
    }
  }

  private void refresh(Slot slot) {
    try {
      load(slot, true);
    } catch (RuntimeException e) {
      log.warn("Falha ao renovar o cache de conteúdo; tenta de novo em instantes.", e);
    }
  }
}
