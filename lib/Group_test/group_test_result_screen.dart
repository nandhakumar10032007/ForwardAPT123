import 'package:flutter/material.dart';

import '../services/group_test_session_service.dart';

class GroupTestResultScreen extends StatefulWidget {
  final GroupTestSessionService session;

  const GroupTestResultScreen({super.key, required this.session});

  @override
  State<GroupTestResultScreen> createState() => _GroupTestResultScreenState();
}

class _GroupTestResultScreenState extends State<GroupTestResultScreen> {
  static const Color _primary = Color(0xFF4F46E5);
  static const Color _background = Color(0xFFF7F8FC);
  static const Color _text = Color(0xFF171923);
  static const Color _muted = Color(0xFF777A87);
  static const Color _green = Color(0xFF15803D);
  static const Color _red = Color(0xFFDC2626);
  static const Color _orange = Color(0xFFB45309);
  static const Color _border = Color(0xFFE5E6EB);

  GroupTestSessionService get _session => widget.session;

  // ==========================================================
  // DATA HELPERS
  // ==========================================================

  double _number(dynamic value) {
    if (value is num) {
      final result = value.toDouble();
      return result.isFinite ? result : 0;
    }

    final result = double.tryParse(value?.toString() ?? '') ?? 0;

    return result.isFinite ? result : 0;
  }

  int _integer(dynamic value) {
    return _number(value).toInt();
  }

  String _formatScore(dynamic value) {
    final number = _number(value);

    if (number == number.roundToDouble()) {
      return number.toInt().toString();
    }

    return number
        .toStringAsFixed(2)
        .replaceFirst(RegExp(r'0+$'), '')
        .replaceFirst(RegExp(r'\.$'), '');
  }

  double _progress(int solved, int total) {
    if (total <= 0) return 0;

    return (solved / total).clamp(0.0, 1.0).toDouble();
  }

  int get _totalQuestions {
    return _integer(_session.groupData['totalQuestions']);
  }

  int get _totalSolved {
    return _integer(_session.teamData['totalSolved']);
  }

  int get _totalUnsolved {
    final remaining = _totalQuestions - _totalSolved;

    return remaining < 0 ? 0 : remaining;
  }

  double get _teamScore {
    return _number(_session.teamData['teamScore']);
  }

  double get _maximumScore {
    return _number(_session.groupData['maximumScore']);
  }

  double get _totalPenalty {
    return _number(_session.teamData['totalPenalty']);
  }

  String get _teamName {
    final name = (_session.teamData['teamName'] ?? '').toString().trim();

    return name.isEmpty ? _session.teamId : name;
  }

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
          animation: _session,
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
    if (_session.error != null && !_session.isCompleted) {
      return _buildErrorState(_session.error!);
    }

    if (_session.isLoading) {
      if (_session.error != null) {
        return _buildErrorState(_session.error!);
      }

      return const Center(child: CircularProgressIndicator(color: _primary));
    }

