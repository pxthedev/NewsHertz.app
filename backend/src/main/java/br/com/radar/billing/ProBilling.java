package br.com.radar.billing;

import br.com.radar.common.ApiException;
import br.com.radar.common.PostgresStore.FieldValue;
import br.com.radar.user.Plans;
import com.fasterxml.jackson.databind.JsonNode;
import java.math.BigDecimal;
import java.time.Clock;
import java.time.Instant;
import java.time.LocalDate;
import java.time.ZoneId;
import java.time.format.DateTimeParseException;
import java.util.ArrayList;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.Set;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.beans.factory.annotation.Value;
import org.springframework.http.HttpStatus;
import org.springframework.stereotype.Service;

/**
 * Assinatura do NewsHertz Pro pela Asaas.
 *
 * <p>Checkout: a página /pro/ do site manda a conta do app (ou o email dela); criamos um Checkout
 * da Asaas com assinatura mensal no cartão, com {@code externalReference} = id da conta, e
 * devolvemos o link. Nome e CPF a pessoa informa na própria tela da Asaas. Webhook: cada cobrança
 * confirmada estende o Pro até um mês depois do vencimento (mais {@link #GRACE_DAYS} dias de
 * folga); estorno tira o Pro. A cobrança chega à conta pela referência externa ou pelo checkout que
 * criou a assinatura ({@code checkoutSession}).
 *
 * <p>Teste grátis: na primeira assinatura da conta, a primeira cobrança fica para daqui a {@code
 * PRO_TRIAL_DAYS} dias. A pessoa informa o cartão no checkout e o Pro começa quando a Asaas avisa
 * que a assinatura foi criada. Quem já testou ou já pagou assina com a cobrança no dia.
 *
 * <p>Campos no documento da pessoa: {@code asaasCheckouts} (últimos checkouts abertos), {@code
 * asaasCheckoutLink}/{@code asaasCheckoutAt} (para reaproveitar o link recente), {@code
 * asaasSubscriptionId}, {@code asaasPayments} (cobranças já aplicadas, para o webhook repetido não
 * contar duas vezes), {@code asaasTrialDue} (dia da primeira cobrança do teste oferecido no último
 * checkout, ainda não começado) e {@code asaasTrialAt} (quando o teste começou; só há um por
 * conta).
 */
@Service
public class ProBilling {
  private static final Logger log = LoggerFactory.getLogger(ProBilling.class);
  static final ZoneId BRAZIL = ZoneId.of("America/Sao_Paulo");
  static final int GRACE_DAYS = 3;
  static final int KEEP_PAYMENTS = 24;
  static final String NAME = "NewsHertz Pro";
  static final String DESCRIPTION = "NewsHertz Pro (mensal)";
  static final int CHECKOUT_MINUTES = 60;
  static final int REUSE_MINUTES = 45;
  static final int KEEP_CHECKOUTS = 5;

  /**
   * O primeiro preço do Pro. Quem assinou por ele continua pagando esse valor na Asaas, então as
   * renovações valem mesmo depois de o preço subir.
   */
  static final BigDecimal FIRST_PRICE = new BigDecimal("12.90");

  static final Set<String> PAID = Set.of("PAYMENT_CONFIRMED", "PAYMENT_RECEIVED");
  static final Set<String> REVERSED =
      Set.of("PAYMENT_REFUNDED", "PAYMENT_CHARGEBACK_REQUESTED", "PAYMENT_CHARGEBACK_DISPUTE");
  static final Set<String> ENDED = Set.of("SUBSCRIPTION_DELETED", "SUBSCRIPTION_INACTIVATED");

  /** Pedido da página /pro/: a conta do app ({@code ?conta=}) ou o email dela. */
  public record Checkout(String conta, String email) {}

  private final AsaasApi asaas;
  private final ProAccounts accounts;
  private final BigDecimal price;
  private final int trialDays;
  private final String site;
  private final Clock clock;

  @Autowired
  public ProBilling(
      AsaasApi asaas,
      ProAccounts accounts,
      @Value("${radar.asaas.pro-price:19.90}") BigDecimal price,
      @Value("${radar.asaas.pro-trial-days:7}") int trialDays,
      @Value("${radar.asaas.site-url:https://www.newshertz.app}") String site) {
    this(asaas, accounts, price, trialDays, site, Clock.systemUTC());
  }

  ProBilling(
      AsaasApi asaas,
      ProAccounts accounts,
      BigDecimal price,
      int trialDays,
      String site,
      Clock clock) {
    this.asaas = asaas;
    this.accounts = accounts;
    this.price = price;
    this.trialDays = Math.max(0, trialDays);
    this.site = site.strip().replaceAll("/+$", "");
    this.clock = clock;
  }

