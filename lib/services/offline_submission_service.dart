
import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as path;
import 'package:sqflite/sqflite.dart' as sqflite;
import 'package:sqflite_common_ffi/sqflite_ffi.dart' as ffi;

// ============================================================
// OFFLINE SUBMISSION MODEL
// ============================================================

class OfflineSubmission {
  final String submissionId;
  final String uid;
  final String questionId;
  final String topic;
  final String submittedAnswer;
  final DateTime submittedAt;
  final String activityDate;
  final int retryCount;
  final String? lastError;
  final String syncStatus;

  const OfflineSubmission({
    required this.submissionId,
    required this.uid,
    required this.questionId,
    required this.topic,
    required this.submittedAnswer,
    required this.submittedAt,
    required this.activityDate,
    this.retryCount = 0,
    this.lastError,
    this.syncStatus = 'pending',
  });

  bool get isPending => syncStatus == 'pending';

  bool get isConfirmed => syncStatus == 'confirmed';

  bool get isRejected => syncStatus == 'rejected';

  String get questionKey =>
      jsonEncode([topic, questionId]);

  Map<String, Object?> toMap() {
    return {
      'submissionId': submissionId,
      'uid': uid,
      'questionId': questionId,
      'topic': topic,
      'submittedAnswer': submittedAnswer,
      'submittedAt':
          submittedAt.toUtc().millisecondsSinceEpoch,
      'activityDate': activityDate,
      'retryCount': retryCount,
      'lastError': lastError,
      'syncStatus': syncStatus,
    };
  }

  factory OfflineSubmission.fromMap(
    Map<String, Object?> map,
  ) {
    return OfflineSubmission(
      submissionId: map['submissionId'] as String,
      uid: map['uid'] as String,
      questionId: map['questionId'] as String,
      topic: map['topic'] as String,
      submittedAnswer:
          map['submittedAnswer'] as String,
      submittedAt:
          DateTime.fromMillisecondsSinceEpoch(
        map['submittedAt'] as int,
        isUtc: true,
      ),
      activityDate: map['activityDate'] as String,
      retryCount: (map['retryCount'] as int?) ?? 0,
      lastError: map['lastError'] as String?,
      syncStatus:
          (map['syncStatus'] as String?) ?? 'pending',
    );
  }
}

// ============================================================
// OFFLINE SUBMISSION SERVICE
// ============================================================

class OfflineSubmissionService {
  OfflineSubmissionService._();

  static final OfflineSubmissionService instance =
      OfflineSubmissionService._();

  static const String _databaseName =
      'forwardapt_offline_submissions.db';

  static const String _tableName =
      'offline_submissions';

  static const String _dailyTableName = 'offline_daily_submissions';

  static const int _databaseVersion = 2;

  String _submissionTable(bool daily) => daily ? _dailyTableName : _tableName;

  static const String dailyTopic = 'DailyQuestion';

  static const String pendingStatus = 'pending';
  static const String confirmedStatus = 'confirmed';
  static const String rejectedStatus = 'rejected';

  Future<sqflite.Database>? _databaseFuture;

  // ============================================================
  // DATABASE INITIALIZATION
  // ============================================================

  Future<void> initialize() async {
    await _getDatabase();
  }

  Future<sqflite.Database> _getDatabase() {
    return _databaseFuture ??= _openDatabaseSafely();
  }

  Future<sqflite.Database> _openDatabaseSafely() async {
    try {
      return await _openDatabase();
    } catch (_) {
      // Allow initialization to be retried after failure.
      _databaseFuture = null;
      rethrow;
    }
  }

