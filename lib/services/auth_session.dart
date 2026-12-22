import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/user_profile.dart';

class AuthSession {
  const AuthSession._();

  static const _userKey = 'auth.remembered_profile.v1';
  static const _legacyUserKey = 'signed_in_user';
  static const _syncTokenKey = 'auth.sync_credentials.v1';
  static const _hasSyncTokenKey = 'auth.has_sync_credentials.v1';
  static const _defaultSecureStorage = FlutterSecureStorage(
    mOptions: MacOsOptions(usesDataProtectionKeychain: false),
  );
  static FlutterSecureStorage _secureStorage = _defaultSecureStorage;
  static String? _activeSyncIdentity;
  static String? _activeSyncToken;

  static Future<UserProfile?> loadUser() async {
    try {
      final preferences = await SharedPreferences.getInstance();
      final currentUser = preferences.getString(_userKey);
      final savedUser = currentUser ?? preferences.getString(_legacyUserKey);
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
      if (currentUser == null) {
        await _saveProfile(preferences, user);
      }
      if (preferences.containsKey(_legacyUserKey) &&
          !await preferences.remove(_legacyUserKey)) {
        await preferences.reload();
        throw StateError('Could not remove the previous remembered profile.');
      }
      return user;
    } on FormatException {
      try {
        await clear();
      } on Object {
        // Storage may be unavailable; starting signed out remains safe.
      }
      return null;
    } on Object {
      // A storage failure must not delete an otherwise valid saved profile.
      return null;
    }
  }

  static Future<void> saveUser(UserProfile user) async {
    if (user.accountStatus.toLowerCase() != 'active') {
      throw StateError('Only active users can be remembered.');
    }
    final preferences = await SharedPreferences.getInstance();
    await _saveProfile(preferences, user);
  }

  static Future<void> clear() async {
    // A signed-out sentinel prevents a failed secure-store deletion from
    // reviving disk credentials in this process. Fresh login replaces it.
    _activeSyncIdentity = '';
    _activeSyncToken = null;
    final preferences = await SharedPreferences.getInstance();
    try {
      await _clearStoredSyncToken(preferences);
    } finally {
      await _removeSavedProfiles(preferences);
    }
  }

  @visibleForTesting
  static void resetSyncTokenCacheForTesting({FlutterSecureStorage? storage}) {
    _activeSyncIdentity = null;
    _activeSyncToken = null;
    _secureStorage = storage ?? _defaultSecureStorage;
  }

  /// Server-issued credentials are encrypted, separately from the profile and
  /// field records. Demo logins never receive a token or upload field records.
  static Future<void> saveSyncToken(
    UserProfile user,
    String? token, {
    required bool remember,
  }) async {
    if (user.accountStatus.toLowerCase() != 'active') {
      throw StateError('Only active users can sync field data.');
    }
    if (token != null &&
        (token.trim().isEmpty ||
            token.length > 4096 ||
            token.contains(RegExp(r'[\r\n]')))) {
      throw const FormatException('Invalid sync credentials.');
    }
    _activeSyncIdentity = _syncIdentity(user);
    _activeSyncToken = token?.trim();
    final preferences = await SharedPreferences.getInstance();
    await _clearStoredSyncToken(preferences);
    if (!remember || token == null) return;

    await _secureStorage.write(
      key: _syncTokenKey,
      value: jsonEncode({
        'identity': _syncIdentity(user),
        'access_token': _activeSyncToken,
      }),
    );
    if (!await preferences.setBool(_hasSyncTokenKey, true)) {
      await preferences.reload();
      await _secureStorage.delete(key: _syncTokenKey);
      throw StateError('Could not remember your sync sign-in.');
    }
  }

  static Future<String?> loadSyncToken(UserProfile user) async {
    if (user.accountStatus.toLowerCase() != 'active') return null;
    if (_activeSyncIdentity != null) {
      return _activeSyncIdentity == _syncIdentity(user)
          ? _activeSyncToken
          : null;
    }
    try {
      final preferences = await SharedPreferences.getInstance();
      if (preferences.getBool(_hasSyncTokenKey) != true) return null;
      final value = await _secureStorage.read(key: _syncTokenKey);
      if (value == null) return null;
      final decoded = jsonDecode(value);
      if (decoded is! Map || decoded['identity'] != _syncIdentity(user)) {
        return null;
      }
      final token = decoded['access_token'];
      if (token is! String ||
          token.trim().isEmpty ||
          token.length > 4096 ||
          token.contains(RegExp(r'[\r\n]'))) {
        return null;
      }
      return token;
    } on Object {
      // Offline fieldwork stays available if a token cannot be recovered.
      // Pending records remain on this phone until a fresh sign-in succeeds.
      return null;
    }
  }

  static String _syncIdentity(UserProfile user) =>
      '${user.id}:${user.email.trim().toLowerCase()}';

  static Future<void> invalidateSyncToken(UserProfile user) async {
    // An old request must never clear a newer account's credentials.
    if (_activeSyncIdentity != null &&
        _activeSyncIdentity != _syncIdentity(user)) {
      return;
    }
    await clear();
  }

  static Future<void> _clearStoredSyncToken(
    SharedPreferences preferences,
  ) async {
    if (preferences.getBool(_hasSyncTokenKey) != true) return;
    await _secureStorage.delete(key: _syncTokenKey);
    if (!await preferences.remove(_hasSyncTokenKey)) {
      await preferences.reload();
      throw StateError('Could not clear your sync sign-in.');
    }
  }

  static Future<void> _removeSavedProfiles(
    SharedPreferences preferences,
  ) async {
    final removed = await Future.wait([
      preferences.remove(_userKey),
      preferences.remove(_legacyUserKey),
    ]);
    if (removed.any((result) => !result)) {
      await preferences.reload();
      throw StateError('Could not clear the remembered profile.');
    }
  }

  static Future<void> _saveProfile(
    SharedPreferences preferences,
    UserProfile user,
  ) async {
    if (!await preferences.setString(_userKey, jsonEncode(user.toJson()))) {
      await preferences.reload();
      throw StateError('Could not save the remembered profile.');
    }
  }
}
