import 'dart:convert';
import 'package:shared_preferences/shared_preferences.dart';

/// Persistent Profile cache. Fetch callbacks are supplied by the Profile page.
class ProfileCacheService {
  ProfileCacheService._();
  static final ProfileCacheService instance = ProfileCacheService._();
  static const String _prefix = 'forwardapt_profile_v1';
  final Map<String, Future<Map<String, dynamic>>> _pending = {};

  static DateTime _istNow() =>
      DateTime.now().toUtc().add(const Duration(hours: 5, minutes: 30));

  static String _two(int value) => value.toString().padLeft(2, '0');

  static String _period(bool hourly) {
    final now = _istNow();
    final day = '${now.year}-${_two(now.month)}-${_two(now.day)}';
    return hourly ? '$day-${_two(now.hour)}' : day;
  }

  static String _userKey(String uid, String category) {
    if (uid.trim().isEmpty) {
      throw ArgumentError.value(uid, 'uid', 'UID cannot be empty');
    }
    return '${_prefix}_${category}_${base64Url.encode(utf8.encode(uid))}';
  }

  /// Rank data belongs to the signed-in user.
  Future<Map<String, dynamic>> getRank({
    required String uid,
    required Future<Map<String, dynamic>> Function() fetch,
  }) => _get(_userKey(uid, 'rank'), true, fetch);

  /// Shared question totals are identical for all users.
  Future<Map<String, dynamic>> getAvailableStatistics({
    required Future<Map<String, dynamic>> Function() fetch,
  }) => _get('${_prefix}_available', false, fetch);

  /// Solved counts grouped by topic belong to the signed-in user.
  Future<Map<String, dynamic>> getTopicProgress({
    required String uid,
    required Future<Map<String, dynamic>> Function() fetch,
  }) => _get(_userKey(uid, 'topics'), false, fetch);

  Future<Map<String, dynamic>> _get(
    String key,
    bool hourly,
    Future<Map<String, dynamic>> Function() fetch,
  ) async {
    final existing = _pending[key];
    if (existing != null) return existing;
    final operation = _load(key, hourly, fetch);
    _pending[key] = operation;
    try {
      return await operation;
    } finally {
      _pending.remove(key);
    }
  }

  Future<Map<String, dynamic>> _load(
    String key,
    bool hourly,
    Future<Map<String, dynamic>> Function() fetch,
  ) async {
    final period = _period(hourly);
    SharedPreferences? prefs;
    Map<String, dynamic>? cached;
    String? cachedPeriod;
    try {
      prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(key);
      if (raw != null) {
        final decoded = jsonDecode(raw);
        if (decoded is Map<String, dynamic> &&
            decoded['data'] is Map<String, dynamic>) {
          cached = Map<String, dynamic>.from(decoded['data'] as Map);
          cachedPeriod = decoded['period'] as String?;
        }
      }
    } catch (_) {
      // Invalid or unavailable local storage must not block Profile loading.
    }
    if (cached != null && cachedPeriod == period) return cached;

    late final Map<String, dynamic> fresh;
    try {
      fresh = await fetch();
    } catch (_) {
      // Preserve stale data on network failure. Retry on the next opening.
      if (cached != null) return cached;
      rethrow;
    }
    try {
      await prefs?.setString(key, jsonEncode({
        'period': period,
        'data': fresh,
      }));
    } catch (_) {
      // Fresh data can still be displayed if local persistence fails.
    }
    return fresh;
  }
}
