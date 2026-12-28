package br.com.radar.user;

import static br.com.radar.user.UserModels.*;

import br.com.radar.community.CommunityNotifications;
import br.com.radar.waitlist.WaitlistService;
import jakarta.validation.Valid;
import jakarta.validation.constraints.Pattern;
import java.util.*;
import org.springframework.http.HttpStatus;
import org.springframework.security.core.annotation.AuthenticationPrincipal;
import org.springframework.security.oauth2.jwt.Jwt;
import org.springframework.web.bind.annotation.*;

@RestController
@RequestMapping("/v1")
public class UserController {
  private final UserRepository users;
  private final AccountDeletion deletion;
  private final WaitlistService waitlist;
  private final CommunityNotifications community;

  public UserController(
      UserRepository users,
      AccountDeletion deletion,
      WaitlistService waitlist,
      CommunityNotifications community) {
    this.community = community;
    this.users = users;
    this.deletion = deletion;
    this.waitlist = waitlist;
  }

  @GetMapping("/me")
  Map<String, Object> me(@AuthenticationPrincipal Jwt jwt) {
    return users.profile(jwt.getSubject());
  }

  /** Exclui a conta e todos os dados dela (conta com email ou sessão anônima). */
  @DeleteMapping("/me")
  @ResponseStatus(HttpStatus.NO_CONTENT)
  void deleteAccount(@AuthenticationPrincipal Jwt jwt) {
    deletion.delete(jwt.getSubject());
  }

  @PutMapping("/me")
  Map<String, Object> updateProfile(
      @AuthenticationPrincipal Jwt jwt, @Valid @RequestBody ProfileUpdate profile) {
    return users.updateProfile(jwt.getSubject(), profile);
  }

  @GetMapping("/me/prefs")
  Prefs prefs(@AuthenticationPrincipal Jwt jwt) {
    return users.prefs(jwt.getSubject());
  }

  @PutMapping("/me/prefs")
  @ResponseStatus(HttpStatus.NO_CONTENT)
  void prefs(@AuthenticationPrincipal Jwt jwt, @Valid @RequestBody Prefs p) {
    users.savePrefs(jwt.getSubject(), p);
  }

  @GetMapping("/me/stats/weekly")
  Map<String, Object> stats(@AuthenticationPrincipal Jwt jwt) {
    return users.weekly(jwt.getSubject());
  }

  @GetMapping("/me/saved")
  Map<String, Object> saved(@AuthenticationPrincipal Jwt jwt) {
    return Map.of("items", users.saved(jwt.getSubject()));
  }

  @PutMapping("/me/saved/{id}")
  @ResponseStatus(HttpStatus.NO_CONTENT)
  void save(
      @AuthenticationPrincipal Jwt jwt,
      @PathVariable @Pattern(regexp = "[a-z0-9-]{1,100}") String id,
      @Valid @RequestBody SavedPatch p) {
    users.save(jwt.getSubject(), id, p);
  }

  @DeleteMapping("/me/saved/{id}")
  @ResponseStatus(HttpStatus.NO_CONTENT)
  void unsave(@AuthenticationPrincipal Jwt jwt, @PathVariable String id) {
    users.unsave(jwt.getSubject(), id);
  }

  @PutMapping("/me/following/{id}")
  @ResponseStatus(HttpStatus.NO_CONTENT)
  void follow(
      @AuthenticationPrincipal Jwt jwt,
      @PathVariable @Pattern(regexp = "[a-z0-9-]{1,100}") String id) {
    users.follow(jwt.getSubject(), id, true);
  }

  @DeleteMapping("/me/following/{id}")
  @ResponseStatus(HttpStatus.NO_CONTENT)
  void unfollow(
      @AuthenticationPrincipal Jwt jwt,
      @PathVariable @Pattern(regexp = "[a-z0-9-]{1,100}") String id) {
    users.follow(jwt.getSubject(), id, false);
  }

  /** Alertas de notícias e avisos da Comunidade juntos, do mais novo para o mais antigo. */
  @GetMapping("/me/alerts")
  Map<String, Object> alerts(@AuthenticationPrincipal Jwt jwt) {
    var items = new ArrayList<>(users.alerts(jwt.getSubject()));
    community.recent(jwt.getSubject()).forEach(notice -> items.add(notice.alert()));
    items.sort(
        Comparator.comparing(
                (Map<String, Object> a) -> java.time.Instant.parse(a.get("at").toString()))
            .reversed());
    return Map.of("items", items);
  }

  @PostMapping("/me/alerts/read")
  @ResponseStatus(HttpStatus.NO_CONTENT)
  void read(@AuthenticationPrincipal Jwt jwt, @Valid @RequestBody ReadAlerts r) {
    users.readAlerts(jwt.getSubject(), r.ids());
    community.read(jwt.getSubject(), r.ids());
  }

  @PostMapping("/me/push-tokens")
  @ResponseStatus(HttpStatus.NO_CONTENT)
  void push(@AuthenticationPrincipal Jwt jwt, @Valid @RequestBody PushToken p) {
    users.push(jwt.getSubject(), p);
  }

  @PostMapping("/waitlist/community")
  @ResponseStatus(HttpStatus.NO_CONTENT)
  void waitlist(@AuthenticationPrincipal Jwt jwt) {
    users.waitlist(jwt.getSubject());
    waitlist.joinFromApp(jwt.getSubject());
  }

  /**
   * Rota antiga (leitura automática ao rolar até o fim). Não conta mais nada: só a confirmação do
   * leitor vale para sequência e furos. Mantida para versões antigas do app não receberem erro.
   */
  @PostMapping("/me/reads/{articleId}")
  @ResponseStatus(HttpStatus.NO_CONTENT)
  void readArticle(
      @AuthenticationPrincipal Jwt jwt,
      @PathVariable @Pattern(regexp = "[a-z0-9-]{1,100}") String articleId) {}

  @PostMapping("/me/reads/{articleId}/confirm")
  Map<String, Object> confirmRead(
      @AuthenticationPrincipal Jwt jwt,
      @PathVariable @Pattern(regexp = "[a-z0-9-]{1,100}") String articleId) {
    return users.confirmRead(jwt.getSubject(), articleId);
  }

  @GetMapping("/me/reads/{articleId}")
  Map<String, Object> readStatus(
      @AuthenticationPrincipal Jwt jwt,
      @PathVariable @Pattern(regexp = "[a-z0-9-]{1,100}") String articleId) {
    return Map.of(
        "articleId", articleId, "confirmed", users.confirmed(jwt.getSubject(), articleId));
  }

  @DeleteMapping("/me/push-tokens")
  @ResponseStatus(HttpStatus.NO_CONTENT)
  void removePush(@AuthenticationPrincipal Jwt jwt, @Valid @RequestBody RemovePush r) {
    users.removePush(jwt.getSubject(), r.token());
  }
}
