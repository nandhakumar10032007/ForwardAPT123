
import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';

class ContestSessionService extends ChangeNotifier {
  ContestSessionService({
    required this.contestId,
    required this.isPracticeMode,
    FirebaseFirestore? firestore,
    FirebaseAuth? auth,
  })  : _firestore = firestore ?? FirebaseFirestore.instance,
        _auth = auth ?? FirebaseAuth.instance {
    _uid = _auth.currentUser?.uid;
  }

  final String contestId;
  final bool isPracticeMode;

  final FirebaseFirestore _firestore;
  final FirebaseAuth _auth;

  late final String? _uid;

  StreamSubscription<QuerySnapshot<Map<String, dynamic>>>?
      _questionsSubscription;

  StreamSubscription<QuerySnapshot<Map<String, dynamic>>>?
      _progressSubscription;

  StreamSubscription<User?>? _authSubscription;

  Future<void>? _initializationFuture;

  bool _disposed = false;
  bool _sessionInvalid = false;
  bool _questionsLoading = true;
  bool _progressLoading = true;
  bool _hasOriginalRegistration = false;

  Object? _questionsError;
  Object? _progressError;

  List<QueryDocumentSnapshot<Map<String, dynamic>>>
      _questions = [];

  Map<String, Map<String, dynamic>> _progress = {};

  // =========================================================
  // PUBLIC GETTERS
  // =========================================================

  String? get uid => _uid;

  bool get isDisposed => _disposed;

  bool get questionsLoading => _questionsLoading;

  bool get progressLoading => _progressLoading;

  bool get isLoading =>
      _questionsLoading || _progressLoading;

  bool get hasOriginalRegistration =>
      _hasOriginalRegistration;

  Object? get questionsError => _questionsError;

  Object? get progressError => _progressError;

  bool get hasError =>
      _questionsError != null || _progressError != null;

  List<QueryDocumentSnapshot<Map<String, dynamic>>>
      get questions => List.unmodifiable(_questions);

  Map<String, Map<String, dynamic>> get progress =>
      Map.unmodifiable(
        _progress.map(
          (key, value) => MapEntry(
            key,
            Map<String, dynamic>.unmodifiable(value),
          ),
        ),
      );

  bool get _isSessionValid =>
      !_disposed &&
      !_sessionInvalid &&
      _uid != null &&
      _auth.currentUser?.uid == _uid;

  // =========================================================
  // FIRESTORE REFERENCES
  // =========================================================

  DocumentReference<Map<String, dynamic>> get _contestRef =>
      _firestore
          .collection('Contest_Questions')
          .doc(contestId);

  DocumentReference<Map<String, dynamic>>
      get _registrationRef =>
          _contestRef
              .collection('Registered')
              .doc(_uid!);

  // =========================================================
  // INITIALIZE SESSION
  // =========================================================

  Future<void> initialize() {
    if (_disposed) {
      return Future<void>.value();
    }

    return _initializationFuture ??= _initializeSession();
  }

  Future<void> _initializeSession() async {
    if (!_isSessionValid) {
      _invalidateSession();
      return;
    }

    _authSubscription = _auth.authStateChanges().listen(
      (user) {
        if (user?.uid != _uid) {
          _invalidateSession();
        }
      },
    );

    _questionsLoading = true;
    _progressLoading = true;
    _questionsError = null;
    _progressError = null;

    _safeNotify();

    try {
      // Practice mode requires only one registration check.
      // Non-participants may practice questions but cannot
      // access historical personal contest progress.

      if (isPracticeMode) {
        final registration = await _registrationRef.get();

        if (!_isSessionValid) return;

        _hasOriginalRegistration = registration.exists;
      } else {
        // Live contest entry is already verified by
        // Contest Home before opening the dashboard.
        _hasOriginalRegistration = true;
      }

      if (!_isSessionValid) return;

      _listenToQuestions();

      if (_hasOriginalRegistration) {
        _listenToProgress();
      } else {
        _progress.clear();
        _progressLoading = false;
        _safeNotify();
      }
    } catch (error) {
      if (!_isSessionValid) return;

      _questionsError = error;
      _progressError = error;
      _questionsLoading = false;
      _progressLoading = false;

      _safeNotify();
    }
  }

  // =========================================================
  // SINGLE QUESTION LISTENER
  // =========================================================

  void _listenToQuestions() {
    if (!_isSessionValid ||
        _questionsSubscription != null) {
      return;
    }

    _questionsSubscription = _contestRef
        .collection('Questions')
        .snapshots()
        .listen(
      (snapshot) {
        if (!_isSessionValid) return;

        final documents = [...snapshot.docs];

        documents.sort((a, b) {
          final difficultyComparison =
              _difficultyOrder(
                _difficulty(a.id, a.data()),
              ).compareTo(
                _difficultyOrder(
                  _difficulty(b.id, b.data()),
                ),
              );

          if (difficultyComparison != 0) {
            return difficultyComparison;
          }

          return a.id.compareTo(b.id);
        });

        _questions = documents;
        _questionsLoading = false;
        _questionsError = null;

        _safeNotify();
      },
      onError: (Object error) {
        if (!_isSessionValid) return;

        _questionsError = error;
        _questionsLoading = false;

        _safeNotify();
      },
    );
  }

  // =========================================================
  // SINGLE LIVE PROGRESS LISTENER
  // =========================================================

