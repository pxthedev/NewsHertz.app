package br.com.radar.billing;

import static org.assertj.core.api.Assertions.assertThat;
import static org.assertj.core.api.Assertions.assertThatThrownBy;

import br.com.radar.common.ApiException;
import br.com.radar.common.PostgresStore.FieldValue;
import br.com.radar.user.Plans;
import com.fasterxml.jackson.databind.JsonNode;
import com.fasterxml.jackson.databind.ObjectMapper;
import java.math.BigDecimal;
import java.time.Clock;
import java.time.Instant;
import java.time.LocalDate;
import java.time.ZoneOffset;
import java.util.ArrayList;
import java.util.HashMap;
import java.util.List;
import java.util.Map;
import org.junit.jupiter.api.Test;

class ProBillingTest {
  private static final Instant NOW = Instant.parse("2026-12-18T15:00:00Z");
  private static final ObjectMapper JSON = new ObjectMapper();
  private static final String CPF = "529.982.247-25";

  /** Asaas falsa: guarda as chamadas e devolve ids previsíveis. */
  static class FakeAsaas implements AsaasApi {
    boolean configured = true;
    final List<String> calls = new ArrayList<>();
    final Map<String, String> references = new HashMap<>();
    String pending = "https://www.asaas.com/i/fatura1";
    Failure failure;

    @Override
    public boolean configured() {
      return configured;
    }

    @Override
    public String createCustomer(String name, String email, String cpfCnpj, String reference) {
      if (failure != null) throw failure;
      calls.add("customer " + name + " " + email + " " + cpfCnpj + " " + reference);
      return "cus_1";
    }

    @Override
    public String createSubscription(
        String customer,
        String billingType,
        BigDecimal value,
        LocalDate nextDueDate,
        String description,
        String reference) {
      calls.add("subscription " + customer + " " + billingType + " " + value + " " + nextDueDate);
      references.put("sub_1", reference);
      return "sub_1";
    }

    @Override
    public String pendingInvoiceUrl(String subscription) {
      calls.add("pending " + subscription);
      return pending;
    }

    @Override
    public String subscriptionReference(String subscription) {
      return references.get(subscription);
    }

    @Override
    public void cancelSubscription(String subscription) {
      calls.add("cancel " + subscription);
    }
  }

  /** Contas em memória, com a mesma regra de apagar campo do banco. */
  static class MemoryAccounts extends ProAccounts {
    final Map<String, Map<String, Object>> users = new HashMap<>();

    MemoryAccounts() {
      super(null, null);
    }

    @Override
    public Map<String, Object> find(String user) {
      var data = users.get(user);
      return data == null ? null : new HashMap<>(data);
    }

    @Override
    public String idByEmail(String email) {
      String wanted = email.trim().toLowerCase();
      return users.entrySet().stream()
          .filter(e -> wanted.equals(e.getValue().get("email")))
          .map(Map.Entry::getKey)
          .findFirst()
          .orElse(null);
    }

    @Override
    public void update(String user, Map<String, Object> changes) {
      var data = users.get(user);
      changes.forEach(
          (k, v) -> {
            if (v instanceof FieldValue) data.remove(k);
            else data.put(k, v);
          });
    }
  }

  private final FakeAsaas asaas = new FakeAsaas();
  private final MemoryAccounts accounts = new MemoryAccounts();
  private final ProBilling billing =
      new ProBilling(asaas, accounts, new BigDecimal("12.90"), Clock.fixed(NOW, ZoneOffset.UTC));

  ProBillingTest() {
    accounts.users.put("conta-123", new HashMap<>(Map.of("email", "ana@teste.com", "name", "Ana")));
    accounts.users.put("anonima-1", new HashMap<>(Map.of("name", "Leitor")));
  }

  private static ProBilling.Checkout checkout(String conta) {
    return new ProBilling.Checkout(conta, "Ana Teste", "Ana@Teste.com", CPF, "PIX");
  }

  private static JsonNode event(String json) throws Exception {
    return JSON.readTree(json.replace('\'', '"'));
  }

  private static JsonNode paid(String type, String id, String dueDate, String value)
      throws Exception {
    return event(
        "{'event':'"
            + type
            + "','payment':{'id':'"
            + id
            + "','subscription':'sub_1','externalReference':'conta-123','dueDate':'"
            + dueDate
            + "','value':"
            + value
            + "}}");
  }

