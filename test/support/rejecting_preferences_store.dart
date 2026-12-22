import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';

class RejectingPreferencesStore extends InMemorySharedPreferencesStore {
  RejectingPreferencesStore._(Map<String, Object> values)
    : super.withData({
        for (final entry in values.entries) 'flutter.${entry.key}': entry.value,
      });

  bool rejectWrites = true;
  bool rejectRemovals = false;

  static RejectingPreferencesStore install({
    Map<String, Object> initialValues = const {},
    bool rejectWrites = true,
    bool rejectRemovals = false,
  }) {
    SharedPreferences.setMockInitialValues({});
    final store = RejectingPreferencesStore._(initialValues)
      ..rejectWrites = rejectWrites
      ..rejectRemovals = rejectRemovals;
    SharedPreferencesStorePlatform.instance = store;
    return store;
  }

  @override
  Future<bool> setValue(String valueType, String key, Object value) async {
    if (rejectWrites) return false;
    return super.setValue(valueType, key, value);
  }

  @override
  Future<bool> remove(String key) async {
    if (rejectRemovals) return false;
    return super.remove(key);
  }
}
