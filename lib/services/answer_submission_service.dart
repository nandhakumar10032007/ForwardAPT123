
import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';

import 'connectivity_service.dart';
import 'offline_submission_service.dart';
import 'question_cache_service.dart';

// ============================================================
// ANSWER SUBMISSION STATUS
// ============================================================

enum AnswerSubmissionStatus {
  invalidFormat,
  correct,
  incorrect,
  questionNotFound,
  notLoggedIn,
  error,
}

// ============================================================
// ANSWER SUBMISSION RESULT
// ============================================================

class AnswerSubmissionResult {
  final AnswerSubmissionStatus status;
  final String message;
  final int aqEarned;

  // True when the answer is correct locally but
  // still awaiting Firebase synchronization.
  final bool isPendingSync;

  // True when Firebase has confirmed the solved record.
  final bool isConfirmed;

  // True when a temporary error allows another sync attempt.
  final bool canRetry;

  const AnswerSubmissionResult({
    required this.status,
    required this.message,
    this.aqEarned = 0,
    this.isPendingSync = false,
    this.isConfirmed = false,
    this.canRetry = false,
  });
}

// ============================================================
// ANSWER SUBMISSION SERVICE
// ============================================================

class AnswerSubmissionService {
  final FirebaseFirestore _firestore =
      FirebaseFirestore.instance;

  final FirebaseAuth _auth =
      FirebaseAuth.instance;

  final ConnectivityService _connectivity =
      ConnectivityService.instance;

  final QuestionCacheService _cache =
      QuestionCacheService.instance;

  final OfflineSubmissionService _offline =
      OfflineSubmissionService.instance;

  static const Duration _readTimeout =
      Duration(seconds: 10);

  // ============================================================
  // MAIN ANSWER SUBMISSION FUNCTION
  // ============================================================

  Future<AnswerSubmissionResult> submitAnswer({
    required String questionId,
    required String topic,
    required String submittedAnswer,
  }) async {
    final user = _auth.currentUser;

    if (user == null) {
      return _notLoggedInResult();
    }

    final uid = user.uid;
    final answer = submittedAnswer.trim();
    final normalizedTopic = topic.trim();
    final normalizedQuestionId = questionId.trim();
    final submittedAt = DateTime.now().toUtc();

    if (answer.isEmpty) {
      return _invalidFormatResult();
    }

    if (normalizedTopic.isEmpty ||
        normalizedQuestionId.isEmpty) {
      return const AnswerSubmissionResult(
        status: AnswerSubmissionStatus.questionNotFound,
        message: 'Question information is missing.',
      );
    }

    try {
      // Initialize connectivity if not already initialized.
      if (!_connectivity.isInitialized) {
        await _connectivity.initialize();
      }

      if (!_isCurrentUser(uid)) {
        return _notLoggedInResult();
      }

      // If internet is unavailable, validate using
      // the locally cached question.
      if (_connectivity.isOffline) {
        return await _submitOffline(
          uid: uid,
          questionId: normalizedQuestionId,
          topic: normalizedTopic,
          submittedAnswer: answer,
          submittedAt: submittedAt,
        );
      }

      // Online submission.
      final result = await _submitOnline(
        uid: uid,
        questionId: normalizedQuestionId,
        topic: normalizedTopic,
        submittedAnswer: answer,
        submittedAt: submittedAt,
      );

      // If connectivity fails during online submission,
      // preserve the answer using offline storage.
      if (result.canRetry &&
          result.status == AnswerSubmissionStatus.error &&
          _isCurrentUser(uid)) {
        return await _submitOffline(
          uid: uid,
          questionId: normalizedQuestionId,
          topic: normalizedTopic,
          submittedAnswer: answer,
          submittedAt: submittedAt,
        );
      }

      return result;
    } catch (error, stackTrace) {
      debugPrint('Answer submission failed: $error');
      debugPrintStack(stackTrace: stackTrace);

      return const AnswerSubmissionResult(
        status: AnswerSubmissionStatus.error,
        message: 'Something went wrong. Please try again.',
      );
    }
  }

