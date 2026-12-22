import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import '../core/app_config.dart';
import '../core/input_validators.dart';
import '../models/user_profile.dart';

class AuthApi {
  AuthApi({http.Client? client, Uri? loginUri})
    : _client = client ?? http.Client(),
      _loginUri = loginUri ?? AppConfig.loginUri;

  static const _requestTimeout = Duration(seconds: 12);
  static const _maximumResponseBytes = 64 * 1024;

  final http.Client _client;
  final Uri? _loginUri;

  Future<LoginResult> login({
    required String email,
    required String password,
  }) async {
    if (InputValidators.email(email) != null ||
        InputValidators.password(password) != null) {
      return const LoginResult.failure('Enter valid login details.');
    }

    // A missing endpoint means this is a local preview. No credentials leave
    // the device, and the entered email is used only to label the demo session.
    if (_loginUri == null) {
      return LoginResult.success(
        UserProfile(
          id: 1,
          roleId: 1,
          firstName: 'Local',
          lastName: 'User',
          email: email.trim().toLowerCase(),
          accountStatus: 'active',
        ),
      );
    }

    try {
      final response = await _client
          .post(
            _loginUri,
            headers: const {
              'Accept': 'application/json',
              'Content-Type': 'application/json',
            },
            body: jsonEncode({'email': email.trim(), 'password': password}),
          )
          .timeout(_requestTimeout);

      if (response.bodyBytes.length > _maximumResponseBytes) {
        return const LoginResult.failure('The server returned too much data.');
      }

      final decodedValue = jsonDecode(utf8.decode(response.bodyBytes));
      if (decodedValue is! Map) {
        throw const FormatException('Expected a JSON object.');
      }
      final decoded = Map<String, dynamic>.from(decodedValue);

      if (response.statusCode == 200 && decoded['success'] == true) {
        final userValue = decoded['user'];
        if (userValue is! Map) {
          throw const FormatException('Missing user profile.');
        }
        return LoginResult.success(
          UserProfile.fromJson(Map<String, dynamic>.from(userValue)),
        );
      }

      return LoginResult.failure(_safeServerMessage(decoded['message']));
    } on TimeoutException {
      return const LoginResult.failure(
        'The login server took too long to respond. Please try again.',
      );
    } on FormatException {
      return const LoginResult.failure(
        'The login server returned invalid data.',
      );
    } on http.ClientException {
      return const LoginResult.failure(
        'Cannot reach the login server. Check your connection and try again.',
      );
    } on Exception {
      return const LoginResult.failure(
        'Unable to sign in right now. Please try again.',
      );
    }
  }

  void close() => _client.close();

  static String _safeServerMessage(Object? value) {
    final message = value?.toString().trim() ?? '';
    if (message.isEmpty || message.length > 160) {
      return 'Login failed. Please try again.';
    }
    return message;
  }
}

class LoginResult {
  const LoginResult.success(this.user) : message = null;
  const LoginResult.failure(this.message) : user = null;

  final UserProfile? user;
  final String? message;

  bool get isSuccess => user != null;
}
