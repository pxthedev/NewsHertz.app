package br.com.radar.config;

import br.com.radar.auth.IdentityRepository;
import br.com.radar.common.Errors;
import com.fasterxml.jackson.databind.ObjectMapper;
import com.nimbusds.jose.JWSAlgorithm;
import com.nimbusds.jose.jwk.JWKSet;
import com.nimbusds.jose.jwk.OctetSequenceKey;
import com.nimbusds.jose.jwk.source.ImmutableJWKSet;
import com.nimbusds.jwt.JWTParser;
import java.util.*;
import org.springframework.beans.factory.annotation.Value;
import org.springframework.context.annotation.*;
import org.springframework.security.config.annotation.method.configuration.EnableMethodSecurity;
import org.springframework.security.config.annotation.web.builders.HttpSecurity;
import org.springframework.security.config.http.SessionCreationPolicy;
import org.springframework.security.crypto.bcrypt.BCryptPasswordEncoder;
import org.springframework.security.crypto.password.PasswordEncoder;
import org.springframework.security.oauth2.core.*;
import org.springframework.security.oauth2.jose.jws.MacAlgorithm;
import org.springframework.security.oauth2.jwt.*;
import org.springframework.security.oauth2.server.resource.authentication.*;
import org.springframework.security.web.SecurityFilterChain;
import org.springframework.web.cors.*;

@Configuration
@EnableMethodSecurity
public class SecurityConfig {
  @Bean
  PasswordEncoder passwords(@Value("${radar.security.bcrypt-strength:10}") int strength) {
    // Custo 10 (padrão do Spring, mínimo da OWASP): o 12 levava ~5 s por login na CPU da Discloud.
    return new BCryptPasswordEncoder(strength);
  }

  @Bean
  TokenKeys tokenKeys(@Value("${radar.security.secret}") String secret) {
    return new TokenKeys(secret);
  }

  /** JWT de acesso assinado com HS512 e a chave derivada atual ({@code kid} = v2). */
  @Bean
  JwtEncoder encoder(TokenKeys keys) {
    var jwk =
        new OctetSequenceKey.Builder(keys.access())
            .keyID(TokenKeys.KEY_ID)
            .algorithm(JWSAlgorithm.HS512)
            .build();
    return new NimbusJwtEncoder(new ImmutableJWKSet<>(new JWKSet(jwk)));
  }

  /**
   * Confere HS512 com a chave derivada. Tokens HS256 emitidos antes desta versão seguem aceitos até
   * expirarem ({@code radar.security.accept-legacy-jwt}); qualquer outro algoritmo é recusado.
   * Assinatura, emissor, validade e sessão ativa são checados em todos.
   */
  @Bean
  JwtDecoder decoder(
      TokenKeys keys,
      IdentityRepository identities,
      @Value("${radar.security.issuer}") String issuer,
      @Value("${radar.security.accept-legacy-jwt:true}") boolean acceptLegacy) {
    OAuth2TokenValidator<Jwt> session =
        jwt -> {
          String sid = jwt.getClaimAsString("sid");
          if (sid == null || jwt.getSubject() == null || jwt.getExpiresAt() == null)
            return invalid();
          return identities.active(sid, jwt.getSubject())
              ? OAuth2TokenValidatorResult.success()
              : invalid();
        };
    OAuth2TokenValidator<Jwt> validator =
        new DelegatingOAuth2TokenValidator<>(
            JwtValidators.createDefaultWithIssuer(issuer), session);
    var current =
        NimbusJwtDecoder.withSecretKey(keys.access()).macAlgorithm(MacAlgorithm.HS512).build();
    current.setJwtValidator(validator);
    NimbusJwtDecoder legacy = null;
    if (acceptLegacy) {
      legacy =
          NimbusJwtDecoder.withSecretKey(keys.legacy()).macAlgorithm(MacAlgorithm.HS256).build();
      legacy.setJwtValidator(validator);
    }
    var previous = legacy;
    return token -> {
      String algorithm;
      try {
        var header = JWTParser.parse(token).getHeader();
        algorithm = header.getAlgorithm() == null ? "" : header.getAlgorithm().getName();
      } catch (java.text.ParseException e) {
        throw new BadJwtException("Token malformado", e);
      }
      if (algorithm.equals("HS512")) return current.decode(token);
      if (algorithm.equals("HS256") && previous != null) return previous.decode(token);
      throw new BadJwtException("Algoritmo de assinatura não aceito");
    };
  }

  private static OAuth2TokenValidatorResult invalid() {
    return OAuth2TokenValidatorResult.failure(
        new OAuth2Error("invalid_token", "Sessão expirada", null));
  }

