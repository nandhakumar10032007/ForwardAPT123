import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';

import 'avatar_picker.dart';

class CompareResultScreen extends StatefulWidget {
  final String user1Id;
  final String user1Name;
  final String user2Id;
  final String user2Name;

  const CompareResultScreen({
    super.key,
    required this.user1Id,
    required this.user1Name,
    required this.user2Id,
    required this.user2Name,
  });

  @override
  State<CompareResultScreen> createState() => _CompareResultScreenState();
}

class _CompareStats {
  final String? profileAvatar;
  final int totalSolved;
  final int totalQuestions;
  final int aqPoints;
  final int? rank;
  final int easySolved;
  final int easyTotal;
  final int mediumSolved;
  final int mediumTotal;
  final int hardSolved;
  final int hardTotal;

  const _CompareStats({
    required this.profileAvatar,
    required this.totalSolved,
    required this.totalQuestions,
    required this.aqPoints,
    required this.rank,
    required this.easySolved,
    required this.easyTotal,
    required this.mediumSolved,
    required this.mediumTotal,
    required this.hardSolved,
    required this.hardTotal,
  });
}

class _CompareResultScreenState extends State<CompareResultScreen> {
  static const Color primary = Color(0xFF4F46E5);
  static const Color background = Color(0xFFF7F8FC);
  static const Color textDark = Color(0xFF171923);
  static const Color textGrey = Color(0xFF777A87);
  static const Color borderColor = Color(0xFFE7E8EE);

  late Future<List<_CompareStats>> _statsFuture;

  @override
  void initState() {
    super.initState();
    _statsFuture = _loadComparison();
  }

  int _toInt(dynamic value) {
    if (value is num) return value.toInt();
    return int.tryParse(value?.toString() ?? '') ?? 0;
  }

  Future<_CompareStats> _loadUserStats(String userId) async {
    final firestore = FirebaseFirestore.instance;
    final userRef = firestore.collection('users').doc(userId);

    final userSnapshot = await userRef.get();
    if (!userSnapshot.exists) {
      throw Exception('A selected user account could not be found.');
    }

    final userData = userSnapshot.data() ?? {};
    final aqPoints = _toInt(userData['AQ']);

    // Rank is read from the existing AQ_Rank document for this user.
    final rankSnapshot =
        await firestore.collection('AQ_Rank').doc(userId).get();
    final rankValue = rankSnapshot.data()?['Rank'];
    final int? rank = rankValue == null ? null : _toInt(rankValue);

    // Read the available topics and count total/solved questions
    // using the same collection structure used by the Profile page.
    final topicsSnapshot =
        await firestore.collection('Common_questions').get();

    int totalQuestions = 0;
    int totalSolved = 0;
    int easyTotal = 0;
    int easySolved = 0;
    int mediumTotal = 0;
    int mediumSolved = 0;
    int hardTotal = 0;
    int hardSolved = 0;

    for (final topicDoc in topicsSnapshot.docs) {
      final questionAndSolvedResults = await Future.wait([
        topicDoc.reference.collection('questions').get(),
        userRef
            .collection('solved')
            .doc(topicDoc.id)
            .collection('questions')
            .get(),
      ]);

      final questionSnapshot =
          questionAndSolvedResults[0] as QuerySnapshot<Map<String, dynamic>>;
      final solvedSnapshot =
          questionAndSolvedResults[1] as QuerySnapshot<Map<String, dynamic>>;

      final solvedIds = solvedSnapshot.docs.map((doc) => doc.id).toSet();

      for (final questionDoc in questionSnapshot.docs) {
        final questionData = questionDoc.data();
        final difficulty = (questionData['difficulty'] ?? 'Easy')
            .toString()
            .trim()
            .toLowerCase();

        final isSolved = solvedIds.contains(questionDoc.id);

        totalQuestions++;
        if (isSolved) totalSolved++;

        switch (difficulty) {
          case 'easy':
            easyTotal++;
            if (isSolved) easySolved++;
            break;
          case 'medium':
            mediumTotal++;
            if (isSolved) mediumSolved++;
            break;
          case 'hard':
            hardTotal++;
            if (isSolved) hardSolved++;
            break;
        }
      }
    }

    return _CompareStats(
      profileAvatar: ProfileAvatars.normalize(userData['profileAvatar']),
      totalSolved: totalSolved,
      totalQuestions: totalQuestions,
      aqPoints: aqPoints,
      rank: rank != null && rank > 0 ? rank : null,
      easySolved: easySolved,
      easyTotal: easyTotal,
      mediumSolved: mediumSolved,
      mediumTotal: mediumTotal,
      hardSolved: hardSolved,
      hardTotal: hardTotal,
    );
  }

