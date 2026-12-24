
import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';

import 'answer_submission_service.dart';
import 'connectivity_service.dart';
import 'daily_question_cache_service.dart';
import 'daily_question_submission_service.dart';
import 'offline_submission_service.dart';
import 'question_cache_service.dart';

// ============================================================
// OFFLINE SYNC STATUS
// ============================================================

enum OfflineSyncStatus {
  idle,
  offline,
  recovering,
  synchronizing,
  replenishing,
  completed,
  error,
}

// ============================================================
// OFFLINE SYNC RESULT
// ============================================================

class OfflineSyncResult {
  final String uid;
  final int confirmedCount;
  final int rejectedCount;
  final int pendingCount;
  final int dailyPendingCount;
  final String? dailyError;
  final int removedCount;
  final int addedCount;
  final int requiredCount;
  final int aqEarned;
  final String? error;

  const OfflineSyncResult({
    required this.uid,
    this.confirmedCount = 0,
    this.rejectedCount = 0,
    this.pendingCount = 0,
    this.dailyPendingCount = 0,
    this.dailyError,
    this.removedCount = 0,
    this.addedCount = 0,
    this.requiredCount = 0,
    this.aqEarned = 0,
    this.error,
  });

  bool get hasError => error != null || dailyError != null;

  bool get hasPendingSubmissions => pendingCount > 0 || dailyPendingCount > 0;

  bool get needsReplenishment => requiredCount > 0;

  bool get isComplete =>
      !hasError &&
      pendingCount == 0 &&
      dailyPendingCount == 0 &&
      requiredCount == 0;
}

// ============================================================
// QUESTION FETCHER CALLBACK
// ============================================================

// The actual Firebase question-fetching logic will
// be connected when upgrading the Home screen.
//
// This callback must return only eligible unsolved
// questions containing the correctAnswer field.

typedef OfflineQuestionFetcher =
    Future<List<Map<String, dynamic>>> Function({
  required String uid,
  required int requiredCount,
  required Set<String> excludedQuestionKeys,
});

// ============================================================
// OFFLINE SYNC SERVICE
// ============================================================

class OfflineSyncService {
  OfflineSyncService._();

  static final OfflineSyncService instance =
      OfflineSyncService._();

  final FirebaseAuth _auth =
      FirebaseAuth.instance;

  final ConnectivityService _connectivity =
      ConnectivityService.instance;

  final QuestionCacheService _cache =
      QuestionCacheService.instance;

  final OfflineSubmissionService _offline =
      OfflineSubmissionService.instance;

  final AnswerSubmissionService _answerService =
      AnswerSubmissionService();

  final _dailyService = DailyQuestionSubmissionService();
  final _dailyCache = DailyQuestionCacheService.instance;

  final _dailyChangedController = StreamController<String>.broadcast();
  Stream<String> get dailyCacheChangedStream => _dailyChangedController.stream;

  void _notifyDailyChanged(String uid) {
    if (_auth.currentUser?.uid == uid) {
      _dailyChangedController.add(uid);
    }
  }

  Future<void> _recoverDaily(String uid, int version) async {
    final confirmed = await _offline.loadConfirmedSubmissions(uid, daily: true);
    for (final entry in confirmed) {
      if (!_isCurrentSession(uid, version)) return;
      final date = DateTime.parse(entry.questionId);
      await _dailyCache.markSolved(uid: uid, date: date);
      await _offline.deleteConfirmedSubmission(
        uid: uid, submissionId: entry.submissionId, daily: true,
      );
      _notifyDailyChanged(uid);
    }
    final rejected = await _offline.loadRejectedSubmissions(uid, daily: true);
    for (final entry in rejected) {
      if (!_isCurrentSession(uid, version)) return;
      // Pending daily status is derived from SQLite, not the confirmed cache.
      await _offline.deleteRejectedSubmission(
        uid: uid, submissionId: entry.submissionId, daily: true,
      );
      _notifyDailyChanged(uid);
    }
  }

