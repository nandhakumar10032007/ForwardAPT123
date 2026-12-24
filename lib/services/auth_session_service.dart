
import 'package:firebase_auth/firebase_auth.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:flutter/foundation.dart';

class AuthSessionService {
  AuthSessionService._();

  static final AuthSessionService instance =
      AuthSessionService._();

  final FirebaseAuth _auth = FirebaseAuth.instance;

  final FirebaseFirestore _firestore =
      FirebaseFirestore.instance;

  static const String _sessionPrefix =
      'forwardapt_verified_role_';

  final Map<String, Future<String?>> _activeSyncs = {};

  // =====================================================
  // CURRENT AUTHENTICATED USER
  // =====================================================

  User? get currentUser => _auth.currentUser;

  Stream<User?> get authStateChanges =>
      _auth.authStateChanges();

  bool get isLoggedIn => currentUser != null;

  // =====================================================
  // GET CURRENT IST DATE
  // =====================================================

  String getTodayIST() {
    final DateTime istNow = DateTime.now()
        .toUtc()
        .add(const Duration(hours: 5, minutes: 30));

    return '${istNow.year.toString().padLeft(4, '0')}-'
        '${istNow.month.toString().padLeft(2, '0')}-'
        '${istNow.day.toString().padLeft(2, '0')}';
  }

  // =====================================================
  // SESSION CACHE KEY
  // =====================================================

  String _sessionKey(String uid) {
    return '$_sessionPrefix$uid';
  }

  // =====================================================
  // CHECK CURRENT ACCOUNT
  // =====================================================

  bool _isCurrentAccount(String uid) {
    return _auth.currentUser?.uid == uid;
  }

  // =====================================================
  // SAVE VERIFIED USER ROLE LOCALLY
  // =====================================================

  Future<void> _saveVerifiedRole({
    required String uid,
    required String role,
  }) async {
    if (!_isCurrentAccount(uid)) return;

    final prefs = await SharedPreferences.getInstance();

    if (!_isCurrentAccount(uid)) return;

    final saved = await prefs.setString(
      _sessionKey(uid),
      role,
    );
    if (!saved) {
      debugPrint('AUTH SESSION: Local role could not be persisted.');
    }

    debugPrint('AUTH SESSION: Verified role cached.');
  }

  // =====================================================
  // GET CACHED USER ROLE
  // =====================================================

  Future<String?> getCachedRole(String uid) async {
    if (!_isCurrentAccount(uid)) return null;

    final prefs = await SharedPreferences.getInstance();
    await prefs.reload();

    final String? role =
        prefs.getString(_sessionKey(uid));

    if (!_isCurrentAccount(uid)) return null;

    return role;
  }

  // =====================================================
  // CHECK OFFLINE STUDENT ACCESS
  // =====================================================

  Future<bool> canOpenOffline(String uid) async {
    if (!_isCurrentAccount(uid)) return false;

    final String? role = await getCachedRole(uid);

    // Only previously verified student accounts
    // are allowed to enter offline.
    //
    // Cached admin roles must never grant
    // administrative access.

    final eligible = _isCurrentAccount(uid) && role == 'user';
    debugPrint('AUTH SESSION: Local student verification: $eligible');
    return eligible;
  }

  // =====================================================
  // CLEAR CACHED SESSION
  // =====================================================

  Future<void> clearCachedSession(String uid) async {
    final prefs = await SharedPreferences.getInstance();

    await prefs.remove(_sessionKey(uid));

    debugPrint('AUTH SESSION: Local session cleared.');
  }

  // =====================================================
  // VERIFY ACCOUNT AND SYNCHRONIZE LOGIN AQ
  // =====================================================

  Future<String?> syncAccount(String uid) {
    if (!_isCurrentAccount(uid)) {
      return Future<String?>.error(
        StateError('Authenticated account has changed.'),
      );
    }

    // Prevent multiple simultaneous transactions
    // for the same authenticated account.

    final existingSync = _activeSyncs[uid];

    if (existingSync != null) {
      return existingSync;
    }

    final Future<String?> syncFuture =
        _syncAccountInternal(uid).whenComplete(() {
      _activeSyncs.remove(uid);
    });

    _activeSyncs[uid] = syncFuture;

    return syncFuture;
  }

  // =====================================================
  // INTERNAL ACCOUNT SYNCHRONIZATION
  // =====================================================

