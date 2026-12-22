class SamplingArea {
  const SamplingArea({
    required this.id,
    required this.name,
    required this.latitude,
    required this.longitude,
  });

  factory SamplingArea.fromJson(Map<String, dynamic> json) {
    final latitude = (json['latitude'] as num?)?.toDouble();
    final longitude = (json['longitude'] as num?)?.toDouble();
    final id = json['id']?.toString().trim() ?? '';
    final name = json['name']?.toString().trim() ?? '';

    if (id.isEmpty || name.isEmpty || latitude == null || longitude == null) {
      throw const FormatException('Sampling area is incomplete.');
    }
    if (latitude < -90 || latitude > 90 || longitude < -180 || longitude > 180) {
      throw const FormatException('Sampling area coordinates are invalid.');
    }

    return SamplingArea(
      id: id,
      name: name,
      latitude: latitude,
      longitude: longitude,
    );
  }

  final String id;
  final String name;
  final double latitude;
  final double longitude;

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'latitude': latitude,
    'longitude': longitude,
  };
}
