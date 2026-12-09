
import 'package:flutter/material.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:intl/intl.dart';

import '../services/leaderboard_service.dart';
import 'avatar_picker.dart';

class LeaderBoardScreen extends StatefulWidget {
  final bool embedded;
  const LeaderBoardScreen({super.key, this.embedded = false});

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

  static const _primary = Color(0xFF4F46E5);
  static const _indigo = Color(0xFF312E81);

  Widget _buildRefreshInformation() => Padding(
    padding: const EdgeInsets.fromLTRB(20, 12, 20, 8),
    child: Text('Updated ${_formatTime(_lastUpdateAt)} · Next update ${_formatTime(_nextUpdateAt)}',
      style: const TextStyle(color: Color(0xFFD5D7FF), fontSize: 12)),
  );

  Widget _buildTopThree() {
    final byRank = {for (final entry in _entries) entry.rank: entry};
    return Container(
      decoration: BoxDecoration(color: _indigo, borderRadius: BorderRadius.circular(20)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        _buildRefreshInformation(),
        if (_entries.isNotEmpty)
          Padding(padding: const EdgeInsets.fromLTRB(12, 8, 12, 0), child: Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [for (final rank in [2, 1, 3]) ...[
              if (rank != 2) const SizedBox(width: 5),
              Expanded(child: byRank[rank] == null ? const SizedBox.shrink() : _buildPodiumUser(byRank[rank]!)),
            ]],
          )),
      ]),
    );
  }

  Widget _buildPodiumUser(LeaderboardEntry user) {
    final rank = user.rank;
    final color = rank == 1 ? const Color(0xFFFFC323) : rank == 2 ? const Color(0xFF6662E8) : const Color(0xFFA5B4FC);
    final ink = rank == 2 ? Colors.white : const Color(0xFF171923);
    return Column(mainAxisSize: MainAxisSize.min, children: [
      SizedBox(height: rank == 1 ? 170 : 120, width: double.infinity,
        child: CustomPaint(painter: _TrophyPersonPainter(rank))),
      Container(
        constraints: BoxConstraints(minHeight: rank == 1 ? 122 : rank == 2 ? 100 : 88),
        width: double.infinity,
        padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 12),
        decoration: BoxDecoration(color: color, borderRadius: const BorderRadius.vertical(top: Radius.circular(16))),
        child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
          Text('$rank', style: TextStyle(color: ink, fontSize: 28, fontWeight: FontWeight.w900)),
          Text(user.username, maxLines: 2, overflow: TextOverflow.ellipsis, textAlign: TextAlign.center,
            style: TextStyle(color: ink, fontSize: 12, fontWeight: FontWeight.w800)),
          Text('${user.aq} AQ', textAlign: TextAlign.center, style: TextStyle(color: ink, fontSize: 12, fontWeight: FontWeight.w700)),
        ]),
      ),
    ]);
  }

  Widget _buildLeaderboardRow(LeaderboardEntry user) {
    final isMe = user.userId == _currentUserId;
    final rank = user.rank;
    final ink = isMe ? _primary : rank == 1 ? const Color(0xFFA65308) : rank == 2 ? const Color(0xFF475569) : rank == 3 ? const Color(0xFF9A3412) : _primary;
    final tint = isMe ? const Color(0xFFEEF0FF) : rank == 1 ? const Color(0xFFFFFAE8) : rank == 2 ? const Color(0xFFF3F5F8) : rank == 3 ? const Color(0xFFFFF5E9) : Colors.white;
    final medal = isMe ? _primary : rank == 1 ? const Color(0xFFFFC323) : rank == 2 ? const Color(0xFFCBD5E1) : rank == 3 ? const Color(0xFFF0B58C) : const Color(0xFFE0E4FF);
    final previous = _entries.where((e) => e.rank == rank - 1);
    final gap = previous.isEmpty ? null : previous.first.aq - user.aq;
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 12),
      decoration: BoxDecoration(color: tint, borderRadius: BorderRadius.circular(16),
        border: Border.all(color: isMe ? _primary : rank <= 3 ? medal : const Color(0xFFE7E8EE), width: isMe ? 2 : 1)),
      child: Row(children: [
        CircleAvatar(radius: 15, backgroundColor: medal, child: Text('$rank', style: TextStyle(color: isMe ? Colors.white : ink, fontWeight: FontWeight.w800, fontSize: 12))),
        const SizedBox(width: 8),
        if (ProfileAvatars.isValid(user.profileAvatar))
          UserProfileAvatar(
            username: user.username,
            avatarId: user.profileAvatar,
            size: 38,
          )
        else
          CircleAvatar(radius: 19, backgroundColor: isMe ? _primary : medal.withValues(alpha: .45), child: Text(user.username.isEmpty ? '?' : String.fromCharCode(user.username.runes.first).toUpperCase(), style: TextStyle(color: isMe ? Colors.white : ink, fontWeight: FontWeight.w800))),
        const SizedBox(width: 10),
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Wrap(spacing: 5, runSpacing: 3, crossAxisAlignment: WrapCrossAlignment.center, children: [
            Text(user.username, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w800, color: Color(0xFF171923))),
            if (isMe) Container(padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3), decoration: BoxDecoration(color: _primary, borderRadius: BorderRadius.circular(20)), child: const Text('YOU', style: TextStyle(color: Colors.white, fontSize: 9, fontWeight: FontWeight.bold))),
          ]),
          if (isMe) Text(gap == null ? 'Your position' : gap <= 0 ? 'Tied AQ with #${rank - 1}' : '$gap pts to match #${rank - 1}', style: const TextStyle(color: _primary, fontSize: 11, fontWeight: FontWeight.w600)),
        ])),
        const SizedBox(width: 8),
        Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
          Text('${user.aq}', style: TextStyle(color: ink, fontSize: 19, fontWeight: FontWeight.w900)),
          const Text('AQ POINTS', style: TextStyle(fontSize: 9, color: Color(0xFF777A87), fontWeight: FontWeight.w600)),
        ]),
      ]),
    );
  }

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

  Widget _buildRankings() => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
    const Padding(padding: EdgeInsets.only(bottom: 12), child: Text('ALL RANKINGS', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 14, letterSpacing: 1, color: Color(0xFF5B6070)))),
    ..._entries.map(_buildLeaderboardRow),
  ]);

  @override
  Widget build(BuildContext context) {
    if (widget.embedded) {
      if (_isLoading) {
        return const Padding(
          padding: EdgeInsets.all(24),
          child: Center(child: CircularProgressIndicator(color: _primary)),
        );
      }
      if (_errorMessage != null && _entries.isEmpty) {
        return _buildErrorState();
      }
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _buildTopThree(),
          if (_entries.isEmpty)
            _buildEmptyState()
          else ...[
            const SizedBox(height: 20),
            _buildRankings(),
          ],
        ],
      );
    }
    return Scaffold(
      backgroundColor: const Color(0xFFF7F8FC),
      appBar: AppBar(backgroundColor: _indigo, foregroundColor: Colors.white, elevation: 0,
        title: const Text('Leaderboard', style: TextStyle(fontWeight: FontWeight.w800))),
      body: _isLoading ? const Center(child: CircularProgressIndicator(color: _primary))
        : _errorMessage != null && _entries.isEmpty ? _buildErrorState()
        : LayoutBuilder(builder: (context, viewport) {
          final desktop = viewport.maxWidth >= 900;
          return SingleChildScrollView(
            physics: const ClampingScrollPhysics(),
            padding: EdgeInsets.all(desktop ? 24 : 12),
            child: Center(child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 1200),
              child: _entries.isEmpty ? Column(children: [_buildTopThree(), _buildEmptyState()])
                : Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                    _buildTopThree(), const SizedBox(height: 20), _buildRankings(),
                  ]),
            )),
          );
        }),
    );
  }
}

