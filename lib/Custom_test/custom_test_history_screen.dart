import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';

import 'custom_test_dashboard.dart';
import '../services/custom_test_cache_service.dart';
import '../services/custom_test_session_service.dart';

class CustomTestHistoryScreen extends StatefulWidget {
  const CustomTestHistoryScreen({super.key});

  @override
  State<CustomTestHistoryScreen> createState() =>
      _CustomTestHistoryScreenState();
}

class _CustomTestHistoryScreenState extends State<CustomTestHistoryScreen> {
  static const _primary = Color(0xFF4F46E5);
  static const _muted = Color(0xFF777A87);
  static const _text = Color(0xFF171923);
  static const _background = Color(0xFFF7F8FC);
  final _cache = CustomTestCacheService();
  String? _bestTestId;
  final List<_HistoryEntry> _entries = [];
  bool _loading = true;
  String? _error;
  int? _total;
  num? _high;
  late final String? _uid;

  @override
  void initState() {
    super.initState();
    _uid = FirebaseAuth.instance.currentUser?.uid;
    _load();
  }

  void _showCache(Map<String, dynamic> snapshot) {
    if (!mounted || FirebaseAuth.instance.currentUser?.uid != _uid) return;
    final rows = (snapshot['tests'] as List).map((raw) {
      final entry = Map<String, dynamic>.from(raw as Map);
      return _HistoryEntry(
        entry['testId'] as String,
        Map<String, dynamic>.from(entry['test'] as Map),
        Map<String, dynamic>.from(entry['result'] as Map),
      );
    }).toList();
    setState(() {
      _entries
        ..clear()
        ..addAll(rows);
      _total = snapshot['totalTests'] as int?;
      _high = snapshot['highScore'] as num?;
      _bestTestId = snapshot['bestTestId'] as String?;
    });
  }

