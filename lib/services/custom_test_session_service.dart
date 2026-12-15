import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';

import 'contest_submit_service.dart';
import 'custom_test_cache_service.dart';

enum CustomTestSubmissionStatus {
  correct,
  incorrect,
  invalidFormat,
  alreadySolved,
  closed,
  error,
}

class CustomTestSubmissionResult {
  final CustomTestSubmissionStatus status;
  final String message;
  final double awardedMark;
  final double penaltyMark;
  final int penaltyCount;
  final double? finalScore;
  const CustomTestSubmissionResult(
    this.status,
    this.message, {
    this.awardedMark = 0,
    this.penaltyMark = 0,
    this.penaltyCount = 0,
    this.finalScore,
  });
}

class CustomTestSessionService extends ChangeNotifier {
  final String testId;

  CustomTestSessionService({required this.testId});

  final FirebaseFirestore _db = FirebaseFirestore.instance;
  final _cache = CustomTestCacheService();
  static final Map<String, Future<void>> _syncQueue = {};
  bool _cachedReview = false;

  /// Serializes refreshes for the same account within this isolate.
  static Future<void> syncCompletedTests(String uid) async {
    final previous = _syncQueue[uid];
    final next = (previous ?? Future<void>.value())
        .catchError((Object _) {})
        .then((_) => _refreshCompletedTests(uid));
    _syncQueue[uid] = next;
    try {
      await next;
    } finally {
      if (identical(_syncQueue[uid], next)) _syncQueue.remove(uid);
    }
  }

