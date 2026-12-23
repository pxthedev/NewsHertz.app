package br.com.radar.delivery;

import com.fasterxml.jackson.databind.ObjectMapper;
import java.io.ByteArrayOutputStream;
import java.math.BigInteger;
import java.net.URI;
import java.net.http.*;
import java.nio.ByteBuffer;
import java.nio.charset.StandardCharsets;
import java.security.*;
import java.security.interfaces.*;
import java.security.spec.*;
import java.time.*;
import java.util.*;
import javax.crypto.*;
import javax.crypto.spec.*;
import org.springframework.beans.factory.annotation.Value;
import org.springframework.stereotype.Component;

/**
 * Envio de Web Push (notificações do PWA) sem serviço intermediário: assina com VAPID (RFC 8292) e
 * cifra a mensagem para o aparelho com aes128gcm (RFC 8291/8188).
 *
 * <p>Ativo quando WEB_PUSH_PUBLIC_KEY e WEB_PUSH_PRIVATE_KEY estão definidos
 * (scripts/web-push-keys.ps1 gera o par).
 */
@Component
public class WebPushClient {
  /** Inscrição do navegador, no formato que o app envia. */
  public record Subscription(String endpoint, String p256dh, String auth) {}

  public enum Result {
    SENT,
    /** O navegador cancelou a inscrição: não adianta tentar de novo. */
    GONE,
    FAILED
  }

  /** Servidores de push dos navegadores. O endpoint vem do cliente: nada fora daqui é chamado. */
  private static final List<String> HOSTS =
      List.of(
          "push.apple.com",
          "fcm.googleapis.com",
          "push.services.mozilla.com",
          "notify.windows.com");

  private static final Base64.Encoder B64 = Base64.getUrlEncoder().withoutPadding();
  private static final ECParameterSpec P256 = p256();

  private final HttpClient http =
      HttpClient.newBuilder()
          .connectTimeout(Duration.ofSeconds(5))
          .followRedirects(HttpClient.Redirect.NEVER)
          .build();
  private final ObjectMapper json;
  private final String publicKey;
  private final ECPrivateKey privateKey;
  private final String subject;

  public WebPushClient(
      ObjectMapper json,
      @Value("${radar.push.web-public-key:}") String publicKey,
      @Value("${radar.push.web-private-key:}") String privateKey,
      @Value("${radar.push.web-subject:}") String subject) {
    this.json = json;
    this.publicKey = publicKey.strip();
    this.subject = subject.strip();
    if (this.publicKey.isEmpty() != privateKey.isBlank())
      throw new IllegalArgumentException(
          "Defina WEB_PUSH_PUBLIC_KEY e WEB_PUSH_PRIVATE_KEY juntas.");
    try {
      this.privateKey = privateKey.isBlank() ? null : privateKey(decode(privateKey.strip()));
      if (this.privateKey != null) checkPair(publicKey(decode(this.publicKey)), this.privateKey);
    } catch (GeneralSecurityException | RuntimeException e) {
      throw new IllegalArgumentException("Par de chaves WEB_PUSH_* inválido.");
    }
  }

  public boolean configured() {
    return privateKey != null;
  }

  /** Chave que o navegador usa para se inscrever; vazia quando o Web Push está desligado. */
  public String publicKey() {
    return publicKey;
  }

  public Result send(Subscription to, Map<String, ?> message) {
    if (!configured() || !allowed(to.endpoint())) return Result.FAILED;
    try {
      var uri = URI.create(to.endpoint());
      var request =
          HttpRequest.newBuilder(uri)
              .timeout(Duration.ofSeconds(10))
              .header("Authorization", "vapid t=" + token(uri, Instant.now()) + ", k=" + publicKey)
              .header("Content-Encoding", "aes128gcm")
              .header("Content-Type", "application/octet-stream")
              // Notícia velha não interessa: o servidor de push desiste depois de 4 horas.
              .header("TTL", "14400")
              .header("Urgency", "high")
              .POST(
                  HttpRequest.BodyPublishers.ofByteArray(
                      encrypt(to, json.writeValueAsBytes(message))))
              .build();
      int status = http.send(request, HttpResponse.BodyHandlers.discarding()).statusCode();
      if (status == 404 || status == 410) return Result.GONE;
      return status / 100 == 2 ? Result.SENT : Result.FAILED;
    } catch (InterruptedException e) {
      Thread.currentThread().interrupt();
      return Result.FAILED;
    } catch (Exception e) {
      return Result.FAILED;
    }
  }

  public static boolean allowed(String endpoint) {
    try {
      var uri = URI.create(endpoint);
      String host = uri.getHost();
      if (!"https".equals(uri.getScheme())
          || host == null
          || uri.getUserInfo() != null
          || uri.getPort() != -1 && uri.getPort() != 443) return false;
      String name = host.toLowerCase(Locale.ROOT);
      return HOSTS.stream().anyMatch(h -> name.equals(h) || name.endsWith("." + h));
    } catch (RuntimeException e) {
      return false;
    }
  }

