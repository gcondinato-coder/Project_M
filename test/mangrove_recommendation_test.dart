import 'package:flutter_test/flutter_test.dart';
import 'package:projectm/models/mangrove_recommendation.dart';

void main() {
  MangroveRecommendation? find({
    required double salinity,
    required double ph,
    required String soilType,
    required double moisture,
    required double nitrogen,
    required double phosphorus,
    required double potassium,
  }) => MangroveRecommendation.findBest(
    salinity: salinity,
    ph: ph,
    soilType: soilType,
    moisture: moisture,
    nitrogen: nitrogen,
    phosphorus: phosphorus,
    potassium: potassium,
  );

  test('recommends Rhizophora mucronata for its matching range', () {
    expect(
      find(
        salinity: 32,
        ph: 7.8,
        soilType: 'sandy clay',
        moisture: 95,
        nitrogen: 1450,
        phosphorus: 14.5,
        potassium: 290,
      )?.species,
      'Rhizophora mucronata',
    );
  });

  test('recommends Rhizophora apiculata for its matching range', () {
    expect(
      find(
        salinity: 28,
        ph: 5.6,
        soilType: 'clay loam',
        moisture: 61,
        nitrogen: 1300,
        phosphorus: 13,
        potassium: 270,
      )?.species,
      'Rhizophora apiculata',
    );
  });

  test('recommends Sonneratia for its matching range', () {
    expect(
      find(
        salinity: 6,
        ph: 8.4,
        soilType: 'sandy clay',
        moisture: 51,
        nitrogen: 550,
        phosphorus: 6,
        potassium: 130,
      )?.species,
      'Sonneratia sp.',
    );
  });

  test('recommends Avicennia for its matching range', () {
    expect(
      find(
        salinity: 1,
        ph: 8.5,
        soilType: 'clay loam',
        moisture: 31,
        nitrogen: 450,
        phosphorus: 5,
        potassium: 110,
      )?.species,
      'Avicennia sp.',
    );
  });

  test('returns no recommendation when a parameter misses every range', () {
    expect(
      find(
        salinity: 40,
        ph: 7,
        soilType: 'clay loam',
        moisture: 60,
        nitrogen: 800,
        phosphorus: 8,
        potassium: 150,
      ),
      isNull,
    );
  });

  test('automatically infers the compatible soil type from final readings', () {
    final match = MangroveRecommendation.findBestMatchForParameters(
      salinity: 32,
      ph: 7.8,
      moisture: 95,
      nitrogen: 1450,
      phosphorus: 14.5,
      potassium: 290,
    );

    expect(match.recommendation.species, 'Rhizophora mucronata');
    expect(match.recommendation.soilTypeLabel, 'Sandy clay or clay loam');
    expect(match.isExactMatch, isTrue);
    expect(match.matchedParameterCount, 6);
  });

  test('marks an out-of-range result as a closest recommendation', () {
    final match = MangroveRecommendation.findBestMatchForParameters(
      salinity: 40,
      ph: 7,
      moisture: 60,
      nitrogen: 800,
      phosphorus: 8,
      potassium: 150,
    );

    expect(match.isExactMatch, isFalse);
    expect(match.matchedParameterCount, 5);
  });
}
