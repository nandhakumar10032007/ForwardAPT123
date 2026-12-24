import 'dart:convert';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:shared_preferences/shared_preferences.dart';

class DailyQuestionCacheService {
  DailyQuestionCacheService._();

  static final DailyQuestionCacheService instance =
      DailyQuestionCacheService._();

  static const String _prefix = 'forwardapt_daily_v1_';

  final FirebaseFirestore _firestore = FirebaseFirestore.instance;

  final Map<String, Future<Map<String, dynamic>?>> _pendingQuestions = {};
  final Map<String, Future<Set<String>>> _pendingAvailability = {};

  // ============================================================
  // IST DATE HELPERS
  // ============================================================

  static DateTime get today {
    final now = DateTime.now().toUtc().add(
      const Duration(hours: 5, minutes: 30),
    );
    return DateTime(now.year, now.month, now.day);
  }

  static String dateId(DateTime date) {
    return '${date.year.toString().padLeft(4, '0')}-'
        '${date.month.toString().padLeft(2, '0')}-'
        '${date.day.toString().padLeft(2, '0')}';
  }

  static String monthId(DateTime date) {
    return '${date.year.toString().padLeft(4, '0')}-'
        '${date.month.toString().padLeft(2, '0')}';
  }

  static String get currentMonthId => monthId(today);

  static bool isCurrentMonth(DateTime date) {
    return monthId(date) == currentMonthId;
  }

  static bool isAllowedDate(DateTime date) {
    final selected = DateTime(date.year, date.month, date.day);
    final current = today;

    return monthId(selected) == monthId(current) &&
        !selected.isAfter(current);
  }

  // ============================================================
  // CACHE KEYS
  // ============================================================

  String _questionKey(DateTime date) {
    return '$_prefix${monthId(date)}_question_${dateId(date)}';
  }

  String _availabilityKey(DateTime date) {
    return '$_prefix${monthId(date)}_availability';
  }

  String _solvedKey(String uid, DateTime date) {
    return '$_prefix${monthId(date)}_solved_${uid}_${dateId(date)}';
  }

  // ============================================================
  // FIRESTORE REFERENCES
  // ============================================================

  CollectionReference<Map<String, dynamic>> _questionsRef(
    DateTime date,
  ) {
    return _firestore
        .collection('dailyQuestions')
        .doc(date.year.toString())
        .collection('months')
        .doc(date.month.toString().padLeft(2, '0'))
        .collection('questions');
  }

  // ============================================================
  // REMOVE EXPIRED MONTHLY CACHE
  // ============================================================

  Future<void> clearExpiredCache() async {
    final prefs = await SharedPreferences.getInstance();
    final validPrefix = '$_prefix${currentMonthId}_';

    final expiredKeys = prefs.getKeys().where(
      (key) =>
          key.startsWith(_prefix) &&
          !key.startsWith(validPrefix),
    ).toList();

    for (final key in expiredKeys) {
      await prefs.remove(key);
    }
  }

  // ============================================================
  // GET DAILY QUESTION
  // ============================================================

  Future<Map<String, dynamic>?> getQuestion(DateTime date) async {
    if (!isAllowedDate(date)) return null;

    final key = _questionKey(date);

    final pending = _pendingQuestions[key];
    if (pending != null) return pending;

    final request = _loadQuestion(date);
    _pendingQuestions[key] = request;

    try {
      return await request;
    } finally {
      _pendingQuestions.remove(key);
    }
  }

  /// True only when the cached question can be validated locally.
  bool hasOfflineAnswer(Map<String, dynamic> question) {
    return (question['answerType'] ?? '').toString().trim().isNotEmpty &&
        (question['correctAnswer'] ?? '').toString().trim().isNotEmpty;
  }

  Future<Map<String, dynamic>?> _loadQuestion(DateTime date) async {
    await clearExpiredCache();

    final prefs = await SharedPreferences.getInstance();
    final key = _questionKey(date);

    // Preserve older cached questions while upgrading their answer data.
    Map<String, dynamic>? previousQuestion;
    final cached = prefs.getString(key);
    if (cached != null) {
      try {
        final decoded = jsonDecode(cached);
        if (decoded is Map<String, dynamic>) {
          if (hasOfflineAnswer(decoded)) return decoded;
          previousQuestion = decoded;
        } else {
          await prefs.remove(key);
        }
      } catch (_) {
        await prefs.remove(key);
      }
    }

    if (!isAllowedDate(date)) return null;

    final reference = _questionsRef(date).doc(dateId(date));
    DocumentSnapshot<Map<String, dynamic>> snapshot;
    try {
      snapshot = await reference.get(
        const GetOptions(source: Source.server),
      );
    } on FirebaseException catch (error) {
      if (error.code != 'unavailable' &&
          error.code != 'deadline-exceeded' &&
          error.code != 'network-request-failed') {
        rethrow;
      }
      // Firestore may already have the complete question on this device.
      try {
        snapshot = await reference.get(
          const GetOptions(source: Source.cache),
        );
      } on FirebaseException {
        if (previousQuestion != null && isAllowedDate(date)) {
          return previousQuestion;
        }
        rethrow;
      }
      if (!snapshot.exists) {
        return isAllowedDate(date) ? previousQuestion : null;
      }
    }

    if (!snapshot.exists || !isAllowedDate(date)) return null;
    final data = snapshot.data();
    if (data == null) return previousQuestion;

    final question = <String, dynamic>{
      'questionNo': (data['questionNo'] ?? '?').toString(),
      'title': (data['title'] ?? 'Question').toString(),
      'question': (data['question'] ?? '').toString(),
      'topic': (data['topic'] ?? 'General').toString(),
      'difficulty': (data['difficulty'] ?? '').toString(),
      'answerType': (data['answerType'] ?? '').toString(),
      'correctAnswer': (data['correctAnswer'] ?? '').toString().trim(),
    };

    await prefs.setString(key, jsonEncode(question));

    // Make a newly discovered question available in the calendar.
    await _rememberAvailableDate(date);

    return question;
  }

