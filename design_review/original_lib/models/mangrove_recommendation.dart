import '../app_assets.dart';

class MangroveRecommendation {
  const MangroveRecommendation({
    required this.species,
    required this.imagePath,
    required this.soilTypes,
    required this.soilTypeLabel,
    required this.salinity,
    required this.ph,
    required this.moisture,
    required this.nitrogen,
    required this.phosphorus,
    required this.potassium,
  });

  static const all = [
    MangroveRecommendation(
      species: 'Rhizophora mucronata',
      imagePath: AppAssets.rhizophoraMucronata,
      soilTypes: {'sandy clay', 'clay loam'},
      soilTypeLabel: 'Sandy clay or clay loam',
      salinity: ParameterRange(15, 35),
      ph: ParameterRange(6, 8),
      moisture: ParameterRange(70, 100),
      nitrogen: ParameterRange(800, 1500),
      phosphorus: ParameterRange(8, 15),
      potassium: ParameterRange(150, 300),
    ),
    MangroveRecommendation(
      species: 'Rhizophora apiculata',
      imagePath: AppAssets.rhizophoraApiculata,
      soilTypes: {'sandy clay', 'clay loam'},
      soilTypeLabel: 'Sandy clay or clay loam',
      salinity: ParameterRange(10, 30),
      ph: ParameterRange(5.5, 7.5),
      moisture: ParameterRange(60, 90),
      nitrogen: ParameterRange(700, 1400),
      phosphorus: ParameterRange(7, 14),
      potassium: ParameterRange(140, 280),
    ),
    MangroveRecommendation(
      species: 'Sonneratia sp.',
      imagePath: AppAssets.sonneratia,
      soilTypes: {'sandy clay'},
      soilTypeLabel: 'Sandy clay',
      salinity: ParameterRange(5, 25),
      ph: ParameterRange(6.5, 8.5),
      moisture: ParameterRange(50, 80),
      nitrogen: ParameterRange(500, 1200),
      phosphorus: ParameterRange(5, 12),
      potassium: ParameterRange(120, 240),
    ),
    MangroveRecommendation(
      species: 'Avicennia sp.',
      imagePath: AppAssets.avicennia,
      soilTypes: {'clay loam'},
      soilTypeLabel: 'Clay loam',
      salinity: ParameterRange(0, 35),
      ph: ParameterRange(6, 8.5),
      moisture: ParameterRange(30, 70),
      nitrogen: ParameterRange(400, 1000),
      phosphorus: ParameterRange(4, 10),
      potassium: ParameterRange(100, 200),
    ),
  ];

  final String species;
  final String imagePath;
  final Set<String> soilTypes;
  final String soilTypeLabel;
  final ParameterRange salinity;
  final ParameterRange ph;
  final ParameterRange moisture;
  final ParameterRange nitrogen;
  final ParameterRange phosphorus;
  final ParameterRange potassium;

  static MangroveRecommendation? findBest({
    required double salinity,
    required double ph,
    required String soilType,
    required double moisture,
    required double nitrogen,
    required double phosphorus,
    required double potassium,
  }) {
    final matches = all.where(
      (candidate) =>
          candidate.soilTypes.contains(soilType.toLowerCase()) &&
          candidate.matchesParameters(
            salinity: salinity,
            ph: ph,
            moisture: moisture,
            nitrogen: nitrogen,
            phosphorus: phosphorus,
            potassium: potassium,
          ),
    );

    return _bestMatch(
      matches,
      salinity: salinity,
      ph: ph,
      moisture: moisture,
      nitrogen: nitrogen,
      phosphorus: phosphorus,
      potassium: potassium,
    );
  }

  /// Finds the closest species using the six sensor parameters alone.
  /// The returned recommendation also supplies the soil-type wording from the
  /// reference table, so hardware results do not need manual soil-type input.
  static MangroveRecommendation? findBestForParameters({
    required double salinity,
    required double ph,
    required double moisture,
    required double nitrogen,
    required double phosphorus,
    required double potassium,
  }) {
    return findBestMatchForParameters(
      salinity: salinity,
      ph: ph,
      moisture: moisture,
      nitrogen: nitrogen,
      phosphorus: phosphorus,
      potassium: potassium,
    ).recommendation;
  }

