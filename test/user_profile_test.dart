import 'package:flutter_test/flutter_test.dart';
import 'package:projectm/models/user_profile.dart';

void main() {
  test('mobile UUID identity survives saved-profile round trip', () {
    final profile = UserProfile.fromMobileJson({
      'id': 'AAAAAAAA-AAAA-4AAA-8AAA-AAAAAAAAAAAA',
      'name': 'Ana Cruz',
      'email': 'field@example.com',
    });
    final restored = UserProfile.fromJson(profile.toJson());
    expect(restored.id, profile.id);
    expect(restored.displayName, 'Ana Cruz');
    expect(restored.accountStatus, 'active');
  });
  test('parses numeric identifiers returned as numbers or strings', () {
    final profile = UserProfile.fromJson({
      'id': '7',
      'role_id': 2,
      'first_name': 'Field',
      'last_name': 'User',
      'email': 'field@example.com',
      'account_status': 'active',
    });

    expect(profile.id, 7);
    expect(profile.roleId, 2);
    expect(profile.displayName, 'Field User');
  });

  test('rejects incomplete or invalid server data', () {
    expect(
      () => UserProfile.fromJson({
        'id': 0,
        'role_id': 2,
        'email': 'field@example.com',
        'account_status': 'active',
      }),
      throwsFormatException,
    );
  });
}
