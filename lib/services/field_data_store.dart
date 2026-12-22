import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:hive_ce/hive_ce.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/sampling_area.dart';
import '../models/soil_test_record.dart';
import 'local_field_database.dart';

class FieldDataStore {
  const FieldDataStore._();

  static const _stateKey = 'field_state_v1';
  static const _areasKey = 'sampling_areas_v1';
  static const _temporaryAreasKey = 'temporary_sampling_areas_v1';
  static const _testsKey = 'soil_test_records_v1';
  static const _installationIdKey = 'soil_test_installation_id_v1';
  static const _unreadSamplingPointsKey = 'unread_sampling_points_v1';
  static const _migrationKey = 'legacy_preferences_migrated_v1';
  static final _samplingPointUpdates =
      StreamController<SamplingPointUpdate>.broadcast();
  static final _testsSaved = StreamController<void>.broadcast();
  static Future<Box<Map>> Function() _openDatabase = openLocalFieldDatabase;
  static Future<Box<Map>>? _database;
  static Box<Map>? _openedDatabase;
  static Future<void>? _pendingWrite;

  /// Emits after a committed website assignment adds new areas.
  static Stream<SamplingPointUpdate> get samplingPointUpdates =>
      _samplingPointUpdates.stream;

  /// Signals a successfully persisted test so synchronization can be attempted.
  static Stream<void> get testsSaved => _testsSaved.stream;

  static String _accountKey(String key, String? ownerEmail) {
    final owner = _normalizeOwner(ownerEmail);
    return owner == null ? key : '$key:$owner';
  }

  static Future<List<SamplingArea>> loadAreas({String? ownerEmail}) =>
      _write(() async {
        final state = _readState(await _getDatabase());
        final completedPoints = _readTests(state)
            .where(
              (record) =>
                  _normalizeOwner(record.ownerEmail) ==
                      _normalizeOwner(ownerEmail) &&
                  record.pointId != null,
            )
            .map((record) => record.pointId)
            .toSet();
        final assignedAreas = _readList(
          state[_accountKey(_areasKey, ownerEmail)],
          SamplingArea.fromJson,
        ).where((area) => !completedPoints.contains(area.pointId)).toList();
        final temporaryAreas = _readList(
          state[_temporaryAreasKey],
          SamplingArea.fromJson,
        );
        final assignedIds = assignedAreas.map((area) => area.id).toSet();
        return [
          ...assignedAreas,
          ...temporaryAreas.where((area) => !assignedIds.contains(area.id)),
        ];
      });

  static Future<bool> allAssignedAreasCompleted({String? ownerEmail}) =>
      _write(() async {
        final state = _readState(await _getDatabase());
        final assignedAreas = _readList(
          state[_accountKey(_areasKey, ownerEmail)],
          SamplingArea.fromJson,
        );
        if (assignedAreas.isEmpty) return false;
        final owner = _normalizeOwner(ownerEmail);
        final completedPointIds = _readTests(state)
            .where(
              (record) =>
                  _normalizeOwner(record.ownerEmail) == owner &&
                  record.pointId != null,
            )
            .map((record) => record.pointId)
            .toSet();
        return assignedAreas.every(
          (area) =>
              area.pointId != null && completedPointIds.contains(area.pointId),
        );
      });

  /// Replaces the website assignment while preserving temporary pins.
  /// The assignment and its unread count persist in the same Hive document.
  static Future<SamplingPointUpdate> saveAreas(
    List<SamplingArea> areas, {
    String? ownerEmail,
  }) => _write(() async {
    final database = await _getDatabase();
    final state = _readState(database);
    final areasKey = _accountKey(_areasKey, ownerEmail);
    final unreadKey = _accountKey(_unreadSamplingPointsKey, ownerEmail);
    final existingAreas = _readList(state[areasKey], SamplingArea.fromJson);
    final existingIds = existingAreas.map((area) => area.id).toSet();
    final newAreas = areas
        .where((area) => !existingIds.contains(area.id))
        .toList(growable: false);
    final unreadCount = min(
      areas.length,
      (state[unreadKey] as int? ?? 0) + newAreas.length,
    );
    final changed =
        jsonEncode(existingAreas.map((area) => area.toJson()).toList()) !=
        jsonEncode(areas.map((area) => area.toJson()).toList());
    state[areasKey] = areas.map((area) => area.toJson()).toList();
    state[unreadKey] = unreadCount;
    await _persist(database, state);

    final update = SamplingPointUpdate(
      newAreas: newAreas,
      unreadCount: unreadCount,
      ownerEmail: _normalizeOwner(ownerEmail),
    );
    if (changed) _samplingPointUpdates.add(update);
    return update;
  });

