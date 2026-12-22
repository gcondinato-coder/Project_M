import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:projectm/models/user_profile.dart';
import 'package:projectm/services/auth_session.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/rejecting_preferences_store.dart';

void main() {
  const user = UserProfile(
    id: 4,
    roleId: 2,
    firstName: 'Field',
    lastName: 'User',
    email: 'field@example.com',
    accountStatus: 'active',
  );
  const otherUser = UserProfile(
    id: 4,
    roleId: 2,
    firstName: 'Other',
    lastName: 'User',
    email: 'other@example.com',
    accountStatus: 'active',
  );
  const storage = FlutterSecureStorage();
  const tokenKey = 'auth.sync_credentials.v1';
  const markerKey = 'auth.has_sync_credentials.v1';

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    await AuthSession.clear();
    AuthSession.resetSyncTokenCacheForTesting();
  });

  test('remembers token separately from the readable user profile', () async {
    await AuthSession.saveUser(user);
    await AuthSession.saveSyncToken(user, 'server-token', remember: true);

    final preferences = await SharedPreferences.getInstance();
    expect(await AuthSession.loadSyncToken(user), 'server-token');
    expect(preferences.getBool(markerKey), isTrue);
    expect(await storage.read(key: tokenKey), contains('server-token'));
    for (final key in preferences.getKeys()) {
      expect(preferences.get(key).toString(), isNot(contains('server-token')));
    }
  });

  test(
    'restores remembered credentials for their matching account only',
    () async {
      SharedPreferences.setMockInitialValues({markerKey: true});
      FlutterSecureStorage.setMockInitialValues({
        tokenKey: jsonEncode({
          'identity': '4:field@example.com',
          'access_token': 'restored-token',
        }),
      });

      expect(await AuthSession.loadSyncToken(otherUser), isNull);
      expect(await AuthSession.loadSyncToken(user), 'restored-token');
    },
  );

  test(
    'unchecked remember option keeps credentials only for this session',
    () async {
      await AuthSession.saveSyncToken(user, 'temporary-token', remember: false);

      expect(await AuthSession.loadSyncToken(user), 'temporary-token');
      expect(await AuthSession.loadSyncToken(otherUser), isNull);
      expect(await storage.read(key: tokenKey), isNull);
      final preferences = await SharedPreferences.getInstance();
      expect(preferences.containsKey(markerKey), isFalse);
    },
  );

  test('sign-out removes remembered and active sync credentials', () async {
    await AuthSession.saveUser(user);
    await AuthSession.saveSyncToken(user, 'server-token', remember: true);
    await AuthSession.clear();

    expect(await AuthSession.loadSyncToken(user), isNull);
    expect(await AuthSession.loadUser(), isNull);
    expect(await storage.read(key: tokenKey), isNull);
    final preferences = await SharedPreferences.getInstance();
    expect(preferences.containsKey(markerKey), isFalse);
  });

  test('demo login cannot reuse a previous server credential', () async {
    await AuthSession.saveSyncToken(user, 'old-server-token', remember: true);
    await AuthSession.saveSyncToken(user, null, remember: true);

    expect(await AuthSession.loadSyncToken(user), isNull);
    expect(await storage.read(key: tokenKey), isNull);
  });

  test('failed marker write does not leave a remembered secret', () async {
    RejectingPreferencesStore.install();
    await expectLater(
      AuthSession.saveSyncToken(user, 'server-token', remember: true),
      throwsStateError,
    );

    expect(await storage.read(key: tokenKey), isNull);
    final preferences = await SharedPreferences.getInstance();
    expect(preferences.containsKey(markerKey), isFalse);
    // The current sign-in still works; only persistence failed.
    expect(await AuthSession.loadSyncToken(user), 'server-token');
  });

  test('damaged secure credentials leave offline access available', () async {
    SharedPreferences.setMockInitialValues({markerKey: true});
    FlutterSecureStorage.setMockInitialValues({tokenKey: '{bad-json'});
    expect(await AuthSession.loadSyncToken(user), isNull);
  });

  test(
    'failed secret deletion cannot restore credentials after sign-out',
    () async {
      await AuthSession.saveSyncToken(user, 'server-token', remember: true);
      AuthSession.resetSyncTokenCacheForTesting(
        storage: const _FailingDeleteStorage(),
      );

      await expectLater(AuthSession.clear(), throwsStateError);

      expect(await storage.read(key: tokenKey), isNotNull);
      expect(await AuthSession.loadSyncToken(user), isNull);
      AuthSession.resetSyncTokenCacheForTesting();
    },
  );
}

class _FailingDeleteStorage extends FlutterSecureStorage {
  const _FailingDeleteStorage();

  @override
  Future<void> delete({
    required String key,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WindowsOptions? wOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
  }) async => throw StateError('Secure storage is unavailable.');
}