  @Test
  void checkoutCreatesCustomerAndSubscriptionAndReturnsTheInvoice() {
    var result = billing.checkout(checkout("conta-123"));

    assertThat(result).containsEntry("url", "https://www.asaas.com/i/fatura1");
    assertThat(asaas.calls)
        .containsExactly(
            "customer Ana Teste ana@teste.com 52998224725 conta-123",
            "subscription cus_1 PIX 12.90 2026-12-18",
            "pending sub_1");
    assertThat(accounts.users.get("conta-123"))
        .containsEntry("asaasCustomerId", "cus_1")
        .containsEntry("asaasSubscriptionId", "sub_1");
  }

  @Test
  void secondCheckoutReusesThePendingInvoice() {
    billing.checkout(checkout("conta-123"));
    asaas.calls.clear();

    assertThat(billing.checkout(checkout("conta-123"))).containsEntry("url", asaas.pending);
    assertThat(asaas.calls).containsExactly("pending sub_1");
  }

  @Test
  void withoutAccountInTheLinkFindsTheAccountByEmail() {
    var result =
        billing.checkout(new ProBilling.Checkout(null, "Ana Teste", " ANA@teste.com ", CPF, "PIX"));

    assertThat(result).containsEntry("url", asaas.pending);
    assertThat(asaas.calls.get(0))
        .isEqualTo("customer Ana Teste ana@teste.com 52998224725 conta-123");
    assertThat(accounts.users.get("conta-123")).containsEntry("asaasSubscriptionId", "sub_1");

    assertThatThrownBy(
            () ->
                billing.checkout(
                    new ProBilling.Checkout("", "Bia Teste", "bia@teste.com", CPF, "PIX")))
        .isInstanceOfSatisfying(
            ApiException.class,
            e -> {
              assertThat(e.code).isEqualTo("account_not_found");
              assertThat(e.getMessage()).contains("email");
            });
  }

  @Test
  void checkoutRejectsBadRequests() {
    assertThatThrownBy(() -> billing.checkout(checkout("nao-existe")))
        .isInstanceOfSatisfying(
            ApiException.class, e -> assertThat(e.code).isEqualTo("account_not_found"));
    assertThatThrownBy(() -> billing.checkout(checkout("anonima-1")))
        .isInstanceOfSatisfying(
            ApiException.class, e -> assertThat(e.code).isEqualTo("account_required"));
    assertThatThrownBy(
            () ->
                billing.checkout(
                    new ProBilling.Checkout("conta-123", "Ana", "ana@teste.com", CPF, null)))
        .isInstanceOf(ApiException.class);
    assertThatThrownBy(
            () ->
                billing.checkout(
                    new ProBilling.Checkout(
                        "conta-123", "Ana Teste", "ana@teste.com", "111.111.111-11", null)))
        .isInstanceOf(ApiException.class);
    assertThatThrownBy(
            () ->
                billing.checkout(
                    new ProBilling.Checkout("conta-123", "Ana Teste", "ana@teste.com", CPF, "BTC")))
        .isInstanceOf(ApiException.class);
    assertThat(asaas.calls).isEmpty();
  }

  @Test
  void checkoutIsUnavailableWithoutKeyAndExplainsAsaasErrors() {
    asaas.configured = false;
    assertThatThrownBy(() -> billing.checkout(checkout("conta-123")))
        .isInstanceOfSatisfying(
            ApiException.class, e -> assertThat(e.code).isEqualTo("billing_unavailable"));

    asaas.configured = true;
    asaas.failure = new AsaasApi.Failure(400, "O CPF informado é inválido.");
    assertThatThrownBy(() -> billing.checkout(checkout("conta-123")))
        .isInstanceOfSatisfying(
            ApiException.class,
            e -> {
              assertThat(e.code).isEqualTo("billing_failed");
              assertThat(e.getMessage()).isEqualTo("O CPF informado é inválido.");
            });
  }