  Future<String?> _syncDaily(String uid, int version) async {
    final pending = await _offline.loadPendingSubmissions(uid, daily: true);
    for (final entry in pending) {
      if (!_canContinueOnline(uid, version)) return null;
      final latest = await _offline.getSubmission(
        uid: uid, topic: entry.topic, questionId: entry.questionId, daily: true,
      );
      if (latest == null || !latest.isPending) continue;
      if (!_canContinueOnline(uid, version)) return null;
      final result = await _dailyService.synchronizeSubmission(latest);
      if ((result.status == DailyAnswerStatus.correct ||
          result.status == DailyAnswerStatus.alreadySolved) && !result.isPendingSync) {
        await _offline.markSubmissionConfirmed(
          uid: uid, submissionId: latest.submissionId, daily: true,
        );
        if (!_isCurrentSession(uid, version)) return null;
        await _dailyCache.markSolved(uid: uid, date: DateTime.parse(latest.questionId));
        await _offline.deleteConfirmedSubmission(
          uid: uid, submissionId: latest.submissionId, daily: true,
        );
        _notifyDailyChanged(uid);
      } else if (_isCurrentSession(uid, version)) {
        if (result.status == DailyAnswerStatus.incorrect ||
            result.status == DailyAnswerStatus.invalidFormat ||
            result.status == DailyAnswerStatus.questionNotFound) {
          await _offline.markSubmissionRejected(
            uid: uid, submissionId: latest.submissionId,
            reason: result.message, daily: true,
          );
          _notifyDailyChanged(uid);
        } else {
          await _offline.recordSyncFailure(
            uid: uid, submissionId: latest.submissionId,
            error: result.message, daily: true,
          );
          return result.message;
        }
      } else {
        return null;
      }
    }
    if (pending.isNotEmpty && _canContinueOnline(uid, version) &&
        !await _offline.hasPendingSubmissions(uid, daily: true)) {
      await _dailyService.syncStreakOnDailyQuestionsOpen();
    }
    return null;
  }

  // ============================================================
  // STREAM CONTROLLERS
  // ============================================================

  final StreamController<OfflineSyncStatus>
      _statusController =
      StreamController<OfflineSyncStatus>.broadcast();

  final StreamController<OfflineSyncResult>
      _resultController =
      StreamController<OfflineSyncResult>.broadcast();

  final StreamController<String>
      _cacheChangedController =
      StreamController<String>.broadcast();

  Stream<OfflineSyncStatus> get statusStream =>
      _statusController.stream;

  Stream<OfflineSyncResult> get resultStream =>
      _resultController.stream;

  // Emits the UID whenever its local cache changes.
  Stream<String> get cacheChangedStream =>
      _cacheChangedController.stream;

  // ============================================================
  // INTERNAL STATE
  // ============================================================

  OfflineSyncStatus _status =
      OfflineSyncStatus.idle;

  OfflineSyncStatus get status => _status;

  bool _initialized = false;

  bool get isInitialized => _initialized;

  Future<void>? _initializationFuture;

  Future<OfflineSyncResult>? _activeSync;

  String? _activeSyncUid;

  bool get isSynchronizing =>
      _activeSync != null;

  String? get activeSyncUid => _activeSyncUid;

  StreamSubscription<InternetStatus>?
      _connectivitySubscription;

  StreamSubscription<User?>?
      _authSubscription;

  Timer? _retryTimer;

  OfflineQuestionFetcher? _questionFetcher;

  int _sessionVersion = 0;

  static const Duration _retryInterval =
      Duration(seconds: 30);

  // ============================================================
  // INITIALIZE SERVICE
  // ============================================================

  Future<void> initialize() {
    if (_initialized) {
      return Future<void>.value();
    }

    return _initializationFuture ??=
        _initializeInternal();
  }

