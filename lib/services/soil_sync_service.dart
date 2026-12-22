import 'dart:async';
import 'dart:convert';

import 'package:flutter/widgets.dart';
import 'package:http/http.dart' as http;

import '../core/app_config.dart';
import '../models/sampling_area.dart';
import '../models/soil_test_record.dart';
import '../models/user_profile.dart';
import 'auth_session.dart';
import 'field_data_store.dart';

class SoilSyncStatus {
  const SoilSyncStatus({
    required this.configured,
    this.pendingCount = 0,
    this.isSyncing = false,
    this.authenticationRequired = false,
    this.lastError,
    this.lastSyncedAt,
    this.reviewCount = 0,
    this.assignmentsError,
    this.lastAssignmentsAt,
  });

  final bool configured;
  final int pendingCount;
  final bool isSyncing;
  final bool authenticationRequired;
  final String? lastError;
  final DateTime? lastSyncedAt;
  final int reviewCount;
  final String? assignmentsError;
  final DateTime? lastAssignmentsAt;
}

/// Saves first, then retries uploads while the app is open and in foreground.
/// Only explicit server acknowledgements change a record's local sync state.
class SoilSyncService extends ChangeNotifier with WidgetsBindingObserver {
  SoilSyncService({
    http.Client? client,
    Uri? endpoint,
    Future<String?> Function(UserProfile)? tokenProvider,
    Future<void> Function(UserProfile)? onUnauthorized,
    Duration retryInterval = const Duration(seconds: 30),
    Duration requestTimeout = const Duration(seconds: 15),
    bool observeLifecycle = true,
  }) : _client = client ?? http.Client(),
       _ownsClient = client == null,
       _endpoint = endpoint,
       _tokenProvider = tokenProvider ?? ((_) async => null),
       _onUnauthorized = onUnauthorized ?? ((_) async {}),
       _retryInterval = retryInterval,
       _requestTimeout = requestTimeout,
       _observeLifecycle = observeLifecycle,
       _status = SoilSyncStatus(configured: endpoint != null) {
    if (endpoint != null) {
      AppConfig.parseEndpoint(endpoint.toString(), 'SOIL_SYNC_ENDPOINT');
    }
    if (retryInterval <= Duration.zero || requestTimeout <= Duration.zero) {
      throw ArgumentError('Sync intervals must be positive.');
    }
    if (observeLifecycle) {
      final binding = WidgetsBinding.instance;
      binding.addObserver(this);
      _foreground =
          binding.lifecycleState == null ||
          binding.lifecycleState == AppLifecycleState.resumed;
    }
  }

  static final shared = SoilSyncService(
    endpoint: AppConfig.soilSyncUri,
    tokenProvider: AuthSession.loadSyncToken,
    onUnauthorized: AuthSession.invalidateSyncToken,
  );

  static const _maxBodyBytes = 64 * 1024;
  static const _maxAssignmentsBytes = 2 * 1024 * 1024;

  final http.Client _client;
  final bool _ownsClient;
  final Uri? _endpoint;
  final Future<String?> Function(UserProfile) _tokenProvider;
  final Future<void> Function(UserProfile) _onUnauthorized;
  final Duration _retryInterval;
  final Duration _requestTimeout;
  final bool _observeLifecycle;
  UserProfile? _user;
  int _generation = 0;
  bool _foreground = true;
  bool _queued = false;
  bool _disposed = false;
  bool _authenticationBlocked = false;
  Future<void>? _flight;
  Completer<void>? _activeRequestAbort;
  Timer? _timer;
  // Cancelled by stop(), which also runs from dispose().
  // ignore: cancel_subscriptions
  StreamSubscription<void>? _savedSubscription;
  SoilSyncStatus _status;

  SoilSyncStatus get status => _status;

  void start(UserProfile user) {
    if (_disposed) throw StateError('The sync service has been disposed.');
    _generation++;
    _abortActiveRequest();
    _user = user;
    _authenticationBlocked = false;
    _status = SoilSyncStatus(configured: _endpoint != null);
    notifyListeners();
    _savedSubscription ??= FieldDataStore.testsSaved.listen((_) {
      unawaited(_requestSync());
    });
    _startTimer();
    unawaited(_requestSync());
  }

  void stop() {
    _generation++;
    _abortActiveRequest();
    _user = null;
    _queued = false;
    _timer?.cancel();
    _timer = null;
    final subscription = _savedSubscription;
    _savedSubscription = null;
    if (subscription != null) unawaited(subscription.cancel());
    _status = SoilSyncStatus(configured: _endpoint != null);
    if (!_disposed) notifyListeners();
  }

