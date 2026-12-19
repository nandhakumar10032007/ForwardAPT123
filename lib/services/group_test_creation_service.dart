import 'dart:math';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';

import '../Topics.dart';
import 'group_test_lobby_service.dart';

// ==========================================================
// GROUP TEST CREATION RESULT
// ==========================================================

class GroupTestCreationResult {
  final String testId;
  final String teamCode;

  const GroupTestCreationResult({required this.testId, required this.teamCode});
}

// ==========================================================
// TEAM CODE COLLISION
// ==========================================================

class _TeamCodeCollision implements Exception {
  const _TeamCodeCollision();
}

// ==========================================================
// GROUP TEST CREATION SERVICE
// ==========================================================

class GroupTestCreationService {
  final FirebaseFirestore _db = FirebaseFirestore.instance;
  final FirebaseAuth _auth = FirebaseAuth.instance;

  static const int maxParticipants = 24;

  static const List<int> _questionOptions = [10, 15, 20, 25];

  static const List<int> _durationOptions = [30, 45, 60, 90];

  static const List<int> _teamSizeOptions = [1, 2, 3, 4];

  static const String _codeCharacters = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';

  final Random _secureRandom = Random.secure();

  // ========================================================
  // FIRESTORE REFERENCES
  // ========================================================

  String get _uid {
    final user = _auth.currentUser;

    if (user == null) {
      throw StateError('Please log in first.');
    }

    return user.uid;
  }

  DocumentReference<Map<String, dynamic>> _userRef(String uid) {
    return _db.collection('users').doc(uid);
  }

  CollectionReference<Map<String, dynamic>> get _groupTests =>
      _db.collection('GroupTest');

  CollectionReference<Map<String, dynamic>> get _groupTestCodes =>
      _db.collection('GroupTestCodes');

  DocumentReference<Map<String, dynamic>> _counterRef(int year) {
    return _db.collection('Counters').doc('GroupTest_$year');
  }

  bool _hasActiveTest(dynamic value) {
    return value != null && value.toString().trim().isNotEmpty;
  }

  // ========================================================
  // MARKING SYSTEM
  // ========================================================

  double _marks(String difficulty) {
    switch (difficulty) {
      case 'Easy':
        return 1.0;

      case 'Medium':
        return 1.5;

      case 'Hard':
        return 2.0;

      default:
        throw StateError('Invalid difficulty.');
    }
  }

  double _penalty(String difficulty) {
    switch (difficulty) {
      case 'Easy':
        return 0.25;

      case 'Medium':
        return 0.4;

      case 'Hard':
        return 0.5;

      default:
        throw StateError('Invalid difficulty.');
    }
  }

  // ========================================================
  // GENERATE RANDOM TEAM CODE
  // ========================================================

  String _generateTeamCode() {
    return List.generate(
      6,
      (_) => _codeCharacters[_secureRandom.nextInt(_codeCharacters.length)],
    ).join();
  }

  // ========================================================
  // GENERATE GROUP TEST ID
  // Example: GT26N01
  // ========================================================

  String _generateTestId({
    required int year,
    required String username,
    required int testNumber,
  }) {
    final name = username.trim();

    if (name.isEmpty) {
      throw StateError('Invalid username.');
    }

    final firstLetter = name[0].toUpperCase();

    if (!RegExp(r'^[A-Z]$').hasMatch(firstLetter)) {
      throw StateError('Username must begin with an English letter.');
    }

    final shortYear = (year % 100).toString().padLeft(2, '0');

    final number = testNumber.toString().padLeft(2, '0');

    return 'GT$shortYear$firstLetter$number';
  }

  // ========================================================
  // VALIDATE CONFIGURATION
  // ========================================================

