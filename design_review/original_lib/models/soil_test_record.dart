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

  Map<String, dynamic> toJson() => {
    'id': id,
    'area_id': areaId,
    'area_name': areaName,
    'recorded_at': recordedAt.toIso8601String(),
    'salinity': salinity,
    'ph': ph,
    'soil_type': soilType,
    'moisture': moisture,
    'nitrogen': nitrogen,
    'phosphorus': phosphorus,
    'potassium': potassium,
    'recommended_species': recommendedSpecies,
  };
}
