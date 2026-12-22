import 'package:flutter_test/flutter_test.dart';
import 'package:projectm/core/app_config.dart';

void main() {
  test('an empty endpoint leaves synchronization disabled', () {
    expect(AppConfig.parseEndpoint('', 'SOIL_SYNC_ENDPOINT'), isNull);
    expect(AppConfig.parseEndpoint('   ', 'SOIL_SYNC_ENDPOINT'), isNull);
  });

  test('HTTP and HTTPS endpoints can be configured', () {
    for (final endpoint in [
      'https://example.com/api/sync',
      'http://localhost:8080/api/sync',
    ]) {
      expect(
        AppConfig.parseEndpoint(endpoint, 'SOIL_SYNC_ENDPOINT'),
        Uri.parse(endpoint),
      );
    }
  });

  test('invalid URLs and embedded credentials are rejected', () {
    for (final endpoint in [
      'example.com/sync',
      'ftp://example.com/sync',
      'https:///sync',
      'https://token@example.com/sync',
      'https://example.com/sync#fragment',
    ]) {
      expect(
        () => AppConfig.parseEndpoint(endpoint, 'SOIL_SYNC_ENDPOINT'),
        throwsFormatException,
        reason: endpoint,
      );
    }
  });
}
