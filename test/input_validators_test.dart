import 'package:flutter_test/flutter_test.dart';
import 'package:projectm/core/input_validators.dart';

void main() {
  group('InputValidators', () {
    test('accepts a normal email address', () {
      expect(InputValidators.email('field.user@example.com'), isNull);
    });

    test('rejects malformed and SQL-like email input', () {
      expect(InputValidators.email("admin' OR 1=1 --"), isNotNull);
      expect(InputValidators.email('missing-domain'), isNotNull);
    });

    test('rejects empty and oversized passwords', () {
      expect(InputValidators.password(''), isNotNull);
      expect(InputValidators.password('a' * 129), isNotNull);
      expect(InputValidators.password('valid password'), isNull);
    });
  });
}