  // ============================================================
  // CURRENT USER CHECK
  // ============================================================

  bool _isCurrentUser(String uid) {
    return _auth.currentUser?.uid == uid;
  }

  AnswerSubmissionResult _notLoggedInResult() {
    return const AnswerSubmissionResult(
      status: AnswerSubmissionStatus.notLoggedIn,
      message: 'Please log in first.',
    );
  }

  AnswerSubmissionResult _invalidFormatResult() {
    return const AnswerSubmissionResult(
      status: AnswerSubmissionStatus.invalidFormat,
      message:
          'Invalid answer. Please enter the answer in the correct format.',
    );
  }

  AnswerSubmissionResult _incorrectResult() {
    return const AnswerSubmissionResult(
      status: AnswerSubmissionStatus.incorrect,
      message: 'Incorrect answer. Try again!',
    );
  }

  // ============================================================
  // FIRESTORE QUESTION REFERENCE
  // ============================================================

  DocumentReference<Map<String, dynamic>>
      _questionReference({
    required String topic,
    required String questionId,
  }) {
    return _firestore
        .collection('Common_questions')
        .doc(topic)
        .collection('questions')
        .doc(questionId);
  }

  // ============================================================
  // AQ POINT CALCULATION
  // ============================================================

  int getAQPoints(String difficulty) {
    switch (difficulty.trim().toLowerCase()) {
      case 'easy':
        return 5;

      case 'medium':
        return 8;

      case 'hard':
        return 10;

      default:
        return 0;
    }
  }

  // ============================================================
  // NETWORK ERROR CHECK
  // ============================================================

  bool _isTemporaryNetworkError(Object error) {
    if (error is TimeoutException) {
      return true;
    }

    if (error is FirebaseException) {
      switch (error.code) {
        case 'unavailable':
        case 'deadline-exceeded':
        case 'network-request-failed':
          return true;

        default:
          return false;
      }
    }

    return false;
  }

  // ============================================================
  // VALIDATE QUESTION ANSWER
  // ============================================================

  AnswerSubmissionResult? _validateAnswer({
    required String submittedAnswer,
    required Map<String, dynamic> questionData,
  }) {
    final answerType = _normalizeAnswerType(
      (questionData['answerType'] ?? '').toString(),
    );

    final correctAnswer =
        (questionData['correctAnswer'] ?? '')
            .toString()
            .trim();

    if (answerType.isEmpty ||
        correctAnswer.isEmpty ||
        !isValidFormat(correctAnswer, answerType)) {
      return const AnswerSubmissionResult(
        status: AnswerSubmissionStatus.error,
        message: 'Question answer information is invalid.',
      );
    }

    if (!isValidFormat(
      submittedAnswer,
      answerType,
    )) {
      return _invalidFormatResult();
    }

    if (!isCorrectAnswer(
      submittedAnswer,
      correctAnswer,
      answerType,
    )) {
      return _incorrectResult();
    }

    // Null means that validation succeeded.
    return null;
  }

  // ============================================================
  // OFFLINE ANSWER SUBMISSION
  // ============================================================

