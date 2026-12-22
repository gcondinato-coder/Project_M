class AppConfig {
  const AppConfig._();

  // Leave LOGIN_ENDPOINT unset to run the app entirely offline.  A backend can
  // be enabled later without changing source code, for example:
  // flutter run --dart-define=LOGIN_ENDPOINT=https://example.com/login.php
  static const _configuredLoginEndpoint = String.fromEnvironment(
    'LOGIN_ENDPOINT',
    defaultValue: '',
  );

  static Uri? get loginUri {
    if (_configuredLoginEndpoint.isEmpty) return null;

    final uri = Uri.tryParse(_configuredLoginEndpoint);

    if (uri == null ||
        (uri.scheme != 'https' && uri.scheme != 'http') ||
        uri.host.isEmpty) {
      throw const FormatException(
        'LOGIN_ENDPOINT must be a valid HTTP or HTTPS URL.',
      );
    }

    return uri;
  }
}
