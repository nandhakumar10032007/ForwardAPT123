import 'dart:async';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import 'contest_submit_service.dart';

enum GroupTestSubmissionStatus {
  correct,
  incorrect,
  invalidFormat,
  alreadySolved,
  closed,
  error,
}

class GroupTestSubmissionResult {
  final GroupTestSubmissionStatus status;
  final String message;
  final double penaltyMark, awardedMark;
  final int penaltyCount;
  final int freeAttemptsPerQuestion;
  const GroupTestSubmissionResult(
    this.status,
    this.message, {
    this.penaltyMark = 0,
    this.awardedMark = 0,
    this.penaltyCount = 0,
    this.freeAttemptsPerQuestion = 0,
  });
}

/// One instance per group dashboard. The dashboard owns and disposes it.
class GroupTestSessionService extends ChangeNotifier {
  GroupTestSessionService({
    required this.testId,
    required this.teamId,
    FirebaseFirestore? firestore,
    FirebaseAuth? auth,
  }) : _db = firestore ?? FirebaseFirestore.instance,
       _auth = auth ?? FirebaseAuth.instance;
  final String testId, teamId;
  final FirebaseFirestore _db;
  final FirebaseAuth _auth;
  DocumentReference<Map<String, dynamic>> get _test =>
      _db.collection('GroupTest').doc(testId);
  DocumentReference<Map<String, dynamic>> get _team =>
      _test.collection('Teams').doc(teamId);
  Map<String, dynamic>? _group, _teamData;
  List<Map<String, dynamic>>? _questions, _members;
  // Live leaderboard data (independent of submission errors).
  List<Map<String, dynamic>>? _allTeams;
  String? leaderboardError;
  bool get isLeaderboardLoading => _allTeams == null;

  List<Map<String, dynamic>> get allTeams =>
      List<Map<String, dynamic>>.unmodifiable(
        (_allTeams ?? <Map<String, dynamic>>[]).map(
          (team) => Map<String, dynamic>.unmodifiable(team),
        ),
      );

  int _rankingPoints(dynamic value) =>
      value is num && value.isFinite ? (value * 100).round() : 0;

  int _rankingCount(dynamic value) =>
      value is num && value.isFinite ? value.toInt() : 0;

  int _compareTeamPerformance(Map<String, dynamic> a, Map<String, dynamic> b) {
    final scoreComparison = _rankingPoints(
      b['teamScore'],
    ).compareTo(_rankingPoints(a['teamScore']));
    if (scoreComparison != 0) return scoreComparison;
    final solvedComparison = _rankingCount(
      b['totalSolved'],
    ).compareTo(_rankingCount(a['totalSolved']));
    if (solvedComparison != 0) return solvedComparison;
    return _rankingPoints(
      a['totalPenalty'],
    ).compareTo(_rankingPoints(b['totalPenalty']));
  }

  List<Map<String, dynamic>> get rankedTeams {
    final teams = allTeams.toList();
    teams.sort((a, b) {
      final comparison = _compareTeamPerformance(a, b);
      if (comparison != 0) return comparison;
      return a['teamId'].toString().compareTo(b['teamId'].toString());
    });
    final ranked = <Map<String, dynamic>>[];
    int rank = 0;
    for (int i = 0; i < teams.length; i++) {
      if (i == 0 || _compareTeamPerformance(teams[i - 1], teams[i]) != 0) {
        rank = i + 1;
      }
      ranked.add({...teams[i], 'rank': rank});
    }
    return ranked;
  }

  final _subscriptions = <StreamSubscription<dynamic>>[];
  final _details = <String, Future<Map<String, dynamic>>>{};
  final _errors = <String, String>{};
  Timer? _clock, _heartbeat;
  bool _initialized = false, _disposed = false;
  String? _viewing;
  Future<void> _presenceQueue = Future<void>.value();
  String? presenceError;
  String? get error => _errors.isEmpty ? null : _errors.values.first;
  bool get isLoading =>
      _group == null ||
      _teamData == null ||
      _questions == null ||
      _members == null;
  bool _finishing = false;
  bool _cleanupDone = false;
  DateTime? _nextCompletionAttempt;
  String? completionError;

