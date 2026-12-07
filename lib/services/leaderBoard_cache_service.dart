import 'dart:convert';
import 'package:shared_preferences/shared_preferences.dart';

class LeaderboardCacheService {
  LeaderboardCacheService._();

  static final LeaderboardCacheService instance =
      LeaderboardCacheService._();

  final SharedPreferencesAsync _prefs = SharedPreferencesAsync();
  static const String _cacheKey = 'forwardapt_global_leaderboard_v1';

  static DateTime currentHour() {
    const offset = Duration(hours: 5, minutes: 30);
    final istNow = DateTime.now().toUtc().add(offset);
    return DateTime.utc(istNow.year, istNow.month, istNow.day, istNow.hour)
        .subtract(offset);
  }

  Future<Map<String, dynamic>?> loadCache() async {
    try {
      final raw = await _prefs.getString(_cacheKey);
      if (raw == null || raw.isEmpty) return null;
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) return null;
      if (decoded['entries'] is! List || decoded['hour'] is! int) {
        return null;
      }
      return decoded;
    } catch (_) {
      return null;
    }
  }

  bool isCacheValid(Map<String, dynamic>? cache) {
    return cache != null &&
        cache['hour'] == currentHour().millisecondsSinceEpoch;
  }

  Future<void> saveCache({
    required List<Map<String, dynamic>> entries,
    required DateTime hour,
    required DateTime lastUpdateAt,
    required DateTime nextUpdateAt,
  }) async {
    await _prefs.setString(_cacheKey, jsonEncode({
      'hour': hour.millisecondsSinceEpoch,
      'lastUpdateAt': lastUpdateAt.millisecondsSinceEpoch,
      'nextUpdateAt': nextUpdateAt.millisecondsSinceEpoch,
      'entries': entries,
    }));
  }

  Future<void> clearCache() async {
    await _prefs.remove(_cacheKey);
  }
}