  Future<AnswerSubmissionResult> _submitOffline({
    required String uid,
    required String questionId,
    required String topic,
    required String submittedAnswer,
    required DateTime submittedAt,
  }) async {
    if (!_isCurrentUser(uid)) {
      return _notLoggedInResult();
    }

    try {
      final question = await _cache.getQuestion(
        uid: uid,
        topic: topic,
        documentId: questionId,
      );

      if (question == null ||
          !_cache.hasOfflineAnswer(question)) {
        return const AnswerSubmissionResult(
          status: AnswerSubmissionStatus.error,
          message:
              'This question is not available for offline solving. '
              'Please connect to the internet.',
        );
      }

      final validation = _validateAnswer(
        submittedAnswer: submittedAnswer,
        questionData: question,
      );

      if (validation != null) {
        return validation;
      }

      // Already confirmed by Firebase.
      final alreadyConfirmed =
          await _cache.isQuestionConfirmedSolved(
        uid: uid,
        topic: topic,
        documentId: questionId,
      );

      if (alreadyConfirmed) {
        return const AnswerSubmissionResult(
          status: AnswerSubmissionStatus.correct,
          message:
              'Correct answer! You have already solved this question.',
          isConfirmed: true,
        );
      }

      if (!_isCurrentUser(uid)) {
        return _notLoggedInResult();
      }

      // IMPORTANT:
      // Save the pending submission in SQLite FIRST.
      // This is the durable source of pending submissions.
      final submission = await _offline.saveSubmission(
        uid: uid,
        questionId: questionId,
        topic: topic,
        submittedAnswer: submittedAnswer,
        submittedAt: submittedAt,
      );

      // Recover a previously confirmed submission
      // that has not yet been reconciled locally.
      if (submission.isConfirmed) {
        await _cache.markQuestionSolved(
          uid: uid,
          topic: topic,
          documentId: questionId,
        );

        return const AnswerSubmissionResult(
          status: AnswerSubmissionStatus.correct,
          message: 'Correct answer!',
          isConfirmed: true,
        );
      }

      // Only mark locally solved after SQLite succeeds.
      await _cache.markQuestionLocallySolved(
        uid: uid,
        topic: topic,
        documentId: questionId,
      );

      // Do not award AQ locally.
      // AQ will be awarded only after Firebase confirms.
      return const AnswerSubmissionResult(
        status: AnswerSubmissionStatus.correct,
        message:
            'Correct answer! Saved offline. '
            'AQ will be updated after synchronization.',
        aqEarned: 0,
        isPendingSync: true,
      );
    } catch (error, stackTrace) {
      debugPrint('Offline submission failed: $error');
      debugPrintStack(stackTrace: stackTrace);

      return const AnswerSubmissionResult(
        status: AnswerSubmissionStatus.error,
        message:
            'Unable to complete offline submission. '
            'Please try again.',
      );
    }
  }

  // ============================================================
  // ONLINE ANSWER SUBMISSION
  // ============================================================