  /// Ranks every table row and returns the best suggestion for hardware data.
  /// An exact match means all six measured values are inside that species'
  /// reference ranges. Otherwise the closest row is still returned, but is
  /// clearly marked as a closest recommendation in the UI.
  static MangroveMatch findBestMatchForParameters({
    required double salinity,
    required double ph,
    required double moisture,
    required double nitrogen,
    required double phosphorus,
    required double potassium,
  }) {
    final ranked =
        all
            .map(
              (candidate) => _MangroveCandidateScore(
                recommendation: candidate,
                matchedParameterCount: candidate.matchedParameterCount(
                  salinity: salinity,
                  ph: ph,
                  moisture: moisture,
                  nitrogen: nitrogen,
                  phosphorus: phosphorus,
                  potassium: potassium,
                ),
                outsideRangeScore: candidate.outsideRangeScore(
                  salinity: salinity,
                  ph: ph,
                  moisture: moisture,
                  nitrogen: nitrogen,
                  phosphorus: phosphorus,
                  potassium: potassium,
                ),
                midpointScore: candidate._fitScore(
                  salinity: salinity,
                  ph: ph,
                  moisture: moisture,
                  nitrogen: nitrogen,
                  phosphorus: phosphorus,
                  potassium: potassium,
                ),
              ),
            )
            .toList()
          ..sort((first, second) {
            final countComparison = second.matchedParameterCount.compareTo(
              first.matchedParameterCount,
            );
            if (countComparison != 0) return countComparison;

            final outsideComparison = first.outsideRangeScore.compareTo(
              second.outsideRangeScore,
            );
            if (outsideComparison != 0) return outsideComparison;

            return first.midpointScore.compareTo(second.midpointScore);
          });

    final best = ranked.first;
    return MangroveMatch(
      recommendation: best.recommendation,
      isExactMatch: best.matchedParameterCount == 6,
      matchedParameterCount: best.matchedParameterCount,
    );
  }

  static MangroveRecommendation? _bestMatch(
    Iterable<MangroveRecommendation> matches, {
    required double salinity,
    required double ph,
    required double moisture,
    required double nitrogen,
    required double phosphorus,
    required double potassium,
  }) {
    if (matches.isEmpty) return null;
    return matches.reduce(
      (best, candidate) =>
          candidate._fitScore(
                salinity: salinity,
                ph: ph,
                moisture: moisture,
                nitrogen: nitrogen,
                phosphorus: phosphorus,
                potassium: potassium,
              ) <
              best._fitScore(
                salinity: salinity,
                ph: ph,
                moisture: moisture,
                nitrogen: nitrogen,
                phosphorus: phosphorus,
                potassium: potassium,
              )
          ? candidate
          : best,
    );
  }

  bool matchesParameters({
    required double salinity,
    required double ph,
    required double moisture,
    required double nitrogen,
    required double phosphorus,
    required double potassium,
  }) =>
      this.salinity.contains(salinity) &&
      this.ph.contains(ph) &&
      this.moisture.contains(moisture) &&
      this.nitrogen.contains(nitrogen) &&
      this.phosphorus.contains(phosphorus) &&
      this.potassium.contains(potassium);

  int matchedParameterCount({
    required double salinity,
    required double ph,
    required double moisture,
    required double nitrogen,
    required double phosphorus,
    required double potassium,
  }) => [
    this.salinity.contains(salinity),
    this.ph.contains(ph),
    this.moisture.contains(moisture),
    this.nitrogen.contains(nitrogen),
    this.phosphorus.contains(phosphorus),
    this.potassium.contains(potassium),
  ].where((matches) => matches).length;

  double outsideRangeScore({
    required double salinity,
    required double ph,
    required double moisture,
    required double nitrogen,
    required double phosphorus,
    required double potassium,
  }) =>
      this.salinity.outsideDistance(salinity) +
      this.ph.outsideDistance(ph) +
      this.moisture.outsideDistance(moisture) +
      this.nitrogen.outsideDistance(nitrogen) +
      this.phosphorus.outsideDistance(phosphorus) +
      this.potassium.outsideDistance(potassium);

  double _fitScore({
    required double salinity,
    required double ph,
    required double moisture,
    required double nitrogen,
    required double phosphorus,
    required double potassium,
  }) =>
      this.salinity.midpointDistance(salinity) +
      this.ph.midpointDistance(ph) +
      this.moisture.midpointDistance(moisture) +
      this.nitrogen.midpointDistance(nitrogen) +
      this.phosphorus.midpointDistance(phosphorus) +
      this.potassium.midpointDistance(potassium);
}

class MangroveMatch {
  const MangroveMatch({
    required this.recommendation,
    required this.isExactMatch,
    required this.matchedParameterCount,
  });

  final MangroveRecommendation recommendation;
  final bool isExactMatch;
  final int matchedParameterCount;
}

class _MangroveCandidateScore {
  const _MangroveCandidateScore({
    required this.recommendation,
    required this.matchedParameterCount,
    required this.outsideRangeScore,
    required this.midpointScore,
  });

  final MangroveRecommendation recommendation;
  final int matchedParameterCount;
  final double outsideRangeScore;
  final double midpointScore;
}

class ParameterRange {
  const ParameterRange(this.minimum, this.maximum);

  final double minimum;
  final double maximum;

  bool contains(double value) => value >= minimum && value <= maximum;

  double outsideDistance(double value) {
    if (contains(value)) return 0;
    final width = maximum - minimum;
    return value < minimum
        ? (minimum - value) / width
        : (value - maximum) / width;
  }

  double midpointDistance(double value) =>
      (value - (minimum + maximum) / 2).abs() / (maximum - minimum);
}
