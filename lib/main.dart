
import 'dart:async';
import 'dart:io';

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';

import 'firebase_options.dart';

import 'auth/login_screen.dart';
import 'auth/register_screen.dart';

// Authentication Session Service
import 'services/auth_session_service.dart';
import 'services/connectivity_service.dart';
import 'services/offline_sync_service.dart';

// Student Dashboard
import 'home/dashboard.dart';

// Admin Dashboard
import 'admin/admin_dashboard.dart';

// Compare
import 'profile/compare_result_screen.dart';

// =====================================================
// MAIN
// =====================================================

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  await Firebase.initializeApp(
    options: DefaultFirebaseOptions.currentPlatform,
  );

  runApp(const ForwardAPT());
}

// =====================================================
// FORWARDAPT APPLICATION
// =====================================================

class ForwardAPT extends StatefulWidget {
  const ForwardAPT({super.key});

  @override
  State<ForwardAPT> createState() => _ForwardAPTState();
}

class _ForwardAPTState extends State<ForwardAPT>
    with WidgetsBindingObserver {
  final ConnectivityService _connectivity =
      ConnectivityService.instance;
  final OfflineSyncService _offlineSync =
      OfflineSyncService.instance;

  Future<void>? _serviceOperation;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_prepareOfflineServices());
  }

  Future<void> _prepareOfflineServices({bool refresh = false}) async {
    final running = _serviceOperation;
    if (running != null) {
      await running;
      return;
    }

    final operation = _prepareInternal(refresh: refresh);
    _serviceOperation = operation;
    try {
      await operation;
    } finally {
      if (identical(_serviceOperation, operation)) {
        _serviceOperation = null;
      }
    }
  }

  Future<void> _prepareInternal({required bool refresh}) async {
    try {
      await _connectivity.initialize();
      if (!mounted) return;
      await _offlineSync.initialize();
      if (!mounted) return;
      if (refresh) {
        await _offlineSync.syncNow();
      }
    } catch (error, stackTrace) {
      // Offline service initialization must not block app entry.
      debugPrint('Offline service startup error: $error');
      debugPrintStack(stackTrace: stackTrace);
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(_prepareOfflineServices(refresh: true));
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      title: 'ForwardAPT',

      theme: ThemeData(
        useMaterial3: true,
        colorScheme: ColorScheme.fromSeed(
          seedColor: const Color(0xFF4F46E5),
        ),
        scaffoldBackgroundColor: const Color(0xFFF7F8FC),
      ),

      home: const AuthGate(),

      routes: {
        '/login': (context) => const LoginScreen(),
        '/register': (context) => const RegisterScreen(),

        // Always enter through the authentication gate.
        '/home': (context) => const AuthGate(),
        '/admin-dashboard': (context) => const AuthGate(),
      },

      // COMPARE RESULTS ROUTE
      onGenerateRoute: (settings) {
        if (settings.name == '/compare-results') {
          final args =
              settings.arguments as Map<String, dynamic>;

          return MaterialPageRoute(
            builder: (context) => CompareResultScreen(
              user1Id: args['user1Id'],
              user1Name: args['user1Name'],
              user2Id: args['user2Id'],
              user2Name: args['user2Name'],
            ),
          );
        }

        return null;
      },
    );
  }
}

// =====================================================
// AUTHENTICATION GATE
// =====================================================

class AuthGate extends StatefulWidget {
  const AuthGate({super.key});

  @override
  State<AuthGate> createState() => _AuthGateState();
}

