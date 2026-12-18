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
import java.util.Locale;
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
 * <p>Checkout: a página /pro/ do site manda a conta do app e os dados de cobrança; criamos (ou
 * reaproveitamos) o cliente e a assinatura mensal na Asaas, com {@code externalReference} = id da
 * conta, e devolvemos o link da fatura. Webhook: cada cobrança confirmada estende o Pro até um mês
 * depois do vencimento (mais {@link #GRACE_DAYS} dias de folga); estorno tira o Pro.
 *
 * <p>Campos no documento da pessoa: {@code asaasCustomerId}, {@code asaasSubscriptionId} e {@code
 * asaasPayments} (cobranças já aplicadas, para o webhook repetido não contar duas vezes).
 */
@Service
public class ProBilling {
  private static final Logger log = LoggerFactory.getLogger(ProBilling.class);
  static final ZoneId BRAZIL = ZoneId.of("America/Sao_Paulo");
  static final int GRACE_DAYS = 3;
  static final int KEEP_PAYMENTS = 24;
  static final String DESCRIPTION = "NewsHertz Pro (mensal)";
  static final Set<String> METHODS = Set.of("UNDEFINED", "PIX", "CREDIT_CARD", "BOLETO");
  static final Set<String> PAID = Set.of("PAYMENT_CONFIRMED", "PAYMENT_RECEIVED");
  static final Set<String> REVERSED =
      Set.of("PAYMENT_REFUNDED", "PAYMENT_CHARGEBACK_REQUESTED", "PAYMENT_CHARGEBACK_DISPUTE");
  static final Set<String> ENDED = Set.of("SUBSCRIPTION_DELETED", "SUBSCRIPTION_INACTIVATED");

  public record Checkout(String conta, String nome, String email, String cpfCnpj, String metodo) {}

  private final AsaasApi asaas;
  private final ProAccounts accounts;
  private final BigDecimal price;
  private final Clock clock;

  @Autowired
  public ProBilling(
      AsaasApi asaas,
      ProAccounts accounts,
      @Value("${radar.asaas.pro-price:12.90}") BigDecimal price) {
    this(asaas, accounts, price, Clock.systemUTC());
  }

  ProBilling(AsaasApi asaas, ProAccounts accounts, BigDecimal price, Clock clock) {
    this.asaas = asaas;
    this.accounts = accounts;
    this.price = price;
    this.clock = clock;
  }

  /** Cria a assinatura (ou reaproveita a que aguarda pagamento) e devolve o link da fatura. */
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

    String name = clean(request.nome(), 100);
    String email = clean(request.email(), 120).toLowerCase(Locale.ROOT);
    String document = digits(request.cpfCnpj());
    String method =
        request.metodo() == null || request.metodo().isBlank() ? "UNDEFINED" : request.metodo();
    if (name.split("\\s+").length < 2) throw ApiException.invalid("Informe seu nome completo.");
    if (!email.matches("[^\\s@]+@[^\\s@]+\\.[^\\s@]+"))
      throw ApiException.invalid("Informe um email válido.");
    if (!validCpf(document) && !validCnpj(document))
      throw ApiException.invalid("Informe um CPF ou CNPJ válido.");
    if (!METHODS.contains(method)) throw ApiException.invalid("Forma de pagamento inválida.");

    try {
      // Assinatura já criada e ainda não paga: devolve a mesma fatura em vez de duplicar.
      if (subscription != null) {
        String pending = asaas.pendingInvoiceUrl(subscription);
        if (pending != null) return Map.of("url", pending);
      }
      String customer = text(data.get("asaasCustomerId"));
      if (customer == null) {
        customer = asaas.createCustomer(name, email, document, user);
        accounts.update(user, Map.of("asaasCustomerId", customer));
      }
      subscription =
          asaas.createSubscription(
              customer, method, price, LocalDate.now(clock.withZone(BRAZIL)), DESCRIPTION, user);
      accounts.update(user, Map.of("asaasSubscriptionId", subscription));
      String url = asaas.pendingInvoiceUrl(subscription);
      if (url == null) throw new AsaasApi.Failure(502, "no_invoice");
      log.info("Pro: assinatura {} criada para a conta {}", subscription, user);
      return Map.of("url", url);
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

  /**
   * Aplica um evento do webhook da Asaas. Eventos desconhecidos ou de outras cobranças são
   * ignorados.
   */
  public synchronized void webhook(JsonNode event) {
    String type = event.path("event").asText("");
    if (PAID.contains(type) || REVERSED.contains(type)) payment(type, event.path("payment"));
    else if (ENDED.contains(type)) ended(event.path("subscription"));
  }

  private void payment(String type, JsonNode payment) {
    String id = payment.path("id").asText("");
    String subscription = payment.path("subscription").asText("");
    if (id.isEmpty() || subscription.isEmpty()) return; // cobrança avulsa: não é do Pro
    String user = text(payment.path("externalReference").asText(null));
    if (user == null) user = asaas.subscriptionReference(subscription);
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
      if (value.compareTo(price) < 0) {
        log.warn("Pro: cobrança {} de R$ {} abaixo do preço; ignorada", id, value);
        return;
      }
      Instant expires = extend(currentExpiry(data, now), dueDate(payment, now), now);
      applied.add(id);
      var changes = new LinkedHashMap<String, Object>();
      changes.put("plan", Plans.PRO);
      changes.put("planExpiresAt", expires.toString());
      changes.put("asaasSubscriptionId", subscription);
      changes.put("asaasPayments", trim(applied));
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
    String user = text(subscription.path("externalReference").asText(null));
    if (id.isEmpty() || user == null) return;
    var data = accounts.find(user);
    if (data != null && id.equals(data.get("asaasSubscriptionId")))
      accounts.update(user, Map.of("asaasSubscriptionId", FieldValue.delete()));
  }

  /** Cancela a renovação do Pro da pessoa; o que já foi pago continua valendo. */
  public synchronized void cancel(String user) {
    var data = accounts.find(user);
    String subscription = data == null ? null : text(data.get("asaasSubscriptionId"));
    if (subscription == null) {
      throw new ApiException(
          HttpStatus.NOT_FOUND, "no_subscription", "Não há assinatura do Pro para cancelar.");
    }
    try {
      asaas.cancelSubscription(subscription);
    } catch (AsaasApi.Failure e) {
      if (e.status != 404) {
        throw new ApiException(
            HttpStatus.BAD_GATEWAY,
            "billing_failed",
            "Não foi possível cancelar agora. Tente de novo em instantes.");
      }
    }
    accounts.update(user, Map.of("asaasSubscriptionId", FieldValue.delete()));
  }

  /** Novo fim do Pro: um mês depois do vencimento pago, mais a folga; nunca encurta o atual. */
  static Instant extend(Instant current, LocalDate due, Instant now) {
    Instant paid = due.plusMonths(1).plusDays(GRACE_DAYS + 1).atStartOfDay(BRAZIL).toInstant();
    Instant result = paid.isAfter(now) ? paid : now.plusSeconds(86_400L * GRACE_DAYS);
    return current != null && current.isAfter(result) ? current : result;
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
    var result = new ArrayList<String>();
    if (data.get("asaasPayments") instanceof List<?> list)
      for (var item : list) if (item != null) result.add(item.toString());
    return result;
  }

  private static List<String> trim(List<String> ids) {
    return ids.size() <= KEEP_PAYMENTS ? ids : ids.subList(ids.size() - KEEP_PAYMENTS, ids.size());
  }

  static boolean validCpf(String cpf) {
    if (cpf.length() != 11 || cpf.chars().distinct().count() == 1) return false;
    for (int size : new int[] {9, 10}) {
      int sum = 0;
      for (int i = 0; i < size; i++) sum += (cpf.charAt(i) - '0') * (size + 1 - i);
      if ((sum * 10) % 11 % 10 != cpf.charAt(size) - '0') return false;
    }
    return true;
  }

  static boolean validCnpj(String cnpj) {
    if (cnpj.length() != 14 || cnpj.chars().distinct().count() == 1) return false;
    int[] weights = {6, 5, 4, 3, 2, 9, 8, 7, 6, 5, 4, 3, 2};
    for (int size : new int[] {12, 13}) {
      int sum = 0;
      for (int i = 0; i < size; i++) sum += (cnpj.charAt(i) - '0') * weights[i + 13 - size];
      int rest = sum % 11;
      if ((rest < 2 ? 0 : 11 - rest) != cnpj.charAt(size) - '0') return false;
    }
    return true;
  }

  private static String digits(String value) {
    return value == null ? "" : value.replaceAll("\\D", "");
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