  /// Also callable by Custom Test Home before resuming an old test.
  /// Returns false for a test that has not expired.
  static Future<bool> finalizeExpiredTest({
    required String testId,
    FirebaseFirestore? firestore,
    FirebaseAuth? auth,
  }) async {
    final db = firestore ?? FirebaseFirestore.instance;
    final account = auth ?? FirebaseAuth.instance;
    final uid = account.currentUser?.uid;
    if (uid == null) throw StateError('Please sign in.');
    final test = db.collection('GroupTest').doc(testId);
    final completed = await db.runTransaction<bool>((tx) async {
      final g = (await tx.get(test)).data();
      if (g == null) throw StateError('Group Test not found.');
      if (g['status'] == 'completed') return true;
      final start = g['startedAt'];
      final duration = g['durationMinutes'];
      if (g['status'] != 'started' ||
          start is! Timestamp ||
          duration is! int ||
          duration <= 0 ||
          DateTime.now().isBefore(
            start.toDate().add(Duration(minutes: duration)),
          )) {
        return false;
      }
      if (account.currentUser?.uid != uid) {
        throw StateError('Signed-in user changed.');
      }
      tx.update(test, {
        'status': 'completed',
        'endedAt': FieldValue.serverTimestamp(),
        'endReason': 'timeout',
      });
      return true;
    });
    if (!completed) return false;

    // Separate profile transactions keep rule access counts bounded and
    // avoid clearing a newer test if a participant has already moved on.
    final profiles = await db
        .collection('users')
        .where('activeGroupTestId', isEqualTo: testId)
        .get(const GetOptions(source: Source.server));
    final ordered = profiles.docs.toList()
      ..sort((a, b) => (a.id == uid ? 1 : 0).compareTo(b.id == uid ? 1 : 0));
    for (final profile in ordered) {
      if (account.currentUser?.uid != uid) {
        throw StateError('Signed-in user changed.');
      }
      await db.runTransaction<void>((tx) async {
        final current = (await tx.get(profile.reference)).data();
        if (current?['activeGroupTestId'] != testId) return;
        tx.update(profile.reference, {
          'activeGroupTestId': null,
          'activeGroupTeamId': null,
        });
      });
    }
    return true;
  }

  Future<void> _checkCompletion() async {
    if (_disposed || _finishing || _cleanupDone || _submitting) return;
    final g = _group;
    if (g == null) return;
    final start = g['startedAt'];
    final duration = g['durationMinutes'];
    final expired =
        g['status'] == 'started' &&
        start is Timestamp &&
        duration is int &&
        duration > 0 &&
        remainingSeconds == 0;
    if (!expired && g['status'] != 'completed') return;
    final now = DateTime.now();
    if (_nextCompletionAttempt?.isAfter(now) ?? false) return;
    _finishing = true;
    try {
      _cleanupDone = await finalizeExpiredTest(
        testId: testId,
        firestore: _db,
        auth: _auth,
      );
      completionError = null;
    } catch (e, stack) {
      completionError = 'Group Test completion failed: $e';
      debugPrint('$completionError\n$stack');
    } finally {
      _finishing = false;
      _nextCompletionAttempt = DateTime.now().add(const Duration(seconds: 30));
      _notify();
    }
  }
  // ==========================================================
  // LIVE GROUP TEST RESULT DATA
  // ==========================================================

  Map<String, dynamic> get groupData =>
      Map<String, dynamic>.unmodifiable(_group ?? <String, dynamic>{});

  Map<String, dynamic> get teamData =>
      Map<String, dynamic>.unmodifiable(_teamData ?? <String, dynamic>{});

  List<Map<String, dynamic>> get members =>
      List<Map<String, dynamic>>.unmodifiable(
        (_members ?? <Map<String, dynamic>>[]).map(
          (member) => Map<String, dynamic>.unmodifiable(member),
        ),
      );