  static Future<int> unreadSamplingPointCount({String? ownerEmail}) => _write(
    () async {
      final state = _readState(await _getDatabase());
      return state[_accountKey(_unreadSamplingPointsKey, ownerEmail)] as int? ??
          0;
    },
  );

  /// Calling this when Navigate is opened clears the badge on that device.
  static Future<void> markSamplingPointsSeen({String? ownerEmail}) =>
      _write(() async {
        final database = await _getDatabase();
        final state = _readState(database)
          ..remove(_accountKey(_unreadSamplingPointsKey, ownerEmail));
        await _persist(database, state);
      });

  static Future<void> saveTemporaryArea(SamplingArea area) => _write(() async {
    final database = await _getDatabase();
    final state = _readState(database);
    final temporaryAreas = _readList(
      state[_temporaryAreasKey],
      SamplingArea.fromJson,
    );
    state[_temporaryAreasKey] = [
      ...temporaryAreas
          .where((existing) => existing.id != area.id)
          .map((existing) => existing.toJson()),
      area.toJson(),
    ];
    await _persist(database, state);
  });

  static Future<void> clearTemporaryAreas() => _write(() async {
    final database = await _getDatabase();
    final state = _readState(database)..remove(_temporaryAreasKey);
    await _persist(database, state);
  });

  static Future<List<SoilTestRecord>> loadTests() => _write(() async {
    return _readTests(_readState(await _getDatabase()));
  });

  static Future<void> saveTest(
    SoilTestRecord record, {
    String? ownerEmail,
  }) => _write(() async {
    final database = await _getDatabase();
    final state = _readState(database);
    final owner = _normalizeOwner(ownerEmail);
    final installationId = owner == null
        ? null
        : _loadOrCreateInstallationId(state);
    final savedRecord = record.copyWith(
      ownerEmail: owner,
      syncId: installationId == null ? null : '$installationId:${record.id}',
      syncedAt: null,
      syncError: null,
    );
    if (savedRecord.pointId != null &&
        _readTests(state).any(
          (existing) =>
              existing.pointId == savedRecord.pointId &&
              _normalizeOwner(existing.ownerEmail) == owner,
        )) {
      throw StateError(
        'A reading is already saved for this point. Open Previous Tests to review it.',
      );
    }
    state[_testsKey] = [
      ..._readTests(state).map((test) => test.toJson()),
      savedRecord.toJson(),
    ];
    // One Hive value holds readings, queue metadata and the installation ID.
    // Awaiting put propagates backend errors and reverts a rejected write.
    await _persist(database, state);
    _testsSaved.add(null);
  });

  /// Ownerless legacy tests stay local and are never claimed by a later login.
  static Future<List<SoilTestRecord>> loadPendingTests(
    String ownerEmail, {
    bool requirePoint = false,
  }) async {
    final owner = _normalizeOwner(ownerEmail);
    if (owner == null) return [];
    final records = await loadTests();
    return records
        .where(
          (record) =>
              _normalizeOwner(record.ownerEmail) == owner &&
              record.syncId != null &&
              record.syncId!.isNotEmpty &&
              record.syncError == null &&
              (!requirePoint || record.pointId != null) &&
              record.syncedAt == null,
        )
        .toList(growable: false);
  }

