
import 'package:flutter/material.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:intl/intl.dart';

import '../services/leaderboard_service.dart';

class LeaderBoardScreen extends StatefulWidget {
  const LeaderBoardScreen({super.key});

  @override
  State<LeaderBoardScreen> createState() =>
      _LeaderBoardScreenState();
}

class _LeaderBoardScreenState extends State<LeaderBoardScreen> {
  final LeaderboardService _service = LeaderboardService();

  List<LeaderboardEntry> _entries = [];

  DateTime? _lastUpdateAt;
  DateTime? _nextUpdateAt;

  bool _isLoading = true;
  bool _isRefreshing = false;

  String? _errorMessage;

  final String? _currentUserId =
      FirebaseAuth.instance.currentUser?.uid;

  @override
  void initState() {
    super.initState();
    _loadLeaderboard();
  }

  // =========================================================
  // LOAD LEADERBOARD
  // =========================================================

  Future<void> _loadLeaderboard() async {
    if (_isRefreshing) return;

    setState(() {
      _isRefreshing = true;

      if (_entries.isEmpty) {
        _isLoading = true;
      }

      _errorMessage = null;
    });

    try {
      final entries = await _service.getTop15();

      final refreshInfo =
          await _service.getRefreshInformation();

      if (!mounted) return;

      setState(() {
        _entries = entries;

        _lastUpdateAt =
            refreshInfo['LastUpdateAt'];

        _nextUpdateAt =
            refreshInfo['NextUpdateAt'];

        _isLoading = false;
        _isRefreshing = false;
      });
    } catch (e) {
      if (!mounted) return;

      setState(() {
        _errorMessage =
            'Unable to load leaderboard. Please try again.';

        _isLoading = false;
        _isRefreshing = false;
      });

      debugPrint('Leaderboard error: $e');
    }
  }

  // =========================================================
  // FORMAT TIME
  // =========================================================

  String _formatTime(DateTime? time) {
    if (time == null) return '--';

    return DateFormat('hh:mm a').format(time);
  }

  // =========================================================
  // REFRESH INFORMATION
  // =========================================================

