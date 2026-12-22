import 'package:flutter/material.dart';

import '../services/group_test_session_service.dart';

class GroupTestLeaderboardScreen extends StatelessWidget {
  final GroupTestSessionService session;

  const GroupTestLeaderboardScreen({super.key, required this.session});

  static const Color _primary = Color(0xFF4F46E5);
  static const Color _background = Color(0xFFF7F8FC);
  static const Color _text = Color(0xFF171923);
  static const Color _muted = Color(0xFF777A87);
  static const Color _green = Color(0xFF15803D);
  static const Color _red = Color(0xFFDC2626);
  static const Color _orange = Color(0xFFB45309);
  static const Color _border = Color(0xFFE5E6EB);

  // ==========================================================
  // DATA HELPERS
  // ==========================================================

  double _number(dynamic value) {
    if (value is num && value.isFinite) {
      return value.toDouble();
    }

    return 0;
  }

  int _integer(dynamic value) {
    return _number(value).toInt();
  }

  String _formatScore(dynamic value) {
    return _number(value)
        .toStringAsFixed(2)
        .replaceFirst(RegExp(r'0+$'), '')
        .replaceFirst(RegExp(r'\.$'), '');
  }

  int get _totalQuestions => _integer(session.groupData['totalQuestions']);

  int get _participantCount => _integer(session.groupData['participantCount']);

  int get _teamCount => _integer(session.groupData['teamCount']);

  double get _maximumScore => _number(session.groupData['maximumScore']);

  // ==========================================================
  // MAIN BUILD
  // ==========================================================

