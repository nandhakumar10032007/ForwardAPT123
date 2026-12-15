import 'dart:convert';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Replaceable, read-only review cache. Firestore remains authoritative.
class CustomTestCacheService {
  static const int capacity = 10;
  static final SharedPreferencesAsync _prefs = SharedPreferencesAsync();

  String _key(String uid) {
    if (uid.isEmpty || FirebaseAuth.instance.currentUser?.uid != uid) {
      throw StateError('Custom Test cache is not authenticated.');
    }
    return 'custom_test_cache_v1_$uid';
  }

  dynamic _encode(dynamic value) {
    if (value is Timestamp) {
      return {
        '@type': 'timestamp',
        'seconds': value.seconds,
        'nanoseconds': value.nanoseconds,
      };
    }
    if (value is DocumentReference) {
      return {'@type': 'reference', 'path': value.path};
    }
    if (value is Map) {
      return value.map((key, item) => MapEntry(key.toString(), _encode(item)));
    }
    if (value is List) return value.map(_encode).toList();
    if (value == null || value is String || value is num || value is bool) {
      return value;
    }
    throw FormatException('Unsupported cache value: ${value.runtimeType}');
  }

  dynamic _decode(dynamic value) {
    if (value is List) return value.map(_decode).toList();
    if (value is Map) {
      if (value['@type'] == 'timestamp') {
        return Timestamp(value['seconds'] as int, value['nanoseconds'] as int);
      }
      if (value['@type'] == 'reference') {
        return FirebaseFirestore.instance.doc(value['path'] as String);
      }
      return value.map<String, dynamic>(
        (key, item) => MapEntry(key.toString(), _decode(item)),
      );
    }
    return value;
  }

  /// Returns null for missing or unreadable cache. No Firestore reads.
  Future<Map<String, dynamic>?> read(String uid) async {
    final key = _key(uid);
    try {
      final raw = await _prefs.getString(key);
      if (raw == null) return null;
      final data = _decode(jsonDecode(raw));
      if (data is! Map<String, dynamic> ||
          data['version'] != 1 ||
          data['uid'] != uid ||
          data['tests'] is! List) {
        return null;
      }
      _key(uid);
      return data;
    } catch (_) {
      return null;
    }
  }

  Future<Map<String, dynamic>?> readTest(String uid, String testId) async {
    final cache = await read(uid);
    for (final entry in (cache?['tests'] as List? ?? const [])) {
      if (entry is Map<String, dynamic> && entry['testId'] == testId) {
        return entry;
      }
    }
    return null;
  }

  /// Replace the entire cache with an authoritative completed-test snapshot.
  /// Caller supplies the latest ten candidates and the verified all-time best.
  /// Each entry: testId, test, result, questions, questionDetails.
  Future<void> replace({
    required String uid,
    required int totalTests,
    required num? highScore,
    required String? bestTestId,
    required List<Map<String, dynamic>> tests,
  }) async {
    final key = _key(uid);
    final unique = <String, Map<String, dynamic>>{};
    for (final entry in tests) {
      final id = entry['testId'];
      final test = entry['test'];
      final result = entry['result'];
      if (id is! String ||
          id.isEmpty ||
          test is! Map ||
          test['status'] != 'completed' ||
          test['endedAt'] is! Timestamp ||
          result is! Map ||
          result['finalScore'] is! num) {
        throw const FormatException('Invalid completed test cache entry.');
      }
      unique[id] = entry;
    }
    final sorted = unique.values.toList()
      ..sort((a, b) {
        final at = (a['test'] as Map)['endedAt'] as Timestamp;
        final bt = (b['test'] as Map)['endedAt'] as Timestamp;
        final order = bt.compareTo(at);
        return order != 0
            ? order
            : (b['testId'] as String).compareTo(a['testId'] as String);
      });
    final best = bestTestId == null ? null : unique[bestTestId];
    if (totalTests > 0 &&
        (best == null ||
            highScore == null ||
            (best['result'] as Map)['finalScore'] != highScore)) {
      throw StateError('Verified Personal Best must be included.');
    }
    final retained = sorted.take(capacity).toList();
    if (best != null && !retained.any((e) => e['testId'] == bestTestId)) {
      if (retained.length == capacity) retained.removeLast();
      retained.add(best);
    }
    if (retained.length != (totalTests < capacity ? totalTests : capacity)) {
      throw StateError('Incomplete history snapshot.');
    }
    final payload = jsonEncode(
      _encode({
        'version': 1,
        'uid': uid,
        'totalTests': totalTests,
        'highScore': highScore,
        'bestTestId': bestTestId,
        'savedAt': Timestamp.now(),
        'tests': retained,
      }),
    );
    _key(uid);
    await _prefs.setString(key, payload);
  }

  Future<void> clear(String uid) => _prefs.remove(_key(uid));
}