  Future<void> saveTest(SoilTestRecord record) async {
    final validationError = record.syncValidationError;
    if (validationError != null) throw FormatException(validationError);
    // Capture ownership before storage yields, even if the user signs out.
    final ownerEmail = _user?.email;
    await FieldDataStore.saveTest(record, ownerEmail: ownerEmail);
    unawaited(syncNow());
  }

  Future<void> syncNow() {
    final running = _flight;
    if (running != null) return running;
    return _requestSync();
  }

  Future<void> _requestSync() {
    if (_disposed || _user == null || !_foreground) return Future.value();
    _queued = true;
    final running = _flight;
    if (running != null) return running;

    final completion = Completer<void>();
    _flight = completion.future;
    unawaited(_drain(completion));
    return completion.future;
  }

  Future<void> _drain(Completer<void> completion) async {
    try {
      while (_queued && !_disposed && _foreground && _user != null) {
        _queued = false;
        final generation = _generation;
        final user = _user!;
        try {
          await _syncAccount(user, generation);
        } on Object {
          if (_current(generation)) {
            _publish(
              isSyncing: false,
              lastError: 'Saved on this device. Sync will retry automatically.',
            );
          }
        }
      }
    } finally {
      _flight = null;
      completion.complete();
    }
  }

  Future<void> _syncAccount(UserProfile user, int generation) async {
    final pending = await FieldDataStore.loadPendingTests(
      user.email,
      requirePoint: true,
    );
    if (!_current(generation)) return;
    await _updateCounts(user, generation);
    if (!_current(generation)) return;
    if (_endpoint == null || !_foreground || _authenticationBlocked) return;
    _publish(isSyncing: false, clearError: true, clearAssignmentsError: true);
    final token = await _tokenProvider(user);
    if (!_current(generation) || !_foreground) return;
    if (token == null ||
        token.trim().isEmpty ||
        token.length > 4096 ||
        token.contains(RegExp(r'[\r\n]'))) {
      await _requireAuthentication(user, generation);
      return;
    }
    _publish(isSyncing: true);
    try {
      try {
        for (final record in pending) {
          if (!_current(generation) || !_foreground) return;
          final validationError = record.mobileSyncValidationError;
          if (validationError != null) {
            await FieldDataStore.markTestsForReview(user.email, [
              record.syncId!,
            ], reason: validationError);
            continue;
          }
          try {
            final decoded = await _request(
              'POST',
              _uri('points/${record.pointId}/soil-reading'),
              token,
              body: jsonEncode(record.toMobileJson()),
            );
            if (!_current(generation)) return;
            final reading = decoded['reading'];
            if (reading is! Map ||
                reading['id'] is! String ||
                (reading['id'] as String).isEmpty ||
                reading['point_id'] != record.pointId) {
              throw const FormatException('Missing reading confirmation.');
            }
            final syncedAt = DateTime.now().toUtc();
            await FieldDataStore.markTestsSynced(user.email, [
              record.syncId!,
            ], syncedAt: syncedAt);
            if (!_current(generation)) return;
            _publish(lastSyncedAt: syncedAt);
          } on _SyncRecordRejectedException catch (error) {
            if (!_current(generation)) return;
            await FieldDataStore.markTestsForReview(user.email, [
              record.syncId!,
            ], reason: error.message);
          }
        }
      } on _SyncAuthenticationException {
        rethrow;
      } on Object catch (error) {
        if (_current(generation)) {
          _publish(
            lastError:
                '${_failureReason(error)} Saved readings will retry automatically.',
          );
        }
      }
      if (!_current(generation) || !_foreground) return;
      try {
        final decoded = await _request('GET', _uri('assigned-points'), token);
        if (!_current(generation) || !_foreground) return;
        final points = decoded['points'];
        if (points is! List) {
          throw const FormatException('Missing assigned points.');
        }
        final areas = points.map((point) {
          if (point is! Map) {
            throw const FormatException('Invalid assigned point.');
          }
          return SamplingArea.fromAssignedPoint(
            Map<String, dynamic>.from(point),
          );
        }).toList();
        if (areas.map((area) => area.id).toSet().length != areas.length) {
          throw const FormatException('Duplicate assigned point.');
        }
        areas.sort((a, b) => a.priorityRank!.compareTo(b.priorityRank!));
        await FieldDataStore.saveAreas(areas, ownerEmail: user.email);
        if (!_current(generation)) return;
        _publish(
          lastAssignmentsAt: DateTime.now().toUtc(),
          clearAssignmentsError: true,
        );
      } on _SyncAuthenticationException {
        rethrow;
      } on Object catch (error) {
        if (_current(generation)) {
          _publish(
            assignmentsError:
                'Cannot refresh website points: ${_failureReason(error)} Cached coordinates remain available.',
          );
        }
      }
    } on _SyncAuthenticationException {
      if (_current(generation)) await _requireAuthentication(user, generation);
    } on Object {
      if (_current(generation)) {
        _publish(
          lastError:
              'Cannot reach the server. Saved readings will retry automatically.',
        );
      }
    } finally {
      if (_current(generation)) {
        await _updateCounts(user, generation);
        if (_current(generation)) _publish(isSyncing: false);
      }
    }
  }

