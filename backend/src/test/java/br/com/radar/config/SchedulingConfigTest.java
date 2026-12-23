package br.com.radar.config;

import static org.assertj.core.api.Assertions.assertThat;

import br.com.radar.delivery.DeliveryWorker;
import br.com.radar.delivery.NotificationPlanner;
import br.com.radar.delivery.WebPushNews;
import java.util.Arrays;
import java.util.List;
import java.util.concurrent.CountDownLatch;
import java.util.concurrent.TimeUnit;
import org.junit.jupiter.api.Test;
import org.springframework.boot.autoconfigure.AutoConfigurations;
import org.springframework.boot.autoconfigure.task.TaskSchedulingAutoConfiguration;
import org.springframework.boot.test.context.runner.ApplicationContextRunner;
import org.springframework.scheduling.annotation.EnableScheduling;
import org.springframework.scheduling.annotation.Scheduled;

class SchedulingConfigTest {
  @EnableScheduling
  static class Tasks {
    final CountDownLatch collecting = new CountDownLatch(2);
    final CountDownLatch delivered = new CountDownLatch(2);
    final CountDownLatch release = new CountDownLatch(1);

    @Scheduled(fixedDelay = 60_000)
    void rss() throws InterruptedException {
      collecting.countDown();
      release.await(20, TimeUnit.SECONDS);
    }

    @Scheduled(fixedDelay = 60_000)
    void googleNews() throws InterruptedException {
      collecting.countDown();
      release.await(20, TimeUnit.SECONDS);
    }

    @Scheduled(fixedDelay = 50, scheduler = SchedulingConfig.DELIVERY)
    void deliver() throws InterruptedException {
      if (collecting.await(5, TimeUnit.SECONDS)) delivered.countDown();
    }
  }

  @Test
  void notificationsRunWhileBothCollectorsAreBusy() {
    new ApplicationContextRunner()
        .withConfiguration(AutoConfigurations.of(TaskSchedulingAutoConfiguration.class))
        .withPropertyValues("spring.threads.virtual.enabled=true")
        .withUserConfiguration(SchedulingConfig.class, Tasks.class)
        .run(
            context -> {
              var tasks = context.getBean(Tasks.class);
              try {
                assertThat(tasks.collecting.await(5, TimeUnit.SECONDS)).isTrue();
                assertThat(tasks.delivered.await(5, TimeUnit.SECONDS)).isTrue();
              } finally {
                tasks.release.countDown();
              }
            });
  }

  @Test
  void everyDeliveryTaskUsesItsOwnQueue() {
    for (var type : List.of(DeliveryWorker.class, NotificationPlanner.class, WebPushNews.class))
      assertThat(
              Arrays.stream(type.getDeclaredMethods())
                  .map(method -> method.getAnnotation(Scheduled.class))
                  .filter(java.util.Objects::nonNull)
                  .map(Scheduled::scheduler))
          .as(type.getSimpleName())
          .isNotEmpty()
          .containsOnly(SchedulingConfig.DELIVERY);
  }
}