  /**
   * Cria o Checkout da Asaas (ou reaproveita o aberto há pouco) e devolve o link ({@code url}) e os
   * dias de teste grátis dele ({@code trialDays}, "0" quando a cobrança é no dia).
   */
  public synchronized Map<String, String> checkout(Checkout request) {
    if (!asaas.configured()) {
      throw new ApiException(
          HttpStatus.SERVICE_UNAVAILABLE,
          "billing_unavailable",
          "O pagamento do Pro ainda não está disponível.");
    }
    // Pelo app a página traz a conta (?conta=); aberta direto no site, a conta vem do email.
    String user = request.conta() == null ? "" : request.conta().strip();
    boolean byEmail = user.isEmpty();
    if (byEmail) {
      String typed = clean(request.email(), 120);
      user = typed.isEmpty() ? null : accounts.idByEmail(typed);
      if (user == null) throw emailNotFound();
    } else if (!user.matches("[A-Za-z0-9_-]{6,64}")) throw notFound();
    var data = accounts.find(user);
    if (data == null) throw byEmail ? emailNotFound() : notFound();
    if (data.get("email") == null) {
      throw new ApiException(
          HttpStatus.FORBIDDEN,
          "account_required",
          "Crie uma conta no app antes de assinar o Pro.");
    }
    Instant now = clock.instant();
    String subscription = text(data.get("asaasSubscriptionId"));
    if (Plans.pro(data, now) && subscription != null) {
      throw new ApiException(
          HttpStatus.CONFLICT, "already_pro", "Essa conta já tem o NewsHertz Pro.");
    }

    // Checkout aberto há pouco e ainda válido: devolve o mesmo link em vez de criar outro.
    String recent = text(data.get("asaasCheckoutLink"));
    Instant openedAt = instant(data.get("asaasCheckoutAt"));
    if (recent != null
        && openedAt != null
        && openedAt.isAfter(now.minusSeconds(60L * REUSE_MINUTES))) {
      return link(recent, data.get("asaasTrialDue") != null);
    }

    boolean trial = trialAvailable(data);
    LocalDate today = LocalDate.now(clock.withZone(BRAZIL));
    LocalDate firstCharge = trial ? today.plusDays(trialDays) : today;
    try {
      var created =
          asaas.createCheckout(
              new AsaasApi.CheckoutRequest(
                  NAME,
                  DESCRIPTION,
                  price,
                  firstCharge,
                  CHECKOUT_MINUTES,
                  site + "/pro/?pago=1",
                  site + "/pro/",
                  user));
      var checkouts = list(data.get("asaasCheckouts"));
      checkouts.add(created.id());
      var changes = new LinkedHashMap<String, Object>();
      changes.put("asaasCheckouts", last(checkouts, KEEP_CHECKOUTS));
      changes.put("asaasCheckoutLink", created.link());
      changes.put("asaasCheckoutAt", now.toString());
      changes.put("asaasTrialDue", trial ? firstCharge.toString() : FieldValue.delete());
      accounts.update(user, changes);
      log.info("Pro: checkout {} criado para a conta {}", created.id(), user);
      return link(created.link(), trial);
    } catch (AsaasApi.Failure e) {
      log.warn("Pro: checkout da conta {} falhou na Asaas: {} {}", user, e.status, e.getMessage());
      throw new ApiException(
          e.status == 400 ? HttpStatus.BAD_REQUEST : HttpStatus.BAD_GATEWAY,
          "billing_failed",
          e.status == 400 && !e.getMessage().startsWith("asaas_")
              ? e.getMessage()
              : "Não foi possível gerar o pagamento agora. Tente de novo em instantes.");
    }
  }

  private Map<String, String> link(String url, boolean trial) {
    return Map.of("url", url, "trialDays", String.valueOf(trial ? trialDays : 0));
  }

  /** Um teste por conta, e só para quem nunca pagou o Pro (nem com a cobrança estornada). */
  private boolean trialAvailable(Map<String, Object> data) {
    return trialDays > 0
        && data.get("asaasTrialAt") == null
        && data.get("asaasPayments") == null
        && data.get("asaasSubscriptionId") == null;
  }

  /**
   * Aplica um evento do webhook da Asaas. Eventos desconhecidos ou de outras cobranças são
   * ignorados.
   */
  public synchronized void webhook(JsonNode event) {
    String type = event.path("event").asText("");
    if (PAID.contains(type) || REVERSED.contains(type)) payment(type, event.path("payment"));
    else if (type.equals("SUBSCRIPTION_CREATED")) {
      var subscription = event.path("subscription");
      startTrial(subscription, subscription.path("id").asText(""));
    } else if (type.equals("PAYMENT_CREATED")) {
      var payment = event.path("payment");
      startTrial(payment, payment.path("subscription").asText(""));
    } else if (ENDED.contains(type)) ended(event.path("subscription"));
  }