  Future<String?> _syncAccountInternal(String uid) async {
    if (!_isCurrentAccount(uid)) {
      throw StateError(
        'Authenticated account has changed.',
      );
    }

    // Verify the Firebase Authentication account online.
    // Detect disabled or deleted accounts when possible.

    try {
      await _auth.currentUser!.reload();
    } on FirebaseAuthException catch (e) {
      if (e.code == 'user-disabled' ||
          e.code == 'user-not-found' ||
          e.code == 'user-token-expired' ||
          e.code == 'invalid-user-token') {
        await clearCachedSession(uid);

        if (_isCurrentAccount(uid)) {
          await _auth.signOut();
        }
      }

      rethrow;
    }

    if (!_isCurrentAccount(uid)) {
      throw StateError(
        'Authenticated account has changed.',
      );
    }

    final userRef = _firestore
        .collection('users')
        .doc(uid);

    final String today = getTodayIST();

    // Firestore transactions require internet.
    // This method must not block offline dashboard entry.

    final String? role =
        await _firestore.runTransaction<String?>(
      (transaction) async {
        if (!_isCurrentAccount(uid)) {
          throw StateError(
            'Authenticated account has changed.',
          );
        }

        final document = await transaction.get(userRef);

        if (!document.exists) {
          return null;
        }

        final Map<String, dynamic> userData =
            document.data()!;

        final String userRole =
            userData['role']?.toString() ?? 'user';

        final Map<String, dynamic> updates = {};

        // =============================================
        // DAILY LOGIN AQ: +2 ONCE PER IST DAY
        // =============================================

        final String? lastAQLoginDate =
            userData['lastAQLoginDate']?.toString();

        final int currentAQ =
            (userData['AQ'] as num?)?.toInt() ?? 0;

        final bool shouldAwardAQ =
            lastAQLoginDate != today;

        if (shouldAwardAQ) {
          updates['AQ'] = currentAQ + 2;
          updates['lastAQLoginDate'] = today;
        } else if (userData['AQ'] == null) {
          updates['AQ'] = currentAQ;
        }

        // =============================================
        // EXISTING STREAK CHECKING LOGIC
        // =============================================

        final String? lastActiveDate =
            userData['lastActiveDate']?.toString();

        final int currentStreak =
            (userData['streak'] as num?)?.toInt() ?? 0;

        if (lastActiveDate == null ||
            lastActiveDate.isEmpty) {
          if (currentStreak != 0) {
            updates['streak'] = 0;
          }
        } else if (lastActiveDate != today) {
          final DateTime todayDate =
              DateTime.parse(today);

          final DateTime previousDate =
              DateTime.tryParse(lastActiveDate) ??
                  DateTime(2000, 1, 1);

          final int difference =
              todayDate.difference(previousDate).inDays;

          if (difference > 1 || difference < 0) {
            if (currentStreak != 0) {
              updates['streak'] = 0;
            }
          }
        }

        // =============================================
        // UPDATE ONLY WHEN NECESSARY
        // =============================================

        if (updates.isNotEmpty) {
          transaction.update(userRef, updates);
        }

        return userRole;
      },
    );

    // Do not cache results for a different account.

    if (!_isCurrentAccount(uid)) {
      throw StateError(
        'Authenticated account has changed.',
      );
    }

    // ===============================================
    // MISSING USER PROFILE
    // ===============================================

    if (role == null) {
      await clearCachedSession(uid);

      if (_isCurrentAccount(uid)) {
        await _auth.signOut();
      }

      return null;
    }

    // ===============================================
    // SAVE SUCCESSFULLY VERIFIED ROLE
    // ===============================================

    await _saveVerifiedRole(
      uid: uid,
      role: role,
    );

    debugPrint(
      'AUTH SESSION: Account synchronized successfully.',
    );

    return role;
  }

  // =====================================================
  // EMAIL AND PASSWORD LOGIN
  // =====================================================

  Future<String> signIn({
    required String email,
    required String password,
  }) async {
    final UserCredential credential =
        await _auth.signInWithEmailAndPassword(
      email: email.trim(),
      password: password,
    );

    final User? user = credential.user;

    if (user == null) {
      throw StateError('Unable to login.');
    }

    try {
      // First-time login requires online verification.

      final String? role = await syncAccount(user.uid);

      if (role == null) {
        throw StateError(
          'User profile not found in Firestore.',
        );
      }

      return role;
    } catch (_) {
      // Do not retain an incomplete login session
      // when online account verification fails.

      if (_isCurrentAccount(user.uid)) {
        try {
          await signOut();
        } catch (e) {
          debugPrint(
            'AUTH SESSION: Login cleanup error: $e',
          );
        }
      }

      rethrow;
    }
  }

  // =====================================================
  // SIGN OUT
  // =====================================================

  Future<void> signOut() async {
    final String? uid = _auth.currentUser?.uid;

    if (uid != null) {
      // Allow any ongoing account synchronization
      // to finish before clearing its cached session.

      final pendingSync = _activeSyncs[uid];

      if (pendingSync != null) {
        try {
          await pendingSync;
        } catch (_) {
          // A failed synchronization must not
          // prevent the user from logging out.
        }
      }

      await clearCachedSession(uid);
    }

    if (_auth.currentUser?.uid == uid) {
      await _auth.signOut();
    }

    debugPrint('AUTH SESSION: Signed out.');
  }
}
