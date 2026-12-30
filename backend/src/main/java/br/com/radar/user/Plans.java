package br.com.radar.user;

import java.time.Instant;
import java.time.format.DateTimeParseException;
import java.util.Map;
import java.util.Set;

/**
 * Planos do NewsHertz. O plano fica no documento da pessoa: {@code plan = "pro"} e, opcional,
 * {@code planExpiresAt} (ISO-8601). Sem data de fim, o Pro vale até ser removido. Admins têm tudo
 * do Pro.
 *
 * <p>O que o Pro libera:
 *
 * <ul>
 *   <li>mais conversas com o Bip por dia ({@link #bipDailyLimit});
 *   <li>mais áudio-notícias por dia ({@link #audioDailyLimit}) e mais narrações novas por mês
 *       ({@link #narrationsMonthlyLimit});
 *   <li>briefing diário completo ({@link #briefingStories});
 *   <li>selo de verificação no perfil e nos comentários;
 *   <li>personalização completa do perfil ({@link #PRO_PROFILE_FIELDS}, {@link #FREE_ACCENTS});
 *   <li>roteiro de vídeo sobre as notícias feito pelo Bip.
 * </ul>
 */
public final class Plans {
  public static final String FREE = "free";
  public static final String PRO = "pro";

  /** Mensagens ao Bip por dia (conversa e roteiros somam na mesma conta). */
  public static final int BIP_DAILY_FREE = 5;

  /** O Pro tem 30 mensagens a mais por dia que o grátis. */
  public static final int BIP_DAILY_PRO = BIP_DAILY_FREE + 30;

  /**
   * Áudio-notícias por dia: cada matéria diferente conta uma vez (ouvir de novo a mesma não gasta).
   */
  public static final int AUDIO_DAILY_FREE = 3;

  /** O Pro tem 20 áudio-notícias a mais por dia que o grátis. */
  public static final int AUDIO_DAILY_PRO = AUDIO_DAILY_FREE + 20;

  /**
   * Narrações novas por mês: é a voz que custa. Só conta a matéria que ainda não tinha áudio; ouvir
   * uma já narrada (por qualquer pessoa) gasta só a cota do dia.
   */
  public static final int NARRATIONS_MONTHLY_FREE = 10;

  public static final int NARRATIONS_MONTHLY_PRO = 30;

  /** Notícias no briefing diário: a versão curta do grátis e a completa do Pro. */
  public static final int BRIEFING_STORIES_FREE = 3;

  public static final int BRIEFING_STORIES_PRO = 8;

  /** Campos do perfil que só aparecem e só podem ser editados no Pro. */
  public static final Set<String> PRO_PROFILE_FIELDS = Set.of("headline", "location", "website");

  /**
   * Cores de destaque liberadas no plano grátis; as demais de {@link UserModels#ACCENTS} são Pro.
   */
  public static final Set<String> FREE_ACCENTS = Set.of("radar", "link", "purple");

  private Plans() {}

  /** Plano em vigor para os dados da pessoa, agora. */
  public static String of(Map<String, Object> user, Instant now) {
    if (user == null) return FREE;
    if ("ADMIN".equals(user.get("role"))) return PRO;
    if (!PRO.equals(user.get("plan"))) return FREE;
    Object expires = user.get("planExpiresAt");
    if (expires == null) return PRO;
    try {
      return Instant.parse(expires.toString()).isAfter(now) ? PRO : FREE;
    } catch (DateTimeParseException e) {
      return FREE;
    }
  }

  public static boolean pro(Map<String, Object> user, Instant now) {
    return PRO.equals(of(user, now));
  }

  public static int bipDailyLimit(String plan) {
    return PRO.equals(plan) ? BIP_DAILY_PRO : BIP_DAILY_FREE;
  }

  public static int audioDailyLimit(String plan) {
    return PRO.equals(plan) ? AUDIO_DAILY_PRO : AUDIO_DAILY_FREE;
  }

  public static int narrationsMonthlyLimit(String plan) {
    return PRO.equals(plan) ? NARRATIONS_MONTHLY_PRO : NARRATIONS_MONTHLY_FREE;
  }

  public static int briefingStories(String plan) {
    return PRO.equals(plan) ? BRIEFING_STORIES_PRO : BRIEFING_STORIES_FREE;
  }

  /** Selo: quem já foi verificado à mão (donos) ou quem é Pro. */
  public static boolean verified(Map<String, Object> user, Instant now) {
    return user != null && (Boolean.TRUE.equals(user.get("verified")) || pro(user, now));
  }
}