  Future<sqflite.Database> _openDatabase() async {
    late final sqflite.DatabaseFactory factory;

    // Windows uses SQLite through FFI.
    if (Platform.isWindows || Platform.isLinux) {
      ffi.sqfliteFfiInit();

      factory = ffi.databaseFactoryFfi;
    } else if (Platform.isAndroid ||
        Platform.isIOS ||
        Platform.isMacOS) {
      // Android and supported Apple platforms use sqflite.
      factory = sqflite.databaseFactory;
    } else {
      throw UnsupportedError(
        'Offline submission storage is not supported '
        'on this platform.',
      );
    }

    final databaseDirectory =
        await factory.getDatabasesPath();

    await Directory(databaseDirectory).create(
      recursive: true,
    );

    final databasePath = path.join(
      databaseDirectory,
      _databaseName,
    );

    return factory.openDatabase(
      databasePath,
      options: sqflite.OpenDatabaseOptions(
        version: _databaseVersion,
        onConfigure: (database) async {
          await database.execute(
            'PRAGMA synchronous = FULL',
          );
        },
        onCreate: (database, version) async {
          await _createTables(database);
          await _createDailyTable(database);
        },
        onUpgrade: (database, oldVersion, newVersion) async {
          if (oldVersion < 2) {
            await _createDailyTable(database);
          }
        },
      ),
    );
  }

  // ============================================================
  // CREATE DATABASE TABLE
  // ============================================================

  Future<void> _createTables(
    sqflite.Database database,
  ) async {
    await database.execute('''
      CREATE TABLE $_tableName (
        submissionId TEXT PRIMARY KEY,
        uid TEXT NOT NULL,
        questionId TEXT NOT NULL,
        topic TEXT NOT NULL,
        submittedAnswer TEXT NOT NULL,
        submittedAt INTEGER NOT NULL,
        activityDate TEXT NOT NULL,
        retryCount INTEGER NOT NULL DEFAULT 0,
        lastError TEXT,
        syncStatus TEXT NOT NULL DEFAULT 'pending',

        UNIQUE(uid, topic, questionId),

        CHECK(
          syncStatus IN (
            'pending',
            'confirmed',
            'rejected'
          )
        )
      )
    ''');

    await database.execute('''
      CREATE INDEX idx_offline_submissions_user_status
      ON $_tableName (
        uid,
        syncStatus,
        submittedAt
      )
    ''');
  }

  Future<void> _createDailyTable(
    sqflite.Database database,
  ) async {
    await database.execute('''
      CREATE TABLE IF NOT EXISTS $_dailyTableName (
        submissionId TEXT PRIMARY KEY,
        uid TEXT NOT NULL,
        questionId TEXT NOT NULL,
        topic TEXT NOT NULL,
        submittedAnswer TEXT NOT NULL,
        submittedAt INTEGER NOT NULL,
        activityDate TEXT NOT NULL,
        retryCount INTEGER NOT NULL DEFAULT 0,
        lastError TEXT,
        syncStatus TEXT NOT NULL DEFAULT 'pending',

        UNIQUE(uid, topic, questionId),

        CHECK(
          syncStatus IN (
            'pending',
            'confirmed',
            'rejected'
          )
        )
      )
    ''');

    await database.execute('''
      CREATE INDEX IF NOT EXISTS idx_offline_daily_submissions_user_status
      ON $_dailyTableName (
        uid,
        syncStatus,
        submittedAt
      )
    ''');
  }

  // ============================================================
  // UNIQUE SUBMISSION IDENTIFIER
  // ============================================================

  String createSubmissionId({
    required String uid,
    required String topic,
    required String questionId,
  }) {
    return jsonEncode([
      uid,
      topic,
      questionId,
    ]);
  }

  // ============================================================
  // IST ACTIVITY DATE
  // ============================================================

  String getISTActivityDate(DateTime dateTime) {
    final istDate = dateTime.toUtc().add(
      const Duration(
        hours: 5,
        minutes: 30,
      ),
    );

    final year =
        istDate.year.toString().padLeft(4, '0');

    final month =
        istDate.month.toString().padLeft(2, '0');

    final day =
        istDate.day.toString().padLeft(2, '0');

    return '$year-$month-$day';
  }

  // ============================================================
  // VALIDATE SUBMISSION DATA
  // ============================================================