  static Future<void> _refreshCompletedTests(String uid) async {
    if (FirebaseAuth.instance.currentUser?.uid != uid) {
      throw StateError('Account changed.');
    }
    final cache = CustomTestCacheService();
    final db = FirebaseFirestore.instance;
    final user = db.collection('users').doc(uid);
    const server = GetOptions(source: Source.server);
    final query = user
        .collection('CustomTest')
        .where('status', isEqualTo: 'completed');
    final profile = (await user.get(server)).data();
    if (profile == null) throw StateError('Profile missing.');
    final high = profile['highScore'];
    final count = (await query.count().get()).count ?? 0;
    final latest = await query
        .orderBy('endedAt', descending: true)
        .limit(10)
        .get(server);
    final old = await cache.read(uid);
    final entries = <String, Map<String, dynamic>>{};
    for (final e in (old?['tests'] as List? ?? const [])) {
      if (e is Map<String, dynamic> && e['testId'] is String) {
        entries[e['testId'] as String] = e;
      }
    }
    final results = <String, Map<String, dynamic>>{};
    Future<Map<String, dynamic>> resultFor(String id) async {
      final existing =
          results[id] ?? (entries[id]?['result'] as Map<String, dynamic>?);
      if (existing != null) return existing;
      final data =
          (await user
                  .collection('CustomTest')
                  .doc(id)
                  .collection('Result')
                  .doc('Score')
                  .get(server))
              .data();
      if (data == null) throw StateError('Missing result: $id');
      return results[id] = data;
    }

    String? best;
    final pointer = profile['bestTestId'];
    if (pointer is String && pointer.isNotEmpty && !pointer.contains('/')) {
      final doc = await user.collection('CustomTest').doc(pointer).get(server);
      if (doc.data()?['status'] == 'completed' &&
          (await resultFor(pointer))['finalScore'] == high) {
        best = pointer;
      }
    }
    if (count > 0 && best == null) {
      // Legacy profiles: find the earliest completed test with the high score.
      final all = await query.orderBy('endedAt').get(server);
      for (final doc in all.docs) {
        if ((await resultFor(doc.id))['finalScore'] == high) {
          best = doc.id;
          break;
        }
      }
      if (best == null) throw StateError('Personal Best not found.');
      final recovered = best;
      await db.runTransaction((tx) async {
        final current = (await tx.get(user)).data();
        if (current == null || current['highScore'] != high) return;
        if (current['bestTestId'] != profile['bestTestId']) return;
        tx.update(user, {'bestTestId': recovered});
      });
    }
    final selected = latest.docs.map((d) => d.id).toList();
    if (best != null && !selected.contains(best)) {
      if (selected.length == 10) selected.removeLast();
      selected.add(best);
    }
    final output = <Map<String, dynamic>>[];
    final details = <String, Map<String, dynamic>>{};
    for (final entry in entries.values) {
      final stored = entry['questionDetails'];
      if (stored is Map<String, dynamic>) {
        for (final item in stored.entries) {
          if (item.value is Map<String, dynamic>) {
            details[item.key] = item.value as Map<String, dynamic>;
          }
        }
      }
    }
    for (final id in selected) {
      final existing = entries[id];
      if (existing != null &&
          existing['questions'] is List &&
          existing['questionDetails'] is Map) {
        output.add(existing);
        continue;
      }
      final ref = user.collection('CustomTest').doc(id);
      final test = (await ref.get(server)).data();
      if (test == null || test['status'] != 'completed') {
        throw StateError('Completed test missing: $id');
      }
      final questions =
          (await ref
                  .collection('Questions')
                  .orderBy('questionNumber')
                  .get(server))
              .docs
              .map((d) => <String, dynamic>{...d.data(), 'id': d.id})
              .toList();
      if (questions.length != test['totalQuestions']) {
        throw StateError('Incomplete questions: $id');
      }
      final original = <String, Map<String, dynamic>>{};
      for (final q in questions) {
        final r = q['questionRef'];
        if (r is! DocumentReference) {
          throw StateError('Invalid question reference.');
        }
        final data =
            details[r.path] ??
            await (() async {
              final raw = (await r.get(server)).data();
              if (raw is! Map) throw StateError('Original question missing.');
              return Map<String, dynamic>.from(raw);
            })();
        details[r.path] = data;
        original[r.path] = data;
      }
      output.add({
        'testId': id,
        'test': test,
        'result': await resultFor(id),
        'questions': questions,
        'questionDetails': original,
      });
    }
    final current = (await user.get(server)).data();
    if (current == null ||
        current['highScore'] != high ||
        current['testNumber'] != profile['testNumber'] ||
        current['activeTestId'] != profile['activeTestId'] ||
        (await query.count().get()).count != count) {
      throw StateError('History changed during refresh. Please refresh again.');
    }
    await cache.replace(
      uid: uid,
      totalTests: count,
      highScore: high is num ? high : null,
      bestTestId: best,
      tests: output,
    );
  }

  // ==========================================================
  // SESSION STATE
  // ==========================================================

  bool _disposed = false;
  bool _writing = false;
  bool get isWriting => _writing;
  String? _writeError;
  String? get writeError => _writeError;
  DateTime? _lastExpiryAttempt;
  final _validator = ContestSubmitService();
  bool get canSubmit =>
      !_disposed &&
      !_cachedReview &&
      !_loading &&
      _error == null &&
      !_writing &&
      isRunning &&
      _remainingSeconds > 0 &&
      _testData['startedAt'] is Timestamp;

  bool _initialized = false;
  bool _loading = true;

  String? _error;

  String? _uid;

  Future<void>? _initialization;

  Map<String, dynamic> _testData = {};
  Map<String, dynamic> _resultData = {};

  List<Map<String, dynamic>> _questions = [];

  final Map<String, Map<String, dynamic>> _questionCache = {};

  final Map<String, Future<Map<String, dynamic>>> _pendingQuestionLoads = {};

  StreamSubscription<DocumentSnapshot<Map<String, dynamic>>>? _testSubscription;

  StreamSubscription<DocumentSnapshot<Map<String, dynamic>>>?
  _resultSubscription;

  StreamSubscription<QuerySnapshot<Map<String, dynamic>>>?
  _questionsSubscription;

