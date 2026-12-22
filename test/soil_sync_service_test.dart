import 'dart:async';
import 'dart:convert';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:projectm/models/sampling_area.dart';
import 'package:projectm/models/soil_test_record.dart';
import 'package:projectm/models/user_profile.dart';
import 'package:projectm/services/field_data_store.dart';
import 'package:projectm/services/soil_sync_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

const pointA = '11111111-1111-4111-8111-111111111111';
const pointB = '22222222-2222-4222-8222-222222222222';
const user = UserProfile(
  id: 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',
  roleId: 1,
  firstName: 'Field',
  lastName: 'User',
  email: 'field@example.com',
  accountStatus: 'active',
);

void main() {
  final services = <SoilSyncService>[];
  setUp(() => SharedPreferences.setMockInitialValues({}));
  tearDown(() {
    for (final service in services) {
      service.dispose();
    }
    services.clear();
  });

  SoilSyncService serviceFor(
    Future<http.Response> Function(http.Request) handler, {
    bool configured = true,
    Future<String?> Function(UserProfile)? tokenProvider,
    Future<void> Function(UserProfile)? onUnauthorized,
    Duration retryInterval = const Duration(hours: 1),
  }) {
    final service = SoilSyncService(
      client: MockClient(handler),
      endpoint: configured
          ? Uri.parse('https://example.test/api/mobile')
          : null,
      tokenProvider: tokenProvider ?? (_) async => 'server-token',
      onUnauthorized: onUnauthorized,
      observeLifecycle: false,
      retryInterval: retryInterval,
    );
    services.add(service);
    return service;
  }

  test('unconfigured saves locally without network', () async {
    var requests = 0;
    final service = serviceFor((_) async {
      requests++;
      return _points([]);
    }, configured: false);
    service.start(user);
    await service.saveTest(_record('offline'));
    await service.syncNow();
    expect((await FieldDataStore.loadTests()).single.pointId, pointA);
    expect(service.status.pendingCount, 1);
    expect(requests, 0);
  });

  test('offline save and retry use original sync ID and payload', () async {
    var online = false;
    final bodies = <String>[];
    final service = serviceFor((request) async {
      if (request.method == 'POST') bodies.add(request.body);
      if (!online) throw http.ClientException('offline');
      return request.method == 'GET' ? _points([]) : _saved(request);
    });
    service.start(user);
    await service.saveTest(_record('offline'));
    await service.syncNow();
    expect(service.status.pendingCount, 1);
    expect((await FieldDataStore.loadTests()).single.syncedAt, isNull);
    online = true;
    await service.syncNow();
    expect(bodies.length, greaterThanOrEqualTo(2));
    expect(bodies.toSet(), hasLength(1));
    expect(service.status.pendingCount, 0);
    expect((await FieldDataStore.loadTests()).single.syncedAt, isNotNull);
  });

  test(
    'uploads one point using mobile fields and secure request headers',
    () async {
      await FieldDataStore.saveTest(_record('one'), ownerEmail: user.email);
      var posts = 0;
      final service = serviceFor((request) async {
        expect(request.followRedirects, isFalse);
        expect(request.headers['Authorization'], 'Bearer server-token');
        expect(request.headers['Accept'], 'application/json');
        expect(request.headers['ngrok-skip-browser-warning'], '1');
        if (request.method == 'GET') return _points([]);
        posts++;
        expect(request.url.path, '/api/mobile/points/$pointA/soil-reading');
        final body = jsonDecode(request.body) as Map;
        expect(body['ph_avg'], 7.8);
        expect(body['salinity_avg'], 32);
        expect(body['nitrogen_avg'], 1450);
        expect(body['reading_count'], 20);
        expect(body['species'], 'Rhizophora mucronata');
        expect(body['recorded_at'], endsWith('Z'));
        for (final key in [
          'id',
          'area_id',
          'area_name',
          'owner_email',
          'tests',
          'is_simulated',
          'recommendation_is_exact_match',
          'matched_parameter_count',
        ]) {
          expect(body.containsKey(key), isFalse, reason: key);
        }
        return _saved(request);
      });
      service.start(user);
      await service.syncNow();
      expect(posts, 1);
      expect((await FieldDataStore.loadTests()).single.syncedAt, isNotNull);
    },
  );

  test('already synced 200 confirms a retry', () async {
    await FieldDataStore.saveTest(_record('retry'), ownerEmail: user.email);
    final service = serviceFor(
      (request) async => request.method == 'GET'
          ? _points([])
          : _saved(request, message: 'Soil reading already synced.'),
    );
    service.start(user);
    await service.syncNow();
    expect(service.status.pendingCount, 0);
  });

  for (final response in [
    http.Response('not JSON', 200),
    http.Response('{"message":"Soil reading synced."}', 200),
    http.Response('{"reading":{"id":"reading","point_id":"wrong"}}', 200),
    http.Response('{"message":"Unavailable"}', 503),
    http.Response('x' * 65537, 200),
    http.Response('{}', 302),
  ]) {
    test('unconfirmed status ${response.statusCode} stays pending', () async {
      await FieldDataStore.saveTest(_record('pending'), ownerEmail: user.email);
      final service = serviceFor((_) async => response);
      service.start(user);
      await service.syncNow();
      expect(service.status.pendingCount, 1);
      expect((await FieldDataStore.loadTests()).single.syncedAt, isNull);
    });
  }

  for (final code in [403, 422]) {
    test('$code flags the record and still uploads healthy points', () async {
      await FieldDataStore.saveTest(_record('bad'), ownerEmail: user.email);
      await FieldDataStore.saveTest(
        _record('good', pointId: pointB),
        ownerEmail: user.email,
      );
      var rejectedAttempts = 0;
      final service = serviceFor((request) async {
        if (request.method == 'GET') return _points([]);
        if (request.url.path.contains(pointA)) {
          rejectedAttempts++;
          return http.Response(
            '{"message":"This point has already been recorded."}',
            code,
          );
        }
        return _saved(request);
      });
      service.start(user);
      await service.syncNow();
      await service.syncNow();
      expect(rejectedAttempts, 1);
      expect(service.status.authenticationRequired, isFalse);
      expect(service.status.reviewCount, 1);
      expect(service.status.pendingCount, 0);
      final records = await FieldDataStore.loadTests();
      expect(
        records.singleWhere((r) => r.id == 'bad').syncError,
        contains('already'),
      );
      expect(records.singleWhere((r) => r.id == 'good').syncedAt, isNotNull);
    });
  }

  test(
    '401 invalidates once and stops retries without losing queue or coordinates',
    () async {
      await FieldDataStore.saveTest(_record('pending'), ownerEmail: user.email);
      await FieldDataStore.saveAreas([_area(pointA)], ownerEmail: user.email);
      var invalidated = 0;
      var requests = 0;
      final service = serviceFor(
        (_) async {
          requests++;
          return http.Response('{}', 401);
        },
        onUnauthorized: (_) async {
          invalidated++;
        },
      );
      service.start(user);
      await service.syncNow();
      await service.syncNow();
      expect(invalidated, 1);
      expect(requests, 1);
      expect(service.status.authenticationRequired, isTrue);
      expect(service.status.pendingCount, 1);
      expect(await FieldDataStore.loadTests(), hasLength(1));
      // The saved point is hidden from pending navigation, but remains cached.
      expect(await FieldDataStore.loadAreas(ownerEmail: user.email), isEmpty);
    },
  );

  test(
    'downloads sorted points, preserves exact IDs and isolates accounts',
    () async {
      final service = serviceFor((request) async {
        expect(request.url.path, '/api/mobile/assigned-points');
        return _points([_point(pointB, 2), _point(pointA, 1)]);
      });
      service.start(user);
      await service.syncNow();
      final areas = await FieldDataStore.loadAreas(ownerEmail: user.email);
      expect(areas.map((a) => a.pointId), [pointA, pointB]);
      expect(areas.first.latitude, 11.2345);
      expect(areas.first.name, contains('North Plot'));
      expect(
        await FieldDataStore.loadAreas(ownerEmail: 'other@example.com'),
        isEmpty,
      );
      expect(
        await FieldDataStore.loadAreas(ownerEmail: user.email),
        hasLength(2),
      );
    },
  );

  test(
    'failed refresh retains cache; successful empty removes old assignments',
    () async {
      await FieldDataStore.saveAreas([_area(pointA)], ownerEmail: user.email);
      var online = false;
      final service = serviceFor((_) async {
        if (!online) throw http.ClientException('offline');
        return _points([]);
      });
      service.start(user);
      await service.syncNow();
      expect(service.status.assignmentsError, isNotNull);
      expect(
        await FieldDataStore.loadAreas(ownerEmail: user.email),
        hasLength(1),
      );
      online = true;
      await service.syncNow();
      expect(service.status.assignmentsError, isNull);
      expect(await FieldDataStore.loadAreas(ownerEmail: user.email), isEmpty);
    },
  );

  test('malformed assignment response cannot erase a valid cache', () async {
    await FieldDataStore.saveAreas([_area(pointA)], ownerEmail: user.email);
    final service = serviceFor(
      (_) async => _points([
        _point(pointB, 1),
        {..._point(pointA, 2), 'latitude': 99},
      ]),
    );
    service.start(user);
    await service.syncNow();
    expect(
      (await FieldDataStore.loadAreas(ownerEmail: user.email)).single.pointId,
      pointA,
    );
    expect(service.status.assignmentsError, isNotNull);
  });

  test('unassigned tests stay local and are not uploaded', () async {
    final service = serviceFor((request) async {
      expect(request.method, 'GET');
      return _points([]);
    });
    service.start(user);
    await service.saveTest(_record('local').copyWith(pointId: null));
    await service.syncNow();
    expect(service.status.pendingCount, 0);
    expect((await FieldDataStore.loadTests()).single.syncedAt, isNull);
  });

  test(
    'one local reading per website point prevents conflicting duplicates',
    () async {
      await FieldDataStore.saveTest(_record('first'), ownerEmail: user.email);
      await expectLater(
        () =>
            FieldDataStore.saveTest(_record('second'), ownerEmail: user.email),
        throwsStateError,
      );
      expect(await FieldDataStore.loadTests(), hasLength(1));
    },
  );

  test('account switch ignores delayed assignments', () async {
    final started = Completer<void>();
    final response = Completer<http.Response>();
    var calls = 0;
    final service = serviceFor((_) async {
      calls++;
      if (calls == 1) {
        started.complete();
        return response.future;
      }
      return _points([]);
    });
    service.start(user);
    await started.future;
    service.stop();
    response.complete(_points([_point(pointA, 1)]));
    await service.syncNow();
    expect(await FieldDataStore.loadAreas(ownerEmail: user.email), isEmpty);
  });

  test('save during upload is queued and never overlaps requests', () async {
    final started = Completer<void>();
    final response = Completer<http.Response>();
    var active = 0;
    var maxActive = 0;
    var posts = 0;
    final service = serviceFor((request) async {
      active++;
      if (active > maxActive) maxActive = active;
      try {
        if (request.method == 'GET') return _points([]);
        posts++;
        if (posts == 1) {
          started.complete();
          return await response.future;
        }
        return _saved(request);
      } finally {
        active--;
      }
    });
    await FieldDataStore.saveTest(_record('one'), ownerEmail: user.email);
    service.start(user);
    await started.future;
    await service.saveTest(_record('two', pointId: pointB));
    response.complete(
      http.Response(
        jsonEncode({
          'reading': {'id': 'reading', 'point_id': pointA},
        }),
        200,
      ),
    );
    await service.syncNow();
    expect(posts, 2);
    expect(maxActive, 1);
    expect(service.status.pendingCount, 0);
  });

  test(
    'foreground timer and resume retry after connectivity returns',
    () async {
      var online = false;
      var requests = 0;
      final service = serviceFor((request) async {
        requests++;
        if (!online) throw http.ClientException('offline');
        return request.method == 'GET' ? _points([]) : _saved(request);
      }, retryInterval: const Duration(milliseconds: 15));
      await FieldDataStore.saveTest(_record('resume'), ownerEmail: user.email);
      service.start(user);
      await service.syncNow();
      service.didChangeAppLifecycleState(AppLifecycleState.paused);
      final before = requests;
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(requests, before);
      online = true;
      service.didChangeAppLifecycleState(AppLifecycleState.resumed);
      await service.syncNow();
      expect(service.status.pendingCount, 0);
    },
  );

  test(
    'links a saved simulation without replacing its measurements or retry ID',
    () async {
      await FieldDataStore.saveAreas([_area(pointA)], ownerEmail: user.email);
      await FieldDataStore.saveTest(
        _record('old-simulation').copyWith(pointId: null),
        ownerEmail: user.email,
      );
      final original = (await FieldDataStore.loadTests()).single;
      var online = false;
      final uploads = <Map>[];
      final service = serviceFor((request) async {
        if (!online) throw http.ClientException('offline');
        if (request.method == 'GET') return _points([]);
        uploads.add(jsonDecode(request.body) as Map);
        return _saved(request);
      });
      service.start(user);
      await service.syncNow();
      expect(service.status.pendingCount, 0);
      await FieldDataStore.linkTestToPoint(
        ownerEmail: user.email,
        recordId: original.id,
        pointId: pointA,
      );
      await service.syncNow();
      expect(service.status.pendingCount, 1);
      final linked = (await FieldDataStore.loadTests()).single;
      expect(linked.toJson(), {...original.toJson(), 'point_id': pointA});
      online = true;
      await service.syncNow();
      expect(uploads.single, linked.toMobileJson());
      expect(uploads.single['sync_id'], original.syncId);
      expect(service.status.pendingCount, 0);
      expect((await FieldDataStore.loadTests()).single.syncedAt, isNotNull);
    },
  );

  test('downloads decimal strings and a large assignment list', () async {
    final points = List.generate(
      300,
      (i) => {
        ..._point(
          '${i.toRadixString(16).padLeft(8, '0')}-1111-4111-8111-111111111111',
          i + 1,
        ),
        'latitude': '6.412953',
        'longitude': '125.607905',
        'priority_rank': '${i + 1}',
        'aoi_name': 'Plot ${'a' * 200}',
      },
    );
    expect(
      utf8.encode(jsonEncode({'points': points})).length,
      greaterThan(64 * 1024),
    );
    final service = serviceFor((_) async => _points(points));
    service.start(user);
    await service.syncNow();
    expect(service.status.assignmentsError, isNull);
    final areas = await FieldDataStore.loadAreas(ownerEmail: user.email);
    expect(areas, hasLength(300));
    expect(areas.first.latitude, 6.412953);
    expect(areas.last.priorityRank, 300);
  });

  for (final status in [302, 403, 404, 502]) {
    test('point refresh reports HTTP $status even for HTML errors', () async {
      await FieldDataStore.saveAreas([_area(pointA)], ownerEmail: user.email);
      final service = serviceFor(
        (_) async => http.Response('<html>Server unavailable</html>', status),
      );
      service.start(user);
      await service.syncNow();
      expect(service.status.assignmentsError, contains('HTTP $status'));
      expect(
        (await FieldDataStore.loadAreas(ownerEmail: user.email)).single.pointId,
        pointA,
      );
    });
  }

  test(
    'DNS failures show a useful connection message without raw error details',
    () async {
      final service = serviceFor(
        (_) async =>
            throw http.ClientException('Failed host lookup: private-detail'),
      );
      service.start(user);
      await service.syncNow();
      expect(service.status.assignmentsError, contains('Try mobile data'));
      expect(
        service.status.assignmentsError,
        isNot(contains('private-detail')),
      );
    },
  );

  test('genus-only recommendation is omitted without inventing a species', () {
    final json = _record('species').toJson()
      ..['recommended_species'] = 'Sonneratia sp.';
    final record = SoilTestRecord.fromJson(json);
    expect(record.toMobileJson().containsKey('species'), isFalse);
    expect(record.recommendedSpecies, 'Sonneratia sp.');
  });
}

Map<String, dynamic> _point(String id, int priority) => {
  'id': id,
  'latitude': 11.2345,
  'longitude': 124.5678,
  'priority_rank': priority,
  'project_name': 'Coastal Trial',
  'aoi_name': 'North Plot',
};
SamplingArea _area(String id) => SamplingArea.fromAssignedPoint(_point(id, 1));
http.Response _points(List<Map<String, dynamic>> points) =>
    http.Response(jsonEncode({'points': points}), 200);
http.Response _saved(
  http.Request request, {
  String message = 'Soil reading synced.',
}) => http.Response(
  jsonEncode({
    'message': message,
    'reading': {'id': 'reading-id', 'point_id': request.url.pathSegments[3]},
  }),
  200,
);
SoilTestRecord _record(String id, {String pointId = pointA}) => SoilTestRecord(
  id: id,
  areaId: pointId,
  areaName: 'Sampling point',
  pointId: pointId,
  recordedAt: DateTime.utc(2026, 1, 1),
  salinity: 32,
  ph: 7.8,
  soilType: 'Clay loam',
  moisture: 95,
  nitrogen: 1450,
  phosphorus: 14.5,
  potassium: 290,
  recommendedSpecies: 'Rhizophora mucronata',
);
