package br.com.radar.auth;

import java.net.http.HttpClient;
import java.time.Duration;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.beans.factory.annotation.Value;
import org.springframework.http.client.JdkClientHttpRequestFactory;
import org.springframework.stereotype.Component;
import org.springframework.web.client.RestClient;

/**
 * Admin API do Supabase Auth, usada só para apagar o usuário social quando a pessoa exclui a conta.
 *
 * <p>Exige {@code SUPABASE_SERVICE_ROLE_KEY}. Sem a chave, a exclusão no app continua valendo (os
 * dados do NewsHertz são apagados) e o registro no Supabase Auth fica para remoção manual.
 */
@Component
public class SupabaseAdmin {
  private static final Logger log = LoggerFactory.getLogger(SupabaseAdmin.class);
  private static final String PREFIX = "supabase:";

  private final RestClient client;
  private final boolean configured;

  public SupabaseAdmin(
      @Value("${radar.supabase.url:}") String url,
      @Value("${radar.supabase.service-role-key:}") String serviceKey) {
    configured = !url.isBlank() && !serviceKey.isBlank();
    var factory =
        new JdkClientHttpRequestFactory(
            HttpClient.newBuilder().connectTimeout(Duration.ofSeconds(5)).build());
    factory.setReadTimeout(Duration.ofSeconds(10));
    client =
        RestClient.builder()
            .baseUrl(url.isBlank() ? "http://localhost" : url.replaceAll("/+$", ""))
            .defaultHeader("apikey", serviceKey)
            .defaultHeaders(h -> h.setBearerAuth(serviceKey.isBlank() ? "-" : serviceKey))
            .requestFactory(factory)
            .build();
  }

  public boolean configured() {
    return configured;
  }

  /**
   * Apaga o usuário do Supabase Auth a partir do id de login social ({@code supabase:<uuid>}).
   * Nunca lança: a conta já foi apagada no NewsHertz, então uma falha aqui só é registrada.
   *
   * @return true se o Supabase confirmou (ou o usuário já não existia)
   */
  public boolean deleteUser(String uid) {
    if (uid == null || !uid.startsWith(PREFIX)) return false;
    String id = uid.substring(PREFIX.length());
    if (!id.matches("[A-Za-z0-9-]{1,64}")) {
      log.warn("Id do Supabase inválido; usuário não apagado no Supabase Auth.");
      return false;
    }
    if (!configured) {
      log.warn(
          "SUPABASE_SERVICE_ROLE_KEY ausente: apague manualmente o usuário {} no Supabase Auth.",
          id);
      return false;
    }
    try {
      client.delete().uri("/auth/v1/admin/users/{id}", id).retrieve().toBodilessEntity();
      return true;
    } catch (org.springframework.web.client.HttpClientErrorException.NotFound e) {
      return true;
    } catch (RuntimeException e) {
      log.warn(
          "Não foi possível apagar o usuário {} no Supabase Auth: {}",
          id,
          e.getClass().getSimpleName());
      return false;
    }
  }
}