  String? get currentUserId => _auth.currentUser?.uid;
  bool get isCompleted => _group?['status'] == 'completed';
  bool get isRunning => _group?['status'] == 'started' && remainingSeconds > 0;
  int get remainingSeconds {
    if (isCompleted) return 0;
    final startedAt = _group?['startedAt'];
    final duration = _group?['durationMinutes'];
    if (startedAt is! Timestamp || duration is! int || duration <= 0) {
      return 0;
    }
    final end = startedAt.toDate().add(Duration(minutes: duration));
    final ms = end.difference(DateTime.now()).inMilliseconds;
    return ms <= 0 ? 0 : (ms / 1000).ceil();
  }

  String get formattedRemainingTime {
    final s = remainingSeconds;
    String pad(int n) => n.toString().padLeft(2, '0');
    return '${pad(s ~/ 3600)}:${pad(s ~/ 60 % 60)}:${pad(s % 60)}';
  }

  List<Map<String, dynamic>> get questions => (_questions ?? []).map((q) {
    final id = q['id'];
    final solved = _teamData?['solvedQuestions'];
    final wrong = _teamData?['wrongAttempts'];
    return <String, dynamic>{
      ...q,
      'status': solved is List && solved.contains(id) ? 'Solved' : 'Unsolved',
      'penaltyCount': wrong is Map ? (wrong[id] ?? 0) : 0,
    };
  }).toList();
  void _notify() {
    if (!_disposed) notifyListeners();
  }

  void _listen<T>(String key, Stream<T> stream, void Function(T) apply) {
    _subscriptions.add(
      stream.listen(
        (value) {
          if (_disposed) return;
          _errors.remove(key);
          apply(value);
          _notify();
        },
        onError: (Object e) {
          _errors[key] = '$key: $e';
          _notify();
        },
      ),
    );
  }

