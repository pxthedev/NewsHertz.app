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

  /** Checkout criado: id e o link que a pessoa abre para pagar. */
  record CheckoutLink(String id, String link) {}

  /** O que liga uma assinatura à conta: referência externa e o checkout que a criou. */
  record SubscriptionInfo(String externalReference, String checkoutSession) {}

  /** Pedido de checkout de assinatura mensal; a pessoa informa nome e CPF na tela da Asaas. */
  record CheckoutRequest(
      String name,
      String description,
      BigDecimal value,
      LocalDate nextDueDate,
      int minutesToExpire,
      String successUrl,
      String cancelUrl,
      String externalReference) {}

  boolean configured();

  /** Cria o Checkout da Asaas com assinatura recorrente no cartão (POST /checkouts). */
  CheckoutLink createCheckout(CheckoutRequest request);

  /** Dados da assinatura (GET /subscriptions/{id}), ou null se ela não existe. */
  SubscriptionInfo subscription(String subscription);

  /** Cancela a assinatura (DELETE /subscriptions/{id}). */
  void cancelSubscription(String subscription);
}
