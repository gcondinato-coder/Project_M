import 'package:shared_preferences/shared_preferences.dart';

import '../models/user_profile.dart';

class TutorialProgress {
  const TutorialProgress._();

  static Future<bool> shouldShow(UserProfile user) async {
    try {
      final preferences = await SharedPreferences.getInstance();
      return preferences.getBool(_keyFor(user)) != true;
    } on Object {
      // The tutorial remains available manually if storage cannot be read.
      return false;
    }
  }

  static Future<void> markSeen(UserProfile user) async {
    try {
      final preferences = await SharedPreferences.getInstance();
      if (!await preferences.setBool(_keyFor(user), true)) {
        await preferences.reload();
      }
    } on Object {
      // A storage failure should never interrupt opening the tour.
    }
  }

  static String _keyFor(UserProfile user) {
    final email = Uri.encodeComponent(user.email.trim().toLowerCase());
    // Offline demo accounts can share an ID, so include their email as well.
    return 'tutorial.seen.v1.user.${user.id}.$email';
  }
}