  Future<void> _initializeInternal() async {
    final version = _sessionVersion;

    try {
      await _offline.initialize();

      if (!_connectivity.isInitialized) {
        await _connectivity.initialize();
      }

      if (version != _sessionVersion) {
        return;
      }

      _initialized = true;

      // Listen for internet connectivity changes.
      _connectivitySubscription =
          _connectivity.statusStream.listen(
        _handleConnectivityChange,
        onError: (Object error) {
          debugPrint(
            'Offline sync connectivity error: $error',
          );
        },
      );

      // Listen for account changes.
      _authSubscription =
          _auth.authStateChanges().listen(
        _handleAuthChange,
        onError: (Object error) {
          debugPrint(
            'Offline sync auth error: $error',
          );
        },
      );

      // Retry temporary failures while the app is active.
      _retryTimer = Timer.periodic(
        _retryInterval,
        (_) {
          if (_initialized &&
              _connectivity.isOnline &&
              _auth.currentUser != null &&
              !isSynchronizing) {
            _requestAutomaticSync();
          }
        },
      );

      _setStatus(
        _connectivity.isOnline
            ? OfflineSyncStatus.idle
            : OfflineSyncStatus.offline,
      );
    } catch (error, stackTrace) {
      _initialized = false;

      _retryTimer?.cancel();
      _retryTimer = null;

      await _connectivitySubscription?.cancel();
      _connectivitySubscription = null;

      await _authSubscription?.cancel();
      _authSubscription = null;

      _setStatus(OfflineSyncStatus.error);

      debugPrint(
        'Offline sync initialization failed: $error',
      );

      debugPrintStack(
        stackTrace: stackTrace,
      );

      rethrow;
    } finally {
      _initializationFuture = null;
    }
  }

  // ============================================================
  // REGISTER QUESTION FETCHER
  // ============================================================

  // This will be connected during Home screen integration.

  void setQuestionFetcher(
    OfflineQuestionFetcher fetcher,
  ) {
    _questionFetcher = fetcher;

    if (_initialized &&
        _connectivity.isOnline &&
        _auth.currentUser != null) {
      _requestAutomaticSync();
    }
  }

  void clearQuestionFetcher() {
    _questionFetcher = null;
  }

  // ============================================================
  // UPDATE STATUS
  // ============================================================

  void _setStatus(OfflineSyncStatus newStatus) {
    if (_status == newStatus) {
      return;
    }

    _status = newStatus;

    if (!_statusController.isClosed) {
      _statusController.add(newStatus);
    }
  }

  // ============================================================
  // NOTIFY LOCAL CACHE CHANGE
  // ============================================================

  void _notifyCacheChanged(String uid) {
    if (_auth.currentUser?.uid != uid) {
      return;
    }

    if (!_cacheChangedController.isClosed) {
      _cacheChangedController.add(uid);
    }
  }

  // ============================================================
  // CONNECTIVITY CHANGE HANDLER
  // ============================================================

  void _handleConnectivityChange(
    InternetStatus internetStatus,
  ) {
    if (!_initialized) {
      return;
    }

    if (internetStatus == InternetStatus.online) {
      _requestAutomaticSync();
    } else if (
        internetStatus == InternetStatus.offline) {
      _setStatus(OfflineSyncStatus.offline);
    }
  }

  // ============================================================
  // AUTHENTICATION CHANGE HANDLER
  // ============================================================

  void _handleAuthChange(User? user) {
    _sessionVersion++;

    if (user == null) {
      // Do not delete pending submissions on logout.
      // They belong to the original user account.

      _setStatus(OfflineSyncStatus.idle);
      return;
    }

    // Recover pending submissions even when offline.
    _requestAutomaticSync();
  }

  // ============================================================
  // SESSION VALIDATION
  // ============================================================

  bool _isCurrentSession(
    String uid,
    int version,
  ) {
    return _initialized &&
        _auth.currentUser?.uid == uid &&
        _sessionVersion == version;
  }