  Future<AnswerSubmissionResult> _submitOnline({
    required String uid,
    required String questionId,
    required String topic,
    required String submittedAnswer,
    required DateTime submittedAt,
  }) async {
    if (!_isCurrentUser(uid)) {
      return _notLoggedInResult();
    }

    try {
      final questionRef = _questionReference(
        topic: topic,
        questionId: questionId,
      );

      // Always retrieve authoritative question data.
      // Do not rely on stale Firestore cache during sync.
      final questionSnapshot = await questionRef
          .get(
            const GetOptions(
              source: Source.server,
            ),
          )
          .timeout(_readTimeout);

      if (!questionSnapshot.exists) {
        return const AnswerSubmissionResult(
          status: AnswerSubmissionStatus.questionNotFound,
          message: 'Question not found.',
        );
      }

      final questionData = questionSnapshot.data()!;

      final validation = _validateAnswer(
        submittedAnswer: submittedAnswer,
        questionData: questionData,
      );

      if (validation != null) {
        return validation;
      }

      if (!_isCurrentUser(uid)) {
        return _notLoggedInResult();
      }

      final userRef =
          _firestore.collection('users').doc(uid);

      final userSolvedRef = userRef
          .collection('solved')
          .doc(topic)
          .collection('questions')
          .doc(questionId);

      final questionSolvedRef =
          questionRef.collection('solved').doc(uid);

      final activityDate =
          _offline.getISTActivityDate(submittedAt);

      final activityDay = DateTime.parse(
        '${activityDate}T00:00:00Z',
      );

      // ========================================================
      // FIRESTORE TRANSACTION
      // ========================================================

      final result =
          await _firestore.runTransaction<AnswerSubmissionResult>(
        (transaction) async {
          if (!_isCurrentUser(uid)) {
            return _notLoggedInResult();
          }

          // Read all documents before writing.
          final latestQuestionSnapshot =
              await transaction.get(questionRef);

          final userSnapshot =
              await transaction.get(userRef);

          final solvedSnapshot =
              await transaction.get(userSolvedRef);

          final questionSolvedSnapshot =
              await transaction.get(questionSolvedRef);

          if (!_isCurrentUser(uid)) {
            return _notLoggedInResult();
          }

          if (!userSnapshot.exists) {
            return const AnswerSubmissionResult(
              status: AnswerSubmissionStatus.error,
              message: 'User profile not found.',
            );
          }

          // Duplicate protection:
          // Never award AQ or increment solved count twice.
          if (solvedSnapshot.exists ||
              questionSolvedSnapshot.exists) {
            return const AnswerSubmissionResult(
              status: AnswerSubmissionStatus.correct,
              message:
                  'Correct answer! You have already solved this question.',
              aqEarned: 0,
              isConfirmed: true,
            );
          }

          if (!latestQuestionSnapshot.exists) {
            return const AnswerSubmissionResult(
              status: AnswerSubmissionStatus.questionNotFound,
              message: 'Question not found.',
            );
          }

          final latestQuestionData =
              latestQuestionSnapshot.data()!;

          // Revalidate inside the transaction in case
          // the question was modified after the first read.
          final latestValidation = _validateAnswer(
            submittedAnswer: submittedAnswer,
            questionData: latestQuestionData,
          );

          if (latestValidation != null) {
            return latestValidation;
          }

          final userData = userSnapshot.data()!;

          final userName =
              (userData['userName'] ?? 'Student')
                  .toString();

          final questionNo = int.tryParse(
                (latestQuestionData['questionNo'] ?? '0')
                    .toString(),
              ) ??
              0;

          // ====================================================
          // SOLVED QUESTION COUNT
          // ====================================================

          final oldProblemCount =
              (userData['problemSolvedCount'] as num?)
                      ?.toInt() ??
                  0;

          final newProblemCount =
              oldProblemCount + 1;

          // ====================================================
          // AQ CALCULATION
          // ====================================================

          final difficulty =
              (latestQuestionData['difficulty'] ??
                      latestQuestionData['level'] ??
                      '')
                  .toString()
                  .trim()
                  .toLowerCase();

          final aqPoints =
              getAQPoints(difficulty);

          final oldAQ =
              (userData['AQ'] as num?)?.toInt() ?? 0;

          final newAQ = oldAQ + aqPoints;

          // ====================================================
          // STREAK CALCULATION
          // ====================================================

          final oldStreak =
              (userData['streak'] as num?)
                      ?.toInt() ??
                  0;

          final lastActiveDate =
              userData['lastActiveDate']?.toString();

          int newStreak = 1;

          String newLastActiveDate = activityDate;

          if (lastActiveDate == activityDate) {
            newStreak = oldStreak > 0
                ? oldStreak
                : 1;
          } else if (lastActiveDate != null &&
              lastActiveDate.isNotEmpty) {
            final parsedDate =
                DateTime.tryParse(lastActiveDate);

            if (parsedDate != null) {
              final previousDay = DateTime.utc(
                parsedDate.year,
                parsedDate.month,
                parsedDate.day,
              );

              final difference = activityDay
                  .difference(previousDay)
                  .inDays;

              if (difference == 1) {
                newStreak = oldStreak + 1;
              } else if (difference == 0) {
                newStreak = oldStreak > 0
                    ? oldStreak
                    : 1;
              } else if (difference < 0) {
                // An older offline submission must not
                // overwrite a newer activity date.
                newStreak = oldStreak;
                newLastActiveDate = lastActiveDate;
              } else {
                newStreak = 1;
              }
            }
          }

          // ====================================================
          // DIFFICULTY COUNTERS
          // ====================================================

          final difficultyCounts =
              <String, dynamic>{};

          const counterFields = {
            'easy': 'easySolvedCount',
            'medium': 'mediumSolvedCount',
            'hard': 'hardSolvedCount',
          };

          final countersInitialized =
              counterFields.values.every(
            (field) => userData[field] is num,
          );

          if (countersInitialized ||
              oldProblemCount == 0) {
            for (final entry in counterFields.entries) {
              final previous =
                  (userData[entry.value] as num?)
                          ?.toInt() ??
                      0;

              difficultyCounts[entry.value] =
                  previous +
                      (difficulty == entry.key ? 1 : 0);
            }
          }

          // ====================================================
          // UPDATE USER DOCUMENT
          // ====================================================

          transaction.update(
            userRef,
            {
              ...difficultyCounts,
              'problemSolvedCount': newProblemCount,
              'streak': newStreak,
              'AQ': newAQ,
              'lastSubmissionAt':
                  FieldValue.serverTimestamp(),
              'lastActiveDate': newLastActiveDate,
            },
          );

          // ====================================================
          // USER-SIDE SOLVED RECORD
          // ====================================================

          transaction.set(
            userSolvedRef,
            {
              'questionId': questionId,
              'questionNo': questionNo,
              'solvedAt':
                  FieldValue.serverTimestamp(),
            },
          );

          // ====================================================
          // QUESTION-SIDE SOLVED RECORD
          // ====================================================

          transaction.set(
            questionSolvedRef,
            {
              'userId': uid,
              'userName': userName,
              'solvedAt':
                  FieldValue.serverTimestamp(),
            },
          );

          return AnswerSubmissionResult(
            status: AnswerSubmissionStatus.correct,
            message: 'Correct answer!',
            aqEarned: aqPoints,
            isConfirmed: true,
          );
        },
      );

      // ========================================================
      // UPDATE LOCAL CACHE AFTER FIREBASE CONFIRMATION
      // ========================================================

      if (result.isConfirmed) {
        try {
          await _cache.markQuestionSolved(
            uid: uid,
            topic: topic,
            documentId: questionId,
          );
        } catch (error) {
          // Firebase already committed successfully.
          // A cache failure must not change the result.
          debugPrint(
            'Confirmed answer cache update failed: $error',
          );
        }
      }

      return result;
    } catch (error, stackTrace) {
      debugPrint('Online submission failed: $error');
      debugPrintStack(stackTrace: stackTrace);

      final canRetry =
          _isTemporaryNetworkError(error);

      if (canRetry) {
        _connectivity.reportNetworkFailure();
      }

      return AnswerSubmissionResult(
        status: AnswerSubmissionStatus.error,
        message: canRetry
            ? 'Unable to connect to Firebase.'
            : 'Something went wrong. Please try again.',
        canRetry: canRetry,
      );
    }
  }