  Future<List<_CompareStats>> _loadComparison() async {
    final results = await Future.wait([
      _loadUserStats(widget.user1Id),
      _loadUserStats(widget.user2Id),
    ]);
    return results;
  }

  Widget _buildHeader() {
    return Container(
      padding: const EdgeInsets.fromLTRB(18, 12, 18, 15),
      decoration: const BoxDecoration(
        color: Colors.white,
        border: Border(
          bottom: BorderSide(color: borderColor),
        ),
      ),
      child: Row(
        children: [
          IconButton(
            onPressed: () => Navigator.pop(context),
            icon: const Icon(Icons.arrow_back_rounded, color: textDark),
          ),
          const Expanded(
            child: Text(
              'Comparison Results',
              style: TextStyle(
                color: textDark,
                fontSize: 20,
                fontWeight: FontWeight.w800,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildUserHeading(_CompareStats first, _CompareStats second) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 15),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: borderColor),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                UserProfileAvatar(
                  username: widget.user1Name,
                  avatarId: first.profileAvatar,
                  size: 64,
                ),
                const SizedBox(height: 8),
                Text(
                  widget.user1Name,
                  textAlign: TextAlign.center,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: primary,
                    fontSize: 14,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ],
            ),
          ),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
            decoration: BoxDecoration(
              color: const Color(0xFFEDEBFF),
              borderRadius: BorderRadius.circular(20),
            ),
            child: const Text(
              'VS',
              style: TextStyle(
                color: primary,
                fontSize: 11,
                fontWeight: FontWeight.w900,
              ),
            ),
          ),
          Expanded(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                UserProfileAvatar(
                  username: widget.user2Name,
                  avatarId: second.profileAvatar,
                  size: 64,
                ),
                const SizedBox(height: 8),
                Text(
                  widget.user2Name,
                  textAlign: TextAlign.center,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: primary,
                    fontSize: 14,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildMetricRow({
    required String label,
    required String value1,
    required String value2,
    required int? numeric1,
    required int? numeric2,
    bool highlight = false,
  }) {
    final bool firstWins =
        numeric1 != null && numeric2 != null && numeric1 > numeric2;
    final bool secondWins =
        numeric1 != null && numeric2 != null && numeric2 > numeric1;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 17),
      decoration: BoxDecoration(
        color: highlight ? const Color(0xFFF2F0FF) : Colors.white,
        borderRadius: BorderRadius.circular(13),
        border: Border.all(
          color: highlight ? const Color(0xFFDCD8FF) : borderColor,
        ),
      ),
      child: Row(
        children: [
          Expanded(
            child: Text(
              value1,
              textAlign: TextAlign.center,
              style: TextStyle(
                color: firstWins ? primary : textDark,
                fontSize: 15,
                fontWeight: firstWins ? FontWeight.w900 : FontWeight.w700,
              ),
            ),
          ),
          Expanded(
            flex: 2,
            child: Text(
              label,
              textAlign: TextAlign.center,
              style: const TextStyle(
                color: textGrey,
                fontSize: 12,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          Expanded(
            child: Text(
              value2,
              textAlign: TextAlign.center,
              style: TextStyle(
                color: secondWins ? primary : textDark,
                fontSize: 15,
                fontWeight: secondWins ? FontWeight.w900 : FontWeight.w700,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildComparisonTable(_CompareStats first, _CompareStats second) {
    return Column(
      children: [
        _buildUserHeading(first, second),
        const SizedBox(height: 12),
        _buildMetricRow(
          label: 'Total Solved',
          value1: '${first.totalSolved}/${first.totalQuestions}',
          value2: '${second.totalSolved}/${second.totalQuestions}',
          numeric1: first.totalSolved,
          numeric2: second.totalSolved,
          highlight: true,
        ),
        const SizedBox(height: 9),
        _buildMetricRow(
          label: 'AQ Point',
          value1: '${first.aqPoints}',
          value2: '${second.aqPoints}',
          numeric1: first.aqPoints,
          numeric2: second.aqPoints,
        ),
        const SizedBox(height: 9),
        _buildMetricRow(
          label: 'Rank',
          value1: first.rank == null ? '—' : '#${first.rank}',
          value2: second.rank == null ? '—' : '#${second.rank}',
          // A smaller rank number represents a better leaderboard position.
          numeric1: first.rank == null ? null : -first.rank!,
          numeric2: second.rank == null ? null : -second.rank!,
        ),
        const SizedBox(height: 9),
        _buildMetricRow(
          label: 'Easy',
          value1: '${first.easySolved}/${first.easyTotal}',
          value2: '${second.easySolved}/${second.easyTotal}',
          numeric1: first.easySolved,
          numeric2: second.easySolved,
        ),
        const SizedBox(height: 9),
        _buildMetricRow(
          label: 'Medium',
          value1: '${first.mediumSolved}/${first.mediumTotal}',
          value2: '${second.mediumSolved}/${second.mediumTotal}',
          numeric1: first.mediumSolved,
          numeric2: second.mediumSolved,
        ),
        const SizedBox(height: 9),
        _buildMetricRow(
          label: 'Hard',
          value1: '${first.hardSolved}/${first.hardTotal}',
          value2: '${second.hardSolved}/${second.hardTotal}',
          numeric1: first.hardSolved,
          numeric2: second.hardSolved,
        ),
      ],
    );
  }

  Widget _buildError(Object error) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(25),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.cloud_off_rounded, color: textGrey, size: 48),
            const SizedBox(height: 14),
            const Text(
              'Unable to load comparison.',
              style: TextStyle(
                color: textDark,
                fontSize: 16,
                fontWeight: FontWeight.w800,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              error.toString(),
              textAlign: TextAlign.center,
              style: const TextStyle(color: textGrey, fontSize: 12),
            ),
            const SizedBox(height: 18),
            ElevatedButton(
              onPressed: () {
                setState(() {
                  _statsFuture = _loadComparison();
                });
              },
              style: ElevatedButton.styleFrom(
                backgroundColor: primary,
                foregroundColor: Colors.white,
              ),
              child: const Text('Try Again'),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: background,
      body: SafeArea(
        child: Column(
          children: [
            _buildHeader(),
            Expanded(
              child: FutureBuilder<List<_CompareStats>>(
                future: _statsFuture,
                builder: (context, snapshot) {
                  if (snapshot.connectionState == ConnectionState.waiting) {
                    return const Center(
                      child: CircularProgressIndicator(color: primary),
                    );
                  }

                  if (snapshot.hasError) {
                    return _buildError(snapshot.error!);
                  }

                  if (!snapshot.hasData || snapshot.data!.length != 2) {
                    return _buildError(Exception('Comparison data unavailable.'));
                  }

                  return SingleChildScrollView(
                    padding: const EdgeInsets.fromLTRB(16, 20, 16, 30),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        const Text(
                          'Performance Comparison',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            color: textDark,
                            fontSize: 19,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        const SizedBox(height: 16),
                        _buildComparisonTable(
                          snapshot.data![0],
                          snapshot.data![1],
                        ),
                      ],
                    ),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}