  void _validateConfiguration({
    required List<String> topics,
    required int totalQuestions,
    required int easyCount,
    required int mediumCount,
    required int hardCount,
    required int durationMinutes,
    required int teamMaxSize,
  }) {
    if (topics.isEmpty) {
      throw StateError('Please select at least one topic.');
    }

    if (topics.any((topic) => !Topics.all.contains(topic))) {
      throw StateError('Invalid topic selected.');
    }

    if (!_questionOptions.contains(totalQuestions)) {
      throw StateError('Invalid total questions.');
    }

    if (easyCount < 0 || mediumCount < 0 || hardCount < 0) {
      throw StateError('Invalid difficulty count.');
    }

    if (easyCount + mediumCount + hardCount != totalQuestions) {
      throw StateError('Allocated questions must equal total questions.');
    }

    if (!_durationOptions.contains(durationMinutes)) {
      throw StateError('Invalid test duration.');
    }

    if (!_teamSizeOptions.contains(teamMaxSize)) {
      throw StateError('Invalid team maximum size.');
    }
  }

  // ========================================================
  // CHECK ACTIVE SINGLE AND GROUP TEST
  // ========================================================

  void _validateUserAvailability(Map<String, dynamic> userData) {
    if (_hasActiveTest(userData['activeTestId'])) {
      throw StateError(
        'You already have an active Single Test. '
        'Please finish or reset it first.',
      );
    }

    if (_hasActiveTest(userData['activeGroupTestId'])) {
      throw StateError('You already have an active Group Test.');
    }
  }

  // ========================================================
  // SELECT QUESTIONS WITH LIMITED FIRESTORE READS
  // ========================================================

  Future<List<Map<String, dynamic>>> _selectQuestions(
    String difficulty,
    int requiredCount,
    List<String> selectedTopics,
  ) async {
    if (requiredCount == 0) return [];

    final random = Random();

    final topics = selectedTopics.toList()..shuffle(random);

    final questions = <Map<String, dynamic>>[];

    final cursors = <String, DocumentSnapshot<Map<String, dynamic>>>{};

    final exhausted = <String>{};

    while (questions.length < requiredCount &&
        exhausted.length < topics.length) {
      for (final topic in topics) {
        if (questions.length >= requiredCount) break;

        if (exhausted.contains(topic)) continue;

        Query<Map<String, dynamic>> query = _db
            .collection('Common_questions')
            .doc(topic)
            .collection('questions')
            .where('difficulty', isEqualTo: difficulty)
            .orderBy(FieldPath.documentId);

        final cursor = cursors[topic];

        if (cursor != null) {
          query = query.startAfterDocument(cursor);
        }

        final remaining = requiredCount - questions.length;

        final pageSize = min(remaining, 3);

        final snapshot = await query
            .limit(pageSize)
            .get(const GetOptions(source: Source.server));

        if (snapshot.docs.isEmpty) {
          exhausted.add(topic);
          continue;
        }

        cursors[topic] = snapshot.docs.last;

        if (snapshot.docs.length < pageSize) {
          exhausted.add(topic);
        }

        for (final doc in snapshot.docs) {
          questions.add({
            'questionRef': doc.reference,
            'difficulty': difficulty,
            'maximumScore': _marks(difficulty),
            'penaltyScore': _penalty(difficulty),
          });
        }
      }
    }

    if (questions.length != requiredCount) {
      throw StateError(
        'Not enough $difficulty questions. '
        'Required: $requiredCount, '
        'Available: ${questions.length}. '
        'Please select more topics or reduce the count.',
      );
    }

    return questions;
  }

  // ========================================================
  // CREATE GROUP TEST
  // ========================================================