  // ============================================================
  // SYNCHRONIZE AN INDIVIDUAL OFFLINE SUBMISSION
  // ============================================================

  // This method will be called by the synchronization service.
  //
  // It always uses online validation.
  // It must never create another offline submission.

  Future<AnswerSubmissionResult> synchronizeSubmission(
    OfflineSubmission submission,
  ) async {
    if (!_isCurrentUser(submission.uid)) {
      return _notLoggedInResult();
    }

    if (submission.isConfirmed) {
      return const AnswerSubmissionResult(
        status: AnswerSubmissionStatus.correct,
        message: 'Submission already confirmed.',
        isConfirmed: true,
      );
    }

    if (submission.isRejected) {
      return _incorrectResult();
    }

    // Recover an existing server-side solved record before
    // revalidating an answer that may have changed since commit.
    try {
      final solvedSnapshot = await _firestore
          .collection('users')
          .doc(submission.uid)
          .collection('solved')
          .doc(submission.topic)
          .collection('questions')
          .doc(submission.questionId)
          .get(
            const GetOptions(
              source: Source.server,
            ),
          )
          .timeout(_readTimeout);

      if (!_isCurrentUser(submission.uid)) {
        return _notLoggedInResult();
      }

      if (solvedSnapshot.exists) {
        return const AnswerSubmissionResult(
          status: AnswerSubmissionStatus.correct,
          message: 'Submission already recorded.',
          isConfirmed: true,
        );
      }
    } catch (error) {
      return AnswerSubmissionResult(
        status: AnswerSubmissionStatus.error,
        message: 'Unable to verify existing submission.',
        canRetry: _isTemporaryNetworkError(error),
      );
    }

    return _submitOnline(
      uid: submission.uid,
      questionId: submission.questionId,
      topic: submission.topic,
      submittedAnswer: submission.submittedAnswer,
      submittedAt: submission.submittedAt,
    );
  }