  bool _canContinueOnline(
    String uid,
    int version,
  ) {
    return _isCurrentSession(uid, version) &&
        _connectivity.isOnline;
  }

  // ============================================================
  // REQUEST AUTOMATIC SYNCHRONIZATION
  // ============================================================

  void _requestAutomaticSync() {
    unawaited(_runAutomaticSync());
  }

  Future<void> _runAutomaticSync() async {
    try {
      await synchronize();
    } catch (error, stackTrace) {
      debugPrint(
        'Automatic synchronization failed: $error',
      );

      debugPrintStack(
        stackTrace: stackTrace,
      );
    }
  }

  // ============================================================
  // RECOVER LOCAL SUBMISSION STATES
  // ============================================================

  // Handles unexpected shutdowns between SQLite
  // operations and SharedPreferences cache updates.
  //
  // This method does not require internet.

  Future<void> _recoverLocalSubmissions({
    required String uid,
    required int version,
  }) async {
    if (!_isCurrentSession(uid, version)) {
      return;
    }

    _setStatus(OfflineSyncStatus.recovering);

    bool cacheChanged = false;

    // ========================================================
    // RECOVER CONFIRMED SUBMISSIONS
    // ========================================================

    final confirmedSubmissions =
        await _offline.loadConfirmedSubmissions(uid);

    for (final submission in confirmedSubmissions) {
      if (!_isCurrentSession(uid, version)) {
        return;
      }

      await _cache.markQuestionSolved(
        uid: uid,
        topic: submission.topic,
        documentId: submission.questionId,
      );

      // Delete only after cache reconciliation succeeds.
      await _offline.deleteConfirmedSubmission(
        uid: uid,
        submissionId: submission.submissionId,
      );

      cacheChanged = true;
    }

    // ========================================================
    // RECOVER REJECTED SUBMISSIONS
    // ========================================================

    final rejectedSubmissions =
        await _offline.loadRejectedSubmissions(uid);

    for (final submission in rejectedSubmissions) {
      if (!_isCurrentSession(uid, version)) {
        return;
      }

      await _cache.removeLocalSolvedStatus(
        uid: uid,
        topic: submission.topic,
        documentId: submission.questionId,
      );

      await _offline.deleteRejectedSubmission(
        uid: uid,
        submissionId: submission.submissionId,
      );

      cacheChanged = true;
    }

    // ========================================================
    // RECOVER PENDING SUBMISSIONS
    // ========================================================

    final pendingSubmissions =
        await _offline.loadPendingSubmissions(uid);

    for (final submission in pendingSubmissions) {
      if (!_isCurrentSession(uid, version)) {
        return;
      }

      final alreadyConfirmed =
          await _cache.isQuestionConfirmedSolved(
        uid: uid,
        topic: submission.topic,
        documentId: submission.questionId,
      );

      if (!alreadyConfirmed) {
        await _cache.markQuestionLocallySolved(
          uid: uid,
          topic: submission.topic,
          documentId: submission.questionId,
        );

        cacheChanged = true;
      }
    }

    // IMPORTANT:
    // Do not remove any questions from the active
    // batch during offline recovery.

    if (cacheChanged) {
      _notifyCacheChanged(uid);
    }
  }

  // ============================================================
  // MAIN SYNCHRONIZATION FUNCTION
  // ============================================================

