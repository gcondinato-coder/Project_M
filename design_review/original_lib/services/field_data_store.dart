import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../models/sampling_area.dart';
import '../models/soil_test_record.dart';

class FieldDataStore {
  const FieldDataStore._();

  static const _areasKey = 'sampling_areas_v1';
  static const _temporaryAreasKey = 'temporary_sampling_areas_v1';
  static const _testsKey = 'soil_test_records_v1';

  static Future<List<SamplingArea>> loadAreas() async {
    final preferences = await SharedPreferences.getInstance();
    final assignedAreas = _readList(
      preferences.getString(_areasKey),
      SamplingArea.fromJson,
    );
    final temporaryAreas = _readList(
      preferences.getString(_temporaryAreasKey),
      SamplingArea.fromJson,
    );
    final assignedIds = assignedAreas.map((area) => area.id).toSet();
    return [
      ...assignedAreas,
      ...temporaryAreas.where((area) => !assignedIds.contains(area.id)),
    ];
  }

  // The website sync can call this after downloading the assigned areas. Once
  // saved, navigation remains available with no mobile data or internet.
  static Future<void> saveAreas(List<SamplingArea> areas) async {
    final preferences = await SharedPreferences.getInstance();
    await preferences.setString(
      _areasKey,
      jsonEncode(areas.map((area) => area.toJson()).toList()),
    );
  }

  static Future<void> saveTemporaryArea(SamplingArea area) async {
    final preferences = await SharedPreferences.getInstance();
    final temporaryAreas = _readList(
      preferences.getString(_temporaryAreasKey),
      SamplingArea.fromJson,
    );
    final updatedAreas = [
      ...temporaryAreas.where((existing) => existing.id != area.id),
      area,
    ];
    await preferences.setString(
      _temporaryAreasKey,
      jsonEncode(updatedAreas.map((item) => item.toJson()).toList()),
    );
  }

  static Future<void> clearTemporaryAreas() async {
    final preferences = await SharedPreferences.getInstance();
    await preferences.remove(_temporaryAreasKey);
  }

  static Future<List<SoilTestRecord>> loadTests() async {
    final preferences = await SharedPreferences.getInstance();
    final records = _readList(
      preferences.getString(_testsKey),
      SoilTestRecord.fromJson,
    );
    records.sort(
      (first, second) => second.recordedAt.compareTo(first.recordedAt),
    );
    return records;
  }

  static Future<void> saveTest(SoilTestRecord record) async {
    final records = await loadTests();
    records.add(record);
    final preferences = await SharedPreferences.getInstance();
    await preferences.setString(
      _testsKey,
      jsonEncode(records.map((test) => test.toJson()).toList()),
    );
  }

  static List<T> _readList<T>(
    String? source,
    T Function(Map<String, dynamic>) fromJson,
  ) {
    if (source == null || source.isEmpty) return [];

    try {
      final decoded = jsonDecode(source);
      if (decoded is! List) return [];
      return decoded
          .whereType<Map>()
          .map((item) => fromJson(Map<String, dynamic>.from(item)))
          .toList();
    } on Object {
      return [];
    }
  }
}
