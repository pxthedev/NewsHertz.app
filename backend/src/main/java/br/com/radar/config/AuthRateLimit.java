package br.com.radar.config;

import br.com.radar.common.Errors;
import com.fasterxml.jackson.databind.ObjectMapper;
import jakarta.servlet.*;
import jakarta.servlet.http.*;
import java.io.IOException;
import java.util.concurrent.ConcurrentHashMap;
import org.springframework.stereotype.Component;
import org.springframework.web.filter.OncePerRequestFilter;

/**
 * Limite local por IP nas rotas sensíveis: POST /v1/auth/* e /v1/waitlist, exclusão de conta
 * (DELETE /v1/me) e denúncia/bloqueio de comentários. Em múltiplas réplicas, aplicar também no
 * gateway/Redis.
 */
@Component
public class AuthRateLimit extends OncePerRequestFilter {
  private static final java.util.regex.Pattern MODERATION =
      java.util.regex.Pattern.compile("/v1/articles/[^/]+/comments/[^/]+/(report|block-author)");

  private record Window(long minute, int count) {}

  private final ConcurrentHashMap<String, Window> windows = new ConcurrentHashMap<>();
  private final ObjectMapper mapper;
  private final int requestsPerMinute;

  public AuthRateLimit(
      ObjectMapper mapper,
      @org.springframework.beans.factory.annotation.Value(
              "${radar.security.auth-requests-per-minute:30}")
          int requestsPerMinute) {
    this.mapper = mapper;
    this.requestsPerMinute = requestsPerMinute;
  }

  @Override
  protected boolean shouldNotFilter(HttpServletRequest r) {
    String uri = r.getRequestURI();
    if (r.getMethod().equals("DELETE")) return !uri.equals("/v1/me");
    return !r.getMethod().equals("POST")
        || !(uri.startsWith("/v1/auth/")
            || uri.equals("/v1/waitlist")
            || uri.equals("/v1/pro/checkout")
            || MODERATION.matcher(uri).matches());
  }

  @Override
  protected void doFilterInternal(
      HttpServletRequest req, HttpServletResponse res, FilterChain chain)
      throws ServletException, IOException {
    long minute = System.currentTimeMillis() / 60000;
    if (windows.size() > 50000) windows.entrySet().removeIf(e -> e.getValue().minute() < minute);
    if (windows.size() > 50000 && !windows.containsKey(req.getRemoteAddr())) {
      reject(res);
      return;
    }
    var window =
        windows.compute(
            req.getRemoteAddr(),
            (ip, w) ->
                w == null || w.minute() != minute
                    ? new Window(minute, 1)
                    : new Window(minute, w.count() + 1));
    if (window.count() > requestsPerMinute) {
      reject(res);
      return;
    }
    chain.doFilter(req, res);
  }

  private void reject(HttpServletResponse res) throws IOException {
    res.setStatus(429);
    res.setHeader("Retry-After", "60");
    res.setContentType("application/json;charset=UTF-8");
    mapper.writeValue(
        res.getOutputStream(),
        Errors.body("rate_limited", "Aguarde um minuto antes de tentar novamente."));
  }
}