  void _validateSubmission({
    required String uid,
    required String topic,
    required String questionId,
    required String submittedAnswer,
  }) {
    if (uid.trim().isEmpty) {
      throw ArgumentError('User ID cannot be empty.');
    }

    if (topic.trim().isEmpty) {
      throw ArgumentError('Topic cannot be empty.');
    }

    if (questionId.trim().isEmpty) {
      throw ArgumentError(
        'Question ID cannot be empty.',
      );
    }

    if (submittedAnswer.trim().isEmpty) {
      throw ArgumentError(
        'Submitted answer cannot be empty.',
      );
    }
  }

  // ============================================================
  // SAVE OFFLINE SUBMISSION
  // ============================================================

  // Call only after successful local answer validation.
  //
  // Save the submission BEFORE marking the question
  // as locally solved in QuestionCacheService.
  //
  // Duplicate submissions preserve the original
  // pending answer and activity date.

  Future<OfflineSubmission> saveSubmission({
    required String uid,
    required String questionId,
    required String topic,
    required String submittedAnswer,
    DateTime? submittedAt,
    bool daily = false,
  }) async {
    final normalizedUid = uid.trim();
    final normalizedTopic = topic.trim();
    final normalizedQuestionId = questionId.trim();
    final normalizedAnswer = submittedAnswer.trim();

    _validateSubmission(
      uid: normalizedUid,
      topic: normalizedTopic,
      questionId: normalizedQuestionId,
      submittedAnswer: normalizedAnswer,
    );

    final originalTime =
        (submittedAt ?? DateTime.now()).toUtc();

    if (daily) {
      final date = DateTime.tryParse(normalizedQuestionId);
      if (date == null ||
          !RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(normalizedQuestionId) ||
          date.toIso8601String().substring(0, 10) != normalizedQuestionId ||
          normalizedQuestionId.compareTo(getISTActivityDate(originalTime)) > 0 ||
          normalizedTopic != dailyTopic) {
        throw ArgumentError('Invalid daily question date or topic.');
      }
    }

    final submissionId = createSubmissionId(
      uid: normalizedUid,
      topic: normalizedTopic,
      questionId: normalizedQuestionId,
    );

    final submission = OfflineSubmission(
      submissionId: submissionId,
      uid: normalizedUid,
      questionId: normalizedQuestionId,
      topic: normalizedTopic,
      submittedAnswer: normalizedAnswer,
      submittedAt: originalTime,
      activityDate: getISTActivityDate(originalTime),
    );

    final database = await _getDatabase();

    return database.transaction<OfflineSubmission>(
      (transaction) async {
        final existingRows = await transaction.query(
          _submissionTable(daily),
          where: 'submissionId = ? AND uid = ?',
          whereArgs: [
            submissionId,
            normalizedUid,
          ],
          limit: 1,
        );

        if (existingRows.isNotEmpty) {
          final existing = OfflineSubmission.fromMap(
            existingRows.first,
          );

          // Preserve the first successful pending
          // submission and its original activity date.
          if (!existing.isRejected) {
            return existing;
          }

          // A previously rejected answer may be
          // submitted again after local revalidation.
          await transaction.update(
            _submissionTable(daily),
            submission.toMap(),
            where: 'submissionId = ? AND uid = ?',
            whereArgs: [
              submissionId,
              normalizedUid,
            ],
          );

          return submission;
        }

        await transaction.insert(
          _submissionTable(daily),
          submission.toMap(),
        );

        return submission;
      },
    );
  }

  // ============================================================
  // GET INDIVIDUAL SUBMISSION
  // ============================================================

  Future<OfflineSubmission?> getSubmission({
    required String uid,
    required String topic,
    required String questionId,
    bool daily = false,
  }) async {
    final submissionId = createSubmissionId(
      uid: uid,
      topic: topic,
      questionId: questionId,
    );

    final database = await _getDatabase();

    final rows = await database.query(
      _submissionTable(daily),
      where: 'submissionId = ? AND uid = ?',
      whereArgs: [
        submissionId,
        uid,
      ],
      limit: 1,
    );

    if (rows.isEmpty) {
      return null;
    }

    return OfflineSubmission.fromMap(rows.first);
  }

  // ============================================================
  // LOAD ALL SUBMISSIONS FOR A USER
  // ============================================================

