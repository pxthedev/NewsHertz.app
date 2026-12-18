import 'package:flutter_test/flutter_test.dart';
import 'package:radar/data/models.dart';
import 'package:radar/services/legal_links.dart';

void main() {
  Map<String, dynamic> me([Map<String, dynamic>? plan]) => {
        'id': 'conta-123',
        'name': 'Ana',
        'createdAt': '2026-12-01T10:00:00Z',
        if (plan != null) 'plan': plan,
      };

  test('lê o plano do /me', () {
    expect(UserProfile.fromJson(me({'id': 'pro'})).pro, isTrue);
    expect(UserProfile.fromJson(me({'id': 'free'})).pro, isFalse);
    // Backend antigo, sem o bloco plan.
    expect(UserProfile.fromJson(me()).pro, isFalse);
  });

  test('o link do Pro leva a conta para o site', () {
    expect(ProLinks.checkout('conta-123'),
        'https://newshertz.vercel.app/pro/?conta=conta-123');
    expect(ProLinks.checkout(null), ProLinks.page);
  });
}
