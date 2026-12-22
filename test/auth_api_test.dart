import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:projectm/services/auth_api.dart';

void main() {
  test(
    'mobile login uses UUID profile and token without success flag',
    () async {
      final api = AuthApi(
        loginUri: Uri.parse('https://example.test/api/mobile/login'),
        client: MockClient((request) async {
          expect(request.headers['ngrok-skip-browser-warning'], '1');
          expect(jsonDecode(request.body), {
            'email': 'field@example.com',
            'password': 'password',
          });
          return http.Response(
            jsonEncode({
              'token': '1|server-token',
              'user': {
                'id': 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',
                'name': 'Ana Cruz',
                'email': 'field@example.com',
              },
            }),
            200,
          );
        }),
      );
      final result = await api.login(
        email: 'field@example.com',
        password: 'password',
      );
      expect(result.isSuccess, isTrue);
      expect(result.user!.id, 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa');
      expect(result.user!.displayName, 'Ana Cruz');
      expect(result.accessToken, '1|server-token');
      api.close();
    },
  );

  test('mobile logout revokes current bearer token', () async {
    final api = AuthApi(
      loginUri: Uri.parse('https://example.test/api/mobile/login'),
      client: MockClient((request) async {
        expect(request.url.path, '/api/mobile/logout');
        expect(request.headers['Authorization'], 'Bearer 1|token');
        return http.Response('{}', 200);
      }),
    );
    await api.logout('1|token');
    api.close();
  });

  for (final code in [403, 422]) {
    test('mobile login preserves server rejection message $code', () async {
      final api = AuthApi(
        loginUri: Uri.parse('https://example.test/login'),
        client: MockClient(
          (_) async => http.Response(
            '{"message":"Field researcher access required."}',
            code,
          ),
        ),
      );
      final result = await api.login(
        email: 'field@example.com',
        password: 'password',
      );
      expect(result.isSuccess, isFalse);
      expect(result.message, 'Field researcher access required.');
      api.close();
    });
  }

  for (final token in ['server-issued-token', '', 'bad\r\nheader', 42]) {
    test('validates server-issued sync token $token', () async {
      final api = AuthApi(
        loginUri: Uri.parse('https://example.test/login.php'),
        client: MockClient(
          (_) async => http.Response(
            jsonEncode({
              'success': true,
              'access_token': token,
              'user': {
                'id': 4,
                'role_id': 2,
                'first_name': 'Field',
                'last_name': 'User',
                'email': 'field@example.com',
                'account_status': 'active',
              },
            }),
            200,
          ),
        ),
      );
      final result = await api.login(
        email: 'field@example.com',
        password: 'password',
      );
      expect(result.isSuccess, token == 'server-issued-token');
      expect(result.accessToken, token == 'server-issued-token' ? token : null);
      api.close();
    });
  }

  test('uses a local demo session when no endpoint is configured', () async {
    final api = AuthApi(offline: true);

    final result = await api.login(
      email: 'local@example.com',
      password: 'local password',
    );

    expect(result.isSuccess, isTrue);
    expect(result.user?.email, 'local@example.com');
    expect(result.user?.displayName, 'Local User');
    api.close();
  });

  test('rejects injection-like login input before making a request', () async {
    var requestWasSent = false;
    final api = AuthApi(
      loginUri: Uri.parse('https://example.test/login.php'),
      client: MockClient((_) async {
        requestWasSent = true;
        return http.Response('{}', 500);
      }),
    );

    final result = await api.login(
      email: "admin' OR 1=1 --",
      password: 'password',
    );

    expect(result.isSuccess, isFalse);
    expect(requestWasSent, isFalse);
    api.close();
  });

  test('parses a valid login response through the typed model', () async {
    final api = AuthApi(
      loginUri: Uri.parse('https://example.test/login.php'),
      client: MockClient((request) async {
        final requestBody = jsonDecode(request.body) as Map<String, dynamic>;
        expect(requestBody['email'], 'field@example.com');
        expect(request.headers['Content-Type'], 'application/json');

        return http.Response(
          jsonEncode({
            'success': true,
            'user': {
              'id': 4,
              'role_id': 2,
              'first_name': 'Field',
              'last_name': 'User',
              'email': 'field@example.com',
              'account_status': 'active',
            },
          }),
          200,
          headers: const {'content-type': 'application/json'},
        );
      }),
    );

    final result = await api.login(
      email: 'field@example.com',
      password: 'valid password',
    );

    expect(result.isSuccess, isTrue);
    expect(result.user?.displayName, 'Field User');
    api.close();
  });

  test(
    'rejects inactive profiles even when the server reports success',
    () async {
      for (final status in ['inactive', 'disabled', 'suspended']) {
        final api = AuthApi(
          loginUri: Uri.parse('https://example.test/login.php'),
          client: MockClient((_) async {
            return http.Response(
              jsonEncode({
                'success': true,
                'user': {
                  'id': 4,
                  'role_id': 2,
                  'first_name': 'Field',
                  'last_name': 'User',
                  'email': 'field@example.com',
                  'account_status': status,
                },
              }),
              200,
            );
          }),
        );
        try {
          final result = await api.login(
            email: 'field@example.com',
            password: 'valid password',
          );
          expect(result.isSuccess, isFalse, reason: status);
          expect(result.user, isNull);
          expect(
            result.message,
            'This account is not available. Contact an administrator.',
          );
        } finally {
          api.close();
        }
      }
    },
  );
}