  /**
   * Começa o teste grátis oferecido no checkout: o Pro vale até a primeira cobrança, mais a folga
   * para ela ser confirmada. A Asaas avisa a assinatura e a primeira cobrança dela; vale o que
   * chegar antes. Assinatura sem teste não ganha nada aqui, só quando for paga.
   */
  private void startTrial(JsonNode source, String subscription) {
    if (subscription.isEmpty()) return;
    String user =
        owner(
            source.path("externalReference").asText(null),
            source.path("checkoutSession").asText(null),
            subscription);
    var data = user == null ? null : accounts.find(user);
    if (data == null || data.get("asaasTrialDue") == null || data.get("asaasTrialAt") != null)
      return;
    Instant now = clock.instant();
    Instant ends = afterGrace(LocalDate.parse(data.get("asaasTrialDue").toString()));
    Instant current = currentExpiry(data, now);
    var changes = new LinkedHashMap<String, Object>();
    changes.put("plan", Plans.PRO);
    changes.put(
        "planExpiresAt", (current != null && current.isAfter(ends) ? current : ends).toString());
    changes.put("asaasSubscriptionId", subscription);
    changes.put("asaasTrialAt", now.toString());
    changes.put("asaasTrialDue", FieldValue.delete());
    changes.put("asaasCheckoutLink", FieldValue.delete()); // já usado: não serve para outra vez
    accounts.update(user, changes);
    log.info("Pro: teste grátis da conta {} até {} (assinatura {})", user, ends, subscription);
  }

  private void payment(String type, JsonNode payment) {
    String id = payment.path("id").asText("");
    String subscription = payment.path("subscription").asText("");
    if (id.isEmpty() || subscription.isEmpty()) return; // cobrança avulsa: não é do Pro
    String user =
        owner(
            payment.path("externalReference").asText(null),
            payment.path("checkoutSession").asText(null),
            subscription);
    var data = user == null ? null : accounts.find(user);
    if (data == null) {
      log.warn("Pro: cobrança {} sem conta conhecida (assinatura {})", id, subscription);
      return;
    }
    var applied = payments(data);
    Instant now = clock.instant();
    if (PAID.contains(type)) {
      if (applied.contains(id)) return;
      BigDecimal value = payment.path("value").decimalValue();
      if (value.compareTo(price.min(FIRST_PRICE)) < 0) {
        log.warn("Pro: cobrança {} de R$ {} abaixo do preço; ignorada", id, value);
        return;
      }
      Instant expires = extend(currentExpiry(data, now), dueDate(payment, now), now);
      applied.add(id);
      var changes = new LinkedHashMap<String, Object>();
      changes.put("plan", Plans.PRO);
      changes.put("planExpiresAt", expires.toString());
      changes.put("asaasSubscriptionId", subscription);
      changes.put("asaasPayments", last(applied, KEEP_PAYMENTS));
      changes.put("asaasTrialDue", FieldValue.delete());
      accounts.update(user, changes);
      log.info("Pro: conta {} paga até {} (cobrança {})", user, expires, id);
    } else if (applied.contains(id)) {
      applied.remove(id);
      var changes = new LinkedHashMap<String, Object>();
      changes.put("plan", FieldValue.delete());
      changes.put("planExpiresAt", FieldValue.delete());
      changes.put("asaasPayments", applied);
      accounts.update(user, changes);
      log.info("Pro: retirado da conta {} ({} na cobrança {})", user, type, id);
    }
  }

  /** Assinatura cancelada: o Pro segue até o fim do período pago, só esquecemos a assinatura. */
  private void ended(JsonNode subscription) {
    String id = subscription.path("id").asText("");
    if (id.isEmpty()) return;
    String user =
        owner(
            subscription.path("externalReference").asText(null),
            subscription.path("checkoutSession").asText(null),
            null);
    var data = user == null ? null : accounts.find(user);
    if (data != null && id.equals(data.get("asaasSubscriptionId")))
      accounts.update(user, Map.of("asaasSubscriptionId", FieldValue.delete()));
  }

