import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive_ce.dart';
// The package exposes this file handle for backend failure tests.
// ignore: implementation_imports
import 'package:hive_ce/src/backend/vm/storage_backend_vm.dart';
// ignore: implementation_imports
import 'package:hive_ce/src/box/box_base_impl.dart';
import 'package:projectm/models/sampling_area.dart';
import 'package:projectm/models/soil_test_record.dart';
import 'package:projectm/services/field_data_store.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test(
    'assigned points and queue review state survive an app restart',
    () async {
      final fixture = await _NativeFixture.create('mobile_queue_restart');
      await fixture.configure();
      const owner = 'field@example.com';
      const pointId = '11111111-1111-4111-8111-111111111111';
      const otherPointId = '22222222-2222-4222-8222-222222222222';
      await FieldDataStore.saveAreas([
        SamplingArea.fromAssignedPoint({
          'id': otherPointId,
          'latitude': 11.2345,
          'longitude': 124.5678,
          'priority_rank': 1,
          'project_name': 'Coastal',
          'aoi_name': 'North',
        }),
      ], ownerEmail: owner);
      await FieldDataStore.saveTest(
        _record('pending').copyWith(pointId: pointId),
        ownerEmail: owner,
      );
      final original = (await FieldDataStore.loadPendingTests(
        owner,
        requirePoint: true,
      )).single;
      await FieldDataStore.close();
      final restored = (await FieldDataStore.loadPendingTests(
        owner,
        requirePoint: true,
      )).single;
      expect(restored.pointId, pointId);
      expect(restored.syncId, original.syncId);
      expect(restored.toMobileJson(), original.toMobileJson());
      expect(
        (await FieldDataStore.loadAreas(ownerEmail: owner)).single.pointId,
        otherPointId,
      );
      expect(
        await FieldDataStore.loadAreas(ownerEmail: 'other@example.com'),
        isEmpty,
      );
      await FieldDataStore.markTestsForReview(owner, [
        original.syncId!,
      ], reason: 'Point already recorded.');
      await FieldDataStore.close();
      expect(
        await FieldDataStore.loadPendingTests(owner, requirePoint: true),
        isEmpty,
      );
      final reviewed = (await FieldDataStore.loadTests()).single;
      expect(reviewed.syncError, 'Point already recorded.');
      expect(reviewed.pointId, pointId);
      expect(reviewed.syncedAt, isNull);
    },
  );

  test('an OS write rejection restores cache and disk before retry', () async {
    final fixture = await _NativeFixture.create('field_os_rejection');
    final control = _OsWriteControl();
    await fixture.configure(control: control);
    const owner = 'worker@example.com';
    await FieldDataStore.saveTest(_record('saved'), ownerEmail: owner);
    final original = (await FieldDataStore.loadPendingTests(owner)).single;
    await Future<void>.delayed(Duration.zero);
    var savedEvents = 0;
    final subscription = FieldDataStore.testsSaved.listen((_) => savedEvents++);
    addTearDown(subscription.cancel);

    control.rejectWrites = true;
    await expectLater(
      FieldDataStore.saveTest(_record('rejected'), ownerEmail: owner),
      throwsA(isA<FileSystemException>()),
    );
    await Future<void>.delayed(Duration.zero);
    expect(savedEvents, 0);
    final stillPending = (await FieldDataStore.loadPendingTests(owner)).single;
    expect(stillPending.id, 'saved');
    expect(stillPending.syncId, original.syncId);

    control.rejectWrites = false;
    final savedEvent = FieldDataStore.testsSaved.first;
    await FieldDataStore.saveTest(_record('retry'), ownerEmail: owner);
    await savedEvent;
    expect(savedEvents, 1);
    await FieldDataStore.close();

    final reopened = await FieldDataStore.loadPendingTests(owner);
    expect(
      reopened.map((record) => record.id),
      unorderedEquals(['saved', 'retry']),
    );
    expect(
      reopened.singleWhere((record) => record.id == 'saved').syncId,
      original.syncId,
    );
    expect(
      reopened.singleWhere((record) => record.id == 'retry').syncId,
      '${original.syncId!.split(':').first}:retry',
    );
  });

  test(
    'an OS migration failure leaves no marker and can import once',
    () async {
      final fixture = await _NativeFixture.create('field_os_migration');
      final acknowledgedAt = DateTime.utc(2026, 10, 13, 12);
      final pending = _record('pending').copyWith(
        ownerEmail: ' Worker@Example.com ',
        syncId: 'previous_installation:pending',
      );
      final uploaded = _record('uploaded').copyWith(
        ownerEmail: 'worker@example.com',
        syncId: 'previous_installation:uploaded',
        syncedAt: acknowledgedAt,
      );
      final legacyValues = <String, Object>{
        'soil_test_records_v1': jsonEncode([
          _record('ownerless').toJson(),
          pending.toJson(),
          uploaded.toJson(),
        ]),
        'sampling_areas_v1': jsonEncode([_area('assigned').toJson()]),
        'temporary_sampling_areas_v1': jsonEncode([
          _area('temporary').toJson(),
        ]),
        'soil_test_installation_id_v1': 'previous_installation',
        'unread_sampling_points_v1': 3,
      };
      SharedPreferences.setMockInitialValues(legacyValues);
      final control = _OsWriteControl()..rejectWrites = true;
      await fixture.configure(control: control);

      await expectLater(
        FieldDataStore.loadTests(),
        throwsA(isA<FileSystemException>()),
      );
      final afterFailure = await fixture.open();
      expect(afterFailure.get('field_state_v1'), isNull);
      final preferences = await SharedPreferences.getInstance();
      expect(
        preferences.getString('soil_test_records_v1'),
        legacyValues['soil_test_records_v1'],
      );

      control.rejectWrites = false;
      expect(await FieldDataStore.loadTests(), hasLength(3));
      final restoredPending = (await FieldDataStore.loadPendingTests(
        'worker@example.com',
      )).single;
      expect(restoredPending.toJson(), pending.toJson());
      final restoredUploaded = (await FieldDataStore.loadTests()).singleWhere(
        (record) => record.id == 'uploaded',
      );
      expect(restoredUploaded.syncedAt, acknowledgedAt);
      expect((await FieldDataStore.loadAreas()).map((area) => area.id), [
        'assigned',
        'temporary',
      ]);
      expect(await FieldDataStore.unreadSamplingPointCount(), 3);
      expect(
        afterFailure.get('field_state_v1')!['legacy_preferences_migrated_v1'],
        isTrue,
      );
      await FieldDataStore.close();

      // A stale or restored preferences backup cannot add records after import.
      SharedPreferences.setMockInitialValues({
        ...legacyValues,
        'soil_test_records_v1': jsonEncode([_record('backup_only').toJson()]),
      });
      expect(
        (await FieldDataStore.loadTests()).map((record) => record.id),
        unorderedEquals(['ownerless', 'pending', 'uploaded']),
      );
      await FieldDataStore.saveTest(
        _record('new'),
        ownerEmail: 'worker@example.com',
      );
      expect(
        (await FieldDataStore.loadPendingTests(
          'worker@example.com',
        )).singleWhere((record) => record.id == 'new').syncId,
        'previous_installation:new',
      );
    },
  );

  test('compaction failure after commit still emits a durable save', () async {
    final fixture = await _NativeFixture.create(
      'field_compaction_rejection',
      compactOnEveryWrite: true,
    );
    await fixture.configure();
    await FieldDataStore.saveTest(_record('first'));
    final database = await fixture.open();
    final filePath = database.path!;
    expect(filePath, endsWith('.hive'));
    final obstruction = Directory(
      '${filePath.substring(0, filePath.length - 5)}.hivec',
    );
    await obstruction.create();
    await Future<void>.delayed(Duration.zero);
    final savedEvent = FieldDataStore.testsSaved.first;

    // Hive appends and commits this frame before opening the compaction file.
    // A directory at that path rejects compaction without damaging the box.
    await FieldDataStore.saveTest(_record('committed'));
    await savedEvent;
    expect(
      (await FieldDataStore.loadTests()).map((record) => record.id),
      unorderedEquals(['first', 'committed']),
    );
    await FieldDataStore.close();

    expect(
      (await FieldDataStore.loadTests()).map((record) => record.id),
      unorderedEquals(['first', 'committed']),
    );
  });
}

