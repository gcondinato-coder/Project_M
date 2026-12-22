import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:projectm/models/user_profile.dart';
import 'package:projectm/services/auth_session.dart';
import 'package:projectm/services/terms_acceptance.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/rejecting_preferences_store.dart';

void main() {
  const profile = UserProfile(
    id: 4,
    roleId: 2,
    firstName: 'Field',
    lastName: 'User',
    email: 'field@example.com',
    accountStatus: 'active',
  );

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  UserProfile otherProfile({required Object id, required String email}) =>
      UserProfile(
        id: id,
        roleId: profile.roleId,
        firstName: profile.firstName,
        lastName: profile.lastName,
        email: email,
        accountStatus: profile.accountStatus,
      );

  test('saves and restores only an active remembered profile', () async {
    await AuthSession.saveUser(profile);

    final restored = await AuthSession.loadUser();

    expect(restored?.id, profile.id);
    expect(restored?.displayName, profile.displayName);
  });

  test('migrates the previous remembered-profile key', () async {
    SharedPreferences.setMockInitialValues({
      'signed_in_user': jsonEncode(profile.toJson()),
    });

    final restored = await AuthSession.loadUser();
    final preferences = await SharedPreferences.getInstance();

    expect(restored?.id, profile.id);
    expect(preferences.containsKey('signed_in_user'), isFalse);
    expect(preferences.containsKey('auth.remembered_profile.v1'), isTrue);
  });

  test(
    'a rejected session write does not create a remembered cache entry',
    () async {
      RejectingPreferencesStore.install();

      await expectLater(AuthSession.saveUser(profile), throwsStateError);

      final preferences = await SharedPreferences.getInstance();
      expect(preferences.containsKey('auth.remembered_profile.v1'), isFalse);
      expect(await AuthSession.loadUser(), isNull);
    },
  );

  test('loading an existing profile does not require another write', () async {
    RejectingPreferencesStore.install(
      initialValues: {
        'auth.remembered_profile.v1': jsonEncode(profile.toJson()),
      },
    );

    expect((await AuthSession.loadUser())?.email, profile.email);
  });

  test(
    'a rejected migration keeps the previous saved profile intact',
    () async {
      RejectingPreferencesStore.install(
        initialValues: {'signed_in_user': jsonEncode(profile.toJson())},
      );

      expect(await AuthSession.loadUser(), isNull);
      final preferences = await SharedPreferences.getInstance();
      expect(preferences.containsKey('signed_in_user'), isTrue);
      expect(preferences.containsKey('auth.remembered_profile.v1'), isFalse);
    },
  );

  test(
    'a rejected removal restores the actual remembered cache entry',
    () async {
      RejectingPreferencesStore.install(
        initialValues: {
          'auth.remembered_profile.v1': jsonEncode(profile.toJson()),
        },
        rejectRemovals: true,
      );

      await expectLater(AuthSession.clear(), throwsStateError);
      expect((await AuthSession.loadUser())?.email, profile.email);
    },
  );

  test(
    'a rejected terms write cannot be mistaken for saved acceptance',
    () async {
      RejectingPreferencesStore.install();

      await expectLater(TermsAcceptance.accept(profile), throwsStateError);
      expect(await TermsAcceptance.hasAccepted(profile), isFalse);
    },
  );

  test(
    'a rejected legacy agreement migration does not cache acceptance',
    () async {
      RejectingPreferencesStore.install(
        initialValues: {'terms.accepted.1.0.user.${profile.id}': true},
      );

      expect(await TermsAcceptance.hasAccepted(profile), isFalse);
      final preferences = await SharedPreferences.getInstance();
      expect(
        preferences.containsKey('terms.accepted.user.4.field%40example.com'),
        isFalse,
      );
      expect(preferences.getBool('terms.accepted.1.0.user.4'), isTrue);
    },
  );

  test('clears malformed remembered data safely', () async {
    SharedPreferences.setMockInitialValues({
      'auth.remembered_profile.v1': '{not-json',
    });

    expect(await AuthSession.loadUser(), isNull);
    final preferences = await SharedPreferences.getInstance();
    expect(preferences.containsKey('auth.remembered_profile.v1'), isFalse);
  });

  test('remembers terms acceptance after signing out', () async {
    expect(await TermsAcceptance.hasAccepted(profile), isFalse);

    await AuthSession.saveUser(profile);
    await TermsAcceptance.accept(profile);
    await AuthSession.clear();

    expect(await AuthSession.loadUser(), isNull);
    expect(await TermsAcceptance.hasAccepted(profile), isTrue);
  });

  test('keeps terms acceptance separate for each account', () async {
    await TermsAcceptance.accept(profile);

    expect(
      await TermsAcceptance.hasAccepted(
        otherProfile(id: 5, email: profile.email),
      ),
      isFalse,
    );
    expect(
      await TermsAcceptance.hasAccepted(
        otherProfile(id: profile.id, email: 'other@example.com'),
      ),
      isFalse,
    );
    expect(
      await TermsAcceptance.hasAccepted(
        otherProfile(id: profile.id, email: '  FIELD@example.com  '),
      ),
      isTrue,
    );
  });

  for (final version in ['1.0', TermsAcceptance.version]) {
    test('honors acceptance saved by terms version $version once', () async {
      final legacyKey = 'terms.accepted.$version.user.${profile.id}';
      SharedPreferences.setMockInitialValues({legacyKey: true});

      expect(await TermsAcceptance.hasAccepted(profile), isTrue);
      final preferences = await SharedPreferences.getInstance();
      expect(preferences.containsKey(legacyKey), isFalse);
      expect(await TermsAcceptance.hasAccepted(profile), isTrue);
      expect(
        await TermsAcceptance.hasAccepted(
          otherProfile(id: profile.id, email: 'other@example.com'),
        ),
        isFalse,
      );
    });
  }

  test('does not infer acceptance from another user or invalid data', () async {
    SharedPreferences.setMockInitialValues({
      'terms.accepted.1.0.user.5': true,
      'terms.accepted.1.0.user.${profile.id}': false,
      'terms.accepted.2.0.user.${profile.id}': 'invalid',
      'tutorial.seen.v1.user.${profile.id}': true,
    });

    expect(await TermsAcceptance.hasAccepted(profile), isFalse);
  });
}