  Future<OfflineSyncResult> synchronize() async {
    if (!_initialized) {
      await initialize();
    }

    final user = _auth.currentUser;

    if (user == null) {
      return const OfflineSyncResult(
        uid: '',
        error: 'Please log in first.',
      );
    }

    final uid = user.uid;

    // Only one synchronization operation at a time.
    final runningSync = _activeSync;

    if (runningSync != null) {
      if (_activeSyncUid == uid) {
        return runningSync;
      }

      // Another account's synchronization is finishing.
      // Wait before starting a new account operation.
      await runningSync;

      if (_auth.currentUser?.uid != uid ||
          !_initialized) {
        return OfflineSyncResult(
          uid: uid,
          error: 'User session changed.',
        );
      }

      return synchronize();
    }

    final version = _sessionVersion;

    final operation = _synchronizeInternal(
      uid: uid,
      version: version,
    );

    _activeSync = operation;
    _activeSyncUid = uid;

    try {
      return await operation;
    } finally {
      if (identical(_activeSync, operation)) {
        _activeSync = null;
        _activeSyncUid = null;
      }
    }
  }

  // ============================================================
  // INTERNAL SYNCHRONIZATION
  // ============================================================

  Future<OfflineSyncResult> _synchronizeInternal({
    required String uid,
    required int version,
  }) async {
    int confirmedCount = 0;
    int rejectedCount = 0;
    int removedCount = 0;
    int addedCount = 0;
    int aqEarned = 0;

    String? syncError;
    String? dailyError;

    try {
      // STEP 1:
      // Recover interrupted local operations.
      await _recoverLocalSubmissions(
        uid: uid,
        version: version,
      );

      if (!_isCurrentSession(uid, version)) {
        return _buildResult(
          uid: uid,
          error: 'User session changed.',
        );
      }

      try {
        await _recoverDaily(uid, version);
        if (_canContinueOnline(uid, version)) {
          dailyError = await _syncDaily(uid, version);
        }
      } catch (error) {
        dailyError = error.toString();
        debugPrint('Daily offline synchronization failed: $error');
      }
      if (!_isCurrentSession(uid, version)) {
        return _buildResult(uid: uid, error: 'User session changed.');
      }

      // STEP 2:
      // If offline, keep all cached questions unchanged.
      if (!_connectivity.isOnline) {
        _setStatus(OfflineSyncStatus.offline);

        return _buildResult(uid: uid);
      }

      _setStatus(
        OfflineSyncStatus.synchronizing,
      );

      // STEP 3:
      // Retrieve pending submissions in chronological order.
      final pendingSubmissions =
          await _offline.loadPendingSubmissions(uid);

      for (final submission in pendingSubmissions) {
        if (!_canContinueOnline(uid, version)) {
          break;
        }

        // Check that this submission is still pending.
        final latestSubmission =
            await _offline.getSubmission(
          uid: uid,
          topic: submission.topic,
          questionId: submission.questionId,
        );

        if (latestSubmission == null ||
            !latestSubmission.isPending) {
          continue;
        }

        if (!_canContinueOnline(uid, version)) {
          break;
        }

        // STEP 4:
        // Revalidate and synchronize with Firebase.
        final result =
            await _answerService.synchronizeSubmission(
          latestSubmission,
        );

        // ====================================================
        // SUCCESSFULLY CONFIRMED
        // ====================================================

        if (result.status ==
                AnswerSubmissionStatus.correct &&
            result.isConfirmed) {
          // First persist Firebase confirmation in SQLite.
          await _offline.markSubmissionConfirmed(
            uid: uid,
            submissionId:
                latestSubmission.submissionId,
          );

          confirmedCount++;
          aqEarned += result.aqEarned;

          // If the user changed accounts during the
          // transaction, leave the confirmed record
          // for recovery when that user returns.
          if (!_isCurrentSession(uid, version)) {
            break;
          }

          // Update the local cache.
          await _cache.markQuestionSolved(
            uid: uid,
            topic: latestSubmission.topic,
            documentId:
                latestSubmission.questionId,
          );

          // Delete the confirmed SQLite record only
          // after the local cache update succeeds.
          await _offline.deleteConfirmedSubmission(
            uid: uid,
            submissionId:
                latestSubmission.submissionId,
          );

          _notifyCacheChanged(uid);

          continue;
        }

        if (!_isCurrentSession(uid, version)) {
          break;
        }

        // ====================================================
        // PERMANENT ANSWER REJECTION
        // ====================================================

        final permanentlyRejected =
            result.status ==
                AnswerSubmissionStatus.incorrect ||
            result.status ==
                AnswerSubmissionStatus.invalidFormat ||
            result.status ==
                AnswerSubmissionStatus.questionNotFound;

        if (permanentlyRejected) {
          await _offline.markSubmissionRejected(
            uid: uid,
            submissionId:
                latestSubmission.submissionId,
            reason: result.message,
          );

          await _cache.removeLocalSolvedStatus(
            uid: uid,
            topic: latestSubmission.topic,
            documentId:
                latestSubmission.questionId,
          );

          rejectedCount++;

          // Keep the rejected record until the next
          // recovery pass. This preserves its reason
          // temporarily for inspection.

          _notifyCacheChanged(uid);

          continue;
        }

        // ====================================================
        // TEMPORARY OR UNRESOLVED FAILURE
        // ====================================================

        await _offline.recordSyncFailure(
          uid: uid,
          submissionId:
              latestSubmission.submissionId,
          error: result.message,
        );

        syncError = result.message;

        // Stop this pass to preserve submission order.
        // Pending submissions remain safely stored.
        break;
      }

      // STEP 5:
      // Check connectivity and user session again.
      if (_canContinueOnline(uid, version) &&
          syncError == null) {
        final pendingCount =
            await _offline.getPendingCount(uid);

        // Replenish only after all pending submissions
        // have been processed successfully.
        if (pendingCount == 0) {
          _setStatus(
            OfflineSyncStatus.replenishing,
          );

          final hasBatch =
              await _cache.hasActiveBatch(uid);

          if (!hasBatch &&
              _canContinueOnline(uid, version)) {
            await _cache.initializeActiveBatch(uid);
          }

          // Remove ONLY Firebase-confirmed solved
          // questions from the active batch.
          if (_canContinueOnline(uid, version)) {
            removedCount = await _cache
                .removeConfirmedSolvedFromActiveBatch(
              uid,
            );

            if (removedCount > 0) {
              _notifyCacheChanged(uid);
            }
          }

          // Calculate the exact number of missing questions.
          final requiredCount =
              await _cache.getRequiredActiveQuestionCount(
            uid,
          );

          final fetcher = _questionFetcher;

          // No fetching when all 25 slots are filled.
          if (requiredCount > 0 &&
              fetcher != null &&
              _canContinueOnline(uid, version)) {
            final activeIds =
                await _cache.loadActiveBatchIds(uid);

            final solvedIds =
                await _cache.loadSolvedIds(uid);

            final excludedQuestionKeys = <String>{
              ...activeIds,
              ...solvedIds,
            };

            if (_canContinueOnline(uid, version)) {
              final newQuestions = await fetcher(
                uid: uid,
                requiredCount: requiredCount,
                excludedQuestionKeys:
                    excludedQuestionKeys,
              );

              // Do not modify the batch if connectivity
              // or the user session changed during fetch.
              if (_canContinueOnline(uid, version)) {
                final eligibleQuestions =
                    <Map<String, dynamic>>[];

                final seenKeys = <String>{
                  ...excludedQuestionKeys,
                };

                for (final question in newQuestions) {
                  if (eligibleQuestions.length >=
                      requiredCount) {
                    break;
                  }

                  if (!_cache.hasOfflineAnswer(question)) {
                    continue;
                  }

                  final key =
                      _cache.questionKey(question);

                  if (!seenKeys.add(key)) {
                    continue;
                  }

                  eligibleQuestions.add(question);
                }

                if (eligibleQuestions.isNotEmpty) {
                  addedCount =
                      await _cache.addQuestionsToActiveBatch(
                    uid: uid,
                    newQuestions: eligibleQuestions,
                  );

                  if (addedCount > 0) {
                    _notifyCacheChanged(uid);
                  }
                }
              }
            }
          }
        }
      }
    } catch (error, stackTrace) {
      syncError = error.toString();

      debugPrint(
        'Offline synchronization error: $error',
      );

      debugPrintStack(
        stackTrace: stackTrace,
      );
    }

    // ========================================================
    // FINAL SYNCHRONIZATION RESULT
    // ========================================================

    final result = await _buildResult(
      uid: uid,
      confirmedCount: confirmedCount,
      rejectedCount: rejectedCount,
      removedCount: removedCount,
      addedCount: addedCount,
      aqEarned: aqEarned,
      error: syncError,
      dailyError: dailyError,
    );

    if (_isCurrentSession(uid, version)) {
      if (!_connectivity.isOnline) {
        _setStatus(OfflineSyncStatus.offline);
      } else if (result.hasError) {
        _setStatus(OfflineSyncStatus.error);
      } else if (result.isComplete) {
        _setStatus(OfflineSyncStatus.completed);
      } else {
        _setStatus(OfflineSyncStatus.idle);
      }

      if (!_resultController.isClosed) {
        _resultController.add(result);
      }
    }

    return result;
  }