  // ============================================================
  // NORMALIZE ANSWER TYPE
  // ============================================================

  String _normalizeAnswerType(String rawType) {
    final compact = rawType
        .trim()
        .toLowerCase()
        .replaceAll(
          RegExp(r'[\s_-]+'),
          '',
        );

    switch (compact) {
      case 'integer':
        return 'integer';

      case 'decimal':
        return 'decimal';

      case 'percentage':
      case 'percent':
        return 'percentage';

      case 'fraction':
        return 'fraction';

      case 'mixedfraction':
      case 'mixednumber':
      case 'numberfraction':
        return 'mixed fraction';

      case 'ratio':
        return 'ratio';

      case 'exponent':
      case 'exponential':
        return 'exponent';

      case 'squareroot':
      case 'sqrt':
      case 'root':
        return 'square root';

      default:
        return compact;
    }
  }

  // ============================================================
  // NORMALIZE ANSWER TEXT
  // ============================================================

  String _normalizeAnswer(String value) {
    return value
        .trim()
        .replaceAll('−', '-');
  }

  // ============================================================
  // ANSWER FORMAT VALIDATION
  // ============================================================

  bool isValidFormat(
    String answer,
    String answerType,
  ) {
    final value = _normalizeAnswer(answer);

    if (value.isEmpty) {
      return false;
    }

    switch (_normalizeAnswerType(answerType)) {
      // INTEGER
      case 'integer':
        return RegExp(
          r'^[+-]?\d+$',
        ).hasMatch(value);

      // DECIMAL
      case 'decimal':
        return _isValidDecimal(value);

      // PERCENTAGE
      case 'percentage':
        return RegExp(
          r'^[+-]?(?:\d+(?:\.\d+)?|\.\d+)\s*%?$',
        ).hasMatch(value);

      // FRACTION
      case 'fraction':
        return _parseFraction(value) != null;

      // MIXED FRACTION
      case 'mixed fraction':
        return _parseMixedFraction(value) != null;

      // RATIO
      case 'ratio':
        return _parseRatio(value) != null;

      // EXPONENTIAL
      case 'exponent':
        return _parseExponent(value) != null;

      // SQUARE ROOT
      case 'square root':
        return _parseSquareRoot(value) != null;

      default:
        return false;
    }
  }

  // ============================================================
  // DECIMAL FORMAT
  // ============================================================

  bool _isValidDecimal(String value) {
    return RegExp(
      r'^[+-]?(?:\d+(?:\.\d+)?|\.\d+)$',
    ).hasMatch(value);
  }

  // ============================================================
  // EXACT DECIMAL NORMALIZATION
  // ============================================================

  // Avoid floating-point comparison errors.
  //
  // 2.50 becomes 2.5
  // 002.500 becomes 2.5
  // -0.00 becomes 0

  String? _canonicalDecimal(String value) {
    final normalized = _normalizeAnswer(value);

    if (!_isValidDecimal(normalized)) {
      return null;
    }

    final isNegative =
        normalized.startsWith('-');

    final unsigned =
        normalized.startsWith('-') ||
                normalized.startsWith('+')
            ? normalized.substring(1)
            : normalized;

    final parts = unsigned.split('.');

    var whole = parts.first;

    var fraction =
        parts.length == 2 ? parts[1] : '';

    whole = whole.replaceFirst(
      RegExp(r'^0+'),
      '',
    );

    if (whole.isEmpty) {
      whole = '0';
    }

    fraction = fraction.replaceFirst(
      RegExp(r'0+$'),
      '',
    );

    final isZero =
        whole == '0' && fraction.isEmpty;

    final sign =
        isNegative && !isZero ? '-' : '';

    if (fraction.isEmpty) {
      return '$sign$whole';
    }

    return '$sign$whole.$fraction';
  }

  // ============================================================
  // FRACTION FORMAT
  // ============================================================