  // ============================================================
  // CALENDAR AVAILABLE DATES
  // ============================================================

  Future<Set<String>> getAvailableDates() async {
    final current = today;
    final key = dateId(current);

    final pending = _pendingAvailability[key];
    if (pending != null) return pending;

    final request = _loadAvailableDates(current);
    _pendingAvailability[key] = request;

    try {
      return await request;
    } finally {
      _pendingAvailability.remove(key);
    }
  }

  Future<Set<String>> _loadAvailableDates(DateTime current) async {
    await clearExpiredCache();

    final prefs = await SharedPreferences.getInstance();
    final key = _availabilityKey(current);
    final todayId = dateId(current);
    final firstDay = DateTime(current.year, current.month, 1);

    final cached = prefs.getString(key);

    Set<String>? previousDates;
    String? fetchedOn;

    if (cached != null) {
      try {
        final decoded = jsonDecode(cached) as Map<String, dynamic>;

        fetchedOn = decoded['fetchedOn']?.toString();

        previousDates = (decoded['dates'] as List)
            .map((value) => value.toString())
            .where((value) {
              final date = DateTime.tryParse(value);
              return date != null && isAllowedDate(date);
            })
            .toSet();

        // Reuse calendar availability during the same IST day.
        if (fetchedOn == todayId) {
          return previousDates;
        }
      } catch (_) {
        await prefs.remove(key);
        previousDates = null;
      }
    }

    try {
      // Fetch only uploaded questions from the current month,
      // starting from day 1 and ending at today's date.
      final snapshot = await _questionsRef(current)
          .where(
            FieldPath.documentId,
            isGreaterThanOrEqualTo: dateId(firstDay),
          )
          .where(
            FieldPath.documentId,
            isLessThanOrEqualTo: todayId,
          )
          .get(const GetOptions(source: Source.server));

      final dates = snapshot.docs
          .map((document) => document.id)
          .where((value) {
            final date = DateTime.tryParse(value);
            return date != null && isAllowedDate(date);
          })
          .toSet();

      if (isCurrentMonth(current)) {
        await prefs.setString(
          key,
          jsonEncode({
            'fetchedOn': todayId,
            'dates': dates.toList()..sort(),
          }),
        );
      }

      return dates;
    } catch (_) {
      // Reuse previous availability if Firebase is unavailable.
      // Do not mark stale data as freshly fetched.
      if (previousDates != null) {
        return previousDates;
      }

      rethrow;
    }
  }

  // ============================================================
  // REMEMBER NEWLY DISCOVERED AVAILABLE QUESTION
  // ============================================================

  Future<void> _rememberAvailableDate(DateTime date) async {
    if (!isAllowedDate(date)) return;

    final prefs = await SharedPreferences.getInstance();
    final key = _availabilityKey(date);
    final cached = prefs.getString(key);

    if (cached == null) return;

    try {
      final decoded = jsonDecode(cached) as Map<String, dynamic>;

      final dates = (decoded['dates'] as List)
          .map((value) => value.toString())
          .toSet();

      if (dates.add(dateId(date))) {
        decoded['dates'] = dates.toList()..sort();

        await prefs.setString(key, jsonEncode(decoded));
      }
    } catch (_) {
      await prefs.remove(key);
    }
  }

  // ============================================================
  // GET CACHED USER SOLVED STATUS
  // ============================================================

  Future<bool> isCachedSolved({
    required String uid,
    required DateTime date,
  }) async {
    if (!isAllowedDate(date)) return false;

    await clearExpiredCache();

    final prefs = await SharedPreferences.getInstance();

    return prefs.getBool(_solvedKey(uid, date)) ?? false;
  }

  // ============================================================
  // MARK QUESTION AS SOLVED LOCALLY
  // ============================================================

  Future<void> markSolved({
    required String uid,
    required DateTime date,
  }) async {
    if (!isAllowedDate(date)) return;

    await clearExpiredCache();

    final prefs = await SharedPreferences.getInstance();

    await prefs.setBool(_solvedKey(uid, date), true);
  }

  // ============================================================
  // FETCH USER SOLVED STATUS
  // ============================================================

  Future<bool> getSolvedStatus({
    required String uid,
    required DateTime date,
  }) async {
    if (!isAllowedDate(date)) return false;

    // Successfully solved questions do not need repeated reads.
    if (await isCachedSolved(uid: uid, date: date)) {
      return true;
    }

    final snapshot = await _firestore
        .collection('users')
        .doc(uid)
        .collection('DailyQuestionSolved')
        .doc(dateId(date))
        .get(const GetOptions(source: Source.server));

    if (snapshot.exists) {
      await markSolved(uid: uid, date: date);
      return true;
    }

    // Do not permanently cache unsolved status.
    // The user might solve the question on another device.
    return false;
  }
}
