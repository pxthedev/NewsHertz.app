import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:http/http.dart' show ClientException;
import 'package:radar/services/supabase_bridge.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

void main() {
  test('falha de configuração do Google abre o navegador na hora', () {
    for (final code in [
      GoogleSignInExceptionCode.clientConfigurationError,
      GoogleSignInExceptionCode.providerConfigurationError,
      GoogleSignInExceptionCode.unknownError,
      GoogleSignInExceptionCode.uiUnavailable,
    ]) {
      expect(
          SupabaseBridge.browserCanReplace(GoogleSignInException(code: code)),
          isTrue,
          reason: '$code');
    }
    // Android sem o SHA-1 cadastrado no Google Cloud.
    expect(
        SupabaseBridge.browserCanReplace(const GoogleSignInException(
            code: GoogleSignInExceptionCode.canceled,
            description: '[16] Account reauth failed.')),
        isTrue);
    expect(SupabaseBridge.browserCanReplace(const AuthException('Bad ID token')),
        isTrue);
    expect(
        SupabaseBridge.browserCanReplace(PlatformException(code: 'x')), isTrue);
  });

  test('desistência e falta de internet não abrem o navegador sozinhas', () {
    expect(
        SupabaseBridge.browserCanReplace(const GoogleSignInException(
            code: GoogleSignInExceptionCode.canceled)),
        isFalse);
    expect(SupabaseBridge.browserCanReplace(AuthRetryableFetchException()),
        isFalse);
    expect(SupabaseBridge.browserCanReplace(ClientException('sem rede')),
        isFalse);
  });
}