class _OsWriteControl {
  bool rejectWrites = false;
}

/// Exercises the real Hive backend and its optimistic-cache rollback.
class _OsWriteFailureBox implements Box<Map> {
  _OsWriteFailureBox(this.database, this.control);

  final Box<Map> database;
  final _OsWriteControl control;

  @override
  Map? get(dynamic key, {Map? defaultValue}) =>
      database.get(key, defaultValue: defaultValue);

  @override
  Future<void> put(dynamic key, Map value) async {
    if (!control.rejectWrites) {
      await database.put(key, value);
      return;
    }
    // ignore: invalid_use_of_protected_member
    final backend = (database as BoxBaseImpl<Map>).backend as StorageBackendVm;
    final originalWriter = backend.writeRaf;
    final readOnlyWriter = await File(database.path!).open(mode: FileMode.read);
    backend.writeRaf = readOnlyWriter;
    try {
      await database.put(key, value);
    } finally {
      backend.writeRaf = originalWriter;
      await readOnlyWriter.close();
    }
  }

  @override
  Future<void> close() => database.close();

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _NativeFixture {
  _NativeFixture(this.directory, this.name, this.compactOnEveryWrite);

  final Directory directory;
  final String name;
  final bool compactOnEveryWrite;

  static Future<_NativeFixture> create(
    String name, {
    bool compactOnEveryWrite = false,
  }) async {
    final directory = await Directory.systemTemp.createTemp(
      'field-native-test-',
    );
    final fixture = _NativeFixture(directory, name, compactOnEveryWrite);
    addTearDown(() async {
      await FieldDataStore.close();
      if (Hive.isBoxOpen(name)) await Hive.box<Map>(name).close();
      // Verify the exact generated temporary directory before recursive cleanup.
      expect(
        directory.parent.absolute.path,
        Directory.systemTemp.absolute.path,
      );
      expect(
        directory.uri.pathSegments.where((part) => part.isNotEmpty).last,
        startsWith('field-native-test-'),
      );
      await directory.delete(recursive: true);
    });
    return fixture;
  }

  Future<Box<Map>> open() => Hive.openBox<Map>(
    name,
    path: directory.path,
    compactionStrategy: (_, _) => compactOnEveryWrite,
  );

  Future<void> configure({_OsWriteControl? control}) =>
      FieldDataStore.configureForTesting(
        openDatabase: () async {
          final database = await open();
          return control == null
              ? database
              : _OsWriteFailureBox(database, control);
        },
      );
}

SamplingArea _area(String id) =>
    SamplingArea(id: id, name: id, latitude: 7.8, longitude: 125);

SoilTestRecord _record(String id) => SoilTestRecord(
  id: id,
  areaId: 'area',
  areaName: 'Sampling area',
  recordedAt: DateTime.utc(2026, 10, 5),
  salinity: 32,
  ph: 7.8,
  soilType: 'Clay loam',
  moisture: 95,
  nitrogen: 1450,
  phosphorus: 14.5,
  potassium: 290,
  recommendedSpecies: 'Rhizophora mucronata',
);