    return SingleChildScrollView(
      physics: const BouncingScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(20, 20, 20, 28),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _buildTestInformation(),

          const SizedBox(height: 18),

          _buildTeamSummary(),

          const SizedBox(height: 26),

          _buildSectionTitle('Difficulty-wise Performance'),

          const SizedBox(height: 12),

          _buildDifficultyPerformance(),

          const SizedBox(height: 26),

          _buildSectionTitle('Team Member Contributions'),

          const SizedBox(height: 12),

          _buildMemberContributions(),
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
              'Group Test Result',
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
  // COMMON CARD DECORATION
  // ==========================================================

  BoxDecoration _cardDecoration() {
    return BoxDecoration(
      color: Colors.white,
      borderRadius: BorderRadius.circular(18),
      border: Border.all(color: _border),
      boxShadow: [
        BoxShadow(
          color: Colors.black.withValues(alpha: 0.025),
          blurRadius: 8,
          offset: const Offset(0, 3),
        ),
      ],
    );
  }

  Widget _buildSectionTitle(String title) {
    return Text(
      title,
      style: const TextStyle(
        color: _text,
        fontSize: 19,
        fontWeight: FontWeight.w800,
      ),
    );
  }

  // ==========================================================
  // TEST ID AND COUNTDOWN
  // ==========================================================

  Widget _buildTestInformation() {
    final completed = _session.isCompleted;

    final urgent = _session.isRunning && _session.remainingSeconds <= 300;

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
                  _session.testId,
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
                    completed ? 'Completed' : _session.formattedRemainingTime,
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
  // TEAM SUMMARY
  // ==========================================================

  Widget _buildTeamSummary() {
    final memberCount = _integer(_session.teamData['memberCount']);

    final teamNumber = _integer(_session.teamData['teamNumber']);

    final teamLabel = teamNumber > 0 ? 'Team $teamNumber' : _session.teamId;

    final progress = _progress(_totalSolved, _totalQuestions);

    return Container(
      padding: const EdgeInsets.all(20),
      decoration: _cardDecoration(),
      child: Column(
        children: [
          Row(
            children: [
              Container(
                width: 48,
                height: 48,
                decoration: BoxDecoration(
                  color: const Color(0xFFEEECFF),
                  borderRadius: BorderRadius.circular(13),
                ),
                child: const Icon(
                  Icons.groups_rounded,
                  color: _primary,
                  size: 29,
                ),
              ),

              const SizedBox(width: 12),

              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      _teamName,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: _text,
                        fontSize: 19,
                        fontWeight: FontWeight.w800,
                      ),
                    ),

                    const SizedBox(height: 4),

                    Text(
                      '$teamLabel • $memberCount '
                      '${memberCount == 1 ? 'Member' : 'Members'}',
                      style: const TextStyle(color: _muted, fontSize: 12),
                    ),
                  ],
                ),
              ),

              const SizedBox(width: 8),

              _buildLiveStatus(),
            ],
          ),

          const SizedBox(height: 16),

          const Divider(height: 1, color: _border),

          const SizedBox(height: 22),

          const Text(
            'Team Score',
            style: TextStyle(
              color: _muted,
              fontSize: 14,
              fontWeight: FontWeight.w600,
            ),
          ),

          const SizedBox(height: 8),

          FittedBox(
            fit: BoxFit.scaleDown,
            child: Text.rich(
              TextSpan(
                children: [
                  TextSpan(
                    text: _formatScore(_teamScore),
                    style: TextStyle(
                      color: _teamScore < 0 ? _red : _primary,
                      fontSize: 36,
                      fontWeight: FontWeight.w900,
                    ),
                  ),

                  TextSpan(
                    text: ' / ${_formatScore(_maximumScore)}',
                    style: const TextStyle(
                      color: _muted,
                      fontSize: 21,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
            ),
          ),

          const SizedBox(height: 24),

          Row(
            children: [
              Expanded(
                child: _buildStat(
                  label: 'Solved',
                  value: _totalSolved.toString(),
                  color: _green,
                ),
              ),

              _buildVerticalDivider(),

              Expanded(
                child: _buildStat(
                  label: 'Unsolved',
                  value: _totalUnsolved.toString(),
                  color: _text,
                ),
              ),

              _buildVerticalDivider(),

              Expanded(
                child: _buildStat(
                  label: 'Penalty',
                  value: _formatScore(_totalPenalty),
                  color: _red,
                ),
              ),
            ],
          ),

          const SizedBox(height: 24),

          _buildProgressBar(
            progress: progress,
            color: _green,
            background: const Color(0xFFE8F5E9),
            height: 10,
          ),

          const SizedBox(height: 10),

          Text(
            '$_totalSolved of $_totalQuestions questions '
            'completed • ${(progress * 100).toStringAsFixed(1)}%',
            textAlign: TextAlign.center,
            style: const TextStyle(
              color: _muted,
              fontSize: 12,
              fontWeight: FontWeight.w500,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildLiveStatus() {
    final completed = _session.isCompleted;
    final running = _session.isRunning;

    final color = completed || running ? _green : _orange;

    final label = completed
        ? 'Completed'
        : running
        ? 'Live'
        : 'Ending';

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 6),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.09),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            completed ? Icons.check_circle_rounded : Icons.circle,
            color: color,
            size: completed ? 13 : 8,
          ),

          const SizedBox(width: 5),

          Text(
            label,
            style: TextStyle(
              color: color,
              fontSize: 11,
              fontWeight: FontWeight.w700,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildStat({
    required String label,
    required String value,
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
              fontSize: 24,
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
            fontSize: 12,
            fontWeight: FontWeight.w600,
          ),
        ),
      ],
    );
  }

  Widget _buildVerticalDivider() {
    return Container(width: 1, height: 36, color: _border);
  }

  Widget _buildProgressBar({
    required double progress,
    required Color color,
    required Color background,
    double height = 8,
  }) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(20),
      child: LinearProgressIndicator(
        value: progress.clamp(0.0, 1.0).toDouble(),
        minHeight: height,
        backgroundColor: background,
        valueColor: AlwaysStoppedAnimation<Color>(color),
      ),
    );
  }

  // ==========================================================
  // DIFFICULTY-WISE PERFORMANCE
  // ==========================================================

  Widget _buildDifficultyPerformance() {
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: _cardDecoration(),
      child: Column(
        children: [
          _buildDifficultyRow(
            difficulty: 'Easy',
            color: _green,
            background: const Color(0xFFDCFCE7),
          ),

          const SizedBox(height: 20),

          _buildDifficultyRow(
            difficulty: 'Medium',
            color: _orange,
            background: const Color(0xFFFFF4C7),
          ),

          const SizedBox(height: 20),

          _buildDifficultyRow(
            difficulty: 'Hard',
            color: _red,
            background: const Color(0xFFFEE2E2),
          ),
        ],
      ),
    );
  }

  Widget _buildDifficultyRow({
    required String difficulty,
    required Color color,
    required Color background,
  }) {
    final difficultyKey = difficulty.toLowerCase();

    final questions = _session.questions
        .where(
          (question) =>
              question['difficulty'].toString().toLowerCase() == difficultyKey,
        )
        .toList();

    final total = questions.length;

    final solved = questions
        .where((question) => question['status'] == 'Solved')
        .length;

    final penaltyField = '${difficultyKey}Penalty';

    double penalty = 0;

    for (final member in _session.members) {
      penalty += _number(member[penaltyField]);
    }

    final progress = _progress(solved, total);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              decoration: BoxDecoration(
                color: background,
                borderRadius: BorderRadius.circular(7),
              ),
              child: Text(
                difficulty,
                style: TextStyle(
                  color: color,
                  fontSize: 12,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ),

            const Spacer(),

            Text(
              '$solved/$total',
              style: const TextStyle(
                color: _text,
                fontSize: 15,
                fontWeight: FontWeight.w800,
              ),
            ),
          ],
        ),

        const SizedBox(height: 10),

        _buildProgressBar(
          progress: progress,
          color: color,
          background: background,
        ),

        const SizedBox(height: 7),

        Text(
          'Penalty: ${_formatScore(penalty)}',
          style: TextStyle(
            color: penalty > 0 ? _red : _muted,
            fontSize: 12,
            fontWeight: FontWeight.w500,
          ),
        ),
      ],
    );
  }

  // ==========================================================
  // TEAM MEMBER CONTRIBUTIONS
  // ==========================================================

  Widget _buildMemberContributions() {
    final members = _session.members.toList();

    final currentUid = _session.currentUserId;

    // Current user first, then other members by score.
    members.sort((a, b) {
      final aIsYou = a['uid'] == currentUid;
      final bIsYou = b['uid'] == currentUid;

      if (aIsYou != bIsYou) {
        return aIsYou ? -1 : 1;
      }

      final scoreComparison = _number(
        b['score'],
      ).compareTo(_number(a['score']));

      if (scoreComparison != 0) {
        return scoreComparison;
      }

      return (a['uid'] ?? '').toString().compareTo((b['uid'] ?? '').toString());
    });

    if (members.isEmpty) {
      return Container(
        width: double.infinity,
        padding: const EdgeInsets.all(24),
        decoration: _cardDecoration(),
        child: const Text(
          'No team members found.',
          textAlign: TextAlign.center,
          style: TextStyle(color: _muted, fontSize: 13),
        ),
      );
    }

    return Column(
      children: [
        for (int index = 0; index < members.length; index++)
          Padding(
            padding: EdgeInsets.only(
              bottom: index == members.length - 1 ? 0 : 12,
            ),
            child: _buildMemberCard(members[index]),
          ),
      ],
    );
  }

  Widget _buildMemberCard(Map<String, dynamic> member) {
    final uid = (member['uid'] ?? '').toString();

    final storedName = (member['userName'] ?? '').toString().trim();

    final name = storedName.isEmpty ? 'Team Member' : storedName;

    final isYou = uid.isNotEmpty && uid == _session.currentUserId;

    final isCreator = uid.isNotEmpty && uid == _session.groupData['creatorUid'];

    final solved = _integer(member['solvedCount']);

    final penalty = _number(member['totalPenalty']);

    final score = _number(member['score']);

    final initial = String.fromCharCode(name.runes.first).toUpperCase();

    return Container(
      padding: const EdgeInsets.all(17),
      decoration: _cardDecoration(),
      child: Column(
        children: [
          Row(
            children: [
              Container(
                width: 43,
                height: 43,
                decoration: BoxDecoration(
                  color: const Color(0xFFEEECFF),
                  borderRadius: BorderRadius.circular(50),
                ),
                alignment: Alignment.center,
                child: Text(
                  initial,
                  style: const TextStyle(
                    color: _primary,
                    fontSize: 18,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),

              const SizedBox(width: 12),

              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      isYou ? '$name (You)' : name,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: isYou ? _primary : _text,
                        fontSize: 15,
                        fontWeight: FontWeight.w800,
                      ),
                    ),

                    const SizedBox(height: 5),

                    Text(
                      isCreator ? 'Test Creator' : 'Team Member',
                      style: const TextStyle(
                        color: _muted,
                        fontSize: 11,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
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
                      fontSize: 22,
                      fontWeight: FontWeight.w800,
                    ),
                  ),

                  const SizedBox(height: 3),

                  const Text(
                    'Score',
                    style: TextStyle(color: _muted, fontSize: 11),
                  ),
                ],
              ),
            ],
          ),

          const SizedBox(height: 15),

          const Divider(height: 1, color: _border),

          const SizedBox(height: 15),

          Row(
            children: [
              Expanded(
                child: _buildMemberStat(
                  value: solved.toString(),
                  label: 'Questions Solved',
                  color: _green,
                ),
              ),

              _buildVerticalDivider(),

              Expanded(
                child: _buildMemberStat(
                  value: _formatScore(penalty),
                  label: 'Total Penalty',
                  color: _red,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildMemberStat({
    required String value,
    required String label,
    required Color color,
  }) {
    return Column(
      children: [
        Text(
          value,
          style: TextStyle(
            color: color,
            fontSize: 19,
            fontWeight: FontWeight.w800,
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
              'Unable to load team result',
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
