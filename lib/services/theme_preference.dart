import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

class ThemePreference extends ChangeNotifier {
  static final shared = ThemePreference();
  static const storageKey = 'appearance.darkMode';
  ThemeMode _mode = ThemeMode.light;
  ThemeMode get mode => _mode;

  Future<void> load() async {
    try {
      final preferences = await SharedPreferences.getInstance();
      _mode = preferences.getBool(storageKey) == true
          ? ThemeMode.dark
          : ThemeMode.light;
    } on Object {
      // Use light mode when local preferences are unavailable.
    }
    notifyListeners();
  }

  Future<void> setDarkMode(bool dark) async {
    _mode = dark ? ThemeMode.dark : ThemeMode.light;
    notifyListeners();
    try {
      final preferences = await SharedPreferences.getInstance();
      await preferences.setBool(storageKey, dark);
    } on Object {
      // Keep the selected appearance usable for this session.
    }
  }
}
