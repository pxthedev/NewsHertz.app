package br.com.radar.billing;

import static br.com.radar.common.PostgresStore.await;

import br.com.radar.auth.AuthService;
import br.com.radar.auth.IdentityRepository;
import br.com.radar.common.PostgresStore;
import java.util.Map;
import org.springframework.stereotype.Component;

/** Acesso aos dados da conta que a cobrança do Pro lê e grava (documento da pessoa). */
@Component
public class ProAccounts {
  private final PostgresStore store;
  private final IdentityRepository identities;

  public ProAccounts(PostgresStore store, IdentityRepository identities) {
    this.store = store;
    this.identities = identities;
  }

  /** Dados da conta, ou null se ela não existe ou foi excluída. */
  public Map<String, Object> find(String user) {
    var snapshot = store.get(identities.userRef(user));
    if (!snapshot.exists() || Boolean.TRUE.equals(snapshot.getBoolean("deleted"))) return null;
    return snapshot.getData();
  }

  /** Id da conta com esse email (normalizado como no login), ou null. */
  public String idByEmail(String email) {
    var snapshot = identities.byEmail(AuthService.normalize(email));
    if (snapshot == null || !snapshot.exists()) return null;
    return snapshot.getId();
  }

  /** Id da conta que abriu esse checkout da Asaas (campo {@code asaasCheckouts}), ou null. */
  public String idByCheckout(String checkout) {
    var found =
        store.query(
            store.collection("users").whereArrayContains("asaasCheckouts", checkout).limit(1));
    return found.isEmpty() ? null : found.getFirst().getId();
  }

  /** Atualiza campos; {@code PostgresStore.FieldValue.delete()} apaga o campo. */
  public void update(String user, Map<String, Object> changes) {
    await(identities.userRef(user).update(changes));
  }
}
