import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../models/user_profile.dart';

class AuthSession {
  const AuthSession._();

  static const _userKey = 'auth.remembered_profile.v1';
  static const _legacyUserKey = 'signed_in_user';

  static Future<UserProfile?> loadUser() async {
    try {
      final preferences = await SharedPreferences.getInstance();
      final savedUser =
          preferences.getString(_userKey) ??
          preferences.getString(_legacyUserKey);
      if (savedUser == null) return null;

      final decodedValue = jsonDecode(savedUser);
      if (decodedValue is! Map) throw const FormatException();

      final user = UserProfile.fromJson(
        Map<String, dynamic>.from(decodedValue),
      );
      if (user.accountStatus.toLowerCase() != 'active') {
        await _removeSavedProfiles(preferences);
        return null;
      }
      await preferences.setString(_userKey, jsonEncode(user.toJson()));
      await preferences.remove(_legacyUserKey);
      return user;
    } on Object {
      try {
        await clear();
      } on Object {
        // Storage may be unavailable; starting signed out remains safe.
      }
      return null;
    }
  }

  static Future<void> saveUser(UserProfile user) async {
    if (user.accountStatus.toLowerCase() != 'active') {
      throw StateError('Only active users can be remembered.');
    }
    final preferences = await SharedPreferences.getInstance();
    await preferences.setString(_userKey, jsonEncode(user.toJson()));
  }

  static Future<void> clear() async {
    final preferences = await SharedPreferences.getInstance();
    await _removeSavedProfiles(preferences);
  }

  static Future<void> _removeSavedProfiles(
    SharedPreferences preferences,
  ) async {
    await Future.wait([
      preferences.remove(_userKey),
      preferences.remove(_legacyUserKey),
    ]);
  }
}
