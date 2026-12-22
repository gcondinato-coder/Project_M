class AppConfig {
  const AppConfig._();

  // Use an empty MOBILE_API_BASE_URL only for an offline demo build.
  static const mobileApiBaseUrl = String.fromEnvironment(
    'MOBILE_API_BASE_URL',
    defaultValue: 'https://motor-dry-etching.ngrok-free.dev/api/mobile',
  );

  static Uri? get mobileApiUri =>
      parseEndpoint(mobileApiBaseUrl, 'MOBILE_API_BASE_URL');

  static Uri? get soilSyncUri => mobileApiUri;
  static Uri? get loginUri => mobileEndpoint('login');
  static Uri? get assignedPointsUri => mobileEndpoint('assigned-points');
  static Uri? get logoutUri => mobileEndpoint('logout');

  static Uri? mobileEndpoint(String path) {
    final base = mobileApiUri;
    if (base == null) return null;
    return base.replace(
      path: '${base.path.replaceFirst(RegExp(r'/+$'), '')}/$path',
    );
  }

  static Uri? parseEndpoint(String value, String name) {
    if (value.trim().isEmpty) return null;
    final uri = Uri.tryParse(value.trim());

    if (uri == null ||
        (uri.scheme != 'https' && uri.scheme != 'http') ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty ||
        uri.hasFragment) {
      throw FormatException(
        '$name must be a valid HTTP or HTTPS URL without credentials or a fragment.',
      );
    }

    return uri;
  }
}