  @Test
  void paidChargeGrantsProUntilAMonthAfterTheDueDateOnlyOnce() throws Exception {
    billing.checkout(checkout("conta-123"));
    billing.webhook(paid("PAYMENT_CONFIRMED", "pay_1", "2026-12-18", "12.90"));

    var user = accounts.users.get("conta-123");
    assertThat(user).containsEntry("plan", Plans.PRO);
    // 18/01 + 3 dias de folga, até o fim do dia em Brasília (03:00 UTC do dia seguinte).
    assertThat(user).containsEntry("planExpiresAt", "2027-01-22T03:00:00Z");
    assertThat(Plans.pro(user, NOW)).isTrue();

    // RECEIVED da mesma cobrança (cartão manda os dois) não estende de novo.
    billing.webhook(paid("PAYMENT_RECEIVED", "pay_1", "2026-12-18", "12.90"));
    assertThat(accounts.users.get("conta-123"))
        .containsEntry("planExpiresAt", "2027-01-22T03:00:00Z");

    // A cobrança do mês seguinte estende a partir do próprio vencimento.
    billing.webhook(paid("PAYMENT_CONFIRMED", "pay_2", "2027-01-18", "12.90"));
    assertThat(accounts.users.get("conta-123"))
        .containsEntry("planExpiresAt", "2027-02-22T03:00:00Z");

    // Com o Pro ativo e assinatura, não deixa assinar de novo.
    assertThatThrownBy(() -> billing.checkout(checkout("conta-123")))
        .isInstanceOfSatisfying(
            ApiException.class, e -> assertThat(e.code).isEqualTo("already_pro"));
  }

  @Test
  void findsTheAccountThroughTheSubscriptionWhenThePaymentHasNoReference() throws Exception {
    billing.checkout(checkout("conta-123"));
    billing.webhook(
        event(
            "{'event':'PAYMENT_RECEIVED','payment':{'id':'pay_9','subscription':'sub_1',"
                + "'dueDate':'2026-12-18','value':12.9}}"));
    assertThat(accounts.users.get("conta-123")).containsEntry("plan", Plans.PRO);
  }

  @Test
  void ignoresChargesThatAreNotFromTheProSubscription() throws Exception {
    billing.webhook(event("{'event':'PAYMENT_CONFIRMED','payment':{'id':'pay_x','value':12.9}}"));
    billing.webhook(paid("PAYMENT_CONFIRMED", "pay_low", "2026-12-18", "1.00"));
    billing.webhook(event("{'event':'PAYMENT_CREATED','payment':{'id':'pay_1'}}"));
    assertThat(accounts.users.get("conta-123")).doesNotContainKey("plan");
  }

  @Test
  void refundRemovesProAndCancelledSubscriptionKeepsThePaidPeriod() throws Exception {
    billing.checkout(checkout("conta-123"));
    billing.webhook(paid("PAYMENT_CONFIRMED", "pay_1", "2026-12-18", "12.90"));

    billing.webhook(
        event(
            "{'event':'SUBSCRIPTION_DELETED','subscription':{'id':'sub_1',"
                + "'externalReference':'conta-123'}}"));
    var user = accounts.users.get("conta-123");
    assertThat(user).doesNotContainKey("asaasSubscriptionId").containsEntry("plan", Plans.PRO);

    billing.webhook(paid("PAYMENT_REFUNDED", "pay_1", "2026-12-18", "12.90"));
    assertThat(accounts.users.get("conta-123")).doesNotContainKeys("plan", "planExpiresAt");
  }

  @Test
  void cancelStopsTheRenewal() {
    billing.checkout(checkout("conta-123"));
    billing.cancel("conta-123");

    assertThat(asaas.calls).contains("cancel sub_1");
    assertThat(accounts.users.get("conta-123")).doesNotContainKey("asaasSubscriptionId");
    assertThatThrownBy(() -> billing.cancel("conta-123"))
        .isInstanceOfSatisfying(
            ApiException.class, e -> assertThat(e.code).isEqualTo("no_subscription"));
  }

  @Test
  void validatesBrazilianDocuments() {
    assertThat(ProBilling.validCpf("52998224725")).isTrue();
    assertThat(ProBilling.validCpf("52998224724")).isFalse();
    assertThat(ProBilling.validCpf("00000000000")).isFalse();
    assertThat(ProBilling.validCnpj("11222333000181")).isTrue();
    assertThat(ProBilling.validCnpj("11222333000182")).isFalse();
  }

  @Test
  void extensionNeverShortensThePlan() {
    var later = Instant.parse("2027-06-01T00:00:00Z");
    assertThat(ProBilling.extend(later, LocalDate.parse("2026-12-18"), NOW)).isEqualTo(later);
    // Vencimento muito antigo (pagamento atrasado): ainda dá a folga a partir de agora.
    assertThat(ProBilling.extend(null, LocalDate.parse("2026-01-01"), NOW))
        .isEqualTo(NOW.plusSeconds(3 * 86_400L));
  }
}