  @Bean
  SecurityFilterChain security(
      HttpSecurity http,
      ObjectMapper mapper,
      @org.springframework.beans.factory.annotation.Qualifier("cors") CorsConfigurationSource cors)
      throws Exception {
    var roles = new JwtGrantedAuthoritiesConverter();
    roles.setAuthoritiesClaimName("roles");
    roles.setAuthorityPrefix("ROLE_");
    var converter = new JwtAuthenticationConverter();
    converter.setJwtGrantedAuthoritiesConverter(roles);
    http.csrf(c -> c.disable())
        .cors(c -> c.configurationSource(cors))
        .sessionManagement(s -> s.sessionCreationPolicy(SessionCreationPolicy.STATELESS))
        .authorizeHttpRequests(
            a ->
                a.requestMatchers(
                        "/actuator/health", "/v3/api-docs/**", "/swagger-ui/**", "/swagger-ui.html")
                    .permitAll()
                    .requestMatchers(
                        org.springframework.http.HttpMethod.GET,
                        "/m/*",
                        "/m/*/story.png",
                        "/m/*/og.png",
                        "/m/*/audio.wav",
                        "/v1/briefings/*/audio.wav",
                        "/v1/community/images/*",
                        "/app",
                        "/app/**",
                        "/.well-known/assetlinks.json",
                        "/v1/waitlist",
                        "/v1/widget/streak",
                        // Páginas exigidas pela App Store: abertas, sem login.
                        "/privacidade",
                        "/termos",
                        "/suporte")
                    .permitAll()
                    .requestMatchers(
                        org.springframework.http.HttpMethod.POST,
                        "/v1/auth/anonymous",
                        "/v1/auth/register",
                        "/v1/auth/login",
                        "/v1/auth/refresh",
                        "/v1/auth/forgot-password",
                        "/v1/auth/reset-password",
                        "/v1/auth/supabase",
                        "/v1/waitlist",
                        // Assinatura do Pro: a página do site e o webhook da Asaas não têm login.
                        "/v1/pro/checkout",
                        "/v1/asaas/webhook")
                    .permitAll()
                    .requestMatchers("/v1/admin/**", "/actuator/**")
                    .hasRole("ADMIN")
                    .anyRequest()
                    .authenticated())
        .oauth2ResourceServer(
            o ->
                o.jwt(j -> j.jwtAuthenticationConverter(converter))
                    .authenticationEntryPoint(
                        (req, res, e) -> {
                          res.setStatus(401);
                          res.setContentType("application/json;charset=UTF-8");
                          mapper.writeValue(
                              res.getOutputStream(),
                              Errors.body("unauthorized", "Entre novamente para continuar."));
                        }))
        .exceptionHandling(
            e ->
                e.authenticationEntryPoint(
                        (req, res, x) -> {
                          res.setStatus(401);
                          res.setContentType("application/json;charset=UTF-8");
                          mapper.writeValue(
                              res.getOutputStream(),
                              Errors.body("unauthorized", "Entre novamente para continuar."));
                        })
                    .accessDeniedHandler(
                        (req, res, x) -> {
                          res.setStatus(403);
                          res.setContentType("application/json;charset=UTF-8");
                          mapper.writeValue(
                              res.getOutputStream(),
                              Errors.body("forbidden", "Sua conta não tem acesso a essa ação."));
                        }));
    return http.build();
  }

  @Bean
  CorsConfigurationSource cors(
      @Value("${radar.security.cors-origins}") String origins,
      @Value("${radar.admin.site-origins:*}") String adminOrigins,
      @Value("${radar.asaas.checkout-origins:}") String checkoutOrigins) {
    var c = new CorsConfiguration();
    // O PWA em /app/ chama a API pelo endereço público; atrás do proxy da Discloud o Spring
    // não percebe que é a mesma origem, então ela entra sempre na lista.
    var allowed =
        new java.util.ArrayList<>(Arrays.stream(origins.split(",")).map(String::trim).toList());
    if (!allowed.contains(br.com.radar.content.SharedArticleController.HOST))
      allowed.add(br.com.radar.content.SharedArticleController.HOST);
    c.setAllowedOrigins(allowed);
    c.setAllowedMethods(List.of("GET", "POST", "PUT", "DELETE", "OPTIONS"));
    c.setAllowedHeaders(List.of("Authorization", "Content-Type", "Accept", "Accept-Language"));
    c.setMaxAge(3600L);
    var source = new UrlBasedCorsConfigurationSource();
    // O painel de administração mora em outro site (repositório próprio) e só usa token Bearer,
    // sem cookies: login, sessão, /v1/me e as rotas do painel aceitam essas origens.
    var admin = new CorsConfiguration(c);
    admin.setAllowedOrigins(null);
    admin.setAllowedOriginPatterns(
        Arrays.stream(adminOrigins.split(","))
            .map(String::trim)
            .filter(o -> !o.isEmpty())
            .toList());
    admin.setAllowCredentials(false);
    for (var path :
        List.of(
            "/v1/admin/metrics",
            "/v1/admin/waitlist",
            "/v1/admin/sessions",
            "/v1/admin/comment-reports",
            "/v1/admin/comments/**",
            "/v1/admin/community/**",
            "/v1/auth/login",
            "/v1/auth/refresh",
            "/v1/auth/logout",
            "/v1/me")) source.registerCorsConfiguration(path, admin);
    // A página /pro/ do site (outro domínio) chama o checkout do Pro.
    var checkout = new CorsConfiguration(c);
    checkout.setAllowedOrigins(null);
    checkout.setAllowedOriginPatterns(
        Arrays.stream(checkoutOrigins.split(","))
            .map(String::trim)
            .filter(o -> !o.isEmpty())
            .toList());
    checkout.setAllowedMethods(List.of("POST", "OPTIONS"));
    checkout.setAllowCredentials(false);
    source.registerCorsConfiguration("/v1/pro/checkout", checkout);
    // O mesmo site mostra as vagas e recebe inscrições da lista de espera.
    var waitlist = new CorsConfiguration(checkout);
    waitlist.setAllowedMethods(List.of("GET", "POST", "OPTIONS"));
    source.registerCorsConfiguration("/v1/waitlist", waitlist);
    source.registerCorsConfiguration("/**", c);
    return source;
  }
}