  /// Links an existing owned reading after the user selects its original point.
  /// Keep its measurements and retry ID, and enforce the same one-reading rule.
  static Future<void> linkTestToPoint({
    required String ownerEmail,
    required String recordId,
    required String pointId,
  }) => _write(() async {
    final owner = _normalizeOwner(ownerEmail);
    if (owner == null) throw StateError('Sign in before linking a reading.');
    final database = await _getDatabase();
    final state = _readState(database);
    final records = _readTests(state);
    final index = records.indexWhere(
      (record) =>
          record.id == recordId && _normalizeOwner(record.ownerEmail) == owner,
    );
    if (index < 0) {
      throw StateError('This reading does not belong to this account.');
    }
    final record = records[index];
    if (record.pointId != null || record.syncedAt != null) {
      throw StateError('This reading is already linked to a website point.');
    }
    final assigned = _readList(
      state[_accountKey(_areasKey, owner)],
      SamplingArea.fromJson,
    ).any((area) => area.pointId == pointId);
    if (!assigned) {
      throw StateError(
        'Refresh your website points before linking this reading.',
      );
    }
    if (records.any(
      (other) =>
          other.pointId == pointId &&
          _normalizeOwner(other.ownerEmail) == owner,
    )) {
      throw StateError(
        'A reading is already saved for this point. Choose its original unused point.',
      );
    }
    records[index] = record.copyWith(
      pointId: pointId,
      syncId: record.syncId?.isNotEmpty == true
          ? record.syncId
          : '${_loadOrCreateInstallationId(state)}:${record.id}',
      syncError: null,
    );
    state[_testsKey] = records.map((record) => record.toJson()).toList();
    await _persist(database, state);
    _testsSaved.add(null);
  });

  static Future<void> markTestsForReview(
    String ownerEmail,
    Iterable<String> syncIds, {
    required String reason,
  }) => _write(() async {
    final database = await _getDatabase();
    final state = _readState(database);
    final ids = syncIds.toSet();
    final owner = _normalizeOwner(ownerEmail);
    state[_testsKey] = _readTests(state)
        .map(
          (record) =>
              _normalizeOwner(record.ownerEmail) == owner &&
                  ids.contains(record.syncId) &&
                  record.syncedAt == null
              ? record.copyWith(syncError: reason).toJson()
              : record.toJson(),
        )
        .toList();
    await _persist(database, state);
  });

  /// Acknowledges confirmed upload IDs without losing concurrent local saves.
  static Future<void> markTestsSynced(
    String ownerEmail,
    Iterable<String> syncIds, {
    DateTime? syncedAt,
  }) {
    final owner = _normalizeOwner(ownerEmail);
    final acknowledgedIds = syncIds.toSet();
    if (owner == null || acknowledgedIds.isEmpty) return Future<void>.value();
    return _write(() async {
      final database = await _getDatabase();
      final state = _readState(database);
      final records = _readTests(state);
      final acknowledgedAt = (syncedAt ?? DateTime.now()).toUtc();
      var changed = false;
      state[_testsKey] = records.map((record) {
        if (_normalizeOwner(record.ownerEmail) != owner ||
            !acknowledgedIds.contains(record.syncId) ||
            record.syncedAt != null) {
          return record.toJson();
        }
        changed = true;
        return record.copyWith(syncedAt: acknowledgedAt).toJson();
      }).toList();
      if (changed) await _persist(database, state);
    });
  }

  static String? _normalizeOwner(String? ownerEmail) {
    final owner = ownerEmail?.trim().toLowerCase();
    return owner == null || owner.isEmpty ? null : owner;
  }

