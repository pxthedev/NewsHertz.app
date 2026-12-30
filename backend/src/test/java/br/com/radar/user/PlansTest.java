package br.com.radar.user;

import static org.assertj.core.api.Assertions.assertThat;
import static org.assertj.core.api.Assertions.assertThatThrownBy;

import br.com.radar.common.ApiException;
import java.time.Instant;
import java.util.List;
import java.util.Map;
import org.junit.jupiter.api.Test;

class PlansTest {
  private static final Instant NOW = Instant.parse("2026-12-18T12:00:00Z");

  @Test
  void readsThePlanFromTheUser() {
    assertThat(Plans.of(Map.of(), NOW)).isEqualTo(Plans.FREE);
    assertThat(Plans.of(Map.of("plan", "pro"), NOW)).isEqualTo(Plans.PRO);
    assertThat(Plans.of(Map.of("plan", "pro", "planExpiresAt", "2027-01-01T00:00:00Z"), NOW))
        .isEqualTo(Plans.PRO);
    // Pro vencido ou com data quebrada volta a ser grátis.
    assertThat(Plans.of(Map.of("plan", "pro", "planExpiresAt", "2026-12-01T00:00:00Z"), NOW))
        .isEqualTo(Plans.FREE);
    assertThat(Plans.of(Map.of("plan", "pro", "planExpiresAt", "amanhã"), NOW))
        .isEqualTo(Plans.FREE);
    assertThat(Plans.of(Map.of("role", "ADMIN"), NOW)).isEqualTo(Plans.PRO);
  }

  @Test
  void proOrManualVerificationGivesTheBadge() {
    assertThat(Plans.verified(Map.of(), NOW)).isFalse();
    assertThat(Plans.verified(Map.of("verified", true), NOW)).isTrue();
    assertThat(Plans.verified(Map.of("plan", "pro"), NOW)).isTrue();
  }

  @Test
  void bipLimitDependsOnPlan() {
    assertThat(Plans.bipDailyLimit(Plans.FREE)).isEqualTo(Plans.BIP_DAILY_FREE);
    assertThat(Plans.bipDailyLimit(Plans.PRO)).isEqualTo(Plans.BIP_DAILY_PRO);
    assertThat(Plans.BIP_DAILY_FREE).isLessThan(Plans.BIP_DAILY_PRO);
  }

  @Test
  void dailyLimitsOfEachPlan() {
    // Grátis: 5 conversas com o Bip e 3 áudio-notícias por dia. Pro: +30 e +20.
    assertThat(Plans.bipDailyLimit(Plans.FREE)).isEqualTo(5);
    assertThat(Plans.bipDailyLimit(Plans.PRO)).isEqualTo(35);
    assertThat(Plans.audioDailyLimit(Plans.FREE)).isEqualTo(3);
    assertThat(Plans.audioDailyLimit(Plans.PRO)).isEqualTo(23);
    assertThat(Plans.audioDailyLimit(null)).isEqualTo(3);
    // Narrações novas por mês: 10 no grátis e 30 no Pro.
    assertThat(Plans.narrationsMonthlyLimit(null)).isEqualTo(10);
    assertThat(Plans.narrationsMonthlyLimit(Plans.PRO)).isEqualTo(30);
  }

  @Test
  void freeProfileRefusesProFieldsButAllowsClearingThem() {
    UserRepository.requireFree(update(null, null, null, "radar"));
    UserRepository.requireFree(update("", "", "", null));
    assertThatThrownBy(() -> UserRepository.requireFree(update("CEO", null, null, null)))
        .isInstanceOfSatisfying(
            ApiException.class, e -> assertThat(e.code).isEqualTo("pro_required"));
    assertThatThrownBy(() -> UserRepository.requireFree(update(null, null, "a.com", null)))
        .isInstanceOf(ApiException.class);
    assertThatThrownBy(() -> UserRepository.requireFree(update(null, null, null, "pink")))
        .isInstanceOf(ApiException.class);
  }

  @Test
  void planInfoListsWhatIsUnlocked() {
    var free = UserRepository.planInfo(Map.of(), Plans.FREE);
    assertThat(free.get("videoScripts")).isEqualTo(false);
    assertThat(free.get("accentColors")).isEqualTo(List.of("radar", "link", "purple"));
    var pro = UserRepository.planInfo(Map.of("planExpiresAt", "2027-01-01T00:00:00Z"), Plans.PRO);
    assertThat(pro.get("bipDailyLimit")).isEqualTo(Plans.BIP_DAILY_PRO);
    assertThat(pro.get("audioDailyLimit")).isEqualTo(Plans.AUDIO_DAILY_PRO);
    assertThat(free.get("audioDailyLimit")).isEqualTo(Plans.AUDIO_DAILY_FREE);
    assertThat(pro.get("expiresAt")).isEqualTo("2027-01-01T00:00:00Z");
    assertThat((List<?>) pro.get("accentColors")).hasSize(7);
  }

  private static UserModels.ProfileUpdate update(
      String headline, String location, String website, String accent) {
    return new UserModels.ProfileUpdate(
        "Ana", "", null, false, headline, null, location, website, accent, null);
  }
}