class _AuthGateState extends State<AuthGate>
    with WidgetsBindingObserver {
  final AuthSessionService _session =
      AuthSessionService.instance;

  StreamSubscription<User?>? _authSubscription;

  Timer? _retryTimer;

  String? _activeUid;
  String? _role;

  bool _isInitializing = true;
  bool _isSynchronizing = false;
  bool _hasError = false;
  bool _checkingOffline = false;

  int _sessionVersion = 0;
  int _retryCount = 0;

  String? _lastSuccessfulSyncDate;

  // =====================================================
  // INITIALIZATION
  // =====================================================

  @override
  void initState() {
    super.initState();

    WidgetsBinding.instance.addObserver(this);

    _authSubscription = _session.authStateChanges.listen(
      _onAuthChanged,
      onError: (Object error) {
        debugPrint('AUTH STATE ERROR: $error');

        if (!mounted) return;

        setState(() {
          _isInitializing = false;
          _hasError = true;
        });
      },
    );
  }

  // =====================================================
  // CHECK WHETHER SESSION IS STILL VALID
  // =====================================================

  bool _isValidSession(String uid, int version) {
    return mounted &&
        _activeUid == uid &&
        _sessionVersion == version &&
        _session.currentUser?.uid == uid;
  }

  // =====================================================
  // AUTHENTICATION STATE CHANGED
  // =====================================================

  void _onAuthChanged(User? user) {
    if (!mounted) return;

    final String? uid = user?.uid;

    // Ignore duplicate authentication events
    // for an already initialized account.

    if (uid != null && uid == _activeUid) {
      return;
    }

    _retryTimer?.cancel();
    _retryTimer = null;

    _sessionVersion++;
    _retryCount = 0;

    final int version = _sessionVersion;

    setState(() {
      _checkingOffline = false;
      _activeUid = uid;
      _role = null;
      _hasError = false;
      _isSynchronizing = false;
      _isInitializing = uid != null;
      _lastSuccessfulSyncDate = null;
    });

    // No authenticated user.
    // Display the existing login screen.

    if (uid == null) {
      return;
    }

    // Restore locally cached account information.

    unawaited(
      _restoreSession(uid, version),
    );
  }

  // =====================================================
  // RESTORE EXISTING SESSION
  // =====================================================

  Future<void> _restoreSession(
    String uid,
    int version,
  ) async {
    try {
      final bool canOpenOffline =
          await _session.canOpenOffline(uid);

      if (!_isValidSession(uid, version)) {
        return;
      }

      if (canOpenOffline) {
        // Previously verified student account.
        //
        // Open the dashboard immediately without
        // waiting for an online Firestore transaction.

        setState(() {
          _role = 'user';
          _isInitializing = false;
          _hasError = false;
        });

        debugPrint(
          'AUTH GATE: Student session restored locally.',
        );

        // Verify the account and update login AQ
        // independently of dashboard entry.

        unawaited(
          _synchronizeAccount(uid, version),
        );

        return;
      }

      // No verified student cache.
      //
      // First-time users and admin accounts
      // must complete online verification.

      await _synchronizeAccount(uid, version);
    } catch (error) {
      if (!_isValidSession(uid, version)) {
        return;
      }

      debugPrint(
        'AUTH GATE RESTORE ERROR: $error',
      );

      setState(() {
        _isInitializing = false;
        _hasError = true;
      });
    }
  }

  // =====================================================
  // ONLINE ACCOUNT SYNCHRONIZATION
  // =====================================================

  Future<void> _synchronizeAccount(
    String uid,
    int version,
  ) async {
    if (!_isValidSession(uid, version)) {
      return;
    }

    // Prevent simultaneous synchronization attempts.

    if (_isSynchronizing) {
      return;
    }

    _retryTimer?.cancel();
    _retryTimer = null;

    setState(() {
      _isSynchronizing = true;
    });

    try {
      // This service handles:
      //
      // 1. Online account verification.
      // 2. Firestore user role.
      // 3. Daily +2 login AQ.
      // 4. Existing streak checking.
      // 5. Local verified role caching.

      final connectivity = ConnectivityService.instance;
      // Resolve unknown connectivity before contacting Firebase.
      if (!connectivity.isOnline && !connectivity.isOffline) {
        await connectivity.checkInternetConnection();
      }
      if (!_isValidSession(uid, version)) return;
      if (!connectivity.isOnline) {
        throw TimeoutException('Internet connection unavailable.');
      }

      final String? verifiedRole =
          await _session.syncAccount(uid);

      if (!_isValidSession(uid, version)) {
        return;
      }

      // Missing user profile.
      //
      // The session service handles clearing
      // the cached role and signing out.

      if (verifiedRole == null) {
        setState(() {
          _role = null;
          _isInitializing = false;
          _hasError = true;
        });

        return;
      }

      // Synchronization completed successfully.

      _retryCount = 0;

      _lastSuccessfulSyncDate =
          _session.getTodayIST();

      setState(() {
        _role = verifiedRole;
        _isInitializing = false;
        _hasError = false;
      });

      debugPrint(
        'AUTH GATE: Account synchronized successfully.',
      );
    } catch (error) {
      if (!_isValidSession(uid, version)) {
        return;
      }

      debugPrint(
        'AUTH GATE SYNC ERROR: $error',
      );

      // Only a previously verified student may
      // continue when online verification fails.

      bool isTemporaryNetworkError = _isTemporaryNetworkError(error);

      // Windows Firebase Auth can report a generic internal error
      // when connectivity disappears. Confirm offline status first.
      if (!isTemporaryNetworkError &&
          Platform.isWindows &&
          error is FirebaseAuthException &&
          const {'unknown-error', 'unknown', 'internal-error', 'internal'}
              .contains(error.code.toLowerCase())) {
        try {
          await ConnectivityService.instance.checkInternetConnection();
          isTemporaryNetworkError = ConnectivityService.instance.isOffline;
        } catch (probeError) {
          debugPrint('AUTH GATE: Connectivity check failed: $probeError');
        }
      }
      if (!_isValidSession(uid, version)) return;

      bool eligible = false;
      if (isTemporaryNetworkError) {
        try {
          eligible = await _session.canOpenOffline(uid);
        } catch (error) {
          debugPrint('Offline eligibility check failed: $error');
        }
      }
      if (!_isValidSession(uid, version)) return;

      if (eligible) {
        setState(() {
          _role = 'user';
          _isInitializing = false;
          _hasError = false;
        });

        debugPrint(
          'AUTH GATE: Continuing with local student session.',
        );
      } else {
        setState(() {
          _role = null;
          _isInitializing = false;
          _hasError = true;
        });
        if (error is FirebaseException && const {
          'permission-denied', 'unauthenticated', 'user-disabled',
          'user-not-found', 'invalid-user-token', 'user-token-expired',
        }.contains(error.code)) {
          try {
            await _session.clearCachedSession(uid);
          } catch (cacheError) {
            debugPrint('Unable to clear invalid session: $cacheError');
          }
        }
      }

      // Retry temporary network failures.
      //
      // Do not continuously retry permission
      // errors or other permanent failures.

      if (isTemporaryNetworkError) {
        _scheduleRetry(uid, version);
      }
    } finally {
      if (_isValidSession(uid, version)) {
        setState(() {
          _isSynchronizing = false;
        });
      }
    }
  }

  // =====================================================
  // IDENTIFY TEMPORARY NETWORK ERRORS
  // =====================================================

  bool _isTemporaryNetworkError(Object error) {
    if (error is TimeoutException || error is SocketException) {
      return true;
    }
    if (error is FirebaseException) {
      final code = error.code.toLowerCase();
      if (const {'network-request-failed', 'unavailable',
        'deadline-exceeded', 'network-error'}.contains(code)) {
        return true;
      }
      // Some desktop SDK errors use a generic code. Only accept
      // explicit transport failure messages, never permission errors.
      if (const {'unknown', 'unknown-error', 'internal', 'internal-error'}.contains(code)) {
        final message = (error.message ?? '').toLowerCase();
        return const ['network error', 'network request failed',
          'failed to connect', 'could not resolve host',
          'couldn\'t resolve host', 'no such host', 'connection refused',
          'connection reset', 'network is unreachable', 'connection timed out',
          'failed to resolve', 'unable to resolve host', 'network connection',
          'no internet connection'].any(message.contains);
      }
    }
    return false;
  }

  // =====================================================
  // AUTOMATIC RETRY
  // =====================================================

  void _scheduleRetry(
    String uid,
    int version,
  ) {
    if (!_isValidSession(uid, version)) {
      return;
    }

    _retryTimer?.cancel();

    // Gradually increase retry delay to avoid
    // unnecessary network requests.
    //
    // 5 seconds
    // 10 seconds
    // 20 seconds
    // 40 seconds
    // Maximum 60 seconds

    final int delaySeconds;

    if (_retryCount == 0) {
      delaySeconds = 5;
    } else if (_retryCount == 1) {
      delaySeconds = 10;
    } else if (_retryCount == 2) {
      delaySeconds = 20;
    } else if (_retryCount == 3) {
      delaySeconds = 40;
    } else {
      delaySeconds = 60;
    }

    _retryCount++;

    debugPrint(
      'AUTH GATE: Retrying in $delaySeconds seconds.',
    );

    _retryTimer = Timer(
      Duration(seconds: delaySeconds),
      () {
        if (!_isValidSession(uid, version)) {
          return;
        }

        unawaited(
          _synchronizeAccount(uid, version),
        );
      },
    );
  }

  // =====================================================
  // MANUAL RETRY
  // =====================================================

  Future<void> _retryNow() async {
    if (!mounted || _isSynchronizing || _checkingOffline) return;
    final user = _session.currentUser;
    if (user == null) {
      _onAuthChanged(null);
      return;
    }
    if (_activeUid != user.uid) {
      _onAuthChanged(user);
      return;
    }
    final uid = user.uid;
    final version = _sessionVersion;
    _retryTimer?.cancel();
    _retryTimer = null;
    _retryCount = 0;
    setState(() {
      _hasError = false;
      _isInitializing = true;
      _checkingOffline = true;
    });
    try {
      await ConnectivityService.instance.checkInternetConnection();
    } catch (error) {
      debugPrint('Connectivity retry failed: $error');
    } finally {
      if (_isValidSession(uid, version)) {
        setState(() => _checkingOffline = false);
      }
    }
    if (_isValidSession(uid, version)) {
      await _synchronizeAccount(uid, version);
    }
  }

  // =====================================================
  // APPLICATION LIFECYCLE
  // =====================================================

  @override
  void didChangeAppLifecycleState(
    AppLifecycleState state,
  ) {
    if (state != AppLifecycleState.resumed) {
      return;
    }

    final String? uid = _activeUid;

    if (uid == null || _isSynchronizing || _isInitializing || _checkingOffline) {
      return;
    }

    final int version = _sessionVersion;

    if (!_isValidSession(uid, version)) {
      return;
    }

    final String today =
        _session.getTodayIST();

    // Synchronize when:
    //
    // 1. Previous synchronization failed.
    // 2. A new IST calendar day has started.
    // 3. An admin session needs verification.

    final bool needsSync =
        _lastSuccessfulSyncDate != today ||
        _hasError ||
        _retryTimer?.isActive == true ||
        _role == 'admin';

    if (!needsSync) {
      return;
    }

    _retryTimer?.cancel();
    _retryTimer = null;
    _retryCount = 0;

    if (_role == 'admin') {
      setState(() {
        _role = null;
        _isInitializing = true;
      });
    }

    unawaited(
      _synchronizeAccount(uid, version),
    );
  }

  // =====================================================
  // DISPOSE
  // =====================================================

  @override
  void dispose() {
    _sessionVersion++;

    _retryTimer?.cancel();
    _authSubscription?.cancel();

    WidgetsBinding.instance.removeObserver(this);

    super.dispose();
  }

  // =====================================================
  // BUILD AUTHENTICATION GATE
  // =====================================================

  @override
  Widget build(BuildContext context) {
    // Restore authentication state.

    if (_isInitializing) {
      return const LoadingScreen();
    }

    // No authenticated user.

    if (_activeUid == null ||
        _session.currentUser == null) {
      return const LoginScreen();
    }

    // Account verification failed.

    if (_hasError && _role == null) {
      return ErrorScreen(
        onRetry: _isSynchronizing || _checkingOffline ? null : _retryNow,
      );
    }

    // Verified admin account.
    //
    // Admin access is never granted using
    // a locally cached role.

    if (_role == 'admin') {
      return AdminDashboard(
        key: ValueKey('admin_$_activeUid'),
      );
    }

    // Previously verified student account.
    //
    // The dashboard remains available even
    // during background account synchronization.

    if (_role != null) {
      return Dashboard(
        key: ValueKey('student_$_activeUid'),
      );
    }

    return const LoadingScreen();
  }
}

// =====================================================
// LOADING SCREEN
// =====================================================

class LoadingScreen extends StatelessWidget {
  const LoadingScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return const Scaffold(
      body: Center(
        child: CircularProgressIndicator(),
      ),
    );
  }
}

// =====================================================
// ERROR SCREEN
// =====================================================

class ErrorScreen extends StatelessWidget {
  final VoidCallback? onRetry;

  const ErrorScreen({
    super.key,
    required this.onRetry,
  });

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text(
              'Unable to load your account.',
              style: TextStyle(fontSize: 16),
            ),
            const SizedBox(height: 16),
            FilledButton.icon(
              onPressed: onRetry,
              icon: const Icon(Icons.refresh_rounded),
              label: const Text('Retry'),
            ),
          ],
        ),
      ),
    );
  }
}