  static String _loadOrCreateInstallationId(Map<String, dynamic> state) {
    final existing = state[_installationIdKey];
    if (existing is String && existing.isNotEmpty) return existing;
    final random = Random.secure();
    final id = List.generate(
      16,
      (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ).join();
    state[_installationIdKey] = id;
    return id;
  }

  static Future<Box<Map>> _getDatabase() {
    final opened = _openedDatabase;
    if (opened != null) return Future.value(opened);
    return _database ??= Future<Box<Map>>.microtask(_openAndMigrate);
  }

  static Future<Box<Map>> _openAndMigrate() async {
    Box<Map>? database;
    try {
      database = await _openDatabase();
      var state = _readState(database);
      var needsWrite = false;
      if (state[_migrationKey] != true) {
        final preferences = await SharedPreferences.getInstance();
        state = <String, dynamic>{
          _areasKey: _readList(
            preferences.getString(_areasKey),
            SamplingArea.fromJson,
          ).map((area) => area.toJson()).toList(),
          _temporaryAreasKey: _readList(
            preferences.getString(_temporaryAreasKey),
            SamplingArea.fromJson,
          ).map((area) => area.toJson()).toList(),
          _testsKey: _readList(
            preferences.getString(_testsKey),
            SoilTestRecord.fromJson,
          ).map((record) => record.toJson()).toList(),
          if (preferences.getString(_installationIdKey) case final String id)
            _installationIdKey: id,
          _unreadSamplingPointsKey:
              preferences.getInt(_unreadSamplingPointsKey) ?? 0,
          _migrationKey: true,
        };
        needsWrite = true;
      }
      if (_removeLegacyTestMetadata(state)) needsWrite = true;
      // Import and metadata cleanup share one write. Keep the original
      // preferences backup and preserve all unrelated Hive data.
      if (needsWrite) await _persist(database, state);
      _openedDatabase = database;
      _database = null;
      return database;
    } on Object {
      if (database != null) {
        try {
          await database.close();
        } on Object {
          // Preserve the original storage error.
        }
      }
      _database = null;
      _openedDatabase = null;
      rethrow;
    }
  }

  static bool _removeLegacyTestMetadata(Map<String, dynamic> state) {
    final tests = state[_testsKey];
    if (tests is! List) return false;
    var changed = false;
    final cleanedTests = tests.map((test) {
      if (test is! Map) return test;
      final cleaned = Map<dynamic, dynamic>.from(test);
      for (final key in const [
        'is_simulated',
        'recommendation_is_exact_match',
        'matched_parameter_count',
      ]) {
        if (cleaned.containsKey(key)) {
          cleaned.remove(key);
          changed = true;
        }
      }
      return cleaned;
    }).toList();
    if (changed) state[_testsKey] = cleanedTests;
    return changed;
  }

  // Serialize reads as well as writes: Hive updates its cache before a backend
  // write finishes, so readers must wait for that write to commit or revert.
  static Future<T> _write<T>(Future<T> Function() operation) async {
    final previous = _pendingWrite;
    final completed = Completer<void>();
    _pendingWrite = completed.future;
    try {
      if (previous != null) await previous;
      return await operation();
    } finally {
      if (identical(_pendingWrite, completed.future)) _pendingWrite = null;
      completed.complete();
    }
  }

  /// Releases the connection; the next operation reopens the same database.
  static Future<void> close() => _write(() async {
    final opened = _openedDatabase;
    final pendingDatabase = _database;
    if (opened == null && pendingDatabase == null) return;
    try {
      await (opened ?? await pendingDatabase!).close();
    } finally {
      _database = null;
      _openedDatabase = null;
    }
  });

  @visibleForTesting
  static Future<void> configureForTesting({
    required Future<Box<Map>> Function() openDatabase,
  }) async {
    await close();
    _openDatabase = openDatabase;
  }

  static Map<String, dynamic> _readState(Box<Map> database) =>
      Map<String, dynamic>.from(database.get(_stateKey) ?? const {});

  static Future<void> _persist(
    Box<Map> database,
    Map<String, dynamic> state,
  ) async {
    try {
      await database.put(_stateKey, state);
    } on Object {
      // Hive rolls back its cache when the backend write fails. Compaction can
      // fail afterward, once the new value is already persisted and committed.
      // Preserve that successful save instead of reporting a rejected record.
      if (!identical(database.get(_stateKey), state)) rethrow;
    }
  }

  static List<SoilTestRecord> _readTests(Map<String, dynamic> state) {
    final records = _readList(state[_testsKey], SoilTestRecord.fromJson);
    records.sort(
      (first, second) => second.recordedAt.compareTo(first.recordedAt),
    );
    return records;
  }

  static List<T> _readList<T>(
    Object? source,
    T Function(Map<String, dynamic>) fromJson,
  ) {
    try {
      // JSON strings are accepted only for migrating older preferences.
      final decoded = source is String ? jsonDecode(source) : source;
      if (decoded is! List) return [];
      final records = <T>[];
      for (final item in decoded.whereType<Map>()) {
        try {
          records.add(fromJson(Map<String, dynamic>.from(item)));
        } on Object {
          // One damaged legacy row must not hide other field records.
        }
      }
      return records;
    } on Object {
      return [];
    }
  }
}

class SamplingPointUpdate {
  const SamplingPointUpdate({
    required this.newAreas,
    required this.unreadCount,
    this.ownerEmail,
  });

  final List<SamplingArea> newAreas;
  final int unreadCount;
  final String? ownerEmail;
}