  void initialize() {
    if (_initialized || _disposed) return;
    _initialized = true;
    _listen('Test', _test.snapshots(), (s) {
      _group = s.data();
      if (_group == null) {
        _errors['Test'] = 'Group test not found.';
      }
      if (!isRunning && _viewing != null) {
        unawaited(setViewingQuestion(null));
      }
      unawaited(_checkCompletion());
    });
    _listen('Team', _team.snapshots(), (s) {
      _teamData = s.data();
      if (_teamData == null) {
        _errors['Team'] = 'Team not found.';
      } else if (!(_teamData!['memberUids'] is List &&
          (_teamData!['memberUids'] as List).contains(
            _auth.currentUser?.uid,
          ))) {
        _errors['Team'] = 'You are not a member of this team.';
      }
    });
    _listen(
      'Questions',
      _test.collection('Questions').orderBy('questionNumber').snapshots(),
      (s) {
        _questions = s.docs
            .map((d) => <String, dynamic>{...d.data(), 'id': d.id})
            .toList();
      },
    );
    _listen('Members', _team.collection('Members').snapshots(), (s) {
      _members = s.docs
          .map((d) => <String, dynamic>{...d.data(), 'uid': d.id})
          .toList();
    });
    // Live leaderboard listener; cancelled by the existing dispose method.
    _subscriptions.add(
      _test
          .collection('Teams')
          .snapshots()
          .listen(
            (snapshot) {
              if (_disposed) return;
              leaderboardError = null;
              _allTeams = snapshot.docs
                  .map(
                    (doc) => <String, dynamic>{...doc.data(), 'teamId': doc.id},
                  )
                  .toList();
              _notify();
            },
            onError: (Object error) {
              if (_disposed) return;
              leaderboardError = error.toString();
              _notify();
            },
          ),
    );
    _clock = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!isRunning && _viewing != null) unawaited(setViewingQuestion(null));
      unawaited(_checkCompletion());
      _notify();
    });
    _heartbeat = Timer.periodic(const Duration(seconds: 60), (_) {
      if (_viewing != null && isRunning) unawaited(_publishPresence(_viewing));
    });
  }

  Future<Map<String, dynamic>> loadQuestionDetails(String id) async {
    final future = _details.putIfAbsent(id, () async {
      final q = (_questions ?? []).firstWhere((q) => q['id'] == id);
      final ref = q['questionRef'];
      if (ref is! DocumentReference) {
        throw StateError('Invalid question reference');
      }
      final snapshot = await ref.get();
      final data = snapshot.data();
      if (data is! Map) throw StateError('Question not found');
      return Map<String, dynamic>.from(data);
    });
    try {
      return await future;
    } catch (_) {
      if (identical(_details[id], future)) _details.remove(id);
      rethrow;
    }
  }

  List<String> viewers(String id) {
    if (!isRunning) return [];
    final now = DateTime.now();
    final currentUid = _auth.currentUser?.uid;
    final names = <String>[];
    for (final member in _members ?? []) {
      final uid = member['uid'];
      final name = (member['userName'] ?? uid).toString();
      if (uid == currentUid) {
        if (_viewing == id) names.add('$name (You)');
        continue;
      }
      final seen = member['lastSeenAt'];
      if (member['currentQuestionId'] == id &&
          seen is Timestamp &&
          now.difference(seen.toDate()).inSeconds < 90) {
        names.add(name);
      }
    }
    return names;
  }

  Future<void> setViewingQuestion(String? id) async {
    if (_disposed) return;
    if (id != null && (!isRunning || !questions.any((q) => q['id'] == id))) {
      return;
    }
    if (_viewing == id && presenceError == null) return;
    _viewing = id;
    _notify();
    await _publishPresence(id);
  }

  Future<void> _publishPresence(String? id) {
    final uid = _auth.currentUser?.uid;
    if (uid == null) return Future<void>.value();
    _presenceQueue = _presenceQueue.then((_) async {
      try {
        await _team.collection('Members').doc(uid).update({
          'currentQuestionId': id,
          'lastSeenAt': FieldValue.serverTimestamp(),
        });
        presenceError = null;
      } catch (e) {
        presenceError = 'Could not update viewing status: $e';
      }
      _notify();
    });
    return _presenceQueue;
  }

  final _validator = ContestSubmitService();
  bool _submitting = false;
  bool get isSubmitting => _submitting;
  String? submissionError;
  bool get canSubmit =>
      !_disposed && !isLoading && error == null && !_submitting && isRunning;

  bool _live(Map<String, dynamic> g) {
    final start = g['startedAt'];
    final duration = g['durationMinutes'];
    return g['status'] == 'started' &&
        start is Timestamp &&
        duration is int &&
        duration > 0 &&
        DateTime.now().isBefore(
          start.toDate().add(Duration(minutes: duration)),
        );
  }

  Future<GroupTestSubmissionResult> submitAnswer({
    required String questionId,
    required String submittedAnswer,
  }) async {
    const closed = GroupTestSubmissionResult(
      GroupTestSubmissionStatus.closed,
      'Submissions are unavailable.',
    );
    if (!canSubmit) return closed;
    final uid = _auth.currentUser?.uid;
    if (uid == null) return closed;
    final answer = submittedAnswer.trim();
    if (answer.isEmpty) {
      return const GroupTestSubmissionResult(
        GroupTestSubmissionStatus.invalidFormat,
        'Please enter your answer.',
      );
    }
    _submitting = true;
    submissionError = null;
    _notify();
    try {
      final member = _team.collection('Members').doc(uid);
      return await _db.runTransaction<GroupTestSubmissionResult>((tx) async {
        final g = (await tx.get(_test)).data();
        final t = (await tx.get(_team)).data();
        final m = (await tx.get(member)).data();
        final q = (await tx.get(
          _test.collection('Questions').doc(questionId),
        )).data();
        if (g == null || t == null || m == null || q == null) {
          throw StateError('Group Test records missing.');
        }
        if (!_live(g) ||
            t['status'] != 'started' ||
            !(t['memberUids'] as List).contains(uid) ||
            _auth.currentUser?.uid != uid) {
          return closed;
        }
        final solved = List<String>.from(t['solvedQuestions'] as List);
        if (solved.contains(questionId)) {
          return const GroupTestSubmissionResult(
            GroupTestSubmissionStatus.alreadySolved,
            'Already solved by your team.',
          );
        }
        final ref = q['questionRef'];
        if (ref is! DocumentReference ||
            !RegExp(
              r'^Common_questions/[^/]+/questions/[^/]+$',
            ).hasMatch(ref.path)) {
          throw StateError('Invalid original question reference.');
        }
        final d = (await tx.get(ref)).data();
        if (d is! Map) throw StateError('Original question missing.');
        final type = (d['answerType'] ?? '').toString();
        final correct = (d['correctAnswer'] ?? '').toString().trim();
        if (type.isEmpty || correct.isEmpty) {
          throw StateError('Answer information missing.');
        }
        if (!_validator.isValidFormat(answer, type)) {
          return const GroupTestSubmissionResult(
            GroupTestSubmissionStatus.invalidFormat,
            'Invalid answer format.',
          );
        }
        final ok = _validator.isCorrectAnswer(answer, correct, type);
        final wrong = Map<String, dynamic>.from(t['wrongAttempts'] as Map);
        final previous = (wrong[questionId] as int? ?? 0);
        final count = previous + (ok ? 0 : 1);
        final penalty = !ok && count > (t['freeAttemptsPerQuestion'] as int)
            ? (q['penaltyScore'] as num).toDouble()
            : 0.0;
        final delta = ok ? (q['maximumScore'] as num).toDouble() : -penalty;
        final personal = List<String>.from(m['solved'] as List);
        if (ok) {
          solved.add(questionId);
          personal.add(questionId);
        } else {
          wrong[questionId] = count;
        }
        final field = '${q['difficulty'].toString().toLowerCase()}Penalty';
        if (!_live(g) || _auth.currentUser?.uid != uid) return closed;
        final stamp = FieldValue.serverTimestamp();
        final teamFinished = ok && solved.length == g['totalQuestions'];
        if (teamFinished) {
          final completedTeams = (g['completedTeams'] as int) + 1;
          final teamCount = g['teamCount'] as int;
          if (completedTeams > teamCount) {
            throw StateError('Invalid completed team count.');
          }
          tx.update(_test, {
            'completedTeams': completedTeams,
            if (completedTeams == teamCount) ...{
              'status': 'completed',
              'endedAt': stamp,
              'endReason': 'allTeamsSolved',
            },
          });
        }
        tx.update(_team, {
          if (teamFinished) ...{'status': 'completed', 'completedAt': stamp},
          'solvedQuestions': solved,
          'wrongAttempts': wrong,
          'totalSolved': solved.length,
          'teamScore': (t['teamScore'] as num) + delta,
          'totalPenalty': (t['totalPenalty'] as num) + penalty,
          'lastSubmission': stamp,
          'lastSubmissionQuestionId': questionId,
        });
        tx.update(member, {
          'solved': personal,
          'solvedCount': personal.length,
          'score': (m['score'] as num) + delta,
          'totalPenalty': (m['totalPenalty'] as num) + penalty,
          field: (m[field] as num) + penalty,
          'lastSubmission': stamp,
        });
        return GroupTestSubmissionResult(
          ok
              ? GroupTestSubmissionStatus.correct
              : GroupTestSubmissionStatus.incorrect,
          ok ? 'Correct answer!' : 'Wrong answer.',
          penaltyMark: penalty,
          awardedMark: ok ? delta : 0.0,
          penaltyCount: count,
          freeAttemptsPerQuestion: t['freeAttemptsPerQuestion'] as int,
        );
      });
    } catch (e, stack) {
      submissionError = e.toString();
      debugPrint('Group Test submission failed: $e\n$stack');
      return GroupTestSubmissionResult(
        GroupTestSubmissionStatus.error,
        'Submission failed: $e',
      );
    } finally {
      _submitting = false;
      _notify();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _clock?.cancel();
    _heartbeat?.cancel();
    if (_viewing != null) {
      _viewing = null;
      unawaited(_publishPresence(null));
    }
    for (final s in _subscriptions) {
      unawaited(s.cancel());
    }
    super.dispose();
  }
}
