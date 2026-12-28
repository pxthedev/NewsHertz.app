package br.com.radar.content;

import static org.assertj.core.api.Assertions.*;

import java.util.concurrent.*;
import java.util.concurrent.atomic.AtomicInteger;
import org.junit.jupiter.api.*;

class ContentCacheTest {
  private final ContentCache cache = new ContentCache(60);
  private final AtomicInteger loads = new AtomicInteger();

  @AfterEach
  void close() {
    cache.close();
  }

  private int read() {
    return cache.get("k", loads::incrementAndGet);
  }

  @Test
  void keepsTheValueWhileItIsFresh() {
    assertThat(read()).isEqualTo(1);
    assertThat(read()).isEqualTo(1);
  }

  @Test
  void discardedValueIsNeverDeliveredAgain() {
    read();
    cache.invalidateAll();
    assertThat(read()).isEqualTo(2);
  }

  @Test
  void collectedArticleRefreshesWithoutMakingTheReaderWait() throws Exception {
    read();
    cache.markChanged();
    var release = new CountDownLatch(1);
    int served =
        cache.get(
            "k",
            () -> {
              awaitQuietly(release);
              return loads.incrementAndGet();
            });
    assertThat(served).isEqualTo(1);
    release.countDown();
    eventually(2);
  }

  @Test
  void changeDuringTheQueryDoesNotLeaveTheOldValueStored() {
    cache.get(
        "k",
        () -> {
          cache.invalidateAll();
          return loads.incrementAndGet();
        });
    assertThat(read()).isEqualTo(2);
  }

  @Test
  void simultaneousReadersShareOneQuery() throws Exception {
    try (var pool = Executors.newVirtualThreadPerTaskExecutor()) {
      var release = new CountDownLatch(1);
      var all = new java.util.ArrayList<Future<Integer>>();
      for (int i = 0; i < 20; i++)
        all.add(
            pool.submit(
                () ->
                    cache.get(
                        "k",
                        () -> {
                          awaitQuietly(release);
                          return loads.incrementAndGet();
                        })));
      release.countDown();
      for (var f : all) assertThat(f.get(10, TimeUnit.SECONDS)).isEqualTo(1);
    }
  }

  @Test
  void failureIsNotStored() {
    assertThatThrownBy(
            () ->
                cache.get(
                    "k",
                    () -> {
                      throw new IllegalStateException("banco fora");
                    }))
        .isInstanceOf(IllegalStateException.class);
    assertThat(read()).isEqualTo(1);
  }

  @Test
  void nullIsAValidValue() {
    assertThat(cache.<String>get("n", () -> null)).isNull();
    assertThat(cache.<String>get("n", () -> "outro")).isNull();
  }

  @Test
  void warmRenewsWhatWasDiscarded() {
    read();
    cache.invalidateAll();
    cache.warm();
    assertThat(loads).hasValue(2);
    assertThat(read()).isEqualTo(2);
  }

  /** O Caffeine prendia a thread do sistema aqui: com poucas CPUs o servidor inteiro parava. */
  @Test
  void slowQueriesDoNotStopOtherRequests() throws Exception {
    int readers = Runtime.getRuntime().availableProcessors() * 2;
    var release = new CountDownLatch(1);
    var waiting = new CountDownLatch(readers);
    try (var pool = Executors.newVirtualThreadPerTaskExecutor()) {
      for (int i = 0; i < readers; i++) {
        String key = "lenta-" + i;
        pool.submit(
            () ->
                cache.get(
                    key,
                    () -> {
                      waiting.countDown();
                      awaitQuietly(release);
                      return 1;
                    }));
      }
      try {
        assertThat(waiting.await(5, TimeUnit.SECONDS)).as("todas as consultas começam").isTrue();
        assertThat(pool.submit(() -> "ok").get(5, TimeUnit.SECONDS)).isEqualTo("ok");
      } finally {
        release.countDown();
      }
    }
  }

  private void eventually(int expected) throws InterruptedException {
    for (int i = 0; i < 100 && read() != expected; i++) Thread.sleep(20);
    assertThat(read()).isEqualTo(expected);
  }

  private static void awaitQuietly(CountDownLatch latch) {
    try {
      latch.await(10, TimeUnit.SECONDS);
    } catch (InterruptedException e) {
      throw new IllegalStateException(e);
    }
  }
}
