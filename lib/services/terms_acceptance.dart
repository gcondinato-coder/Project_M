import 'package:shared_preferences/shared_preferences.dart';

import '../models/user_profile.dart';

class TermsAcceptance {
  const TermsAcceptance._();

  static const version = '2.0';

  static Future<bool> hasAccepted(UserProfile user) async {
    try {
      final preferences = await SharedPreferences.getInstance();
      if (preferences.getBool(_keyFor(user)) ?? false) return true;

      // Honor agreements saved by earlier app versions. Acceptance belongs
      // to the account on this device and survives sign-out and app updates.
      final previousAcceptanceKeys = preferences
          .getKeys()
          .where(
            (key) =>
                key.startsWith('terms.accepted.') &&
                key.endsWith('.user.${user.id}') &&
                preferences.get(key) == true,
          )
          .toList();
      if (previousAcceptanceKeys.isNotEmpty) {
        final saved = await preferences.setBool(_keyFor(user), true);
        if (!saved) {
          await preferences.reload();
          return false;
        }
        // Earlier keys did not identify demo accounts by email. Move them
        // once so their acceptance is not shared with another demo account.
        for (final key in previousAcceptanceKeys) {
          if (!await preferences.remove(key)) {
            await preferences.reload();
            return false;
          }
        }
      }
      return previousAcceptanceKeys.isNotEmpty;
    } on Object {
      // If local storage is unavailable, show the terms rather than assume
      // consent.
      return false;
    }
  }

  static Future<void> accept(UserProfile user) async {
    final preferences = await SharedPreferences.getInstance();
    if (!await preferences.setBool(_keyFor(user), true)) {
      await preferences.reload();
      throw StateError('Could not record the terms agreement.');
    }
  }

  static String _keyFor(UserProfile user) {
    final email = Uri.encodeComponent(user.email.trim().toLowerCase());
    return 'terms.accepted.user.${user.id}.$email';
  }
}