// Decorative, scalable trophy illustration; no assets or dependencies.
class _TrophyPersonPainter extends CustomPainter {
  final int rank;
  const _TrophyPersonPainter(this.rank);

  @override
  void paint(Canvas canvas, Size size) {
    final scale = (size.width / 100 < size.height / 150 ? size.width / 100 : size.height / 150);
    canvas.save();
    canvas.translate((size.width - 100 * scale) / 2, size.height - 150 * scale);
    canvas.scale(scale);
    final p = Paint()..isAntiAlias = true;
    void oval(double x, double y, double w, double h, Color color) {
      canvas.drawOval(Rect.fromLTWH(x,y,w,h), p..color = color..style = PaintingStyle.fill);
    }
    void line(double x, double y, double x2, double y2, double width, Color color) {
      canvas.drawLine(Offset(x,y), Offset(x2,y2), p..color = color..strokeWidth = width..strokeCap = StrokeCap.round..style = PaintingStyle.stroke);
      p.style = PaintingStyle.fill;
    }
    final shirt = rank == 1 ? Colors.white : rank == 2 ? const Color(0xFFA5B4FC) : const Color(0xFFFFB86B);
    final skin = rank == 1 ? const Color(0xFFF4C49B) : rank == 2 ? const Color(0xFFCB936B) : const Color(0xFF9C6548);
    const dark = Color(0xFF151C35);
    final cup = rank == 1 ? const Color(0xFFFFC323) : rank == 2 ? const Color(0xFFCBD5E1) : const Color(0xFFE5A16E);
    line(44,91,44,138,8,dark); line(57,91,57,138,8,dark);
    oval(33,137,18,8,dark); oval(51,137,18,8,dark);
    oval(37,37,27,29,skin); oval(37,34,27,14,dark);
    canvas.drawRRect(RRect.fromRectAndRadius(const Rect.fromLTWH(34,64,34,40), const Radius.circular(13)), p..color = shirt);
    final cx = rank == 1 ? 50.0 : 79.0;
    final cy = rank == 1 ? 8.0 : 31.0;
    if (rank == 1) {
      line(38,72,25,23,10,shirt); line(63,72,75,23,10,shirt);
      oval(20,15,11,11,skin); oval(70,15,11,11,skin);
    } else {
      line(37,72,29,98,10,shirt); oval(24,93,11,11,skin);
      line(64,72,79,49,10,shirt); oval(74,43,11,11,skin);
    }
    final w = rank == 1 ? 30.0 : 20.0;
    canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(cx-w/2,cy,w,22), const Radius.circular(7)), p..color = cup);
    p..style = PaintingStyle.stroke..strokeWidth = 3;
    canvas.drawOval(Rect.fromLTWH(cx-w/2-7,cy+2,13,12),p);
    canvas.drawOval(Rect.fromLTWH(cx+w/2-6,cy+2,13,12),p);
    p.style = PaintingStyle.fill;
    line(cx,cy+20,cx,cy+30,4,cup); line(cx-9,cy+31,cx+9,cy+31,4,cup);
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _TrophyPersonPainter oldDelegate) => oldDelegate.rank != rank;
}