  String token(URI endpoint, Instant now) throws Exception {
    var claims = new LinkedHashMap<String, Object>();
    claims.put("aud", "https://" + endpoint.getHost());
    claims.put("exp", now.plus(Duration.ofHours(12)).getEpochSecond());
    claims.put("sub", subject);
    String unsigned =
        B64.encodeToString("{\"typ\":\"JWT\",\"alg\":\"ES256\"}".getBytes(StandardCharsets.UTF_8))
            + "."
            + B64.encodeToString(json.writeValueAsBytes(claims));
    var signature = Signature.getInstance("SHA256withECDSAinP1363Format");
    signature.initSign(privateKey);
    signature.update(unsigned.getBytes(StandardCharsets.US_ASCII));
    return unsigned + "." + B64.encodeToString(signature.sign());
  }

  private static byte[] encrypt(Subscription to, byte[] message) throws GeneralSecurityException {
    var generator = KeyPairGenerator.getInstance("EC");
    generator.initialize(new ECGenParameterSpec("secp256r1"));
    var salt = new byte[16];
    new SecureRandom().nextBytes(salt);
    return encrypt(to, message, generator.generateKeyPair(), salt);
  }

  /** RFC 8291, seção 3.4: um único registro com o par efêmero {@code sender}. */
  static byte[] encrypt(Subscription to, byte[] message, KeyPair sender, byte[] salt)
      throws GeneralSecurityException {
    byte[] receiver = decode(to.p256dh());
    byte[] auth = decode(to.auth());
    byte[] senderPublic = encode((ECPublicKey) sender.getPublic());
    var agreement = KeyAgreement.getInstance("ECDH");
    agreement.init(sender.getPrivate());
    agreement.doPhase(publicKey(receiver), true);
    byte[] info =
        concat("WebPush: info\0".getBytes(StandardCharsets.US_ASCII), receiver, senderPublic);
    byte[] ikm = hkdf(auth, agreement.generateSecret(), info, 32);
    byte[] key =
        hkdf(salt, ikm, "Content-Encoding: aes128gcm\0".getBytes(StandardCharsets.US_ASCII), 16);
    byte[] nonce =
        hkdf(salt, ikm, "Content-Encoding: nonce\0".getBytes(StandardCharsets.US_ASCII), 12);
    var cipher = Cipher.getInstance("AES/GCM/NoPadding");
    cipher.init(
        Cipher.ENCRYPT_MODE, new SecretKeySpec(key, "AES"), new GCMParameterSpec(128, nonce));
    // 0x02 marca o último registro.
    byte[] body = cipher.doFinal(concat(message, new byte[] {2}));
    byte[] header =
        ByteBuffer.allocate(21).put(salt).putInt(4096).put((byte) senderPublic.length).array();
    return concat(header, senderPublic, body);
  }

  /** HKDF-SHA-256 com saída de até 32 bytes (um bloco). */
  private static byte[] hkdf(byte[] salt, byte[] ikm, byte[] info, int length)
      throws GeneralSecurityException {
    var mac = Mac.getInstance("HmacSHA256");
    mac.init(new SecretKeySpec(salt, "HmacSHA256"));
    byte[] prk = mac.doFinal(ikm);
    mac.init(new SecretKeySpec(prk, "HmacSHA256"));
    mac.update(info);
    return Arrays.copyOf(mac.doFinal(new byte[] {1}), length);
  }

  private static ECParameterSpec p256() {
    try {
      var parameters = AlgorithmParameters.getInstance("EC");
      parameters.init(new ECGenParameterSpec("secp256r1"));
      return parameters.getParameterSpec(ECParameterSpec.class);
    } catch (GeneralSecurityException e) {
      throw new IllegalStateException(e);
    }
  }

  static ECPublicKey publicKey(byte[] point) throws GeneralSecurityException {
    if (point.length != 65 || point[0] != 4) throw new InvalidKeyException("ponto P-256");
    var w =
        new ECPoint(
            new BigInteger(1, Arrays.copyOfRange(point, 1, 33)),
            new BigInteger(1, Arrays.copyOfRange(point, 33, 65)));
    return (ECPublicKey) KeyFactory.getInstance("EC").generatePublic(new ECPublicKeySpec(w, P256));
  }

  static ECPrivateKey privateKey(byte[] scalar) throws GeneralSecurityException {
    return (ECPrivateKey)
        KeyFactory.getInstance("EC")
            .generatePrivate(new ECPrivateKeySpec(new BigInteger(1, scalar), P256));
  }

  private static void checkPair(ECPublicKey pub, ECPrivateKey priv)
      throws GeneralSecurityException {
    byte[] probe = {1};
    var signature = Signature.getInstance("SHA256withECDSA");
    signature.initSign(priv);
    signature.update(probe);
    byte[] signed = signature.sign();
    signature.initVerify(pub);
    signature.update(probe);
    if (!signature.verify(signed)) throw new InvalidKeyException("par");
  }

  private static byte[] encode(ECPublicKey key) {
    var out = new byte[65];
    out[0] = 4;
    copy(key.getW().getAffineX(), out, 1);
    copy(key.getW().getAffineY(), out, 33);
    return out;
  }

  private static void copy(BigInteger value, byte[] out, int at) {
    byte[] raw = value.toByteArray();
    int length = Math.min(raw.length, 32);
    System.arraycopy(raw, raw.length - length, out, at + 32 - length, length);
  }

  private static byte[] concat(byte[]... parts) {
    var out = new ByteArrayOutputStream();
    for (byte[] part : parts) out.writeBytes(part);
    return out.toByteArray();
  }

  static byte[] decode(String value) {
    return Base64.getUrlDecoder().decode(value);
  }
}