  @override
  Widget build(BuildContext context) {
    return Container(
      color: _background,
      child: SafeArea(
        bottom: false,
        child: AnimatedBuilder(
          animation: session,
          builder: (context, _) {
            return Column(
              children: [
                _buildHeader(),
                Expanded(child: _buildBody()),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _buildBody() {
    if (session.leaderboardError != null && session.isLeaderboardLoading) {
      return _buildErrorState(session.leaderboardError!);
    }

    if (session.groupData.isEmpty && session.error != null) {
      return _buildErrorState(session.error!);
    }

    if (session.isLeaderboardLoading || session.groupData.isEmpty) {
      return const Center(child: CircularProgressIndicator(color: _primary));
    }

    final teams = session.rankedTeams;

    return SingleChildScrollView(
      physics: const BouncingScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(20, 20, 20, 28),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _buildTestInformation(),

          const SizedBox(height: 16),

          _buildTestSummary(),

          const SizedBox(height: 24),

          _buildRankingHeader(),

          const SizedBox(height: 14),

          if (session.leaderboardError != null) ...[
            _buildUpdateWarning(),
            const SizedBox(height: 12),
          ],

          if (teams.isEmpty)
            _buildEmptyState()
          else
            for (int i = 0; i < teams.length; i++)
              Padding(
                padding: EdgeInsets.only(
                  bottom: i == teams.length - 1 ? 0 : 12,
                ),
                child: _buildTeamCard(teams[i]),
              ),
        ],
      ),
    );
  }

  // ==========================================================
  // HEADER
  // ==========================================================

  Widget _buildHeader() {
    return Container(
      padding: const EdgeInsets.fromLTRB(20, 14, 12, 14),
      decoration: const BoxDecoration(
        color: Colors.white,
        border: Border(bottom: BorderSide(color: Color(0xFFE7E8EE))),
      ),
      child: Row(
        children: [
          Image.asset(
            'assets/app_icon.png',
            width: 38,
            height: 38,
            fit: BoxFit.cover,
          ),

          const SizedBox(width: 12),

          const Expanded(
            child: Text(
              'Group Test Leaderboard',
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: _text,
                fontSize: 19,
                fontWeight: FontWeight.w800,
              ),
            ),
          ),
        ],
      ),
    );
  }

  // ==========================================================
  // CARD DECORATION
  // ==========================================================

  BoxDecoration _cardDecoration({bool isYourTeam = false}) {
    return BoxDecoration(
      color: Colors.white,
      borderRadius: BorderRadius.circular(18),
      border: Border.all(
        color: isYourTeam ? _primary : _border,
        width: isYourTeam ? 1.8 : 1,
      ),
      boxShadow: [
        BoxShadow(
          color: Colors.black.withValues(alpha: 0.025),
          blurRadius: 8,
          offset: const Offset(0, 3),
        ),
      ],
    );
  }

  // ==========================================================
  // TEST ID AND COUNTDOWN
  // ==========================================================

  Widget _buildTestInformation() {
    final completed = session.isCompleted;

    final urgent = session.isRunning && session.remainingSeconds <= 300;

    final timerColor = completed
        ? _green
        : urgent
        ? _red
        : _primary;

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: _cardDecoration(),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Test ID',
                  style: TextStyle(
                    color: _muted,
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                ),

                const SizedBox(height: 7),

                Text(
                  session.testId,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: _text,
                    fontSize: 18,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ],
            ),
          ),

          const SizedBox(width: 12),

          Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Text(
                completed ? 'Test Status' : 'Remaining Time',
                style: const TextStyle(
                  color: _muted,
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                ),
              ),

              const SizedBox(height: 6),

              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    completed
                        ? Icons.check_circle_rounded
                        : Icons.timer_outlined,
                    color: timerColor,
                    size: 21,
                  ),

                  const SizedBox(width: 6),

                  Text(
                    completed ? 'Completed' : session.formattedRemainingTime,
                    style: TextStyle(
                      color: timerColor,
                      fontSize: completed ? 16 : 23,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ],
              ),
            ],
          ),
        ],
      ),
    );
  }

  // ==========================================================
  // TEST SUMMARY
  // ==========================================================

  Widget _buildTestSummary() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 20),
      decoration: _cardDecoration(),
      child: Row(
        children: [
          Expanded(
            child: _buildSummaryStat(
              value: _teamCount.toString(),
              label: 'Teams',
              icon: Icons.groups_rounded,
            ),
          ),

          _buildVerticalDivider(),

          Expanded(
            child: _buildSummaryStat(
              value: _participantCount.toString(),
              label: 'Participants',
              icon: Icons.people_outline_rounded,
            ),
          ),

          _buildVerticalDivider(),

          Expanded(
            child: _buildSummaryStat(
              value: _totalQuestions.toString(),
              label: 'Questions',
              icon: Icons.list_alt_rounded,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSummaryStat({
    required String value,
    required String label,
    required IconData icon,
  }) {
    return Column(
      children: [
        Icon(icon, color: _primary, size: 23),

        const SizedBox(height: 8),

        Text(
          value,
          style: const TextStyle(
            color: _primary,
            fontSize: 24,
            fontWeight: FontWeight.w800,
          ),
        ),

        const SizedBox(height: 4),

        Text(
          label,
          textAlign: TextAlign.center,
          style: const TextStyle(
            color: _muted,
            fontSize: 11,
            fontWeight: FontWeight.w600,
          ),
        ),
      ],
    );
  }

  Widget _buildVerticalDivider() {
    return Container(width: 1, height: 40, color: _border);
  }

  // ==========================================================
  // RANKING HEADER
  // ==========================================================

  Widget _buildRankingHeader() {
    final completed = session.isCompleted;
    final running = session.isRunning;

    final unavailable = session.leaderboardError != null;

    final statusColor = unavailable
        ? _orange
        : completed || running
        ? _green
        : _orange;

    final statusText = unavailable
        ? 'Last Update'
        : completed
        ? 'Completed'
        : running
        ? 'Live'
        : 'Ending';

    return Row(
      children: [
        Expanded(
          child: Text(
            completed ? 'Final Team Rankings' : 'Team Rankings',
            style: const TextStyle(
              color: _text,
              fontSize: 19,
              fontWeight: FontWeight.w800,
            ),
          ),
        ),

        const SizedBox(width: 8),

        Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          decoration: BoxDecoration(
            color: statusColor.withValues(alpha: 0.09),
            borderRadius: BorderRadius.circular(8),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                completed && !unavailable
                    ? Icons.check_circle_rounded
                    : Icons.circle,
                color: statusColor,
                size: 9,
              ),

              const SizedBox(width: 6),

              Text(
                statusText,
                style: TextStyle(
                  color: statusColor,
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  // ==========================================================
  // TEAM RANK CARD
  // ==========================================================

  Widget _buildTeamCard(Map<String, dynamic> team) {
    final rank = _integer(team['rank']);

    final teamId = (team['teamId'] ?? '').toString();

    final teamNumber = _integer(team['teamNumber']);

    final storedName = (team['teamName'] ?? '').toString().trim();

    final teamName = storedName.isEmpty ? teamId : storedName;

    final teamLabel = teamNumber > 0 ? 'Team $teamNumber' : teamId;

    final memberCount = _integer(team['memberCount']);

    final solved = _integer(team['totalSolved']);

    final remaining = _totalQuestions - solved;

    final unsolved = remaining < 0 ? 0 : remaining;

    final score = _number(team['teamScore']);

    final penalty = _number(team['totalPenalty']);

    final isYourTeam = teamId == session.teamId;

    final progress = _totalQuestions <= 0
        ? 0.0
        : (solved / _totalQuestions).clamp(0.0, 1.0).toDouble();

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: _cardDecoration(isYourTeam: isYourTeam),
      child: Column(
        children: [
          Row(
            children: [
              _buildRankBadge(rank),

              const SizedBox(width: 12),

              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      teamName,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: isYourTeam ? _primary : _text,
                        fontSize: 17,
                        fontWeight: FontWeight.w800,
                      ),
                    ),

                    const SizedBox(height: 5),

                    Text(
                      '$teamLabel • $memberCount '
                      '${memberCount == 1 ? 'Member' : 'Members'}',
                      style: const TextStyle(color: _muted, fontSize: 11),
                    ),

                    if (isYourTeam) ...[
                      const SizedBox(height: 6),

                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 4,
                        ),
                        decoration: BoxDecoration(
                          color: const Color(0xFFEEECFF),
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: const Text(
                          'Your Team',
                          style: TextStyle(
                            color: _primary,
                            fontSize: 10,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),

              const SizedBox(width: 10),

              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Text(
                    _formatScore(score),
                    style: TextStyle(
                      color: score < 0 ? _red : _primary,
                      fontSize: 24,
                      fontWeight: FontWeight.w900,
                    ),
                  ),

                  const SizedBox(height: 4),

                  Text(
                    'Score / ${_formatScore(_maximumScore)}',
                    style: const TextStyle(color: _muted, fontSize: 11),
                  ),
                ],
              ),
            ],
          ),

          const SizedBox(height: 16),

          const Divider(height: 1, color: _border),

          const SizedBox(height: 16),

          Row(
            children: [
              Expanded(
                child: _buildTeamStat(
                  value: '$solved/$_totalQuestions',
                  label: 'Solved',
                  color: _green,
                ),
              ),

              _buildVerticalDivider(),

              Expanded(
                child: _buildTeamStat(
                  value: unsolved.toString(),
                  label: 'Unsolved',
                  color: _text,
                ),
              ),

              _buildVerticalDivider(),

              Expanded(
                child: _buildTeamStat(
                  value: _formatScore(penalty),
                  label: 'Penalty',
                  color: _red,
                ),
              ),
            ],
          ),

          const SizedBox(height: 18),

          ClipRRect(
            borderRadius: BorderRadius.circular(20),
            child: LinearProgressIndicator(
              value: progress,
              minHeight: 8,
              backgroundColor: const Color(0xFFE8F5E9),
              valueColor: const AlwaysStoppedAnimation<Color>(_green),
            ),
          ),
        ],
      ),
    );
  }

  // ==========================================================
  // RANK BADGE
  // ==========================================================

  Widget _buildRankBadge(int rank) {
    Color color;
    Color background;

    switch (rank) {
      case 1:
        color = const Color(0xFFB8860B);
        background = const Color(0xFFFFF3CD);
        break;

      case 2:
        color = const Color(0xFF64748B);
        background = const Color(0xFFE8EDF3);
        break;

      case 3:
        color = const Color(0xFFB45309);
        background = const Color(0xFFFCE7D5);
        break;

      default:
        color = _muted;
        background = const Color(0xFFF0F1F5);
    }

    return Container(
      width: 44,
      height: 44,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(12),
      ),
      child: rank >= 1 && rank <= 3
          ? Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(Icons.emoji_events_rounded, color: color, size: 19),

                Text(
                  '$rank',
                  style: TextStyle(
                    color: color,
                    fontSize: 11,
                    fontWeight: FontWeight.w900,
                  ),
                ),
              ],
            )
          : Text(
              '$rank',
              style: TextStyle(
                color: color,
                fontSize: 20,
                fontWeight: FontWeight.w800,
              ),
            ),
    );
  }

  Widget _buildTeamStat({
    required String value,
    required String label,
    required Color color,
  }) {
    return Column(
      children: [
        FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(
            value,
            style: TextStyle(
              color: color,
              fontSize: 18,
              fontWeight: FontWeight.w800,
            ),
          ),
        ),

        const SizedBox(height: 5),

        Text(
          label,
          textAlign: TextAlign.center,
          style: const TextStyle(
            color: _muted,
            fontSize: 11,
            fontWeight: FontWeight.w500,
          ),
        ),
      ],
    );
  }

  // ==========================================================
  // UPDATE WARNING
  // ==========================================================

  Widget _buildUpdateWarning() {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: const Color(0xFFFFF7ED),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: const Color(0xFFFED7AA)),
      ),
      child: const Row(
        children: [
          Icon(Icons.info_outline_rounded, color: _orange, size: 20),

          SizedBox(width: 10),

          Expanded(
            child: Text(
              'Live updates are unavailable. '
              'Showing the last received rankings.',
              style: TextStyle(color: _orange, fontSize: 12, height: 1.4),
            ),
          ),
        ],
      ),
    );
  }

  // ==========================================================
  // EMPTY STATE
  // ==========================================================

  Widget _buildEmptyState() {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(28),
      decoration: _cardDecoration(),
      child: const Column(
        children: [
          Icon(Icons.groups_outlined, color: _muted, size: 44),

          SizedBox(height: 12),

          Text(
            'No teams found',
            style: TextStyle(
              color: _text,
              fontSize: 16,
              fontWeight: FontWeight.w700,
            ),
          ),
        ],
      ),
    );
  }

  // ==========================================================
  // ERROR STATE
  // ==========================================================

  Widget _buildErrorState(String message) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.cloud_off_rounded, color: _muted, size: 45),

            const SizedBox(height: 14),

            const Text(
              'Unable to load leaderboard',
              textAlign: TextAlign.center,
              style: TextStyle(
                color: _text,
                fontSize: 17,
                fontWeight: FontWeight.w700,
              ),
            ),

            const SizedBox(height: 8),

            Text(
              message,
              textAlign: TextAlign.center,
              style: const TextStyle(color: _muted, fontSize: 13, height: 1.5),
            ),
          ],
        ),
      ),
    );
  }
}
