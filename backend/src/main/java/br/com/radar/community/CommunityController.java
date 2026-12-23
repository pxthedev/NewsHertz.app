package br.com.radar.community;

import br.com.radar.auth.IdentityRepository;
import br.com.radar.common.ApiException;
import br.com.radar.community.CommunityRepository.*;
import br.com.radar.content.CommentFilter;
import br.com.radar.content.ContentModels.Page;
import jakarta.validation.Valid;
import jakarta.validation.constraints.*;
import org.springframework.http.HttpStatus;
import org.springframework.security.core.annotation.AuthenticationPrincipal;
import org.springframework.security.oauth2.jwt.Jwt;
import org.springframework.web.bind.annotation.*;

/** Comunidade: publicar, responder, curtir, seguir pessoas, denunciar e bloquear. */
@RestController
@RequestMapping("/v1/community")
public class CommunityController {
  private final CommunityRepository community;
  private final IdentityRepository identities;

  public CommunityController(CommunityRepository community, IdentityRepository identities) {
    this.community = community;
    this.identities = identities;
  }

  public record Input(@NotBlank @Size(max = 500) String body, @Positive Long parentId) {}

  public record ReportInput(
      @NotNull @Pattern(regexp = "spam|ofensivo|assedio|outro") String reason) {}

  @GetMapping("/posts")
  Page<Post> feed(
      @AuthenticationPrincipal Jwt jwt,
      @RequestParam(defaultValue = "all") @Pattern(regexp = "all|following") String feed,
      @RequestParam(required = false) @Positive Long before) {
    return community.feed(jwt.getSubject(), feed.equals("following"), before);
  }

  @GetMapping("/posts/{id}")
  Post post(@AuthenticationPrincipal Jwt jwt, @PathVariable @Positive long id) {
    return community.find(jwt.getSubject(), id);
  }

  @GetMapping("/posts/{id}/replies")
  Page<Post> replies(
      @AuthenticationPrincipal Jwt jwt,
      @PathVariable @Positive long id,
      @RequestParam(required = false) @Positive Long after) {
    return community.replies(jwt.getSubject(), id, after);
  }

  @PostMapping("/posts")
  @ResponseStatus(HttpStatus.CREATED)
  Post publish(@AuthenticationPrincipal Jwt jwt, @Valid @RequestBody Input input) {
    String user = account(jwt);
    String body = input.body().strip();
    if (body.isBlank()
        || body.codePoints()
            .anyMatch(c -> Character.isISOControl(c) && c != '\n' && c != '\r' && c != '\t'))
      throw ApiException.invalid("Escreva uma publicação válida.");
    if (!CommentFilter.allows(body))
      throw new ApiException(
          HttpStatus.UNPROCESSABLE_ENTITY,
          "post_not_allowed",
          "Sua publicação tem termos que não são permitidos. Edite e tente de novo.");
    return community.create(user, body, input.parentId());
  }

  @DeleteMapping("/posts/{id}")
  @ResponseStatus(HttpStatus.NO_CONTENT)
  void delete(@AuthenticationPrincipal Jwt jwt, @PathVariable @Positive long id) {
    community.delete(jwt.getSubject(), id);
  }

  @PutMapping("/posts/{id}/like")
  Reaction like(@AuthenticationPrincipal Jwt jwt, @PathVariable @Positive long id) {
    return community.like(account(jwt), id, true);
  }

  @DeleteMapping("/posts/{id}/like")
  Reaction unlike(@AuthenticationPrincipal Jwt jwt, @PathVariable @Positive long id) {
    return community.like(account(jwt), id, false);
  }

  @PostMapping("/posts/{id}/report")
  @ResponseStatus(HttpStatus.NO_CONTENT)
  void report(
      @AuthenticationPrincipal Jwt jwt,
      @PathVariable @Positive long id,
      @Valid @RequestBody ReportInput input) {
    community.report(account(jwt), id, input.reason());
  }

  @GetMapping("/users/{id}")
  Profile profile(@AuthenticationPrincipal Jwt jwt, @PathVariable String id) {
    return community.profile(jwt.getSubject(), id);
  }

  @GetMapping("/users/{id}/posts")
  Page<Post> profilePosts(
      @AuthenticationPrincipal Jwt jwt,
      @PathVariable String id,
      @RequestParam(required = false) @Positive Long before) {
    return community.byAuthor(jwt.getSubject(), id, before);
  }

  @PutMapping("/users/{id}/follow")
  Follow follow(@AuthenticationPrincipal Jwt jwt, @PathVariable String id) {
    return community.follow(account(jwt), id, true);
  }

  @DeleteMapping("/users/{id}/follow")
  Follow unfollow(@AuthenticationPrincipal Jwt jwt, @PathVariable String id) {
    return community.follow(account(jwt), id, false);
  }

  @PostMapping("/users/{id}/block")
  @ResponseStatus(HttpStatus.NO_CONTENT)
  void block(@AuthenticationPrincipal Jwt jwt, @PathVariable String id) {
    community.block(account(jwt), id);
  }

  private String account(Jwt jwt) {
    if (identities.user(jwt.getSubject()).getString("email") == null)
      throw new ApiException(
          HttpStatus.FORBIDDEN,
          "account_required",
          "Entre com uma conta para participar da Comunidade.");
    return jwt.getSubject();
  }
}
