import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:projectm/models/sampling_area.dart';
import 'package:projectm/models/soil_test_record.dart';
import 'package:projectm/services/field_data_store.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/controlled_hive_database.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  test('saves and restores website-assigned areas', () async {
    const assignedArea = SamplingArea(
      id: 'assigned_1',
      name: 'Assigned area',
      latitude: 14.6000,
      longitude: 120.9850,
    );

    await FieldDataStore.saveAreas([assignedArea]);

    final areas = await FieldDataStore.loadAreas();

    expect(areas.map((area) => area.id), ['assigned_1']);
  });

  test('linking cannot claim another account or an ownerless record', () async {
    const owner = 'owner@example.com';
    const other = 'other@example.com';
    const point = SamplingArea(
      id: 'web-point',
      pointId: 'web-point',
      name: 'Web point',
      latitude: 7.8,
      longitude: 125,
    );
    await FieldDataStore.saveAreas([point], ownerEmail: owner);
    await FieldDataStore.saveTest(_record('foreign'), ownerEmail: other);
    await FieldDataStore.saveTest(_record('legacy'));
    final before = (await FieldDataStore.loadTests())
        .map((record) => record.toJson())
        .toList();
    for (final id in ['foreign', 'legacy', 'missing']) {
      await expectLater(
        FieldDataStore.linkTestToPoint(
          ownerEmail: owner,
          recordId: id,
          pointId: point.pointId!,
        ),
        throwsStateError,
      );
    }
    expect(
      (await FieldDataStore.loadTests()).map((record) => record.toJson()),
      before,
    );
  });

  test(
    'linking requires an assigned unused point and cannot relink a reading',
    () async {
      const owner = 'owner@example.com';
      const point = SamplingArea(
        id: 'web-point',
        pointId: 'web-point',
        name: 'Web point',
        latitude: 7.8,
        longitude: 125,
      );
      await FieldDataStore.saveAreas([point], ownerEmail: owner);
      await FieldDataStore.saveTemporaryArea(_area('temporary'));
      await FieldDataStore.saveTest(_record('one'), ownerEmail: owner);
      await FieldDataStore.saveTest(_record('two'), ownerEmail: owner);
      await expectLater(
        FieldDataStore.linkTestToPoint(
          ownerEmail: owner,
          recordId: 'one',
          pointId: 'temporary',
        ),
        throwsStateError,
      );
      await FieldDataStore.linkTestToPoint(
        ownerEmail: owner,
        recordId: 'one',
        pointId: point.pointId!,
      );
      await expectLater(
        FieldDataStore.linkTestToPoint(
          ownerEmail: owner,
          recordId: 'two',
          pointId: point.pointId!,
        ),
        throwsStateError,
      );
      await expectLater(
        FieldDataStore.linkTestToPoint(
          ownerEmail: owner,
          recordId: 'one',
          pointId: 'another',
        ),
        throwsStateError,
      );
      final records = await FieldDataStore.loadTests();
      expect(records.where((record) => record.pointId != null), hasLength(1));
      expect(await FieldDataStore.loadAreas(ownerEmail: owner), hasLength(1));
    },
  );

  test('a failed link write preserves the original local reading', () async {
    final control = await _controlledStore();
    const owner = 'owner@example.com';
    const point = SamplingArea(
      id: 'web-point',
      pointId: 'web-point',
      name: 'Web point',
      latitude: 7.8,
      longitude: 125,
    );
    await FieldDataStore.saveAreas([point], ownerEmail: owner);
    await FieldDataStore.saveTest(_record('original'), ownerEmail: owner);
    final before = (await FieldDataStore.loadTests()).single.toJson();
    control.rejectWrites = true;
    await expectLater(
      FieldDataStore.linkTestToPoint(
        ownerEmail: owner,
        recordId: 'original',
        pointId: point.pointId!,
      ),
      throwsStateError,
    );
    expect((await FieldDataStore.loadTests()).single.toJson(), before);
  });

  test(
    'preserves website order and moves updated temporary pins last',
    () async {
      await FieldDataStore.saveAreas([
        _area('z_assigned'),
        _area('a_assigned'),
      ]);
      await FieldDataStore.saveTemporaryArea(_area('z_temporary'));
      await FieldDataStore.saveTemporaryArea(_area('a_temporary'));
      expect((await FieldDataStore.loadAreas()).map((area) => area.id), [
        'z_assigned',
        'a_assigned',
        'z_temporary',
        'a_temporary',
      ]);

      await FieldDataStore.saveTemporaryArea(_area('z_temporary'));
      await FieldDataStore.saveAreas([
        _area('a_assigned'),
        _area('z_assigned'),
      ]);
      expect((await FieldDataStore.loadAreas()).map((area) => area.id), [
        'a_assigned',
        'z_assigned',
        'a_temporary',
        'z_temporary',
      ]);
    },
  );

  test('keeps temporary pins when website areas are updated', () async {
    const temporaryArea = SamplingArea(
      id: 'temporary_1',
      name: 'Temporary area',
      latitude: 14.5995,
      longitude: 120.9842,
    );
    const assignedArea = SamplingArea(
      id: 'assigned_1',
      name: 'Assigned area',
      latitude: 14.6000,
      longitude: 120.9850,
    );

    await FieldDataStore.saveTemporaryArea(temporaryArea);
    await FieldDataStore.saveAreas([assignedArea]);

    final areas = await FieldDataStore.loadAreas();

    expect(areas.map((area) => area.id), ['assigned_1', 'temporary_1']);
  });

  test('announces only new website sampling points', () async {
    const firstArea = SamplingArea(
      id: 'assigned_1',
      name: 'First assigned area',
      latitude: 14.6000,
      longitude: 120.9850,
    );
    const secondArea = SamplingArea(
      id: 'assigned_2',
      name: 'Second assigned area',
      latitude: 14.6010,
      longitude: 120.9860,
    );

    final streamUpdate = FieldDataStore.samplingPointUpdates.first;
    final firstUpdate = await FieldDataStore.saveAreas([firstArea]);
    final receivedUpdate = await streamUpdate;

    expect(firstUpdate.newAreas, [firstArea]);
    expect(receivedUpdate.newAreas, [firstArea]);
    expect(await FieldDataStore.unreadSamplingPointCount(), 1);

    final unchangedUpdate = await FieldDataStore.saveAreas([firstArea]);
    expect(unchangedUpdate.newAreas, isEmpty);
    expect(unchangedUpdate.unreadCount, 1);

    final secondUpdate = await FieldDataStore.saveAreas([
      firstArea,
      secondArea,
    ]);
    expect(secondUpdate.newAreas, [secondArea]);
    expect(await FieldDataStore.unreadSamplingPointCount(), 2);

    await FieldDataStore.markSamplingPointsSeen();
    expect(await FieldDataStore.unreadSamplingPointCount(), 0);
  });

  test('keeps valid history when a neighboring saved row is damaged', () async {
    SharedPreferences.setMockInitialValues({
      'soil_test_records_v1': jsonEncode([
        _record('first').toJson(),
        {..._record('damaged').toJson(), 'salinity': 'invalid'},
        _record('second').toJson(),
      ]),
    });

    expect(
      (await FieldDataStore.loadTests()).map((record) => record.id),
      unorderedEquals(['first', 'second']),
    );
    await FieldDataStore.saveTest(_record('third'));
    expect(
      (await FieldDataStore.loadTests()).map((record) => record.id),
      unorderedEquals(['first', 'second', 'third']),
    );
  });

  test(
    'keeps valid assigned and temporary areas around damaged rows',
    () async {
      SharedPreferences.setMockInitialValues({
        'sampling_areas_v1': jsonEncode([
          _area('assigned').toJson(),
          {'id': 'bad', 'latitude': 'invalid', 'longitude': 125},
        ]),
        'temporary_sampling_areas_v1': jsonEncode([
          {'id': 'bad'},
          _area('temporary_saved').toJson(),
        ]),
      });

      await FieldDataStore.saveTemporaryArea(_area('temporary_new'));
      expect((await FieldDataStore.loadAreas()).map((area) => area.id), [
        'assigned',
        'temporary_saved',
        'temporary_new',
      ]);
    },
  );

  test('simultaneous test saves preserve both records', () async {
    await Future.wait([
      FieldDataStore.saveTest(_record('first')),
      FieldDataStore.saveTest(_record('second')),
    ]);
    expect(
      (await FieldDataStore.loadTests()).map((record) => record.id),
      unorderedEquals(['first', 'second']),
    );
  });

  test('imports legacy documents and sync metadata exactly once', () async {
    final legacy = _record('legacy').copyWith(
      ownerEmail: 'worker@example.com',
      syncId: 'legacy-installation:legacy',
    );
    SharedPreferences.setMockInitialValues({
      'soil_test_records_v1': jsonEncode([legacy.toJson()]),
      'sampling_areas_v1': jsonEncode([_area('assigned').toJson()]),
      'temporary_sampling_areas_v1': jsonEncode([_area('temporary').toJson()]),
      'soil_test_installation_id_v1': 'legacy-installation',
      'unread_sampling_points_v1': 4,
    });
    final fixture = await _testDatabase('migration');
    late Box<Map> database;
    await FieldDataStore.configureForTesting(
      openDatabase: () async => database = await fixture.open(),
    );

    expect((await FieldDataStore.loadTests()).single.toJson(), legacy.toJson());
    expect((await FieldDataStore.loadAreas()).map((area) => area.id), [
      'assigned',
      'temporary',
    ]);
    expect(await FieldDataStore.unreadSamplingPointCount(), 4);
    expect(_state(database)[_migrationMarker], isTrue);
    expect(_state(database)[_installationKey], 'legacy-installation');
    expect((_state(database)[_testsKey] as List).single, legacy.toJson());
    await FieldDataStore.saveTest(
      _record('new'),
      ownerEmail: 'worker@example.com',
    );

    await FieldDataStore.close();
    SharedPreferences.setMockInitialValues({
      'soil_test_records_v1': jsonEncode([
        legacy.toJson(),
        _record('stale_preference').toJson(),
      ]),
      'sampling_areas_v1': jsonEncode([_area('stale_assigned').toJson()]),
      'temporary_sampling_areas_v1': jsonEncode([
        _area('stale_temporary').toJson(),
      ]),
      'soil_test_installation_id_v1': 'stale-installation',
      'unread_sampling_points_v1': 99,
    });

    final records = await FieldDataStore.loadPendingTests('worker@example.com');
    expect(
      records.map((record) => record.id),
      unorderedEquals(['legacy', 'new']),
    );
    expect(
      records.singleWhere((record) => record.id == 'new').syncId,
      'legacy-installation:new',
    );
    expect((await FieldDataStore.loadAreas()).map((area) => area.id), [
      'assigned',
      'temporary',
    ]);
    expect(await FieldDataStore.unreadSamplingPointCount(), 4);
  });

  test('failed migration rolls back every store and can be retried', () async {
    SharedPreferences.setMockInitialValues({
      'soil_test_records_v1': jsonEncode([_record('legacy').toJson()]),
      'sampling_areas_v1': jsonEncode([_area('assigned').toJson()]),
      'temporary_sampling_areas_v1': jsonEncode([_area('temporary').toJson()]),
      'soil_test_installation_id_v1': 'legacy-installation',
      'unread_sampling_points_v1': 4,
    });
    final fixture = await _testDatabase('migration_retry');
    final control = DatabaseWriteControl()..rejectWrites = true;
    late Box<Map> database;
    await FieldDataStore.configureForTesting(
      openDatabase: () async {
        database = await fixture.open();
        return ControlledDatabase(database, control);
      },
    );

    await expectLater(FieldDataStore.loadTests(), throwsStateError);
    final inspection = await fixture.open();
    expect(_state(inspection)[_testsKey], isNull);
    expect(_state(inspection)[_areasKey], isNull);
    expect(_state(inspection)[_temporaryAreasKey], isNull);
    expect(_state(inspection)[_migrationMarker], isNull);
    expect(_state(inspection)[_installationKey], isNull);
    expect(_state(inspection)[_unreadKey], isNull);
    await inspection.close();

    control.rejectWrites = false;
    expect((await FieldDataStore.loadTests()).single.id, 'legacy');
    expect((await FieldDataStore.loadAreas()).map((area) => area.id), [
      'assigned',
      'temporary',
    ]);
    expect(await FieldDataStore.unreadSamplingPointCount(), 4);
    expect(_state(database)[_migrationMarker], isTrue);
    expect(_state(database)[_installationKey], 'legacy-installation');
  });

  test('a synchronous database open failure permits another attempt', () async {
    final fixture = await _testDatabase('open_retry');
    var attempts = 0;
    await FieldDataStore.configureForTesting(
      openDatabase: () {
        attempts++;
        if (attempts == 1) throw StateError('Device storage unavailable.');
        return fixture.open();
      },
    );

    await expectLater(FieldDataStore.loadTests(), throwsStateError);
    await FieldDataStore.saveTest(_record('retry'));
    expect((await FieldDataStore.loadTests()).single.id, 'retry');
    expect(attempts, 2);
  });

  test(
    'an asynchronous database open failure permits another attempt',
    () async {
      final fixture = await _testDatabase('async_open_retry');
      var attempts = 0;
      await FieldDataStore.configureForTesting(
        openDatabase: () async {
          attempts++;
          if (attempts == 1) throw StateError('Device storage unavailable.');
          return fixture.open();
        },
      );

      await expectLater(FieldDataStore.loadTests(), throwsStateError);
      await FieldDataStore.saveTest(_record('retry'));
      expect((await FieldDataStore.loadTests()).single.id, 'retry');
      expect(attempts, 2);
    },
  );

  test(
    'first owner save rolls back the installation ID and pending row',
    () async {
      final fixture = await _testDatabase('first_save_rollback');
      final control = DatabaseWriteControl();
      late Box<Map> database;
      await FieldDataStore.configureForTesting(
        openDatabase: () async {
          database = await fixture.open();
          return ControlledDatabase(database, control);
        },
      );
      await FieldDataStore.loadTests();
      control.rejectWrites = true;

      await expectLater(
        FieldDataStore.saveTest(
          _record('failed'),
          ownerEmail: 'worker@example.com',
        ),
        throwsStateError,
      );
      expect(_state(database)[_installationKey], isNull);
      expect(_state(database)[_testsKey] ?? [], isEmpty);
      expect(
        await FieldDataStore.loadPendingTests('worker@example.com'),
        isEmpty,
      );

      control.rejectWrites = false;
      await FieldDataStore.saveTest(
        _record('retry'),
        ownerEmail: 'worker@example.com',
      );
      final installation = _state(database)[_installationKey];
      final pending = (await FieldDataStore.loadPendingTests(
        'worker@example.com',
      )).single;
      expect(installation, isA<String>());
      expect(pending.syncId, '$installation:retry');
    },
  );

  test(
    'assignment and unread count roll back together without an event',
    () async {
      final control = await _controlledStore();
      await FieldDataStore.saveAreas([_area('original')]);
      await Future<void>.delayed(Duration.zero);
      var events = 0;
      final subscription = FieldDataStore.samplingPointUpdates.listen(
        (_) => events++,
      );
      addTearDown(subscription.cancel);
      control.rejectWrites = true;

      await expectLater(
        FieldDataStore.saveAreas([_area('replacement')]),
        throwsStateError,
      );
      await Future<void>.delayed(Duration.zero);
      expect(events, 0);
      expect((await FieldDataStore.loadAreas()).single.id, 'original');
      expect(await FieldDataStore.unreadSamplingPointCount(), 1);

      control.rejectWrites = false;
      await FieldDataStore.saveAreas([_area('replacement')]);
      expect((await FieldDataStore.loadAreas()).single.id, 'replacement');
      expect(await FieldDataStore.unreadSamplingPointCount(), 1);
    },
  );

  test(
    'pending tests and retry IDs survive closing the local database',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'field-data-test-',
      );
      addTearDown(() async {
        await FieldDataStore.close();
        await directory.delete(recursive: true);
      });
      final databasePath = '${directory.path}/field_data_restart.hive';
      await FieldDataStore.configureForTesting(
        openDatabase: () =>
            Hive.openBox<Map>('field_data_restart', path: directory.path),
      );
      await FieldDataStore.saveTest(
        _record('offline'),
        ownerEmail: ' Field.Worker@Example.com ',
      );
      final pending = (await FieldDataStore.loadPendingTests(
        'field.worker@example.com',
      )).single;
      await FieldDataStore.saveAreas([_area('assigned')]);
      await FieldDataStore.saveTemporaryArea(_area('temporary'));
      expect(await File(databasePath).exists(), isTrue);

      // Discard the live connection and preferences cache, as after an app restart.
      await FieldDataStore.close();
      SharedPreferences.setMockInitialValues({});
      final reloaded = (await FieldDataStore.loadPendingTests(
        'FIELD.WORKER@EXAMPLE.COM',
      )).single;
      expect(reloaded.ownerEmail, 'field.worker@example.com');
      expect(reloaded.syncId, pending.syncId);
      expect(reloaded.syncedAt, isNull);
      expect(reloaded.salinity, 32);
      expect((await FieldDataStore.loadAreas()).map((area) => area.id), [
        'assigned',
        'temporary',
      ]);
      expect(await FieldDataStore.unreadSamplingPointCount(), 1);

      await FieldDataStore.saveTest(
        _record('later'),
        ownerEmail: 'field.worker@example.com',
      );
      final later = (await FieldDataStore.loadPendingTests(
        'field.worker@example.com',
      )).singleWhere((record) => record.id == 'later');
      expect(later.syncId, '${pending.syncId!.split(':').first}:later');
      expect(later.syncId, isNot(pending.syncId));
    },
  );

  test('pending tests are separated by owner and exclude legacy rows', () async {
    SharedPreferences.setMockInitialValues({
      'soil_test_records_v1': jsonEncode([_record('legacy').toJson()]),
    });
    await FieldDataStore.saveTest(_record('local'));
    await FieldDataStore.saveTest(
      _record('first_owner'),
      ownerEmail: 'first@example.com',
    );
    await FieldDataStore.saveTest(
      _record('second_owner'),
      ownerEmail: 'second@example.com',
    );

    final first = await FieldDataStore.loadPendingTests('first@example.com');
    final second = await FieldDataStore.loadPendingTests('second@example.com');
    expect(first.map((record) => record.id), ['first_owner']);
    expect(second.map((record) => record.id), ['second_owner']);
    expect(await FieldDataStore.loadPendingTests(''), isEmpty);

    // Even another account's explicit ID cannot acknowledge this account's row.
    await FieldDataStore.markTestsSynced('first@example.com', [
      second.single.syncId!,
    ]);
    expect(
      await FieldDataStore.loadPendingTests('second@example.com'),
      hasLength(1),
    );
    expect(
      await FieldDataStore.loadPendingTests('first@example.com'),
      hasLength(1),
    );
    final local = (await FieldDataStore.loadTests()).where(
      (record) => record.id == 'local' || record.id == 'legacy',
    );
    expect(local, hasLength(2));
    expect(
      local.every(
        (record) => record.ownerEmail == null && record.syncId == null,
      ),
      isTrue,
    );
  });

  test(
    'a failed durable save emits no event and creates no pending row',
    () async {
      final store = await _controlledStore();
      await FieldDataStore.saveTest(
        _record('saved'),
        ownerEmail: 'worker@example.com',
      );
      var events = 0;
      final subscription = FieldDataStore.testsSaved.listen((_) => events++);
      addTearDown(subscription.cancel);
      // Drain the event from the successful save before this subscription began.
      await Future<void>.delayed(Duration.zero);
      expect(events, 0);
      store.rejectWrites = true;

      await expectLater(
        FieldDataStore.saveTest(
          _record('rejected'),
          ownerEmail: 'worker@example.com',
        ),
        throwsStateError,
      );
      await Future<void>.delayed(Duration.zero);
      expect(events, 0);
      expect(
        (await FieldDataStore.loadPendingTests(
          'worker@example.com',
        )).map((record) => record.id),
        ['saved'],
      );

      store.rejectWrites = false;
      final savedEvent = FieldDataStore.testsSaved.first;
      await FieldDataStore.saveTest(
        _record('retry'),
        ownerEmail: 'worker@example.com',
      );
      await savedEvent;
      expect(events, 1);
    },
  );

  test(
    'acknowledgment preserves a test saved while the upload was in flight',
    () async {
      final store = await _controlledStore();
      const owner = 'worker@example.com';
      await FieldDataStore.saveTest(_record('uploaded'), ownerEmail: owner);
      final uploaded = (await FieldDataStore.loadPendingTests(owner)).single;
      final writeStarted = Completer<void>();
      final allowWrite = Completer<void>();
      store.nextTestsWriteStarted = writeStarted;
      store.nextTestsWriteGate = allowWrite.future;
      final newSave = FieldDataStore.saveTest(
        _record('new'),
        ownerEmail: owner,
      );
      await writeStarted.future;
      final acknowledgedAt = DateTime.utc(2026, 10, 13, 12);
      final acknowledgment = FieldDataStore.markTestsSynced(owner, [
        uploaded.syncId!,
      ], syncedAt: acknowledgedAt);
      allowWrite.complete();
      await Future.wait([newSave, acknowledgment]);

      final records = await FieldDataStore.loadTests();
      expect(records, hasLength(2));
      expect(
        records.singleWhere((record) => record.id == 'uploaded').syncedAt,
        acknowledgedAt,
      );
      expect(
        (await FieldDataStore.loadPendingTests(
          owner,
        )).map((record) => record.id),
        ['new'],
      );
      await FieldDataStore.markTestsSynced(owner, [uploaded.syncId!]);
      expect(
        (await FieldDataStore.loadTests())
            .singleWhere((record) => record.id == 'uploaded')
            .syncedAt,
        acknowledgedAt,
      );
    },
  );

  test(
    'a failed acknowledgment keeps the durable test pending for retry',
    () async {
      final store = await _controlledStore();
      const owner = 'worker@example.com';
      await FieldDataStore.saveTest(_record('pending'), ownerEmail: owner);
      final pending = (await FieldDataStore.loadPendingTests(owner)).single;
      store.rejectWrites = true;
      await expectLater(
        FieldDataStore.markTestsSynced(owner, [pending.syncId!]),
        throwsStateError,
      );
      expect(
        (await FieldDataStore.loadPendingTests(owner)).single.syncId,
        pending.syncId,
      );
    },
  );

  test(
    'sync metadata round trips while legacy test JSON remains compatible',
    () {
      final savedAt = DateTime.utc(2026, 10, 13, 12);
      final original = _record('metadata');
      final updated = original.copyWith(
        ownerEmail: 'worker@example.com',
        syncId: 'installation:metadata',
        syncedAt: savedAt,
      );
      final restored = SoilTestRecord.fromJson(updated.toJson());
      expect(restored.ownerEmail, 'worker@example.com');
      expect(restored.syncId, 'installation:metadata');
      expect(restored.syncedAt, savedAt);
      expect(restored.toJson(), updated.toJson());
      expect(original.ownerEmail, isNull);
      expect(restored.copyWith(syncedAt: null).syncedAt, isNull);
      expect(restored.copyWith(syncedAt: null).syncId, restored.syncId);
      expect(restored.copyWith().toJson(), restored.toJson());

      final legacy = SoilTestRecord.fromJson(original.toJson());
      expect(legacy.ownerEmail, isNull);
      expect(legacy.syncId, isNull);
      expect(legacy.syncedAt, isNull);
    },
  );

  test('simultaneous pin saves preserve both locations', () async {
    await Future.wait([
      FieldDataStore.saveTemporaryArea(_area('temporary_first')),
      FieldDataStore.saveTemporaryArea(_area('temporary_second')),
    ]);
    expect((await FieldDataStore.loadAreas()).map((area) => area.id), [
      'temporary_first',
      'temporary_second',
    ]);
  });

  test(
    'a rejected test save restores history and does not block a retry',
    () async {
      final store = await _controlledStore();
      await FieldDataStore.saveTest(_record('saved'));
      store.rejectWrites = true;

      await expectLater(
        FieldDataStore.saveTest(_record('rejected')),
        throwsStateError,
      );
      expect((await FieldDataStore.loadTests()).single.id, 'saved');

      store.rejectWrites = false;
      await FieldDataStore.saveTest(_record('retry'));
      expect(
        (await FieldDataStore.loadTests()).map((record) => record.id),
        unorderedEquals(['saved', 'retry']),
      );
    },
  );

  test('a rejected pin save cannot appear as a saved location', () async {
    final store = await _controlledStore();
    store.rejectWrites = true;
    await expectLater(
      FieldDataStore.saveTemporaryArea(_area('temporary_rejected')),
      throwsStateError,
    );
    expect(await FieldDataStore.loadAreas(), isEmpty);
  });

  test('rejected assignments cannot create unread sampling points', () async {
    final store = await _controlledStore();
    store.rejectWrites = true;
    await expectLater(
      FieldDataStore.saveAreas([_area('rejected')]),
      throwsStateError,
    );
    expect(await FieldDataStore.loadAreas(), isEmpty);
    expect(await FieldDataStore.unreadSamplingPointCount(), 0);
  });

  test('rejected pin deletion preserves existing locations', () async {
    final store = await _controlledStore();
    await FieldDataStore.saveTemporaryArea(_area('temporary_saved'));
    store.rejectWrites = true;
    await expectLater(FieldDataStore.clearTemporaryAreas(), throwsStateError);
    expect((await FieldDataStore.loadAreas()).single.id, 'temporary_saved');
  });

  test(
    'removes old Hive metadata once without changing readings or queue data',
    () async {
      final fixture = await _testDatabase('metadata_cleanup');
      final pending = _record(
        'pending',
      ).copyWith(ownerEmail: 'worker@example.com', syncId: 'phone:pending');
      final uploaded = _record('uploaded').copyWith(
        ownerEmail: 'worker@example.com',
        syncId: 'phone:uploaded',
        syncedAt: DateTime.utc(2026, 10, 14),
      );
      final retained = pending.toJson()
        ..['extra'] = {'is_simulated': 'nested data'};
      final damaged = <dynamic, dynamic>{7: 'keep', 'salinity': 'invalid'};
      final initial = <String, dynamic>{
        _migrationMarker: true,
        _installationKey: 'phone',
        _unreadKey: 3,
        _testsKey: [
          {
            ...retained,
            'is_simulated': false,
            'recommendation_is_exact_match': null,
            'matched_parameter_count': 0,
          },
          {...uploaded.toJson(), 'is_simulated': true},
          {...damaged, 'matched_parameter_count': 5},
          null,
          'unreadable',
        ],
      };
      await (await fixture.open()).put(_stateKey, initial);
      final control = DatabaseWriteControl();
      await FieldDataStore.configureForTesting(
        openDatabase: () async =>
            ControlledDatabase(await fixture.open(), control),
      );

      expect(
        (await FieldDataStore.loadPendingTests(
          'worker@example.com',
        )).single.toJson(),
        pending.toJson(),
      );
      expect(_state(await fixture.open()), {
        ...initial,
        _testsKey: [retained, uploaded.toJson(), damaged, null, 'unreadable'],
      });
      expect(control.writeAttempts, 1);
      await FieldDataStore.close();
      expect(await FieldDataStore.loadTests(), hasLength(2));
      expect(control.writeAttempts, 1);
    },
  );

  test(
    'failed metadata cleanup preserves the old state and retries on reopen',
    () async {
      final fixture = await _testDatabase('metadata_cleanup_failure');
      final legacy = _record('saved').toJson()..['is_simulated'] = true;
      final initial = {
        _migrationMarker: true,
        _testsKey: [legacy],
      };
      await (await fixture.open()).put(_stateKey, initial);
      final control = DatabaseWriteControl()..rejectWrites = true;
      await FieldDataStore.configureForTesting(
        openDatabase: () async =>
            ControlledDatabase(await fixture.open(), control),
      );

      await expectLater(FieldDataStore.loadTests(), throwsStateError);
      expect(_state(await fixture.open()), initial);
      control.rejectWrites = false;
      expect((await FieldDataStore.loadTests()).single.id, 'saved');
      expect(_state(await fixture.open())[_testsKey], [
        _record('saved').toJson(),
      ]);
      expect(control.writeAttempts, 2);
    },
  );

  test(
    'legacy preferences import drops metadata in one write and keeps its backup',
    () async {
      final json = _record('legacy').toJson()
        ..['is_simulated'] = true
        ..['recommendation_is_exact_match'] = false
        ..['matched_parameter_count'] = 5;
      final backup = jsonEncode([json]);
      SharedPreferences.setMockInitialValues({'soil_test_records_v1': backup});
      final fixture = await _testDatabase('metadata_preferences_import');
      final control = DatabaseWriteControl();
      await FieldDataStore.configureForTesting(
        openDatabase: () async =>
            ControlledDatabase(await fixture.open(), control),
      );
      final record = (await FieldDataStore.loadTests()).single;
      expect(record.recommendedSpecies, 'Rhizophora mucronata');
      expect(_state(await fixture.open())[_testsKey], [
        _record('legacy').toJson(),
      ]);
      expect(control.writeAttempts, 1);
      expect(
        (await SharedPreferences.getInstance()).getString(_testsKey),
        backup,
      );
    },
  );
}

