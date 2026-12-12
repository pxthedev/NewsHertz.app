package br.com.radar.user;

import static br.com.radar.common.PostgresStore.*;

import br.com.radar.auth.IdentityRepository;
import br.com.radar.common.ApiException;
import br.com.radar.common.PostgresStore;
import br.com.radar.content.ContentService;
import jakarta.validation.Valid;
import jakarta.validation.constraints.NotBlank;
import jakarta.validation.constraints.Pattern;
import java.time.Instant;
import java.time.LocalDate;
import java.util.HashMap;
import java.util.Locale;
import java.util.Map;
import org.springframework.http.CacheControl;
import org.springframework.http.HttpStatus;
import org.springframework.http.ResponseEntity;
import org.springframework.security.core.annotation.AuthenticationPrincipal;
import org.springframework.security.oauth2.jwt.Jwt;
import org.springframework.web.bind.annotation.*;

/**
 * Widget da sequência de leitura no iPhone.
 *
 * <p>A extensão do widget não enxerga a sessão do app sem um App Group. Os dois compartilham,
 * porém, o identifierForVendor do aparelho: o app registra esse identificador na conta logada e o
 * widget pede a sequência com ele, sem login. A resposta traz só os números da sequência.
 */
@RestController
@RequestMapping("/v1")
public class StreakWidgetController {
  private static final String UUID =
      "[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}";

  public record Device(@NotBlank @Pattern(regexp = UUID) String deviceId) {}

  private final PostgresStore store;
  private final IdentityRepository identities;
  private final UserRepository users;

  public StreakWidgetController(
      PostgresStore store, IdentityRepository identities, UserRepository users) {
    this.store = store;
    this.identities = identities;
    this.users = users;
  }

  private static String key(String deviceId) {
    return hash("widget:" + deviceId.toLowerCase(Locale.ROOT));
  }

  /** O app chama ao carregar as estatísticas: o aparelho passa a mostrar a conta atual. */
  @PostMapping("/me/widget-device")
  @ResponseStatus(HttpStatus.NO_CONTENT)
  void register(@AuthenticationPrincipal Jwt jwt, @Valid @RequestBody Device d) {
    identities.user(jwt.getSubject());
    await(
        store
            .doc("widgetDevices", key(d.deviceId()))
            .set(map("userId", jwt.getSubject(), "updatedAt", time(Instant.now()))));
  }

  @GetMapping("/widget/streak")
  ResponseEntity<Map<String, Object>> streak(@RequestHeader("X-Widget-Device") String deviceId) {
    if (!deviceId.matches(UUID)) throw ApiException.invalid("Aparelho inválido.");
    var device = store.get(store.doc("widgetDevices", key(deviceId)));
    if (!device.exists()) throw ApiException.missing();
    String user = device.getString("userId");
    var u = store.get(identities.userRef(user));
    if (!u.exists() || Boolean.TRUE.equals(u.getBoolean("deleted"))) throw ApiException.missing();
    var body = new HashMap<String, Object>(users.weekly(user));
    LocalDate today = LocalDate.now(ContentService.ZONE);
    body.put("day", today.toString());
    var perDay = (java.util.List<?>) body.get("perDay");
    Object todayCount = perDay.get(today.getDayOfWeek().getValue() - 1);
    body.put("readToday", todayCount instanceof Number n && n.longValue() > 0);
    body.remove("avgLeadMinutes");
    return ResponseEntity.ok().cacheControl(CacheControl.noStore()).body(body);
  }
}