  Timer? _timer;

  int _remainingSeconds = 0;

  bool _testLoaded = false;
  bool _resultLoaded = false;
  bool _questionsLoaded = false;

  // ==========================================================
  // PUBLIC GETTERS
  // ==========================================================

  bool get isLoading => _loading;

  bool get isInitialized => _initialized;

  String? get error => _error;

  String get status => (_testData['status'] ?? 'created').toString();

  bool get isCreated => status == 'created';

  bool get isRunning => status == 'running';

  bool get isCompleted => status == 'completed';

  bool get isExpired =>
      isRunning &&
      _testData['startedAt'] is Timestamp &&
      _remainingSeconds <= 0;

  int get totalQuestions => _readInt(_testData['totalQuestions']);

  int get easyCount => _readInt(_testData['easyCount']);

  int get mediumCount => _readInt(_testData['mediumCount']);

  int get hardCount => _readInt(_testData['hardCount']);

  int get durationMinutes => _readInt(_testData['durationMinutes']);

  int get solvedQuestions => _readInt(_resultData['solvedQuestions']);

  int get unsolvedQuestions =>
      (totalQuestions - solvedQuestions).clamp(0, totalQuestions).toInt();

  double get finalScore => _readDouble(_resultData['finalScore']);

  double get totalPenalty => _readDouble(_resultData['totalPenalty']);

  bool get isPersonalBest => _resultData['isPersonalBest'] == true;

  double get maximumScore => easyCount + mediumCount * 1.5 + hardCount * 2.0;

  int get remainingSeconds => _remainingSeconds;

  List<Map<String, dynamic>> get questions => List.unmodifiable(
    _questions.map((q) => Map<String, dynamic>.unmodifiable(q)),
  );

  Map<String, dynamic> get testData => Map.unmodifiable(_testData);

  Map<String, dynamic> get resultData => Map.unmodifiable(_resultData);

  String get formattedRemainingTime {
    final hours = _remainingSeconds ~/ 3600;

    final minutes = (_remainingSeconds % 3600) ~/ 60;

    final seconds = _remainingSeconds % 60;

    final mm = minutes.toString().padLeft(2, '0');

    final ss = seconds.toString().padLeft(2, '0');

    if (hours > 0) {
      return '${hours.toString().padLeft(2, '0')}:$mm:$ss';
    }

    return '$mm:$ss';
  }

  // ==========================================================
  // FIRESTORE REFERENCES
  // ==========================================================

  DocumentReference<Map<String, dynamic>> get userRef {
    final uid = _uid;

    if (uid == null || FirebaseAuth.instance.currentUser?.uid != uid) {
      throw StateError('Custom Test session is not authenticated.');
    }

    return _db.collection('users').doc(uid);
  }

  DocumentReference<Map<String, dynamic>> get testRef =>
      userRef.collection('CustomTest').doc(testId);

  CollectionReference<Map<String, dynamic>> get questionsRef =>
      testRef.collection('Questions');

  DocumentReference<Map<String, dynamic>> get resultRef =>
      testRef.collection('Result').doc('Score');

  // ==========================================================
  // INITIALIZATION
  // ==========================================================

  Future<void> initialize() {
    if (_disposed) {
      return Future.error(StateError('Session has been disposed.'));
    }

    return _initialization ??= _initialize();
  }

