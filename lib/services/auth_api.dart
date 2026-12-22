import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import '../core/app_config.dart';
import '../core/input_validators.dart';
import '../models/user_profile.dart';

class AuthApi {
  AuthApi({http.Client? client, Uri? loginUri, bool offline = false})
    : _client = client ?? http.Client(),
      _loginUri = offline ? null : loginUri ?? AppConfig.loginUri;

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
              'ngrok-skip-browser-warning': '1',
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

      if (response.statusCode == 200 &&
          (decoded['token'] != null || decoded['success'] == true)) {
        final userValue = decoded['user'];
        if (userValue is! Map) {
          throw const FormatException('Missing user profile.');
        }
        final user = UserProfile.fromJson(Map<String, dynamic>.from(userValue));
        if (user.accountStatus.toLowerCase() != 'active') {
          return const LoginResult.failure(
            'This account is not available. Contact an administrator.',
          );
        }
        final tokenValue = decoded['token'] ?? decoded['access_token'];
        if (tokenValue != null &&
            (tokenValue is! String ||
                tokenValue.trim().isEmpty ||
                tokenValue.length > 4096 ||
                tokenValue.contains(RegExp(r'[\r\n]')))) {
          throw const FormatException('Invalid sync credentials.');
        }
        return LoginResult.success(user, accessToken: tokenValue as String?);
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

  /// Local sign-out always works even when the development server is offline.
  Future<void> logout(String token) async {
    final login = _loginUri;
    if (login == null) return;
    final uri = login.replace(
      path: login.path.replaceFirst(RegExp(r'/login$'), '/logout'),
    );
    try {
      await _client
          .post(
            uri,
            headers: {
              'Accept': 'application/json',
              'Content-Type': 'application/json',
              'Authorization': 'Bearer $token',
              'ngrok-skip-browser-warning': '1',
            },
          )
          .timeout(const Duration(seconds: 5));
    } on Object {
      // Clearing local credentials must not depend on an internet connection.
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
  const LoginResult.success(this.user, {this.accessToken}) : message = null;
  const LoginResult.failure(this.message) : user = null, accessToken = null;

  final UserProfile? user;
  final String? message;
  final String? accessToken;

  bool get isSuccess => user != null;
}