  Future<void> _load({bool reset = false}) async {
    if (!mounted) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    var hasCache = false;
    try {
      final uid = _uid;
      if (uid == null || FirebaseAuth.instance.currentUser?.uid != uid) {
        throw StateError('Please sign in again.');
      }
      final cached = await _cache.read(uid);
      if (!mounted) return;
      if (cached != null) {
        _showCache(cached);
        hasCache = true;
      }
      // Ordinary history visits use local storage only. Explicit refresh
      // and first-time visits synchronize with Firestore.
      if (cached == null || reset) {
        await CustomTestSessionService.syncCompletedTests(uid);
        final updated = await _cache.read(uid);
        if (updated == null) {
          throw StateError('History cache is unavailable.');
        }
        _showCache(updated);
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = hasCache
              ? 'Refresh failed. Showing saved history. $e'
              : e.toString();
        });
      }
    } finally {
      if (mounted) {
        setState(() {
          _loading = false;
        });
      }
    }
  }

  String _number(dynamic value) => value is num
      ? value.toStringAsFixed(2).replaceFirst(RegExp(r'\.?0+$'), '')
      : '—';

  String _date(dynamic value) {
    if (value is! Timestamp) return 'Date unavailable';
    final d = value.toDate().toLocal();
    const months = [
      'January',
      'February',
      'March',
      'April',
      'May',
      'June',
      'July',
      'August',
      'September',
      'October',
      'November',
      'December',
    ];
    return '${d.day} ${months[d.month - 1]} ${d.year}';
  }

  Widget _summary(
    String label,
    String value,
    IconData icon,
    Color color,
    Color background,
  ) => Container(
    padding: const EdgeInsets.all(16),
    decoration: BoxDecoration(
      color: background,
      borderRadius: BorderRadius.circular(16),
    ),
    child: Column(
      children: [
        Icon(icon, color: color, size: 26),
        const SizedBox(height: 8),
        Text(
          value,
          style: TextStyle(
            color: color,
            fontSize: 25,
            fontWeight: FontWeight.w800,
          ),
        ),
        Text(
          label,
          textAlign: TextAlign.center,
          style: const TextStyle(color: _muted, fontSize: 12),
        ),
      ],
    ),
  );

  Widget _metric(String label, String value, {Color color = _text}) => Expanded(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: const TextStyle(color: _muted, fontSize: 12)),
        const SizedBox(height: 5),
        Text(
          value,
          style: TextStyle(
            color: color,
            fontSize: 17,
            fontWeight: FontWeight.w800,
          ),
        ),
      ],
    ),
  );

  Widget _testCard(_HistoryEntry entry) {
    final test = entry.test;
    final score = entry.score;
    final best =
        entry.id == _bestTestId &&
        _high != null &&
        score?['finalScore'] == _high;
    final finalScore = score?['finalScore'];
    final scoreColor = finalScore is num && finalScore < 0
        ? const Color(0xFFDC2626)
        : const Color(0xFF15803D);
    return Container(
      margin: const EdgeInsets.only(bottom: 14),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFFE7E8EE)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  entry.id,
                  style: const TextStyle(
                    color: _text,
                    fontSize: 17,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
              if (best)
                const Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.emoji_events_rounded,
                      color: Color(0xFFD97706),
                      size: 17,
                    ),
                    SizedBox(width: 4),
                    Text(
                      'Personal Best',
                      style: TextStyle(
                        color: Color(0xFFB45309),
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            _date(test['endedAt']),
            style: const TextStyle(color: _muted, fontSize: 12),
          ),
          const Divider(height: 26, color: Color(0xFFE7E8EE)),
          Row(
            children: [
              _metric('Score', _number(finalScore), color: scoreColor),
              _metric(
                'Solved',
                '${_number(score?['solvedQuestions'])}/${_number(test['totalQuestions'])}',
              ),
              _metric('Duration', '${_number(test['durationMinutes'])} min'),
            ],
          ),
          const SizedBox(height: 16),
          SizedBox(
            width: double.infinity,
            child: FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: _primary,
                foregroundColor: Colors.white,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10),
                ),
              ),
              onPressed: score == null
                  ? null
                  : () {
                      Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) => CustomTestDashboard(
                            testId: entry.id,
                            initialIndex: 2,
                          ),
                        ),
                      );
                    },
              child: const Text('View Result'),
            ),
          ),
          if (score == null)
            const Text('Result unavailable', style: TextStyle(color: _muted)),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: _background,
    appBar: AppBar(
      backgroundColor: Colors.white,
      foregroundColor: _primary,
      surfaceTintColor: Colors.transparent,
      title: Row(
        children: [
          Image.asset('assets/app_icon.png', width: 32, height: 32),
          const SizedBox(width: 10),
          const Expanded(
            child: Text(
              'Custom Test History',
              style: TextStyle(
                color: _text,
                fontSize: 19,
                fontWeight: FontWeight.w800,
              ),
            ),
          ),
        ],
      ),
      actions: [
        IconButton(
          tooltip: 'Refresh',
          onPressed: _loading ? null : () => _load(reset: true),
          icon: const Icon(Icons.refresh_rounded),
        ),
      ],
    ),
    body: SafeArea(
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1440),
          child: RefreshIndicator(
            onRefresh: () async {
              if (!_loading) await _load(reset: true);
            },
            child: ListView(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.all(20),
              children: [
                Row(
                  children: [
                    Expanded(
                      child: _summary(
                        'Total Tests',
                        _total?.toString() ?? '—',
                        Icons.assignment_rounded,
                        _primary,
                        const Color(0xFFEDEBFF),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: _summary(
                        'High Score',
                        _number(_high),
                        Icons.emoji_events_rounded,
                        const Color(0xFFB45309),
                        const Color(0xFFFFF4DB),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 24),
                const Text(
                  'Previous Tests',
                  style: TextStyle(
                    color: _text,
                    fontSize: 20,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const SizedBox(height: 14),
                LayoutBuilder(
                  builder: (context, constraints) {
                    final width = constraints.maxWidth;
                    final columns = width >= 1200 ? 3 : (width >= 760 ? 2 : 1);
                    const gap = 14.0;
                    final cardWidth = (width - gap * (columns - 1)) / columns;
                    return Wrap(
                      spacing: gap,
                      children: [
                        for (final entry in _entries)
                          SizedBox(width: cardWidth, child: _testCard(entry)),
                      ],
                    );
                  },
                ),
                if (_loading)
                  const Padding(
                    padding: EdgeInsets.all(24),
                    child: Center(
                      child: CircularProgressIndicator(color: _primary),
                    ),
                  ),
                if (_error != null) ...[
                  Text(
                    _entries.isEmpty
                        ? 'Could not load test history.'
                        : 'Could not refresh test history.',
                    style: const TextStyle(color: _text),
                  ),
                  SelectableText(
                    _error!,
                    style: const TextStyle(color: _muted, fontSize: 12),
                  ),
                  TextButton(
                    onPressed: _loading ? null : () => _load(reset: true),
                    child: const Text('Retry'),
                  ),
                ],
                if (!_loading && _error == null && _entries.isEmpty)
                  const Padding(
                    padding: EdgeInsets.all(30),
                    child: Column(
                      children: [
                        Icon(Icons.history_rounded, size: 48, color: _muted),
                        SizedBox(height: 12),
                        Text(
                          'No completed tests yet',
                          style: TextStyle(
                            color: _text,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        SizedBox(height: 6),
                        Text(
                          'Complete a Custom Test to see it here.',
                          textAlign: TextAlign.center,
                          style: TextStyle(color: _muted),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    ),
  );
}

class _HistoryEntry {
  final String id;
  final Map<String, dynamic> test;
  final Map<String, dynamic>? score;
  const _HistoryEntry(this.id, this.test, this.score);
}