  Future<List<OfflineSubmission>> loadSubmissions(
    String uid, {bool daily = false}) async {
    final database = await _getDatabase();

    final rows = await database.query(
      _submissionTable(daily),
      where: 'uid = ?',
      whereArgs: [uid],
      orderBy: 'submittedAt ASC, submissionId ASC',
    );

    return rows
        .map(OfflineSubmission.fromMap)
        .toList();
  }

  // ============================================================
  // LOAD PENDING SUBMISSIONS
  // ============================================================

  // Process oldest submissions first to preserve
  // the original activity-date order.

  Future<List<OfflineSubmission>>
      loadPendingSubmissions(
    String uid, {bool daily = false}) async {
    final database = await _getDatabase();

    final rows = await database.query(
      _submissionTable(daily),
      where: 'uid = ? AND syncStatus = ?',
      whereArgs: [
        uid,
        pendingStatus,
      ],
      orderBy: 'submittedAt ASC, submissionId ASC',
    );

    return rows
        .map(OfflineSubmission.fromMap)
        .toList();
  }

  // ============================================================
  // LOAD CONFIRMED SUBMISSIONS
  // ============================================================

  // These records have been accepted by Firebase
  // but may still require local cache reconciliation.

  Future<List<OfflineSubmission>>
      loadConfirmedSubmissions(
    String uid, {bool daily = false}) async {
    final database = await _getDatabase();

    final rows = await database.query(
      _submissionTable(daily),
      where: 'uid = ? AND syncStatus = ?',
      whereArgs: [
        uid,
        confirmedStatus,
      ],
      orderBy: 'submittedAt ASC, submissionId ASC',
    );

    return rows
        .map(OfflineSubmission.fromMap)
        .toList();
  }

  // ============================================================
  // LOAD REJECTED SUBMISSIONS
  // ============================================================

  Future<List<OfflineSubmission>>
      loadRejectedSubmissions(
    String uid, {bool daily = false}) async {
    final database = await _getDatabase();

    final rows = await database.query(
      _submissionTable(daily),
      where: 'uid = ? AND syncStatus = ?',
      whereArgs: [
        uid,
        rejectedStatus,
      ],
      orderBy: 'submittedAt ASC, submissionId ASC',
    );

    return rows
        .map(OfflineSubmission.fromMap)
        .toList();
  }

  // ============================================================
  // GET PENDING SUBMISSION COUNT
  // ============================================================

  Future<int> getPendingCount(String uid, {bool daily = false}) async {
    final database = await _getDatabase();

    final rows = await database.rawQuery(
      '''
      SELECT COUNT(*) AS total
      FROM ${_submissionTable(daily)}
      WHERE uid = ? AND syncStatus = ?
      ''',
      [
        uid,
        pendingStatus,
      ],
    );

    return (rows.first['total'] as num?)?.toInt() ?? 0;
  }

  Future<bool> hasPendingSubmissions(
    String uid, {bool daily = false}) async {
    return await getPendingCount(uid, daily: daily) > 0;
  }

  // ============================================================
  // CHECK WHETHER A QUESTION HAS A PENDING SUBMISSION
  // ============================================================

  Future<bool> hasPendingSubmission({
    required String uid,
    required String topic,
    required String questionId,
    bool daily = false,
  }) async {
    final submission = await getSubmission(
      uid: uid,
      topic: topic,
      questionId: questionId,
      daily: daily,
    );

    return submission?.isPending ?? false;
  }

  // ============================================================
  // GET PENDING QUESTION KEYS
  // ============================================================

  // Used to restore locally solved statuses
  // after an unexpected app shutdown.

  Future<Set<String>> loadPendingQuestionKeys(
    String uid, {bool daily = false}) async {
    final submissions =
        await loadPendingSubmissions(uid, daily: daily);

    return submissions
        .map((submission) => submission.questionKey)
        .toSet();
  }

  // ============================================================
  // RECORD TEMPORARY SYNCHRONIZATION FAILURE
  // ============================================================

  // Network errors do not delete submissions.
  // The submission remains pending for another attempt.

