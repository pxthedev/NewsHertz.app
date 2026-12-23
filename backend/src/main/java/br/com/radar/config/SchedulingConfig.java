package br.com.radar.config;

import org.springframework.beans.factory.annotation.Value;
import org.springframework.context.annotation.Bean;
import org.springframework.context.annotation.Configuration;
import org.springframework.scheduling.concurrent.ThreadPoolTaskScheduler;

/**
 * Filas das tarefas agendadas. Com virtual threads ligadas, o agendador padrão do Spring Boot roda
 * todas as tarefas de intervalo fixo em uma thread só e ignora o tamanho do pool: uma coleta de
 * minutos segurava as notificações. Aqui as entregas têm fila própria.
 */
@Configuration
public class SchedulingConfig {
  public static final String DELIVERY = "deliveryScheduler";

  /** Coletas, sinopses e manutenção. Poucas threads de propósito: quase todas usam o Gemini. */
  @Bean
  ThreadPoolTaskScheduler taskScheduler(@Value("${radar.scheduling.threads:2}") int threads) {
    return scheduler(threads, "scheduling-");
  }

  /** Notificações: nunca esperam uma coleta terminar. */
  @Bean(DELIVERY)
  ThreadPoolTaskScheduler deliveryScheduler() {
    return scheduler(3, "delivery-");
  }

  private static ThreadPoolTaskScheduler scheduler(int threads, String prefix) {
    var scheduler = new ThreadPoolTaskScheduler();
    scheduler.setPoolSize(threads);
    scheduler.setThreadNamePrefix(prefix);
    return scheduler;
  }
}