  Future<void> _initialize() async {
    try {
      final user = FirebaseAuth.instance.currentUser;

      if (user == null) {
        throw StateError('Please log in first.');
      }

      _uid = user.uid;

      _loading = true;
      _error = null;

      _safeNotify();

      final cached = await _cache.readTest(user.uid, testId);
      if (_disposed) return;
      if (cached != null &&
          cached['test'] is Map<String, dynamic> &&
          (cached['test'] as Map)['status'] == 'completed' &&
          cached['result'] is Map<String, dynamic> &&
          cached['questions'] is List &&
          cached['questionDetails'] is Map) {
        _testData = Map<String, dynamic>.from(cached['test'] as Map);
        _resultData = Map<String, dynamic>.from(cached['result'] as Map);
        _questions = (cached['questions'] as List)
            .map((q) => Map<String, dynamic>.from(q as Map))
            .toList();
        _questionCache.addAll(
          Map<String, Map<String, dynamic>>.from(
            cached['questionDetails'] as Map,
          ),
        );
        _cachedReview = true;
        _testLoaded = _resultLoaded = _questionsLoaded = true;
        _initialized = true;
        _updateRemainingTime();
        _updateLoadingState();
        _safeNotify();
        return;
      }
      final snapshots = await Future.wait([
        testRef.get(const GetOptions(source: Source.server)),
        resultRef.get(const GetOptions(source: Source.server)),
      ]);

      if (_disposed) return;

      if (!snapshots[0].exists) {
        throw StateError('Custom Test not found.');
      }

      if (!snapshots[1].exists) {
        throw StateError('Test result record not found.');
      }

      _testData = snapshots[0].data()!;
      _resultData = snapshots[1].data()!;

      _testLoaded = true;
      _resultLoaded = true;

      _updateRemainingTime();

      _attachListeners();

      _initialized = true;

      _startTimer();

      _updateLoadingState();

      _safeNotify();
    } catch (error) {
      if (_disposed) return;

      _error = error.toString();
      _loading = false;

      _safeNotify();
    }
  }

  // ==========================================================
  // SHARED FIRESTORE LISTENERS
  // ==========================================================

  void _attachListeners() {
    _testSubscription = testRef.snapshots().listen((snapshot) {
      if (_disposed) return;

      if (!snapshot.exists) {
        _handleError(StateError('Custom Test no longer exists.'));
        return;
      }

      _testData = snapshot.data()!;

      _testLoaded = true;

      _updateRemainingTime();
      _updateLoadingState();

      _safeNotify();
    }, onError: _handleError);

    _resultSubscription = resultRef.snapshots().listen((snapshot) {
      if (_disposed) return;

      if (!snapshot.exists) {
        _handleError(StateError('Result record not found.'));
        return;
      }

      _resultData = snapshot.data()!;

      _resultLoaded = true;

      _updateLoadingState();

      _safeNotify();
    }, onError: _handleError);

    _questionsSubscription = questionsRef
        .orderBy('questionNumber')
        .snapshots()
        .listen((snapshot) {
          if (_disposed) return;

          _questions = snapshot.docs.map((doc) {
            return <String, dynamic>{...doc.data(), 'id': doc.id};
          }).toList();

          _questionsLoaded = true;

          _updateLoadingState();

          _safeNotify();
        }, onError: _handleError);
  }

  void _updateLoadingState() {
    if (_testLoaded && _resultLoaded && _questionsLoaded) {
      _loading = false;
    }
  }

  // ==========================================================
  // COUNTDOWN TIMER
  // ==========================================================