  void _listenToProgress() {
    if (!_isSessionValid ||
        !_hasOriginalRegistration ||
        _progressSubscription != null) {
      return;
    }

    _progressSubscription = _registrationRef
        .collection('Result')
        .snapshots()
        .listen(
      (snapshot) {
        if (!_isSessionValid) return;

        final updatedProgress =
            <String, Map<String, dynamic>>{};

        for (final document in snapshot.docs) {
          updatedProgress[document.id] = document.data();
        }

        _progress = updatedProgress;
        _progressLoading = false;
        _progressError = null;

        _safeNotify();
      },
      onError: (Object error) {
        if (!_isSessionValid) return;

        _progressError = error;
        _progressLoading = false;

        _safeNotify();
      },
    );
  }

  // =========================================================
  // QUESTION HELPERS
  // =========================================================

  String _difficulty(
    String questionId,
    Map<String, dynamic> data,
  ) {
    final storedDifficulty =
        (data['difficulty'] ?? '').toString().trim();

    if (storedDifficulty.isNotEmpty) {
      return storedDifficulty;
    }

    final id = questionId.toUpperCase();

    if (id.startsWith('M')) return 'Medium';
    if (id.startsWith('H')) return 'Hard';

    return 'Easy';
  }

  int _difficultyOrder(String difficulty) {
    switch (difficulty.trim().toLowerCase()) {
      case 'easy':
        return 0;
      case 'medium':
        return 1;
      case 'hard':
        return 2;
      default:
        return 3;
    }
  }

  int get questionCount => _questions.length;

  QueryDocumentSnapshot<Map<String, dynamic>>?
      getQuestion(String questionId) {
    if (!_isSessionValid) return null;

    for (final question in _questions) {
      if (question.id == questionId) {
        return question;
      }
    }

    return null;
  }

  Map<String, dynamic>? getQuestionData(
    String questionId,
  ) {
    final question = getQuestion(questionId);

    if (question == null) return null;

    return Map<String, dynamic>.unmodifiable(
      question.data(),
    );
  }

  // =========================================================
  // PROGRESS HELPERS
  // =========================================================

  Map<String, dynamic>? getQuestionProgress(
    String questionId,
  ) {
    if (!_isSessionValid) return null;

    final data = _progress[questionId];

    if (data == null) return null;

    return Map<String, dynamic>.unmodifiable(data);
  }

  String getQuestionStatus(String questionId) {
    return (
      getQuestionProgress(questionId)?['Status'] ??
      'Unsolved'
    ).toString();
  }

  bool isSolved(String questionId) {
    return getQuestionStatus(questionId)
            .trim()
            .toLowerCase() ==
        'solved';
  }

  int getPenaltyCount(String questionId) {
    final rawValue =
        getQuestionProgress(questionId)?['Penalty_Count'];

    final count = rawValue is num
        ? rawValue.toInt()
        : int.tryParse(rawValue?.toString() ?? '') ?? 0;

    return count < 0 ? 0 : count;
  }

  Set<String> get solvedQuestionIds {
    if (!_isSessionValid) return <String>{};

    return Set<String>.unmodifiable(
      _questions
          .where((question) => isSolved(question.id))
          .map((question) => question.id),
    );
  }

  int get solvedCount => solvedQuestionIds.length;

  int get unsolvedCount => questionCount - solvedCount;

  // =========================================================
  // CONTEST SUMMARY
  // =========================================================

  Map<String, dynamic> get summary {
    if (!_isSessionValid) {
      return const <String, dynamic>{};
    }

    return Map<String, dynamic>.unmodifiable(
      _progress['Summary'] ?? <String, dynamic>{},
    );
  }

  double get finalScore {
    final value = summary['Final_Score'];

    if (value is num) {
      return value.toDouble();
    }

    return double.tryParse(value?.toString() ?? '') ?? 0.0;
  }

  // =========================================================
  // SESSION NOTIFICATION
  // =========================================================

  void _safeNotify() {
    if (!_disposed) {
      notifyListeners();
    }
  }

  // =========================================================
  // CANCEL FIRESTORE LISTENERS
  // =========================================================

  void _cancelSubscriptions() {
    final questionsSubscription = _questionsSubscription;
    final progressSubscription = _progressSubscription;
    final authSubscription = _authSubscription;

    _questionsSubscription = null;
    _progressSubscription = null;
    _authSubscription = null;

    if (questionsSubscription != null) {
      unawaited(questionsSubscription.cancel());
    }

    if (progressSubscription != null) {
      unawaited(progressSubscription.cancel());
    }

    if (authSubscription != null) {
      unawaited(authSubscription.cancel());
    }
  }

  // =========================================================
  // CLEAR SESSION ON LOGOUT OR ACCOUNT CHANGE
  // =========================================================

  void _invalidateSession() {
    if (_disposed || _sessionInvalid) return;

    _sessionInvalid = true;

    _cancelSubscriptions();

    _questions.clear();
    _progress.clear();

    _hasOriginalRegistration = false;
    _questionsLoading = false;
    _progressLoading = false;

    _questionsError = StateError(
      'Contest session is no longer valid. Please log in again.',
    );

    _progressError = _questionsError;

    _safeNotify();
  }

  // =========================================================
  // DISPOSE SESSION ON CONTEST EXIT
  // =========================================================

  @override
  void dispose() {
    if (_disposed) return;

    _disposed = true;

    _cancelSubscriptions();

    _questions.clear();
    _progress.clear();

    _initializationFuture = null;

    super.dispose();
  }
}
