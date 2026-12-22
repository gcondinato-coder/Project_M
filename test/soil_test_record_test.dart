import 'package:flutter_test/flutter_test.dart';
import 'package:projectm/models/soil_test_record.dart';

void main() {
  test('persisted timestamps retain absolute instants using UTC', () {
    final recordedAt = DateTime(2026, 10, 13, 17, 24, 45, 123, 456);
    final syncedAt = DateTime(2026, 10, 14, 9, 12, 34, 567, 890);
    final original = _record(
      recordedAt: recordedAt,
    ).copyWith(syncedAt: syncedAt);
    final json = original.toJson();

    expect(json['recorded_at'], endsWith('Z'));
    expect(json['synced_at'], endsWith('Z'));
    final restored = SoilTestRecord.fromJson(json);
    expect(restored.recordedAt.isUtc, isTrue);
    expect(restored.syncedAt!.isUtc, isTrue);
    expect(
      restored.recordedAt.microsecondsSinceEpoch,
      recordedAt.microsecondsSinceEpoch,
    );
    expect(
      restored.syncedAt!.microsecondsSinceEpoch,
      syncedAt.microsecondsSinceEpoch,
    );
    expect(restored.toJson(), json);
  });

  test(
    'legacy local timestamps still load and are normalized on next write',
    () {
      final legacyDate = DateTime(2026, 10, 13, 17, 24, 45);
      final json = _record().toJson()
        ..['recorded_at'] = legacyDate.toIso8601String();
      final restored = SoilTestRecord.fromJson(json);

      expect(restored.recordedAt.isUtc, isFalse);
      expect(restored.recordedAt.isAtSameMomentAs(legacyDate), isTrue);
      expect(
        restored.toJson()['recorded_at'],
        legacyDate.toUtc().toIso8601String(),
      );
    },
  );

  test(
    'legacy metadata is discarded while readings and sync identity survive',
    () {
      final original = _record().copyWith(
        ownerEmail: 'worker@example.com',
        syncId: 'phone:test',
        syncedAt: DateTime.utc(2026, 10, 14),
      );
      final legacy = original.toJson()
        ..['is_simulated'] = true
        ..['recommendation_is_exact_match'] = true
        ..['matched_parameter_count'] = 6;

      final restored = SoilTestRecord.fromJson(legacy);
      expect(restored.toJson(), original.toJson());
      expect(restored.syncValidationError, isNull);
    },
  );

  test(
    'sync validation accepts numeric boundaries and unavailable optional data',
    () {
      expect(
        _record(
          salinity: 0,
          ph: 0,
          moisture: 0,
          nitrogen: 0,
          phosphorus: 0,
          potassium: 0,
        ).syncValidationError,
        isNull,
      );
      expect(
        _record(
          salinity: 1000,
          ph: 14,
          moisture: 100,
          nitrogen: 1000000,
          phosphorus: 1000000,
          potassium: 1000000,
        ).syncValidationError,
        isNull,
      );
      expect(
        _record(ph: null, soilType: null, species: null).syncValidationError,
        isNull,
      );
      expect(_record().syncId, isNull);
      expect(_record().syncValidationError, isNull);
    },
  );

  test('sync validation rejects values outside the server ranges', () {
    for (final record in [
      _record(salinity: -0.1),
      _record(salinity: 1000.1),
      _record(ph: -0.1),
      _record(ph: 14.1),
      _record(moisture: -0.1),
      _record(moisture: 100.1),
      _record(nitrogen: -0.1),
      _record(nitrogen: 1000000.1),
      _record(phosphorus: -0.1),
      _record(phosphorus: 1000000.1),
      _record(potassium: -0.1),
      _record(potassium: 1000000.1),
    ]) {
      expect(record.syncValidationError, isNotNull);
    }
  });

  test('sync validation rejects all nonfinite readings', () {
    for (final value in [
      double.nan,
      double.infinity,
      double.negativeInfinity,
    ]) {
      for (final record in [
        _record(salinity: value),
        _record(ph: value),
        _record(moisture: value),
        _record(nitrogen: value),
        _record(phosphorus: value),
        _record(potassium: value),
      ]) {
        expect(record.syncValidationError, contains('finite numeric reading'));
      }
    }
  });

  test(
    'sync validation uses server text byte limits and rejects control characters',
    () {
      expect(_record(id: '').syncValidationError, isNotNull);
      expect(_record(areaId: ' ').syncValidationError, isNotNull);
      expect(_record(areaName: 'invalid\nname').syncValidationError, isNotNull);
      expect(_record(soilType: '').syncValidationError, isNotNull);
      expect(_record(species: '').syncValidationError, isNotNull);
      expect(
        _record(areaName: List.filled(66, '界').join()).syncValidationError,
        isNull,
      );
      expect(
        _record(areaName: List.filled(67, '界').join()).syncValidationError,
        isNotNull,
      );
      expect(
        _record(id: List.filled(129, 'a').join()).syncValidationError,
        isNotNull,
      );
      expect(
        _record(soilType: List.filled(101, 'a').join()).syncValidationError,
        isNotNull,
      );
      expect(
        _record(species: List.filled(201, 'a').join()).syncValidationError,
        isNotNull,
      );
    },
  );

  test(
    'sync validation accepts assigned IDs and rejects malformed queue metadata',
    () {
      expect(
        _record().copyWith(syncId: 'phone-a:test.001_1').syncValidationError,
        isNull,
      );
      expect(_record().copyWith(syncId: '').syncValidationError, isNotNull);
      expect(
        _record().copyWith(syncId: 'invalid id').syncValidationError,
        isNotNull,
      );
      expect(
        _record()
            .copyWith(syncId: List.filled(129, 'a').join())
            .syncValidationError,
        isNotNull,
      );
      expect(
        _record(recordedAt: DateTime.utc(0)).syncValidationError,
        isNotNull,
      );
      expect(
        _record(recordedAt: DateTime.utc(10000)).syncValidationError,
        isNotNull,
      );
    },
  );
}

SoilTestRecord _record({
  String id = 'test',
  String areaId = 'area',
  String areaName = 'Sampling area',
  DateTime? recordedAt,
  double salinity = 32,
  double? ph = 7.8,
  String? soilType = 'Clay loam',
  double moisture = 95,
  double nitrogen = 1450,
  double phosphorus = 14.5,
  double potassium = 290,
  String? species = 'Rhizophora mucronata',
}) => SoilTestRecord(
  id: id,
  areaId: areaId,
  areaName: areaName,
  recordedAt: recordedAt ?? DateTime.utc(2026, 10, 13),
  salinity: salinity,
  ph: ph,
  soilType: soilType,
  moisture: moisture,
  nitrogen: nitrogen,
  phosphorus: phosphorus,
  potassium: potassium,
  recommendedSpecies: species,
);