  void _startTimer() {
    _timer?.cancel();

    _timer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (_disposed) return;

      final previous = _remainingSeconds;

      _updateRemainingTime();

      if (isExpired && !_writing && !_loading && _error == null) {
        final now = DateTime.now();
        if (_lastExpiryAttempt == null ||
            now.difference(_lastExpiryAttempt!) >=
                const Duration(seconds: 15)) {
          _lastExpiryAttempt = now;
          unawaited(endTest(expiredOnly: true).catchError((Object _) {}));
        }
      }
      if (previous != _remainingSeconds) {
        _safeNotify();
      }
    });
  }

  void _updateRemainingTime() {
    if (isCompleted) {
      _remainingSeconds = 0;
      return;
    }

    if (isCreated) {
      _remainingSeconds = durationMinutes * 60;
      return;
    }

    final startedAt = _testData['startedAt'];

    if (startedAt is! Timestamp) {
      _remainingSeconds = 0;
      return;
    }

    final deadline = startedAt.toDate().add(Duration(minutes: durationMinutes));

    final remainingMilliseconds = deadline
        .difference(DateTime.now())
        .inMilliseconds;

    _remainingSeconds = remainingMilliseconds <= 0
        ? 0
        : (remainingMilliseconds / 1000).ceil();
  }

  // ==========================================================
  // FIND TEST QUESTION
  // ==========================================================

  Map<String, dynamic>? getQuestion(String questionId) {
    for (final question in _questions) {
      if (question['id'] == questionId) {
        return Map<String, dynamic>.unmodifiable(question);
      }
    }

    return null;
  }

  // ==========================================================
  // ORIGINAL QUESTION CACHE
  // ==========================================================

  Future<Map<String, dynamic>> loadQuestionDetails(String questionId) {
    if (_disposed) {
      return Future.error(StateError('Session has been disposed.'));
    }

    final question = getQuestion(questionId);

    if (question == null) {
      return Future.error(StateError('Question not found.'));
    }

    final reference = question['questionRef'];

    if (reference is! DocumentReference) {
      return Future.error(StateError('Invalid question reference.'));
    }

    final cacheKey = reference.path;

    final cached = _questionCache[cacheKey];

    if (cached != null) {
      return Future.value(Map<String, dynamic>.unmodifiable(cached));
    }

    final pending = _pendingQuestionLoads[cacheKey];

    if (pending != null) {
      return pending;
    }

    final future = _fetchQuestionDetails(reference, cacheKey);

    _pendingQuestionLoads[cacheKey] = future;

    return future;
  }

  Future<Map<String, dynamic>> _fetchQuestionDetails(
    DocumentReference reference,
    String cacheKey,
  ) async {
    try {
      final snapshot = await reference.get(
        const GetOptions(source: Source.server),
      );

      if (!snapshot.exists) {
        throw StateError('Original question is no longer available.');
      }

      final rawData = snapshot.data();

      if (rawData is! Map) {
        throw StateError('Invalid question data.');
      }

      final data = Map<String, dynamic>.from(rawData);

      if (!_disposed) {
        _questionCache[cacheKey] = data;
      }

      return Map<String, dynamic>.unmodifiable(data);
    } finally {
      _pendingQuestionLoads.remove(cacheKey);
    }
  }

  // ==========================================================
  // QUESTION PROGRESS
  // ==========================================================

  bool isQuestionSolved(String questionId) {
    final question = getQuestion(questionId);

    return question?['status'] == 'Solved';
  }

  int getPenaltyCount(String questionId) {
    final question = getQuestion(questionId);

    return _readInt(question?['penaltyCount']);
  }

  double getQuestionPenalty(String questionId) {
    final question = getQuestion(questionId);

    if (question == null) return 0;

    return _readInt(question['penaltyCount']) *
        _readDouble(question['penaltyScore']);
  }

  double getQuestionScore(String questionId) {
    final question = getQuestion(questionId);

    if (question == null) return 0;

    final earned = question['status'] == 'Solved'
        ? _readDouble(question['maximumScore'])
        : 0.0;

    final penalty = getQuestionPenalty(questionId);

    return ((earned - penalty) * 100).round() / 100;
  }

  // ==========================================================
  // START, SUBMISSION AND COMPLETION
  // ==========================================================

  bool _deadlinePassed(Map<String, dynamic> data) {
    final started = data['startedAt'];
    if (started is! Timestamp) return true;
    return !DateTime.now().isBefore(
      started.toDate().add(
        Duration(minutes: _readInt(data['durationMinutes'])),
      ),
    );
  }

  Future<void> startTest() async {
    await initialize();
    if (_disposed ||
        _cachedReview ||
        _writing ||
        _error != null ||
        !_initialized) {
      throw StateError('Test session is unavailable.');
    }
    _writing = true;
    _writeError = null;
    _safeNotify();
    try {
      final user = userRef;
      final test = testRef;
      await _db.runTransaction((tx) async {
        final profile = (await tx.get(user)).data();
        final data = (await tx.get(test)).data();
        if (profile == null ||
            data == null ||
            profile['activeTestId'] != testId) {
          throw StateError('No active test found.');
        }
        if (data['status'] == 'running') return;
        if (data['status'] != 'created') {
          throw StateError('Test cannot be started.');
        }
        tx.update(test, {
          'status': 'running',
          'startedAt': FieldValue.serverTimestamp(),
        });
      });
    } catch (e) {
      _writeError = e.toString();
      rethrow;
    } finally {
      _writing = false;
      _safeNotify();
    }
  }

  Future<CustomTestSubmissionResult> submitAnswer({
    required String questionId,
    required String submittedAnswer,
  }) async {
    if (!canSubmit) {
      return const CustomTestSubmissionResult(
        CustomTestSubmissionStatus.closed,
        'Submissions are unavailable.',
      );
    }
    final answer = submittedAnswer.trim();
    if (answer.isEmpty) {
      return const CustomTestSubmissionResult(
        CustomTestSubmissionStatus.invalidFormat,
        'Please enter your answer.',
      );
    }
    _writing = true;
    _writeError = null;
    _safeNotify();
    try {
      final test = testRef;
      final question = questionsRef.doc(questionId);
      final result = resultRef;
      return await _db.runTransaction<CustomTestSubmissionResult>((tx) async {
        final t = (await tx.get(test)).data();
        final q = (await tx.get(question)).data();
        final r = (await tx.get(result)).data();
        if (t == null || q == null || r == null) {
          throw StateError('Test records are missing.');
        }
        if (t['status'] != 'running' || _deadlinePassed(t)) {
          return const CustomTestSubmissionResult(
            CustomTestSubmissionStatus.closed,
            'Test has ended.',
          );
        }
        final count = _readInt(q['penaltyCount']);
        if (q['status'] == 'Solved') {
          return CustomTestSubmissionResult(
            CustomTestSubmissionStatus.alreadySolved,
            'Already solved.',
            penaltyCount: count,
          );
        }
        final ref = q['questionRef'];
        if (ref is! DocumentReference ||
            !RegExp(
              r'^Common_questions/[^/]+/questions/[^/]+$',
            ).hasMatch(ref.path)) {
          throw StateError('Invalid original question reference.');
        }
        final original = (await tx.get(ref)).data();
        if (original is! Map) throw StateError('Original question is missing.');
        final type = (original['answerType'] ?? '').toString();
        final correct = (original['correctAnswer'] ?? '').toString().trim();
        if (type.isEmpty || correct.isEmpty) {
          throw StateError('Answer information is missing.');
        }
        if (!_validator.isValidFormat(answer, type)) {
          return const CustomTestSubmissionResult(
            CustomTestSubmissionStatus.invalidFormat,
            'Invalid answer format.',
          );
        }
        String mixed(String value) => value.replaceFirstMapped(
          RegExp(r'^(\d+)\s*-\s*(\d+\s*/\s*\d+)$'),
          (m) => '${m[1]} ${m[2]}',
        );
        final right = _validator.isCorrectAnswer(
          mixed(answer),
          mixed(correct),
          type,
        );
        final marks = _readDouble(q['maximumScore']);
        final penalty = _readDouble(q['penaltyScore']);
        final score =
            ((_readDouble(r['finalScore']) * 100).round() +
                (right ? (marks * 100).round() : -(penalty * 100).round())) /
            100;
        final totalPenalty =
            ((_readDouble(r['totalPenalty']) * 100).round() +
                (right ? 0 : (penalty * 100).round())) /
            100;
        if (_deadlinePassed(t)) {
          return const CustomTestSubmissionResult(
            CustomTestSubmissionStatus.closed,
            'Test has ended.',
          );
        }
        tx.update(
          question,
          right ? {'status': 'Solved'} : {'penaltyCount': count + 1},
        );
        tx.update(result, {
          'finalScore': score,
          'totalPenalty': totalPenalty,
          'solvedQuestions': _readInt(r['solvedQuestions']) + (right ? 1 : 0),
        });
        return CustomTestSubmissionResult(
          right
              ? CustomTestSubmissionStatus.correct
              : CustomTestSubmissionStatus.incorrect,
          right ? 'Correct answer!' : 'Incorrect answer. Try again!',
          awardedMark: right ? marks : 0,
          penaltyMark: right ? 0 : penalty,
          penaltyCount: right ? count : count + 1,
          finalScore: score,
        );
      });
    } catch (e) {
      _writeError = e.toString();
      return CustomTestSubmissionResult(
        CustomTestSubmissionStatus.error,
        'Submission failed: $e',
      );
    } finally {
      _writing = false;
      _safeNotify();
    }
  }

  Future<void> endTest({bool expiredOnly = false}) async {
    if (_disposed || _cachedReview || _writing || !_initialized) return;
    bool completed = false;
    _writing = true;
    _writeError = null;
    _safeNotify();
    try {
      final user = userRef;
      final test = testRef;
      final result = resultRef;
      completed = await _db.runTransaction<bool>((tx) async {
        final t = (await tx.get(test)).data();
        final u = (await tx.get(user)).data();
        final r = (await tx.get(result)).data();
        if (t == null || u == null || r == null) {
          throw StateError('Test records are missing.');
        }
        if (t['status'] == 'completed') return true;
        if (t['status'] != 'running' || u['activeTestId'] != testId) {
          throw StateError('Test is not running.');
        }
        if (expiredOnly && !_deadlinePassed(t)) return false;
        final score = _readDouble(r['finalScore']);
        final high = u['highScore'];
        final isPersonalBest = high is! num || score > high;
        tx.update(result, {'isPersonalBest': isPersonalBest});
        tx.update(test, {
          'status': 'completed',
          'endedAt': FieldValue.serverTimestamp(),
        });
        tx.update(user, {
          'activeTestId': null,
          'highScore': high is num && high > score ? high : score,
          if (isPersonalBest) 'bestTestId': testId,
        });
        return true;
      });
    } catch (e) {
      _writeError = e.toString();
      rethrow;
    } finally {
      _writing = false;
      _safeNotify();
    }
    final uid = _uid;
    if (completed && uid != null) {
      try {
        await syncCompletedTests(uid);
      } catch (error) {
        debugPrint('Custom Test cache refresh failed: $error');
      }
    }
  }

  // ==========================================================
  // SAFE VALUE CONVERSION
  // ==========================================================

  int _readInt(dynamic value) {
    if (value is num) {
      return value.toInt();
    }

    return int.tryParse(value?.toString() ?? '') ?? 0;
  }

  double _readDouble(dynamic value) {
    if (value is num) {
      return value.toDouble();
    }

    return double.tryParse(value?.toString() ?? '') ?? 0.0;
  }

  // ==========================================================
  // ERROR HANDLING
  // ==========================================================

  void _handleError(Object error) {
    if (_disposed) return;

    _error = error.toString();
    _loading = false;

    _safeNotify();
  }

  void _safeNotify() {
    if (!_disposed) {
      notifyListeners();
    }
  }

  // ==========================================================
  // DISPOSE SESSION
  // ==========================================================

  @override
  void dispose() {
    _disposed = true;

    _timer?.cancel();

    _testSubscription?.cancel();
    _resultSubscription?.cancel();
    _questionsSubscription?.cancel();

    _questionCache.clear();
    _pendingQuestionLoads.clear();

    super.dispose();
  }
}