  // ============================================================
  // BUILD SYNCHRONIZATION RESULT
  // ============================================================

  Future<OfflineSyncResult> _buildResult({
    required String uid,
    int confirmedCount = 0,
    int rejectedCount = 0,
    int removedCount = 0,
    int addedCount = 0,
    int aqEarned = 0,
    String? error,
    String? dailyError,
  }) async {
    int pendingCount = 0;
    int dailyPendingCount = 0;

    int requiredCount =
        QuestionCacheService.batchSize;

    String? resultError = error;

    try {
      pendingCount =
          await _offline.getPendingCount(uid);

      requiredCount =
          await _cache.getRequiredActiveQuestionCount(
        uid,
      );
    } catch (readError) {
      resultError ??= readError.toString();
    }

    try {
      dailyPendingCount = await _offline.getPendingCount(uid, daily: true);
    } catch (error) {
      dailyError ??= error.toString();
    }

    return OfflineSyncResult(
      uid: uid,
      dailyPendingCount: dailyPendingCount,
      dailyError: dailyError,
      confirmedCount: confirmedCount,
      rejectedCount: rejectedCount,
      pendingCount: pendingCount,
      removedCount: removedCount,
      addedCount: addedCount,
      requiredCount: requiredCount,
      aqEarned: aqEarned,
      error: resultError,
    );
  }