SamplingArea _area(String id) =>
    SamplingArea(id: id, name: id, latitude: 7.8, longitude: 125);

const _migrationMarker = 'legacy_preferences_migrated_v1';
const _stateKey = 'field_state_v1';
const _testsKey = 'soil_test_records_v1';
const _areasKey = 'sampling_areas_v1';
const _temporaryAreasKey = 'temporary_sampling_areas_v1';
const _installationKey = 'soil_test_installation_id_v1';
const _unreadKey = 'unread_sampling_points_v1';

Map _state(Box<Map> database) => database.get(_stateKey) ?? {};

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

Future<DatabaseWriteControl> _controlledStore() async {
  final fixture = await _testDatabase('controlled_field_data');
  final control = DatabaseWriteControl();
  await FieldDataStore.configureForTesting(
    openDatabase: () async => ControlledDatabase(await fixture.open(), control),
  );
  // Ordinary write-failure tests must not fail the initial migration instead.
  await FieldDataStore.loadTests();
  return control;
}

Future<_TestDatabase> _testDatabase(String name) async {
  final directory = await Directory.systemTemp.createTemp('field-data-test-');
  addTearDown(() async {
    await FieldDataStore.close();
    if (Hive.isBoxOpen(name)) await Hive.box<Map>(name).close();
    await directory.delete(recursive: true);
  });
  return _TestDatabase(name, directory);
}

class _TestDatabase {
  _TestDatabase(this.name, this.directory);

  final String name;
  final Directory directory;

  Future<Box<Map>> open() => Hive.openBox<Map>(name, path: directory.path);
}
