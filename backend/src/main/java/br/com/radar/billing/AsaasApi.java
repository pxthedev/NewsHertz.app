package br.com.radar.billing;

import java.math.BigDecimal;
import java.time.LocalDate;

/** O que o NewsHertz usa da API da Asaas (https://docs.asaas.com). */
public interface AsaasApi {
  /** Falha ao falar com a Asaas; {@code message} vem da própria Asaas quando ela explica o erro. */
  class Failure extends RuntimeException {
    public final int status;

    public Failure(int status, String message) {
      super(message, null, false, false);
      this.status = status;
    }
  }

  boolean configured();

  /** Cria o cliente (POST /customers) e devolve o id. */
  String createCustomer(String name, String email, String cpfCnpj, String externalReference);

  /** Cria a assinatura mensal (POST /subscriptions) e devolve o id. */
  String createSubscription(
      String customer,
      String billingType,
      BigDecimal value,
      LocalDate nextDueDate,
      String description,
      String externalReference);

  /** Link da fatura da cobrança em aberto mais antiga da assinatura, ou null se não houver. */
  String pendingInvoiceUrl(String subscription);

  /** {@code externalReference} da assinatura (o id da conta no app), ou null. */
  String subscriptionReference(String subscription);

  /** Cancela a assinatura (DELETE /subscriptions/{id}). */
  void cancelSubscription(String subscription);
}