  // ============================================================
  // MANUAL SYNCHRONIZATION REQUEST
  // ============================================================

  // Can be called when the application resumes
  // or after a successful online login.
  //
  // No manual sync button is required.

  Future<OfflineSyncResult> syncNow() async {
    if (!_initialized) {
      await initialize();
    }

    await _connectivity.checkInternetConnection();

    return synchronize();
  }

  // ============================================================
  // GET PENDING COUNT FOR CURRENT USER
  // ============================================================

  Future<int> getPendingCount() async {
    final uid = _auth.currentUser?.uid;

    if (uid == null) {
      return 0;
    }

    return _offline.getPendingCount(uid);
  }

  // ============================================================
  // STOP SERVICE
  // ============================================================

  // Stops automatic synchronization listeners.
  //
  // Does NOT delete pending submissions.
  // Does NOT clear user-specific question caches.
  // Does NOT close the SQLite database.

  Future<void> stop() async {
    _initialized = false;

    _sessionVersion++;

    _retryTimer?.cancel();
    _retryTimer = null;

    await _connectivitySubscription?.cancel();
    _connectivitySubscription = null;

    await _authSubscription?.cancel();
    _authSubscription = null;

    _questionFetcher = null;

    _setStatus(OfflineSyncStatus.idle);

    // An already-started Firebase transaction cannot
    // be cancelled here. Its result will be recovered
    // using the persistent submission records.
  }
}
