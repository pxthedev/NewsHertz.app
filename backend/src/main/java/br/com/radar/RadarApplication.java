package br.com.radar;

import org.springframework.boot.SpringApplication;
import org.springframework.boot.autoconfigure.SpringBootApplication;

@org.springframework.scheduling.annotation.EnableScheduling
@SpringBootApplication
public class RadarApplication {
  /**
   * Threads do sistema que carregam as virtual threads. O padrão é uma por CPU; em servidor de 1 ou
   * 2 CPUs, poucas chamadas presas em {@code synchronized} (Java 21) parariam todas as outras.
   */
  static final int MIN_CARRIERS = 16;

  public static void main(String[] args) {
    String key = "jdk.virtualThreadScheduler.parallelism";
    if (System.getProperty(key) == null)
      System.setProperty(
          key, String.valueOf(Math.max(MIN_CARRIERS, Runtime.getRuntime().availableProcessors())));
    SpringApplication.run(RadarApplication.class, args);
  }
}