  Future<void> _updateCounts(UserProfile user, int generation) async {
    final pending = await FieldDataStore.loadPendingTests(
      user.email,
      requirePoint: true,
    );
    final records = await FieldDataStore.loadTests();
    if (!_current(generation)) return;
    _publish(
      pendingCount: pending.length,
      reviewCount: records
          .where(
            (record) =>
                record.ownerEmail?.trim().toLowerCase() ==
                    user.email.trim().toLowerCase() &&
                record.syncError != null &&
                record.syncedAt == null,
          )
          .length,
    );
  }

  Future<void> _requireAuthentication(UserProfile user, int generation) async {
    if (!_current(generation)) return;
    _authenticationBlocked = true;
    try {
      await _onUnauthorized(user);
    } on Object {
      // The in-memory block still prevents retries if secure storage fails.
    }
    if (_current(generation)) {
      _publish(
        isSyncing: false,
        authenticationRequired: true,
        lastError: 'Sign in again. Your saved readings are kept on this phone.',
      );
    }
  }

  Uri _uri(String path) => _endpoint!.replace(
    path: '${_endpoint.path.replaceFirst(RegExp(r'/+$'), '')}/$path',
  );

  Future<Map<String, dynamic>> _request(
    String method,
    Uri uri,
    String token, {
    String? body,
  }) async {
    final abort = Completer<void>();
    _activeRequestAbort = abort;
    final deadline = Timer(_requestTimeout, () {
      if (!abort.isCompleted) abort.complete();
    });
    try {
      final request =
          http.AbortableRequest(method, uri, abortTrigger: abort.future)
            ..followRedirects = false
            ..headers.addAll({
              'Content-Type': 'application/json',
              'Accept': 'application/json',
              'Authorization': 'Bearer $token',
              'ngrok-skip-browser-warning': '1',
            });
      if (body != null) request.body = body;
      final response = await _client.send(request).timeout(_requestTimeout);
      if (response.statusCode == 401) {
        await response.stream.listen(null).cancel();
        throw const _SyncAuthenticationException();
      }
      final maxBytes = method == 'GET' ? _maxAssignmentsBytes : _maxBodyBytes;
      if ((response.contentLength ?? 0) > maxBytes) {
        await response.stream.listen(null).cancel();
        throw const FormatException('Response is too large.');
      }
      final bytes = await _readResponse(response, maxBytes: maxBytes);
      if (response.statusCode != 200 &&
          !(method == 'POST' &&
              [403, 404, 422].contains(response.statusCode))) {
        throw _SyncConnectionException(_httpFailure(response.statusCode));
      }
      Map decoded;
      try {
        final value = jsonDecode(utf8.decode(bytes));
        if (value is! Map) throw const FormatException();
        decoded = value;
      } on FormatException {
        throw const _SyncConnectionException(
          'The website returned a page instead of API data. Check the mobile API address and ngrok tunnel.',
        );
      }
      if (method == 'POST' &&
          (response.statusCode == 403 ||
              response.statusCode == 422 ||
              response.statusCode == 404)) {
        final message = decoded['message'];
        throw _SyncRecordRejectedException(
          message is String && message.isNotEmpty && message.length <= 2000
              ? message
              : 'The server rejected this reading. Review its assignment and measurements.',
        );
      }
      if (response.statusCode != 200) {
        throw _SyncConnectionException(_httpFailure(response.statusCode));
      }
      return Map<String, dynamic>.from(decoded);
    } finally {
      deadline.cancel();
      if (!abort.isCompleted) abort.complete();
      if (identical(_activeRequestAbort, abort)) _activeRequestAbort = null;
    }
  }