  /**
   * Conta dona de uma cobrança ou assinatura: pela referência externa (id da conta), pelo checkout
   * que a criou ou, em último caso, pelos dados da assinatura na Asaas.
   */
  private String owner(String reference, String checkout, String subscription) {
    String user = text(reference);
    if (user != null && accounts.find(user) != null) return user;
    if (text(checkout) != null) {
      user = accounts.idByCheckout(checkout);
      if (user != null) return user;
    }
    if (subscription == null) return null;
    var info = asaas.subscription(subscription);
    if (info == null) return null;
    user = text(info.externalReference());
    if (user != null && accounts.find(user) != null) return user;
    return text(info.checkoutSession()) == null
        ? null
        : accounts.idByCheckout(info.checkoutSession());
  }

  /** Cancela a renovação do Pro da pessoa; o que já foi pago continua valendo. */
  public synchronized void cancel(String user) {
    if (!cancelIfActive(user)) {
      throw new ApiException(
          HttpStatus.NOT_FOUND, "no_subscription", "Não há assinatura do Pro para cancelar.");
    }
  }

  /**
   * Cancela a renovação, se houver uma, e diz se havia. Sem a confirmação da Asaas lança erro: quem
   * chama (a exclusão de conta) não pode seguir e deixar a pessoa sendo cobrada.
   */
  public synchronized boolean cancelIfActive(String user) {
    var data = accounts.find(user);
    String subscription = data == null ? null : text(data.get("asaasSubscriptionId"));
    if (subscription == null) return false;
    try {
      asaas.cancelSubscription(subscription);
    } catch (AsaasApi.Failure e) {
      if (e.status != 404) {
        throw new ApiException(
            HttpStatus.BAD_GATEWAY,
            "billing_failed",
            "Não foi possível cancelar a assinatura do Pro agora. Tente de novo em instantes.");
      }
    }
    accounts.update(user, Map.of("asaasSubscriptionId", FieldValue.delete()));
    log.info("Pro: renovação da conta {} cancelada (assinatura {})", user, subscription);
    return true;
  }

  /** Novo fim do Pro: um mês depois do vencimento pago, mais a folga; nunca encurta o atual. */
  static Instant extend(Instant current, LocalDate due, Instant now) {
    Instant paid = afterGrace(due.plusMonths(1));
    Instant result = paid.isAfter(now) ? paid : now.plusSeconds(86_400L * GRACE_DAYS);
    return current != null && current.isAfter(result) ? current : result;
  }

  /** Fim do último dia de folga depois de {@code day}, em Brasília. */
  private static Instant afterGrace(LocalDate day) {
    return day.plusDays(GRACE_DAYS + 1).atStartOfDay(BRAZIL).toInstant();
  }

  private static Instant currentExpiry(Map<String, Object> data, Instant now) {
    if (!Plans.PRO.equals(data.get("plan")) || data.get("planExpiresAt") == null) return null;
    try {
      return Instant.parse(data.get("planExpiresAt").toString());
    } catch (DateTimeParseException e) {
      return null;
    }
  }

  private static LocalDate dueDate(JsonNode payment, Instant now) {
    try {
      return LocalDate.parse(payment.path("dueDate").asText(""));
    } catch (DateTimeParseException e) {
      return LocalDate.ofInstant(now, BRAZIL);
    }
  }

  private static List<String> payments(Map<String, Object> data) {
    return list(data.get("asaasPayments"));
  }

  private static List<String> list(Object value) {
    var result = new ArrayList<String>();
    if (value instanceof List<?> items)
      for (var item : items) if (item != null) result.add(item.toString());
    return result;
  }

  private static List<String> last(List<String> ids, int keep) {
    return ids.size() <= keep ? ids : new ArrayList<>(ids.subList(ids.size() - keep, ids.size()));
  }

  private static Instant instant(Object value) {
    if (value == null) return null;
    try {
      return Instant.parse(value.toString());
    } catch (DateTimeParseException e) {
      return null;
    }
  }

  private static String clean(String value, int max) {
    String v = value == null ? "" : value.strip().replaceAll("\\s+", " ");
    if (v.length() > max || v.codePoints().anyMatch(Character::isISOControl))
      throw ApiException.invalid("Revise os dados informados.");
    return v;
  }

  private static String text(Object value) {
    return value == null || value.toString().isBlank() ? null : value.toString();
  }

  private static ApiException emailNotFound() {
    return new ApiException(
        HttpStatus.NOT_FOUND,
        "account_not_found",
        "Não encontramos uma conta com esse email. Crie sua conta no app primeiro, ou use o "
            + "email com que você entra no NewsHertz.");
  }

  private static ApiException notFound() {
    return new ApiException(
        HttpStatus.NOT_FOUND,
        "account_not_found",
        "Conta não encontrada. Abra esta página pelo botão do Pro no app.");
  }
}