  // Supported:
  // 2/3
  // -2/3
  // 2 / 3
  //
  // Not supported:
  // 2/0
  // 2.5/3

  List<BigInt>? _parseFraction(String value) {
    final match = RegExp(
      r'^([+-]?\d+)\s*/\s*(\d+)$',
    ).firstMatch(
      _normalizeAnswer(value),
    );

    if (match == null) {
      return null;
    }

    final numerator =
        BigInt.tryParse(match.group(1)!);

    final denominator =
        BigInt.tryParse(match.group(2)!);

    if (numerator == null ||
        denominator == null ||
        denominator == BigInt.zero) {
      return null;
    }

    return [
      numerator,
      denominator,
    ];
  }

  // ============================================================
  // MIXED FRACTION FORMAT
  // ============================================================

  // Required format:
  // 12-4/7
  //
  // The hyphen separates the whole number and fraction.
  // It does not represent subtraction.
  //
  // Space-based mixed fractions are not accepted.

  List<BigInt>? _parseMixedFraction(
    String value,
  ) {
    final match = RegExp(
      r'^(\d+)\s*-\s*(\d+)\s*/\s*(\d+)$',
    ).firstMatch(
      _normalizeAnswer(value),
    );

    if (match == null) {
      return null;
    }

    final whole =
        BigInt.tryParse(match.group(1)!);

    final numerator =
        BigInt.tryParse(match.group(2)!);

    final denominator =
        BigInt.tryParse(match.group(3)!);

    if (whole == null ||
        numerator == null ||
        denominator == null ||
        denominator == BigInt.zero ||
        numerator >= denominator) {
      return null;
    }

    return [
      whole,
      numerator,
      denominator,
    ];
  }

  // ============================================================
  // RATIO FORMAT
  // ============================================================

  // Supports two or more terms:
  //
  // 2:3
  // 2:3:4
  // 2:3:4:5
  // 1.5:2:3
  //
  // Equivalent scaled ratios are not accepted.

  List<String>? _parseRatio(String value) {
    final parts = _normalizeAnswer(value)
        .split(':');

    if (parts.length < 2) {
      return null;
    }

    final normalizedParts = <String>[];

    for (final part in parts) {
      final normalized =
          _canonicalDecimal(part.trim());

      if (normalized == null) {
        return null;
      }

      normalizedParts.add(normalized);
    }

    if (normalizedParts.every(
      (part) => part == '0',
    )) {
      return null;
    }

    return normalizedParts;
  }

  // ============================================================
  // EXPONENTIAL FORMAT
  // ============================================================

  // Supported:
  // 2^3
  // 5^2
  // 2^-3
  // 1.5^2
  //
  // Compare the base and exponent separately.
  // Do not evaluate the numerical result.

  List<String>? _parseExponent(
    String value,
  ) {
    final match = RegExp(
      r'^([+-]?(?:\d+(?:\.\d+)?|\.\d+))\s*\^\s*([+-]?\d+)$',
    ).firstMatch(
      _normalizeAnswer(value),
    );

    if (match == null) {
      return null;
    }

    final base =
        _canonicalDecimal(match.group(1)!);

    final exponent =
        BigInt.tryParse(match.group(2)!);

    if (base == null || exponent == null) {
      return null;
    }

    if (base == '0' &&
        exponent <= BigInt.zero) {
      return null;
    }

    return [
      base,
      exponent.toString(),
    ];
  }

  // ============================================================
  // SQUARE ROOT FORMAT
  // ============================================================

  // Supported:
  // √7
  // √12
  // 2√3
  // 3√5
  // -2√3
  //
  // Compare coefficient and radicand separately.
  // Do not simplify equivalent radical expressions.

