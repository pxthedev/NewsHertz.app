package br.com.radar;

import static org.assertj.core.api.Assertions.*;

import br.com.radar.auth.SupabaseAdmin;
import com.sun.net.httpserver.HttpServer;
import java.net.InetSocketAddress;
import java.util.*;
import org.junit.jupiter.api.*;

class SupabaseAdminTest {
  HttpServer server;
  int status;
  final List<String> calls = Collections.synchronizedList(new ArrayList<>());
  String base;

  @BeforeEach
  void setup() throws Exception {
    status = 200;
    server = HttpServer.create(new InetSocketAddress("127.0.0.1", 0), 0);
    server.createContext(
        "/auth/v1/admin/users/",
        exchange -> {
          var h = exchange.getRequestHeaders();
          calls.add(
              exchange.getRequestMethod()
                  + " "
                  + exchange.getRequestURI().getPath()
                  + " "
                  + h.getFirst("apikey")
                  + " "
                  + h.getFirst("Authorization"));
          exchange.sendResponseHeaders(status, -1);
          exchange.close();
        });
    server.start();
    base = "http://127.0.0.1:" + server.getAddress().getPort();
  }

  @AfterEach
  void stop() {
    server.stop(0);
  }

  @Test
  void deletesTheSupabaseUserWithTheServiceRoleKey() {
    var admin = new SupabaseAdmin(base, "service-key");
    String id = UUID.randomUUID().toString();
    assertThat(admin.deleteUser("supabase:" + id)).isTrue();
    assertThat(calls)
        .containsExactly("DELETE /auth/v1/admin/users/" + id + " service-key Bearer service-key");
  }

  @Test
  void failuresAreSwallowedAndUnknownIdsAreIgnored() {
    var admin = new SupabaseAdmin(base, "service-key");
    status = 500;
    assertThat(admin.deleteUser("supabase:" + UUID.randomUUID())).isFalse();
    status = 404;
    assertThat(admin.deleteUser("supabase:" + UUID.randomUUID())).isTrue();
    calls.clear();
    assertThat(admin.deleteUser("google:123")).isFalse();
    assertThat(admin.deleteUser("supabase:../../etc")).isFalse();
    assertThat(admin.deleteUser(null)).isFalse();
    assertThat(calls).isEmpty();
  }

  @Test
  void withoutTheKeyNothingIsCalled() {
    var admin = new SupabaseAdmin(base, "");
    assertThat(admin.configured()).isFalse();
    assertThat(admin.deleteUser("supabase:" + UUID.randomUUID())).isFalse();
    assertThat(calls).isEmpty();
  }
}