  Future<GroupTestCreationResult> createTest({
    required List<String> topics,
    required int totalQuestions,
    required int easyCount,
    required int mediumCount,
    required int hardCount,
    required int durationMinutes,
    required int teamMaxSize,
  }) async {
    final uid = _uid;
    final userRef = _userRef(uid);

    final selectedTopics = topics.toSet().toList()..sort();

    _validateConfiguration(
      topics: selectedTopics,
      totalQuestions: totalQuestions,
      easyCount: easyCount,
      mediumCount: mediumCount,
      hardCount: hardCount,
      durationMinutes: durationMinutes,
      teamMaxSize: teamMaxSize,
    );

    // Check availability before spending question reads.

    final userSnapshot = await userRef.get(
      const GetOptions(source: Source.server),
    );

    final userData = userSnapshot.data();

    if (userData == null) {
      throw StateError('User profile not found.');
    }

    _validateUserAvailability(userData);

    // Current year in Indian Standard Time.

    final year = DateTime.now()
        .toUtc()
        .add(const Duration(hours: 5, minutes: 30))
        .year;

    final counterRef = _counterRef(year);

    // The administrator creates this document manually.

    final counterSnapshot = await counterRef.get(
      const GetOptions(source: Source.server),
    );

    if (!counterSnapshot.exists) {
      throw StateError(
        'Group Test counter for $year is not initialized. '
        'Please contact the administrator.',
      );
    }

    // Select questions using the existing limited-read method.

    final easyQuestions = await _selectQuestions(
      'Easy',
      easyCount,
      selectedTopics,
    );

    final mediumQuestions = await _selectQuestions(
      'Medium',
      mediumCount,
      selectedTopics,
    );

    final hardQuestions = await _selectQuestions(
      'Hard',
      hardCount,
      selectedTopics,
    );

    final questions = [...easyQuestions, ...mediumQuestions, ...hardQuestions]
      ..shuffle(Random());

    final maximumScore = easyCount * 1.0 + mediumCount * 1.5 + hardCount * 2.0;

    final maxTeams = maxParticipants ~/ teamMaxSize;

    // Retry if a generated Team Code already exists.

    for (int attempt = 0; attempt < 10; attempt++) {
      final teamCode = _generateTeamCode();

      final codeRef = _groupTestCodes.doc(teamCode);

      try {
        return await _db.runTransaction<GroupTestCreationResult>((
          transaction,
        ) async {
          // ==============================================
          // ALL TRANSACTION READS
          // ==============================================

          final freshUserSnapshot = await transaction.get(userRef);

          final freshUserData = freshUserSnapshot.data();

          if (freshUserData == null) {
            throw StateError('User profile not found.');
          }

          // Check again to prevent concurrent creation.

          _validateUserAvailability(freshUserData);

          final username = (freshUserData['userName'] ?? '').toString().trim();

          final freshCounter = await transaction.get(counterRef);

          if (!freshCounter.exists) {
            throw StateError('Group Test counter is not initialized.');
          }

          final currentCount = freshCounter.data()?['count'];

          if (currentCount is! int || currentCount < 0) {
            throw StateError('Invalid Group Test counter.');
          }

          final nextCount = currentCount + 1;

          final testId = _generateTestId(
            year: year,
            username: username,
            testNumber: nextCount,
          );

          final testRef = _groupTests.doc(testId);

          final existingTest = await transaction.get(testRef);

          if (existingTest.exists) {
            throw StateError(
              'Group Test ID already exists. '
              'Please contact the administrator.',
            );
          }

          final existingCode = await transaction.get(codeRef);

          if (existingCode.exists) {
            throw const _TeamCodeCollision();
          }

          final teamRef = testRef.collection('Teams').doc('Team1');

          final memberRef = teamRef.collection('Members').doc(uid);

          // ==============================================
          // 1. INCREMENT GLOBAL YEARLY COUNTER
          // ==============================================

          transaction.update(counterRef, {'count': nextCount});

          // ==============================================
          // 2. RESERVE UNIQUE TEAM CODE
          // ==============================================

          transaction.set(codeRef, {
            'testId': testId,
            'createdAt': FieldValue.serverTimestamp(),
          });

          // ==============================================
          // 3. CREATE MAIN GROUP TEST DOCUMENT
          // ==============================================

          transaction.set(testRef, {
            'testId': testId,
            'mode': 'Group',

            'creator': username,
            'creatorUid': uid,

            'teamCode': teamCode,
            'teamMaxSize': teamMaxSize,
            'maxTeams': maxTeams,
            'maxParticipants': maxParticipants,

            'participantCount': 1,
            'teamCount': 1,
            'nextTeamSerial': 2,
            'blockedUids': <String>[],

            'topics': selectedTopics,

            'totalQuestions': totalQuestions,
            'easyCount': easyCount,
            'mediumCount': mediumCount,
            'hardCount': hardCount,

            'durationMinutes': durationMinutes,
            'maximumScore': maximumScore,

            'status': 'notStarted',

            'createdAt': FieldValue.serverTimestamp(),
            'startedAt': null,
            'endsAt': null,
            'endedAt': null,

            'completedTeams': 0,
            'endReason': null,
          });

          // ==============================================
          // 4. CREATE SHARED QUESTION DOCUMENTS
          // ==============================================

          for (int i = 0; i < questions.length; i++) {
            final questionId = 'Q${(i + 1).toString().padLeft(2, '0')}';

            final questionRef = testRef.collection('Questions').doc(questionId);

            transaction.set(questionRef, {
              ...questions[i],
              'questionNumber': i + 1,
            });
          }

          // ==============================================
          // 5. CREATE TEAM 1
          // ==============================================

          transaction.set(teamRef, {
            'teamId': 'Team1',
            'teamNumber': 1,
            'teamName': 'Team 1',

            'memberCount': 1,
            'memberUids': [uid],

            // Actual size will be frozen when test starts.
            'teamSize': null,
            'freeAttemptsPerQuestion': null,

            'teamScore': 0.0,
            'totalSolved': 0,
            'totalPenalty': 0.0,

            'solvedQuestions': <String>[],
            'wrongAttempts': <String, int>{},

            'lastSubmission': null,

            'status': 'waiting',
            'completedAt': null,
          });

          // ==============================================
          // 6. ADD CREATOR AS FIRST TEAM MEMBER
          // ==============================================

          transaction.set(memberRef, {
            'uid': uid,
            'userName': username,

            'joinedAt': FieldValue.serverTimestamp(),
            'isReady': false,

            'solved': <String>[],
            'solvedCount': 0,

            'easyPenalty': 0.0,
            'mediumPenalty': 0.0,
            'hardPenalty': 0.0,
            'totalPenalty': 0.0,

            'score': 0.0,

            'lastSubmission': null,

            'currentQuestionId': null,
            'lastSeenAt': null,
          });

          // ==============================================
          // 7. SET ACTIVE GROUP TEST
          // ==============================================

          transaction.update(userRef, {
            'activeGroupTestId': testId,
            'activeGroupTeamId': 'Team1',
          });

          return GroupTestCreationResult(testId: testId, teamCode: teamCode);
        });
      } on _TeamCodeCollision {
        // Generate another code without incrementing counter.
        continue;
      }
    }

    throw StateError(
      'Unable to generate a unique Team Code. '
      'Please try again.',
    );
  }

  // ========================================================
  // LOAD EXISTING ACTIVE GROUP TEST
  // ========================================================

  Future<Map<String, dynamic>?> loadActiveTest() async {
    final uid = _uid;

    final userSnapshot = await _userRef(
      uid,
    ).get(const GetOptions(source: Source.server));

    final userData = userSnapshot.data();

    if (userData == null) {
      throw StateError('User profile not found.');
    }

    final activeId = userData['activeGroupTestId'];

    if (!_hasActiveTest(activeId)) {
      return null;
    }

    final testSnapshot = await _groupTests
        .doc(activeId.toString())
        .get(const GetOptions(source: Source.server));

    final testData = testSnapshot.data();

    if (testData == null) {
      throw StateError('Active Group Test record not found.');
    }

    return testData;
  }

  // ========================================================
  // CANCEL GROUP TEST
  // Shared implementation for both Home and Waiting Lobby.
  // ========================================================

  Future<void> cancelTest({required String testId}) async {
    await GroupTestLobbyService(firestore: _db, auth: _auth)
        .cancelTest(testId: testId);
  }
}