  List<String>? _parseSquareRoot(
    String value,
  ) {
    final match = RegExp(
      r'^([+-]?(?:\d+(?:\.\d+)?|\.\d+)?)[ ]*√[ ]*(\d+(?:\.\d+)?|\.\d+)$',
    ).firstMatch(
      _normalizeAnswer(value),
    );

    if (match == null) {
      return null;
    }

    var rawCoefficient =
        match.group(1) ?? '';

    if (rawCoefficient.isEmpty ||
        rawCoefficient == '+') {
      rawCoefficient = '1';
    } else if (rawCoefficient == '-') {
      rawCoefficient = '-1';
    }

    final coefficient =
        _canonicalDecimal(rawCoefficient);

    final radicand =
        _canonicalDecimal(match.group(2)!);

    if (coefficient == null ||
        radicand == null) {
      return null;
    }

    return [
      coefficient,
      radicand,
    ];
  }

  // ============================================================
  // EXACT LIST COMPARISON
  // ============================================================

  bool _sameParts<T>(
    List<T>? first,
    List<T>? second,
  ) {
    if (first == null ||
        second == null ||
        first.length != second.length) {
      return false;
    }

    for (var index = 0;
        index < first.length;
        index++) {
      if (first[index] != second[index]) {
        return false;
      }
    }

    return true;
  }

  // ============================================================
  // CORRECT ANSWER CHECKING
  // ============================================================

  bool isCorrectAnswer(
    String submitted,
    String correct,
    String answerType,
  ) {
    final normalizedType =
        _normalizeAnswerType(answerType);

    final first =
        _normalizeAnswer(submitted);

    final second =
        _normalizeAnswer(correct);

    // Both submitted and stored answers must have
    // a valid format before comparison.

    if (!isValidFormat(
          first,
          normalizedType,
        ) ||
        !isValidFormat(
          second,
          normalizedType,
        )) {
      return false;
    }

    switch (normalizedType) {
      // ========================================================
      // INTEGER
      // ========================================================

      case 'integer':
        final submittedInteger =
            BigInt.tryParse(first);

        final correctInteger =
            BigInt.tryParse(second);

        return submittedInteger != null &&
            correctInteger != null &&
            submittedInteger == correctInteger;

      // ========================================================
      // DECIMAL
      // ========================================================

      case 'decimal':
        final submittedDecimal =
            _canonicalDecimal(first);

        final correctDecimal =
            _canonicalDecimal(second);

        return submittedDecimal != null &&
            correctDecimal != null &&
            submittedDecimal == correctDecimal;

      // ========================================================
      // PERCENTAGE
      // ========================================================

      case 'percentage':
        final submittedPercentage =
            _canonicalDecimal(
          first.replaceAll('%', '').trim(),
        );

        final correctPercentage =
            _canonicalDecimal(
          second.replaceAll('%', '').trim(),
        );

        return submittedPercentage != null &&
            correctPercentage != null &&
            submittedPercentage ==
                correctPercentage;

      // ========================================================
      // FRACTION
      // ========================================================

      // Exact numerator and denominator comparison.
      //
      // 2/3 == 2/3
      // 4/6 != 2/3

      case 'fraction':
        return _sameParts(
          _parseFraction(first),
          _parseFraction(second),
        );

      // ========================================================
      // MIXED FRACTION
      // ========================================================

      // Exact whole number, numerator and denominator.
      //
      // 12-4/7 == 12-4/7
      // 12-8/14 != 12-4/7

      case 'mixed fraction':
        return _sameParts(
          _parseMixedFraction(first),
          _parseMixedFraction(second),
        );

      // ========================================================
      // RATIO
      // ========================================================

      // Every ratio term must match.
      //
      // 2:3:4 == 2:3:4
      // 4:6:8 != 2:3:4

      case 'ratio':
        return _sameParts(
          _parseRatio(first),
          _parseRatio(second),
        );

      // ========================================================
      // EXPONENTIAL
      // ========================================================

      // Compare base and exponent.
      //
      // 2^4 == 2^4
      // 4^2 != 2^4

      case 'exponent':
        return _sameParts(
          _parseExponent(first),
          _parseExponent(second),
        );

      // ========================================================
      // SQUARE ROOT
      // ========================================================

      // Compare coefficient and radicand.
      //
      // √12 == √12
      // 2√3 != √12

      case 'square root':
        return _sameParts(
          _parseSquareRoot(first),
          _parseSquareRoot(second),
        );

      default:
        return false;
    }
  }
}
