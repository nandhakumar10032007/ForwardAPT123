import 'dart:convert';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:shared_preferences/shared_preferences.dart';

class ContestCacheService {
  ContestCacheService._();
  static final ContestCacheService instance = ContestCacheService._();
  static const int historyLimit = 5;
  static const String _historyKey = 'forwardapt_contest_v1_history';
  static const String _scorePrefix = 'forwardapt_contest_v1_scores_';
  final FirebaseFirestore _db = FirebaseFirestore.instance;
  Future<List<Map<String, dynamic>>>? _pendingHistory;
  Future<void> _scoreQueue = Future<void>.value();

  static String get _istDay {
    final now = DateTime.now().toUtc().add(const Duration(hours: 5, minutes: 30));
    return now.toIso8601String().substring(0, 10);
  }

  String _scoreKey(String uid) => '$_scorePrefix${base64Url.encode(utf8.encode(uid))}';

  Future<Map<String, dynamic>?> _read(String key) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(key);
      if (raw == null) return null;
      return Map<String, dynamic>.from(jsonDecode(raw) as Map);
    } catch (_) {
      return null;
    }
  }

  Future<void> _write(String key, Map<String, dynamic> value) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(key, jsonEncode(value));
    } catch (_) {
      // Local storage failure must not block Firestore data display.
    }
  }

  List<Map<String, dynamic>> _historyRows(Map<String, dynamic>? cache) {
    final rows = cache?['contests'];
    if (rows is! List) return [];
    return rows.whereType<Map>().map((row) => Map<String, dynamic>.from(row))
        .where((row) => row['id'] is String && row['data'] is Map)
        .take(historyLimit).toList();
  }

  static DateTime? dateValue(dynamic value) {
    if (value is Timestamp) return value.toDate();
    if (value is DateTime) return value;
    if (value is String) return DateTime.tryParse(value)?.toLocal();
    return null;
  }

  Map<String, dynamic> _contestRow(QueryDocumentSnapshot<Map<String, dynamic>> doc) {
    final data = doc.data();
    return {
      'id': doc.id,
      'data': {
        'Contest_ID': (data['Contest_ID'] ?? doc.id).toString(),
        'Contest_Date': dateValue(data['Contest_Date'])?.toUtc().toIso8601String(),
        'Start_Time': dateValue(data['Start_Time'])?.toUtc().toIso8601String(),
        'End_Time': dateValue(data['End_Time'])?.toUtc().toIso8601String(),
        'Topics': data['Topics'] is Iterable
            ? (data['Topics'] as Iterable).map((e) => e.toString()).toList()
            : (data['Topics'] ?? '').toString(),
        'Status': (data['Status'] ?? '').toString(),
        'Duration_Minutes': data['Duration_Minutes'] is num ? data['Duration_Minutes'] : 30,
        'Question_Count': data['Question_Count'] is num ? data['Question_Count'] : 13,
      },
    };
  }

  Future<List<Map<String, dynamic>>> getPreviousContests({bool forceRefresh = false}) async {
    final pending = _pendingHistory;
    if (pending != null) {
      final rows = await pending;
      if (!forceRefresh) return rows;
      // A forced refresh must not be swallowed by an ordinary cache hit.
      return getPreviousContests(forceRefresh: true);
    }
    final task = _loadHistory(forceRefresh);
    _pendingHistory = task;
    try {
      return await task;
    } finally {
      if (identical(_pendingHistory, task)) _pendingHistory = null;
    }
  }

  Future<List<Map<String, dynamic>>> _loadHistory(bool forceRefresh) async {
    final cache = await _read(_historyKey);
    final day = _istDay;
    if (!forceRefresh && cache?['day'] == day) return _historyRows(cache);
    try {
      final snapshot = await _db.collection('Contest_Questions')
          .where('End_Time', isLessThanOrEqualTo: Timestamp.now())
          .orderBy('End_Time', descending: true)
          .limit(historyLimit).get(const GetOptions(source: Source.server));
      final rows = snapshot.docs.map(_contestRow).toList();
      await _write(_historyKey, {'day': day, 'contests': rows});
      return rows;
    } catch (_) {
      if (cache != null) return _historyRows(cache);
      rethrow;
    }
  }

  // Historical pagination is intentionally not persisted.
  Future<QuerySnapshot<Map<String, dynamic>>> getOlderContests({
    required Timestamp completedBefore,
    DocumentSnapshot<Map<String, dynamic>>? after,
    int pageSize = 10,
  }) {
    Query<Map<String, dynamic>> query = _db.collection('Contest_Questions')
        .where('End_Time', isLessThanOrEqualTo: completedBefore)
        .orderBy('End_Time', descending: true).limit(pageSize.clamp(1, 50).toInt());
    if (after != null) query = query.startAfterDocument(after);
    return query.get(const GetOptions(source: Source.server));
  }

  Future<Map<String, dynamic>?> getCachedFinalizedScore({required String uid, required String contestId}) async {
    final history = _historyRows(await _read(_historyKey));
    if (!history.any((row) => row['id'] == contestId)) return null;
    final cache = await _read(_scoreKey(uid));
    final scores = cache?['scores'];
    if (scores is! Map || scores[contestId] is! Map) return null;
    return Map<String, dynamic>.from(scores[contestId] as Map);
  }

  // Caller must establish finalization from authoritative result data.
  // A zero score alone is never proof of finalization.
  Future<void> saveFinalizedScore({required String uid, required String contestId, required num score}) {
    if (!score.isFinite) return Future<void>.value();
    return _serializeScores(() async {
      final history = _historyRows(await _read(_historyKey));
      final ids = history.map((row) => row['id'] as String).toSet();
      final key = _scoreKey(uid);
      final cache = await _read(key);
      final raw = cache?['scores'];
      final scores = raw is Map ? Map<String, dynamic>.from(raw) : <String, dynamic>{};
      scores.removeWhere((id, _) => !ids.contains(id));
      if (ids.contains(contestId)) scores[contestId] = {'Final_Score': score};
      await _write(key, {'scores': scores});
    });
  }

  Future<void> pruneScores(String uid) => _serializeScores(() async {
    final history = _historyRows(await _read(_historyKey));
    final ids = history.map((row) => row['id'] as String).toSet();
    final key = _scoreKey(uid);
    final cache = await _read(key);
    final raw = cache?['scores'];
    if (raw is! Map) return;
    final scores = Map<String, dynamic>.from(raw);
    scores.removeWhere((id, _) => !ids.contains(id));
    await _write(key, {'scores': scores});
  });

  Future<void> _serializeScores(Future<void> Function() action) {
    final task = _scoreQueue.then((_) => action());
    _scoreQueue = task.catchError((Object _) {});
    return task;
  }
}