  Widget _buildRefreshInformation() {
    return Container(
      margin: const EdgeInsets.fromLTRB(16, 12, 16, 16),
      padding: const EdgeInsets.symmetric(
        horizontal: 16,
        vertical: 14,
      ),
      decoration: BoxDecoration(
        color: const Color(0xFFF2F5FA),
        borderRadius: BorderRadius.circular(16),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'LAST UPDATED',
                  style: TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.w700,
                    color: Colors.black54,
                    letterSpacing: 0.7,
                  ),
                ),
                const SizedBox(height: 5),
                Text(
                  _formatTime(_lastUpdateAt),
                  style: const TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ],
            ),
          ),
          Container(
            height: 35,
            width: 1,
            color: Colors.black12,
          ),
          const SizedBox(width: 16),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'NEXT UPDATE',
                  style: TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.w700,
                    color: Colors.black54,
                    letterSpacing: 0.7,
                  ),
                ),
                const SizedBox(height: 5),
                Text(
                  _formatTime(_nextUpdateAt),
                  style: const TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.bold,
                    color: Color(0xFF2476D2),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  // =========================================================
  // TOP THREE
  // =========================================================

  Widget _buildTopThree() {
    if (_entries.isEmpty) {
      return const SizedBox.shrink();
    }

    final first = _entries.isNotEmpty ? _entries[0] : null;
    final second = _entries.length > 1 ? _entries[1] : null;
    final third = _entries.length > 2 ? _entries[2] : null;

    return Container(
      margin: const EdgeInsets.fromLTRB(16, 8, 16, 20),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          colors: [
            Color(0xFF172B55),
            Color(0xFF285A94),
          ],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(22),
      ),
      child: Column(
        children: [
          const Text(
            'TOP PERFORMERS',
            style: TextStyle(
              color: Colors.white,
              fontSize: 13,
              letterSpacing: 1.5,
              fontWeight: FontWeight.bold,
            ),
          ),
          const SizedBox(height: 22),
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              if (second != null)
                Expanded(
                  child: _buildPodiumUser(
                    second,
                    '🥈',
                    2,
                    100,
                  ),
                ),
              if (first != null)
                Expanded(
                  child: _buildPodiumUser(
                    first,
                    '🥇',
                    1,
                    125,
                  ),
                ),
              if (third != null)
                Expanded(
                  child: _buildPodiumUser(
                    third,
                    '🥉',
                    3,
                    85,
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildPodiumUser(
    LeaderboardEntry user,
    String medal,
    int rank,
    double height,
  ) {
    final isMe = user.userId == _currentUserId;

    return Column(
      children: [
        Text(
          medal,
          style: const TextStyle(fontSize: 30),
        ),
        const SizedBox(height: 7),
        CircleAvatar(
          radius: rank == 1 ? 29 : 24,
          backgroundColor: Colors.white,
          child: Text(
            user.username.isNotEmpty
                ? user.username[0].toUpperCase()
                : '?',
            style: const TextStyle(
              fontWeight: FontWeight.bold,
              fontSize: 22,
              color: Color(0xFF172B55),
            ),
          ),
        ),
        const SizedBox(height: 8),
        Text(
          user.username,
          textAlign: TextAlign.center,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            color: Colors.white,
            fontWeight:
                isMe ? FontWeight.w900 : FontWeight.w600,
            fontSize: 12,
          ),
        ),
        const SizedBox(height: 4),
        Text(
          '${user.aq} AQ',
          style: const TextStyle(
            color: Colors.white70,
            fontSize: 12,
            fontWeight: FontWeight.bold,
          ),
        ),
        const SizedBox(height: 10),
        Container(
          height: height,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: rank == 1
                ? const Color(0xFFFFC857)
                : Colors.white.withValues(alpha: 0.20),
            borderRadius: const BorderRadius.vertical(
              top: Radius.circular(12),
            ),
          ),
          child: Text(
            '#$rank',
            style: TextStyle(
              fontSize: 23,
              fontWeight: FontWeight.bold,
              color: rank == 1
                  ? const Color(0xFF573B00)
                  : Colors.white,
            ),
          ),
        ),
      ],
    );
  }

  // =========================================================
  // LEADERBOARD ROW
  // =========================================================

  Widget _buildLeaderboardRow(
    LeaderboardEntry user,
  ) {
    final bool isMe =
        user.userId == _currentUserId;

    return Container(
      margin: const EdgeInsets.symmetric(
        horizontal: 16,
        vertical: 5,
      ),
      padding: const EdgeInsets.symmetric(
        horizontal: 14,
        vertical: 14,
      ),
      decoration: BoxDecoration(
        color: isMe
            ? const Color(0xFFE6F1FF)
            : Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: isMe
              ? const Color(0xFF3985DD)
              : const Color(0xFFEAECEF),
          width: isMe ? 1.5 : 1,
        ),
      ),
      child: Row(
        children: [
          SizedBox(
            width: 38,
            child: Text(
              '#${user.rank}',
              style: TextStyle(
                fontWeight: FontWeight.bold,
                fontSize: 16,
                color: user.rank <= 3
                    ? const Color(0xFFCE9224)
                    : Colors.black87,
              ),
            ),
          ),
          CircleAvatar(
            radius: 21,
            backgroundColor: isMe
                ? const Color(0xFF2476D2)
                : const Color(0xFFE9EEF5),
            child: Text(
              user.username.isNotEmpty
                  ? user.username[0].toUpperCase()
                  : '?',
              style: TextStyle(
                fontWeight: FontWeight.bold,
                color: isMe
                    ? Colors.white
                    : const Color(0xFF34445B),
              ),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment:
                  CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: Text(
                        user.username,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                    if (isMe) ...[
                      const SizedBox(width: 6),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 7,
                          vertical: 3,
                        ),
                        decoration: BoxDecoration(
                          color: const Color(0xFF2476D2),
                          borderRadius:
                              BorderRadius.circular(20),
                        ),
                        child: const Text(
                          'YOU',
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: 9,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
                const SizedBox(height: 4),
                Text(
                  isMe ? 'Your position' : 'AQ Ranking',
                  style: const TextStyle(
                    color: Colors.black54,
                    fontSize: 11,
                  ),
                ),
              ],
            ),
          ),
          Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Text(
                '${user.aq}',
                style: const TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.bold,
                  color: Color(0xFF2476D2),
                ),
              ),
              const Text(
                'AQ POINTS',
                style: TextStyle(
                  fontSize: 9,
                  color: Colors.black54,
                  letterSpacing: 0.5,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  // =========================================================
  // EMPTY STATE
  // =========================================================

  Widget _buildEmptyState() {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(30),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(
              Icons.emoji_events_outlined,
              size: 65,
              color: Colors.black26,
            ),
            const SizedBox(height: 16),
            const Text(
              'No Rankings Yet',
              style: TextStyle(
                fontSize: 19,
                fontWeight: FontWeight.bold,
              ),
            ),
            const SizedBox(height: 8),
            const Text(
              'Solve Common Questions and earn AQ points '
              'to appear on the leaderboard!',
              textAlign: TextAlign.center,
              style: TextStyle(
                color: Colors.black54,
                height: 1.5,
              ),
            ),
          ],
        ),
      ),
    );
  }

  // =========================================================
  // ERROR STATE
  // =========================================================

  Widget _buildErrorState() {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(25),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(
              Icons.cloud_off_outlined,
              size: 55,
              color: Colors.redAccent,
            ),
            const SizedBox(height: 12),
            Text(
              _errorMessage ?? 'Something went wrong.',
              textAlign: TextAlign.center,
            ),
          ],
        ),
      ),
    );
  }

  // =========================================================
  // BUILD
  // =========================================================

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFF7F8FB),
      appBar: AppBar(
        elevation: 0,
        backgroundColor: Colors.white,
        foregroundColor: const Color(0xFF172B55),
        centerTitle: true,
        title: const Text(
          'Leaderboard',
          style: TextStyle(
            fontWeight: FontWeight.bold,
            fontSize: 19,
          ),
        ),
      ),
      body: _isLoading
          ? const Center(
              child: CircularProgressIndicator(),
            )
          : _errorMessage != null && _entries.isEmpty
              ? _buildErrorState()
              : _entries.isEmpty
                  ? ListView(
                      physics: const ClampingScrollPhysics(),
                      children: [
                        _buildRefreshInformation(),
                        SizedBox(
                          height:
                              MediaQuery.of(context).size.height * 0.45,
                          child: _buildEmptyState(),
                        ),
                      ],
                    )
                  : ListView(
                      physics: const ClampingScrollPhysics(),
                      children: [
                        _buildRefreshInformation(),
                        _buildTopThree(),
                        const Padding(
                          padding: EdgeInsets.fromLTRB(
                            20,
                            0,
                            20,
                            10,
                          ),
                          child: Text(
                            'ALL RANKINGS',
                            style: TextStyle(
                              fontWeight: FontWeight.bold,
                              fontSize: 13,
                              letterSpacing: 1,
                              color: Color(0xFF34445B),
                            ),
                          ),
                        ),
                        ..._entries.map(
                          _buildLeaderboardRow,
                        ),
                        const SizedBox(height: 25),
                      ],
                    ),
    );
  }
}
