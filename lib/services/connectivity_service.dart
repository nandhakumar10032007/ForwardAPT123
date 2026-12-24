
import 'dart:async';
import 'dart:io';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/foundation.dart';

enum InternetStatus {
  unknown,
  online,
  offline,
}

class ConnectivityService {
  ConnectivityService._();

  static final ConnectivityService instance =
      ConnectivityService._();

  final Connectivity _connectivity = Connectivity();

  // ============================================================
  // CONNECTION STATUS
  // ============================================================

  InternetStatus _status = InternetStatus.unknown;

  InternetStatus get status => _status;

  bool get isOnline => _status == InternetStatus.online;

  bool get isOffline => _status == InternetStatus.offline;

  bool get isInitialized => _isInitialized;

  bool _isInitialized = false;

  int _generation = 0;

  // ============================================================
  // CONNECTION STATUS STREAM
  // ============================================================

  final StreamController<InternetStatus> _statusController =
      StreamController<InternetStatus>.broadcast();

  Stream<InternetStatus> get statusStream =>
      _statusController.stream;

  StreamSubscription<List<ConnectivityResult>>?
      _connectivitySubscription;

  Timer? _periodicTimer;

  Future<bool>? _activeCheck;

  // ============================================================
  // CONFIGURATION
  // ============================================================

  static const Duration _checkInterval =
      Duration(seconds: 15);

  static const Duration _connectionTimeout =
      Duration(seconds: 4);

  // ============================================================
  // INITIALIZE SERVICE
  // ============================================================

  Future<void> initialize() async {
    if (_isInitialized) return;

    _isInitialized = true;

    _connectivitySubscription =
        _connectivity.onConnectivityChanged.listen(
      _onConnectivityChanged,
      onError: (Object error) {
        debugPrint('Connectivity listener error: $error');
        unawaited(checkInternetConnection());
      },
    );

    // Periodic checks also detect cases where Wi-Fi remains
    // connected but internet access is lost or restored.
    _periodicTimer = Timer.periodic(
      _checkInterval,
      (_) {
        unawaited(checkInternetConnection());
      },
    );

    await checkInternetConnection();
  }

  // ============================================================
  // HANDLE NETWORK CHANGES
  // ============================================================

  void _onConnectivityChanged(
    List<ConnectivityResult> results,
  ) {
    // Invalidate any older connection check.
    _generation++;
    _activeCheck = null;

    if (!_hasNetworkConnection(results)) {
      _updateStatus(InternetStatus.offline);
      return;
    }

    // A connected network does not guarantee internet access.
    unawaited(checkInternetConnection());
  }

  bool _hasNetworkConnection(
    List<ConnectivityResult> results,
  ) {
    return results.any(
      (result) => result != ConnectivityResult.none,
    );
  }

  // ============================================================
  // CHECK INTERNET CONNECTION
  // ============================================================

  Future<bool> checkInternetConnection() {
    final existingCheck = _activeCheck;

    if (existingCheck != null) {
      return existingCheck;
    }

    final generation = _generation;

    late final Future<bool> operation;

    operation = _performConnectionCheck(generation)
        .whenComplete(() {
      if (identical(_activeCheck, operation)) {
        _activeCheck = null;
      }
    });

    _activeCheck = operation;

    return operation;
  }

  Future<bool> _performConnectionCheck(
    int generation,
  ) async {
    bool connected = false;

    try {
      final results = await _connectivity
          .checkConnectivity()
          .timeout(_connectionTimeout);

      if (_hasNetworkConnection(results)) {
        connected = await _verifyInternetAccess();
      }
    } catch (error) {
      debugPrint('Internet connection check failed: $error');
      connected = false;
    }

    // Ignore outdated results after another network change.
    if (generation != _generation) {
      return isOnline;
    }

    _updateStatus(
      connected
          ? InternetStatus.online
          : InternetStatus.offline,
    );

    return connected;
  }

  // ============================================================
  // VERIFY INTERNET REACHABILITY
  // ============================================================

  Future<bool> _verifyInternetAccess() async {
    final client = HttpClient()
      ..connectionTimeout = _connectionTimeout;

    try {
      final request = await client
          .getUrl(
            Uri.parse(
              'https://www.google.com/generate_204',
            ),
          )
          .timeout(_connectionTimeout);

      request.followRedirects = false;

      final response = await request
          .close()
          .timeout(_connectionTimeout);

      final statusCode = response.statusCode;

      await response
          .drain<void>()
          .timeout(_connectionTimeout);

      return statusCode == 204;
    } catch (_) {
      return false;
    } finally {
      client.close(force: true);
    }
  }

  // ============================================================
  // UPDATE CONNECTION STATUS
  // ============================================================

  void _updateStatus(InternetStatus newStatus) {
    if (_status == newStatus) return;

    _status = newStatus;

    _statusController.add(newStatus);

    debugPrint(
      'ForwardAPT Internet Status: ${newStatus.name}',
    );
  }

  // ============================================================
  // REPORT NETWORK FAILURE
  // ============================================================

  void reportNetworkFailure() {
    _generation++;
    _activeCheck = null;

    _updateStatus(InternetStatus.offline);
  }

  // ============================================================
  // STOP SERVICE
  // ============================================================

  Future<void> stop() async {
    _generation++;

    _isInitialized = false;

    _periodicTimer?.cancel();
    _periodicTimer = null;

    final subscription = _connectivitySubscription;
    _connectivitySubscription = null;

    _activeCheck = null;

    await subscription?.cancel();

    _updateStatus(InternetStatus.unknown);
  }
}