  static String _httpFailure(int status) => switch (status) {
    403 =>
      'The website denied access (HTTP 403). Check your field researcher access.',
    404 =>
      'The mobile API address was not found (HTTP 404). Check the server address.',
    >= 500 =>
      'The website server returned HTTP $status. Check the server and ngrok tunnel.',
    >= 300 && < 400 =>
      'The website redirected the API request (HTTP $status). Check the mobile API address.',
    _ => 'The website returned HTTP $status.',
  };

  static String _failureReason(Object error) {
    if (error is _SyncConnectionException) return error.message;
    if (error is TimeoutException || error is http.RequestAbortedException) {
      return 'The connection timed out. Try mobile data and check that the server is running.';
    }
    if (error is http.ClientException) {
      final message = error.message.toLowerCase();
      if (message.contains('host lookup') ||
          message.contains('resolve') ||
          message.contains('dns')) {
        return 'Cannot find the website address. Try mobile data instead of Wi-Fi.';
      }
      return 'Cannot connect to the website. Try mobile data and check that the server and ngrok are running.';
    }
    if (error is FormatException) {
      // These messages describe our validation, never include the server body.
      return 'The website API data could not be read. ${error.message}';
    }
    return 'Could not finish syncing. Try again or reopen the app.';
  }

  Future<List<int>> _readResponse(
    http.StreamedResponse response, {
    required int maxBytes,
  }) async {
    final bytes = <int>[];
    final completed = Completer<List<int>>();
    late final StreamSubscription<List<int>> subscription;
    final deadline = Timer(_requestTimeout, () {
      if (!completed.isCompleted) {
        completed.completeError(TimeoutException('Sync response timed out.'));
      }
    });
    subscription = response.stream.listen(
      (chunk) {
        if (completed.isCompleted) return;
        if (bytes.length + chunk.length > maxBytes) {
          completed.completeError(
            const FormatException('Sync response is too large.'),
          );
          return;
        }
        bytes.addAll(chunk);
      },
      onError: (Object error, StackTrace stack) {
        if (!completed.isCompleted) completed.completeError(error, stack);
      },
      onDone: () {
        if (!completed.isCompleted) completed.complete(bytes);
      },
      cancelOnError: true,
    );
    try {
      return await completed.future;
    } finally {
      deadline.cancel();
      await subscription.cancel();
    }
  }

  void _abortActiveRequest() {
    final abort = _activeRequestAbort;
    if (abort != null && !abort.isCompleted) abort.complete();
  }

  bool _current(int generation) =>
      !_disposed && _user != null && generation == _generation;

  void _publish({
    int? pendingCount,
    bool? isSyncing,
    bool? authenticationRequired,
    String? lastError,
    bool clearError = false,
    DateTime? lastSyncedAt,
    int? reviewCount,
    String? assignmentsError,
    bool clearAssignmentsError = false,
    DateTime? lastAssignmentsAt,
  }) {
    _status = SoilSyncStatus(
      configured: _endpoint != null,
      pendingCount: pendingCount ?? _status.pendingCount,
      isSyncing: isSyncing ?? _status.isSyncing,
      authenticationRequired:
          authenticationRequired ?? _status.authenticationRequired,
      lastError: clearError ? null : lastError ?? _status.lastError,
      lastSyncedAt: lastSyncedAt ?? _status.lastSyncedAt,
      reviewCount: reviewCount ?? _status.reviewCount,
      assignmentsError: clearAssignmentsError
          ? null
          : assignmentsError ?? _status.assignmentsError,
      lastAssignmentsAt: lastAssignmentsAt ?? _status.lastAssignmentsAt,
    );
    notifyListeners();
  }

  void _startTimer() {
    _timer?.cancel();
    _timer = null;
    if (_user != null && _foreground && _endpoint != null) {
      _timer = Timer.periodic(_retryInterval, (_) => unawaited(syncNow()));
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = state == AppLifecycleState.resumed;
    _startTimer();
    if (_foreground) unawaited(_requestSync());
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    stop();
    if (_observeLifecycle) WidgetsBinding.instance.removeObserver(this);
    if (_ownsClient) _client.close();
    super.dispose();
  }
}

class _SyncAuthenticationException implements Exception {
  const _SyncAuthenticationException();
}

class _SyncRecordRejectedException implements Exception {
  const _SyncRecordRejectedException(this.message);
  final String message;
}

class _SyncConnectionException implements Exception {
  const _SyncConnectionException(this.message);
  final String message;
}
