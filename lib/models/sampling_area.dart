class SamplingArea {
  const SamplingArea({
    required this.id,
    required this.name,
    required this.latitude,
    required this.longitude,
    this.pointId,
    this.priorityRank,
    this.projectName,
    this.aoiName,
  });

  factory SamplingArea.fromJson(Map<String, dynamic> json) {
    final latitude = _coordinate(json['latitude']);
    final longitude = _coordinate(json['longitude']);
    final id = json['id']?.toString().trim() ?? '';
    final name = json['name']?.toString().trim() ?? '';

    if (id.isEmpty || name.isEmpty || latitude == null || longitude == null) {
      throw const FormatException('Sampling area is incomplete.');
    }
    if (!latitude.isFinite ||
        !longitude.isFinite ||
        latitude < -90 ||
        latitude > 90 ||
        longitude < -180 ||
        longitude > 180) {
      throw const FormatException('Sampling area coordinates are invalid.');
    }

    return SamplingArea(
      id: id,
      name: name,
      latitude: latitude,
      longitude: longitude,
      pointId: json['point_id'] as String?,
      priorityRank: _priority(json['priority_rank']),
      projectName: json['project_name'] as String?,
      aoiName: json['aoi_name'] as String?,
    );
  }

  final String id;
  final String name;
  final double latitude;
  final double longitude;
  final String? pointId;
  final int? priorityRank;
  final String? projectName;
  final String? aoiName;

  factory SamplingArea.fromAssignedPoint(Map<String, dynamic> json) {
    final pointId = json['id'];
    if (pointId is! String ||
        !RegExp(
          r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$',
        ).hasMatch(pointId)) {
      throw const FormatException('Invalid assigned point ID.');
    }
    final rank = _priority(json['priority_rank']);
    if (rank == null || rank < 1) {
      throw const FormatException('Invalid point priority.');
    }
    return SamplingArea.fromJson({
      ...json,
      'priority_rank': rank,
      'name': 'Sampling_P$rank',
      'point_id': pointId,
    });
  }

  // Decimal database columns can be serialized as JSON strings by the server.
  static double? _coordinate(Object? value) {
    if (value is num) return value.toDouble();
    if (value is String) return double.tryParse(value.trim());
    return null;
  }

  static int? _priority(Object? value) {
    if (value is int) return value;
    if (value is String) return int.tryParse(value.trim());
    return null;
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'latitude': latitude,
    'longitude': longitude,
    if (pointId != null) 'point_id': pointId,
    if (priorityRank != null) 'priority_rank': priorityRank,
    if (projectName != null) 'project_name': projectName,
    if (aoiName != null) 'aoi_name': aoiName,
  };
}
