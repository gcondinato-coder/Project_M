import 'dart:convert';

class SoilTestRecord {
  const SoilTestRecord({
    required this.id,
    required this.areaId,
    required this.areaName,
    required this.recordedAt,
    required this.salinity,
    required this.ph,
    required this.soilType,
    required this.moisture,
    required this.nitrogen,
    required this.phosphorus,
    required this.potassium,
    required this.recommendedSpecies,
    this.ownerEmail,
    this.syncId,
    this.syncedAt,
    this.pointId,
    this.syncError,
    this.readingCount = 20,
  });

  factory SoilTestRecord.fromJson(Map<String, dynamic> json) {
    final recordedAt = DateTime.tryParse(json['recorded_at']?.toString() ?? '');
    final values = [
      json['salinity'],
      json['moisture'],
      json['nitrogen'],
      json['phosphorus'],
      json['potassium'],
    ].map((value) => (value as num?)?.toDouble()).toList();

    if (recordedAt == null || values.any((value) => value == null)) {
      throw const FormatException('Soil test record is incomplete.');
    }

    return SoilTestRecord(
      id: json['id']?.toString() ?? '',
      areaId: json['area_id']?.toString() ?? '',
      areaName: json['area_name']?.toString() ?? '',
      recordedAt: recordedAt,
      salinity: values[0]!,
      ph: (json['ph'] as num?)?.toDouble(),
      soilType: json['soil_type']?.toString(),
      moisture: values[1]!,
      nitrogen: values[2]!,
      phosphorus: values[3]!,
      potassium: values[4]!,
      recommendedSpecies: json['recommended_species']?.toString(),
      ownerEmail: json['owner_email']?.toString(),
      syncId: json['sync_id']?.toString(),
      syncedAt: DateTime.tryParse(json['synced_at']?.toString() ?? ''),
      pointId: json['point_id'] as String?,
      syncError: json['sync_error'] as String?,
      readingCount: json['reading_count'] as int? ?? 20,
    );
  }

  final String id;
  final String areaId;
  final String areaName;
  final DateTime recordedAt;
  final double salinity;
  final double? ph;
  final String? soilType;
  final double moisture;
  final double nitrogen;
  final double phosphorus;
  final double potassium;
  final String? recommendedSpecies;

  /// The account that saved this test. Legacy local tests have no owner.
  final String? ownerEmail;

  /// Stable across retries so the server can accept the same test only once.
  final String? syncId;

  /// Set only after the server confirms that this test was stored.
  final DateTime? syncedAt;
  final String? pointId;
  final String? syncError;
  final int readingCount;

  String? get mobileSyncValidationError {
    final localError = syncValidationError;
    if (localError != null) return localError;
    if (pointId == null ||
        !RegExp(
          r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$',
        ).hasMatch(pointId!)) {
      return 'This reading needs a website sampling point.';
    }
    if (syncId == null || syncId!.length > 100) return 'Invalid upload ID.';
    if (readingCount < 1) return 'At least one reading is required.';
    if (recordedAt.isAfter(DateTime.now())) {
      return 'The reading date is in the future. Check the phone clock.';
    }
    return null;
  }

  Map<String, dynamic> toMobileJson() {
    // Genus-only recommendations cannot identify a species accepted by the API.
    const allowedSpecies = {
      'rhizophora mucronata': 'Rhizophora mucronata',
      'rhizophora apiculata': 'Rhizophora apiculata',
      'avicennia marina': 'Avicennia marina',
      'sonneratia alba': 'Sonneratia alba',
    };
    final species =
        allowedSpecies[recommendedSpecies?.trim().toLowerCase().replaceAll(
          RegExp(r'\s+'),
          ' ',
        )];
    return {
      'salinity_avg': salinity,
      if (ph != null) 'ph_avg': ph,
      'moisture_avg': moisture,
      'nitrogen_avg': nitrogen,
      'phosphorus_avg': phosphorus,
      'potassium_avg': potassium,
      if (soilType != null) 'soil_type': soilType,
      'species': ?species,
      'recorded_at': recordedAt.toUtc().toIso8601String(),
      'reading_count': readingCount,
      'sync_id': syncId,
    };
  }

