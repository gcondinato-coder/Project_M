import 'package:flutter_test/flutter_test.dart';
import 'package:projectm/models/user_profile.dart';
import 'package:projectm/services/auth_session.dart';
import 'package:projectm/services/tutorial_progress.dart';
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

  UserProfile otherProfile({required Object id, required String email}) =>
      UserProfile(
        id: id,
        roleId: profile.roleId,
        firstName: profile.firstName,
        lastName: profile.lastName,
        email: email,
        accountStatus: profile.accountStatus,
      );

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  test(
    'shows the tutorial for a first visit and remembers it was opened',
    () async {
      expect(await TutorialProgress.shouldShow(profile), isTrue);

      await TutorialProgress.markSeen(profile);

      expect(await TutorialProgress.shouldShow(profile), isFalse);
      await TutorialProgress.markSeen(profile);
      expect(await TutorialProgress.shouldShow(profile), isFalse);
    },
  );

  test('keeps tutorial progress separate for each account', () async {
    await TutorialProgress.markSeen(profile);

    expect(
      await TutorialProgress.shouldShow(
        otherProfile(id: 5, email: 'other@example.com'),
      ),
      isTrue,
    );
    expect(
      await TutorialProgress.shouldShow(
        otherProfile(id: profile.id, email: 'demo@example.com'),
      ),
      isTrue,
    );
    expect(
      await TutorialProgress.shouldShow(
        otherProfile(id: 5, email: profile.email),
      ),
      isTrue,
    );
  });

  test(
    'a rejected tutorial write leaves it available for the next visit',
    () async {
      RejectingPreferencesStore.install();

      await TutorialProgress.markSeen(profile);

      expect(await TutorialProgress.shouldShow(profile), isTrue);
    },
  );

  test('normalizes email casing and surrounding whitespace', () async {
    await TutorialProgress.markSeen(profile);

    expect(
      await TutorialProgress.shouldShow(
        otherProfile(id: profile.id, email: '  FIELD@example.com  '),
      ),
      isFalse,
    );
  });

  test(
    'keeps tutorial progress after signing out and signing back in',
    () async {
      await AuthSession.saveUser(profile);
      await TutorialProgress.markSeen(profile);

      await AuthSession.clear();
      expect(await AuthSession.loadUser(), isNull);
      await AuthSession.saveUser(profile);
      final restored = await AuthSession.loadUser();

      expect(restored, isNotNull);
      expect(await TutorialProgress.shouldShow(restored!), isFalse);
    },
  );

  test(
    'skips automatic onboarding when its saved value is unreadable',
    () async {
      await TutorialProgress.markSeen(profile);
      final preferences = await SharedPreferences.getInstance();
      final tutorialKey = preferences.getKeys().single;
      await preferences.setString(tutorialKey, 'invalid');

      expect(await TutorialProgress.shouldShow(profile), isFalse);
    },
  );
}