  Future<void> recordSyncFailure({
    required String uid,
    required String submissionId,
    required String error,
    bool daily = false,
  }) async {
    final database = await _getDatabase();

    await database.rawUpdate(
      '''
      UPDATE ${_submissionTable(daily)}
      SET
        retryCount = retryCount + 1,
        lastError = ?
      WHERE
        uid = ?
        AND submissionId = ?
        AND syncStatus = ?
      ''',
      [
        error,
        uid,
        submissionId,
        pendingStatus,
      ],
    );
  }

  // ============================================================
  // MARK SUBMISSION AS FIREBASE-CONFIRMED
  // ============================================================

  // Call ONLY after Firebase confirms the answer
  // and its associated solved record.

  Future<void> markSubmissionConfirmed({
    required String uid,
    required String submissionId,
    bool daily = false,
  }) async {
    final database = await _getDatabase();

    await database.update(
      _submissionTable(daily),
      {
        'syncStatus': confirmedStatus,
        'lastError': null,
      },
      where: '''
        uid = ?
        AND submissionId = ?
        AND syncStatus = ?
      ''',
      whereArgs: [
        uid,
        submissionId,
        pendingStatus,
      ],
    );
  }

  // ============================================================
  // MARK PERMANENTLY REJECTED SUBMISSION
  // ============================================================

  // Use only for authoritative rejection, such as
  // a changed correct answer.
  //
  // Do not use for network failures or temporary
  // Firebase errors.

  Future<void> markSubmissionRejected({
    required String uid,
    required String submissionId,
    required String reason,
    bool daily = false,
  }) async {
    final database = await _getDatabase();

    await database.update(
      _submissionTable(daily),
      {
        'syncStatus': rejectedStatus,
        'lastError': reason,
      },
      where: '''
        uid = ?
        AND submissionId = ?
        AND syncStatus = ?
      ''',
      whereArgs: [
        uid,
        submissionId,
        pendingStatus,
      ],
    );
  }

  // ============================================================
  // DELETE CONFIRMED SUBMISSION
  // ============================================================

  // Call ONLY after the local question cache has
  // also been updated successfully.
  //
  // Pending submissions cannot be deleted here.

  Future<void> deleteConfirmedSubmission({
    required String uid,
    required String submissionId,
    bool daily = false,
  }) async {
    final database = await _getDatabase();

    await database.delete(
      _submissionTable(daily),
      where: '''
        uid = ?
        AND submissionId = ?
        AND syncStatus = ?
      ''',
      whereArgs: [
        uid,
        submissionId,
        confirmedStatus,
      ],
    );
  }

  // ============================================================
  // DELETE REJECTED SUBMISSION
  // ============================================================

  // Call only after removing the incorrect
  // locally solved status from the question cache.

  Future<void> deleteRejectedSubmission({
    required String uid,
    required String submissionId,
    bool daily = false,
  }) async {
    final database = await _getDatabase();

    await database.delete(
      _submissionTable(daily),
      where: '''
        uid = ?
        AND submissionId = ?
        AND syncStatus = ?
      ''',
      whereArgs: [
        uid,
        submissionId,
        rejectedStatus,
      ],
    );
  }

  // ============================================================
  // GET SUBMISSION STATISTICS
  // ============================================================

  Future<Map<String, int>> getSubmissionStats(
    String uid, {bool daily = false}) async {
    final database = await _getDatabase();

    final rows = await database.rawQuery(
      '''
      SELECT
        syncStatus,
        COUNT(*) AS total
      FROM ${_submissionTable(daily)}
      WHERE uid = ?
      GROUP BY syncStatus
      ''',
      [uid],
    );

    final stats = <String, int>{
      pendingStatus: 0,
      confirmedStatus: 0,
      rejectedStatus: 0,
      'total': 0,
    };

    for (final row in rows) {
      final status = row['syncStatus'] as String;

      final count =
          (row['total'] as num?)?.toInt() ?? 0;

      stats[status] = count;

      stats['total'] =
          (stats['total'] ?? 0) + count;
    }

    return stats;
  }
}

