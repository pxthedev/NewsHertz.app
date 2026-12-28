package br.com.radar.community;

import br.com.radar.auth.IdentityRepository;
import br.com.radar.common.ApiException;
import br.com.radar.community.CommunityRepository.*;
import br.com.radar.content.CommentFilter;
import br.com.radar.content.ContentModels.Page;
import br.com.radar.content.ContentRepository;
import jakarta.validation.Valid;
import jakarta.validation.constraints.*;
import java.time.Duration;
import java.time.Instant;
import java.util.List;
import java.util.Map;
import java.util.UUID;
import org.springframework.http.CacheControl;
import org.springframework.http.HttpStatus;
import org.springframework.http.MediaType;
import org.springframework.http.ResponseEntity;
import org.springframework.security.core.annotation.AuthenticationPrincipal;
import org.springframework.security.oauth2.jwt.Jwt;
import org.springframework.web.bind.annotation.*;

/** Comunidade: publicar, responder, curtir, seguir pessoas, denunciar e bloquear. */
@RestController
@RequestMapping("/v1/community")
public class CommunityController {
  private final CommunityRepository community;
  private final IdentityRepository identities;
  private final ContentRepository articles;

  public CommunityController(
      CommunityRepository community, IdentityRepository identities, ContentRepository articles) {
    this.community = community;
    this.identities = identities;
    this.articles = articles;
  }

  /**
   * [photos] são imagens JPG ou PNG em Base64. Com foto, o texto é opcional. [articleId] é a
   * matéria em debate, só na publicação principal.
   */
  public record Input(
      @Size(max = 500) String body,
      @Positive Long parentId,
      @Pattern(regexp = "[a-z0-9-]{1,100}") String articleId,
      @Size(max = CommunityPhoto.MAX_PER_POST)
          List<@NotBlank @Size(max = CommunityPhoto.MAX_BASE64) String> photos) {}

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

  /** O que estão falando de uma matéria. */
  @GetMapping("/articles/{id}/posts")
  Debate debate(
      @AuthenticationPrincipal Jwt jwt,
      @PathVariable @Pattern(regexp = "[a-z0-9-]{1,100}") String id,
      @RequestParam(required = false) @Positive Long before) {
    return community.byArticle(jwt.getSubject(), published(id), before);
  }

  @PostMapping("/posts")
  @ResponseStatus(HttpStatus.CREATED)
  Post publish(@AuthenticationPrincipal Jwt jwt, @Valid @RequestBody Input input) {
    String user = account(jwt);
    String body = input.body() == null ? "" : input.body().strip();
    boolean photos = input.photos() != null && !input.photos().isEmpty();
    if ((body.isBlank() && !photos)
        || body.codePoints()
            .anyMatch(c -> Character.isISOControl(c) && c != '\n' && c != '\r' && c != '\t'))
      throw ApiException.invalid("Escreva uma publicação válida.");
    if (!CommentFilter.allows(body))
      throw new ApiException(
          HttpStatus.UNPROCESSABLE_ENTITY,
          "post_not_allowed",
          "Sua publicação tem termos que não são permitidos. Edite e tente de novo.");
    if (input.articleId() != null && input.parentId() != null)
      throw ApiException.invalid("Anexe a matéria à publicação principal.");
    String article = input.articleId() == null ? null : published(input.articleId());
    return community.create(
        user, body, input.parentId(), article, CommunityPhoto.readAll(input.photos()));
  }

  /** Só matéria confirmada e no ar: o cartão aparece também para quem não vê rumores. */
  private String published(String id) {
    var article = articles.find(id);
    if (!article.confirmed() || article.publishedAt().isAfter(Instant.now()))
      throw ApiException.missing();
    return article.id();
  }

  /** Aberta e com endereço impossível de adivinhar; some quando a publicação é ocultada. */
  @GetMapping("/images/{id}")
  ResponseEntity<byte[]> image(@PathVariable UUID id) {
    return ResponseEntity.ok()
        .contentType(MediaType.IMAGE_JPEG)
        .cacheControl(CacheControl.maxAge(Duration.ofDays(1)).cachePrivate())
        .header("X-Content-Type-Options", "nosniff")
        .body(community.image(id, false));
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

  /** Pesquisa pessoas pelo nome ou pelo @. Só para contas, como o resto da participação. */
  @GetMapping("/users")
  Map<String, List<Person>> search(
      @AuthenticationPrincipal Jwt jwt, @RequestParam @Size(max = 80) String q) {
    return Map.of("items", community.search(account(jwt), q));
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