  /// The API rejects the entire batch if any test violates these limits.
  /// Validate before saving new tests and isolate damaged legacy queue rows.
  /// A missing sync ID is valid before the local store assigns one.
  String? get syncValidationError {
    for (final error in [
      _textError(id, 'Test ID', 128),
      _textError(areaId, 'Sampling area ID', 128),
      _textError(areaName, 'Sampling area name', 200),
      _textError(soilType, 'Soil type', 100, allowNull: true),
      _textError(
        recommendedSpecies,
        'Recommended species',
        200,
        allowNull: true,
      ),
      _readingError(salinity, 'Salinity', 0, 1000),
      _readingError(ph, 'pH', 0, 14, allowNull: true),
      _readingError(moisture, 'Moisture', 0, 100),
      _readingError(nitrogen, 'Nitrogen', 0, 1000000),
      _readingError(phosphorus, 'Phosphorus', 0, 1000000),
      _readingError(potassium, 'Potassium', 0, 1000000),
    ]) {
      if (error != null) return error;
    }
    final uploadId = syncId;
    if (uploadId != null &&
        (uploadId.isEmpty ||
            uploadId.length > 128 ||
            !_syncIdPattern.hasMatch(uploadId))) {
      return 'The upload ID contains unsupported characters or is too long.';
    }
    final utcYear = recordedAt.toUtc().year;
    if (utcYear < 1 || utcYear > 9999) {
      return 'The test date must use a calendar year between 1 and 9999.';
    }
    return null;
  }

  static final _syncIdPattern = RegExp(r'^[A-Za-z0-9._:-]+$');
  static final _textControls = RegExp(r'[\x00-\x1f\x7f]');

  static String? _textError(
    String? value,
    String label,
    int maximumBytes, {
    bool allowNull = false,
  }) {
    if (value == null && allowNull) return null;
    if (value == null ||
        value.trim().isEmpty ||
        _textControls.hasMatch(value)) {
      return '$label must contain valid text.';
    }
    if (utf8.encode(value).length > maximumBytes) {
      return '$label is too long to upload.';
    }
    return null;
  }

  static String? _readingError(
    double? value,
    String label,
    double minimum,
    double maximum, {
    bool allowNull = false,
  }) {
    if (value == null && allowNull) return null;
    if (value == null || !value.isFinite) {
      return '$label must be a finite numeric reading.';
    }
    if (value < minimum || value > maximum) {
      return '$label must be between ${minimum.toInt()} and ${maximum.toInt()}.';
    }
    return null;
  }

  static const _unchanged = Object();

  /// Changes synchronization metadata without changing the field readings.
  /// Passing null explicitly clears a value; omitted values are preserved.
  SoilTestRecord copyWith({
    Object? ownerEmail = _unchanged,
    Object? syncId = _unchanged,
    Object? syncedAt = _unchanged,
    Object? pointId = _unchanged,
    Object? syncError = _unchanged,
  }) => SoilTestRecord(
    id: id,
    areaId: areaId,
    areaName: areaName,
    recordedAt: recordedAt,
    salinity: salinity,
    ph: ph,
    soilType: soilType,
    moisture: moisture,
    nitrogen: nitrogen,
    phosphorus: phosphorus,
    potassium: potassium,
    recommendedSpecies: recommendedSpecies,
    pointId: identical(pointId, _unchanged) ? this.pointId : pointId as String?,
    syncError: identical(syncError, _unchanged)
        ? this.syncError
        : syncError as String?,
    readingCount: readingCount,
    ownerEmail: identical(ownerEmail, _unchanged)
        ? this.ownerEmail
        : ownerEmail as String?,
    syncId: identical(syncId, _unchanged) ? this.syncId : syncId as String?,
    syncedAt: identical(syncedAt, _unchanged)
        ? this.syncedAt
        : syncedAt as DateTime?,
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'area_id': areaId,
    'area_name': areaName,
    'recorded_at': recordedAt.toUtc().toIso8601String(),
    'salinity': salinity,
    'ph': ph,
    'soil_type': soilType,
    'moisture': moisture,
    'nitrogen': nitrogen,
    'phosphorus': phosphorus,
    'potassium': potassium,
    'recommended_species': recommendedSpecies,
    if (ownerEmail != null) 'owner_email': ownerEmail,
    if (syncId != null) 'sync_id': syncId,
    if (syncedAt != null) 'synced_at': syncedAt!.toUtc().toIso8601String(),
    if (pointId != null) 'point_id': pointId,
    if (syncError != null) 'sync_error': syncError,
    'reading_count': readingCount,
  };
}
