
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'leader_board_screen.dart';
import 'compare_screen.dart';

class ProfileScreen extends StatefulWidget {
  const ProfileScreen({super.key});

  @override
  State<ProfileScreen> createState() => _ProfileScreenState();
}

class _ProfileScreenState extends State<ProfileScreen> {
  // ============================================================
  // COLORS
  // ============================================================

  static const Color primary = Color(0xFF4F46E5);
  static const Color background = Color(0xFFF7F8FC);
  static const Color textDark = Color(0xFF171923);
  static const Color textGrey = Color(0xFF777A87);

  // ============================================================
  // PROFILE VARIABLES
  // ============================================================

  bool _isLoading = true;
  String? _errorMessage;

  String _userName = 'Username';
  String _email = '';
  int _aq = 0;
  int? _rank;

  int _solvedCount = 0;
  int _totalQuestions = 0;

  int _easySolved = 0;
  int _easyTotal = 0;

  int _mediumSolved = 0;
  int _mediumTotal = 0;

  int _hardSolved = 0;
  int _hardTotal = 0;

  // Topic-wise progress
  final List<Map<String, dynamic>> _topicProgress = [];

  @override
  void initState() {
    super.initState();
    _loadProfileData();
  }

  // ============================================================
  // LOAD PROFILE DATA FROM FIREBASE
  // ============================================================

  Future<void> _loadProfileData() async {
    final user = FirebaseAuth.instance.currentUser;

    if (user == null) {
      if (!mounted) return;

      setState(() {
        _isLoading = false;
        _errorMessage = 'Please login to view your profile.';
      });

      return;
    }

    if (mounted) {
      setState(() {
        _isLoading = true;
        _errorMessage = null;
      });
    }

    try {
      final firestore = FirebaseFirestore.instance;

      final userRef = firestore.collection('users').doc(user.uid);

      // --------------------------------------------------------
      // USER DETAILS
      // --------------------------------------------------------

      final userSnapshot = await userRef.get();

      final userData = userSnapshot.data() ?? {};

      final name = userData['userName']?.toString().trim();

      final userName =
          name != null && name.isNotEmpty ? name : 'Username';

      final email = user.email ?? '';

      // Read the existing AQ value directly from the user's Firestore document.
      final dynamic aqValue = userData['AQ'];
      final int aq = aqValue is num
          ? aqValue.toInt()
          : int.tryParse(aqValue?.toString() ?? '') ?? 0;

      // Read this user's rank from the existing AQ_Rank collection.
      final rankSnapshot =
          await firestore.collection('AQ_Rank').doc(user.uid).get();
      final dynamic rankValue = rankSnapshot.data()?['Rank'];
      final int? rank = rankValue is num
          ? rankValue.toInt()
          : int.tryParse(rankValue?.toString() ?? '');

      // --------------------------------------------------------
      // GET ALL TOPICS
      // --------------------------------------------------------

      final topicSnapshot =
          await firestore.collection('Common_questions').get();

      int totalQuestions = 0;
      int totalSolved = 0;

      int easyTotal = 0;
      int mediumTotal = 0;
      int hardTotal = 0;

      int easySolved = 0;
      int mediumSolved = 0;
      int hardSolved = 0;

      final topicResults = <Map<String, dynamic>>[];

      // --------------------------------------------------------
      // FETCH EACH TOPIC'S QUESTIONS AND SOLVED QUESTIONS
      // --------------------------------------------------------

      for (final topicDoc in topicSnapshot.docs) {
        final topicName = topicDoc.id;

        final results = await Future.wait<
            QuerySnapshot<Map<String, dynamic>>>(
          [
            topicDoc.reference.collection('questions').get(),

            userRef
                .collection('solved')
                .doc(topicName)
                .collection('questions')
                .get(),
          ],
        );

        final questionSnapshot = results[0];
        final solvedSnapshot = results[1];

        final solvedIds =
            solvedSnapshot.docs.map((doc) => doc.id).toSet();

        int topicTotal = 0;
        int topicSolved = 0;

        // ------------------------------------------------------
        // COUNT QUESTIONS
        // ------------------------------------------------------

        for (final questionDoc in questionSnapshot.docs) {
          final questionData = questionDoc.data();

          final difficulty =
              (questionData['difficulty'] ?? 'Easy')
                  .toString()
                  .toLowerCase()
                  .trim();

          final isSolved = solvedIds.contains(questionDoc.id);

          topicTotal++;

          if (isSolved) {
            topicSolved++;
          }

          // Difficulty-wise calculation
          switch (difficulty) {
            case 'easy':
              easyTotal++;

              if (isSolved) {
                easySolved++;
              }
              break;

            case 'medium':
              mediumTotal++;

              if (isSolved) {
                mediumSolved++;
              }
              break;

            case 'hard':
              hardTotal++;

              if (isSolved) {
                hardSolved++;
              }
              break;
          }
        }

        totalQuestions += topicTotal;
        totalSolved += topicSolved;

        if (topicTotal > 0) {
          topicResults.add({
            'name': topicName,
            'solved': topicSolved,
            'total': topicTotal,
          });
        }
      }

      // --------------------------------------------------------
      // SORT TOPICS BY SOLVED COUNT (DESCENDING)
      // --------------------------------------------------------

      topicResults.sort((a, b) {
        final solvedA = a['solved'] as int;
        final solvedB = b['solved'] as int;

        // Highest solved count comes first.
        final solvedComparison = solvedB.compareTo(solvedA);

        if (solvedComparison != 0) {
          return solvedComparison;
        }

        // Alphabetical order when solved counts are equal.
        return a['name'].toString().compareTo(
              b['name'].toString(),
            );
      });

      if (!mounted) return;

      setState(() {
        _userName = userName;
        _email = email;
        _aq = aq;
        _rank = rank;

        _totalQuestions = totalQuestions;
        _solvedCount = totalSolved;

        _easyTotal = easyTotal;
        _easySolved = easySolved;

        _mediumTotal = mediumTotal;
        _mediumSolved = mediumSolved;

        _hardTotal = hardTotal;
        _hardSolved = hardSolved;

        _topicProgress
          ..clear()
          ..addAll(topicResults);

        _isLoading = false;
      });
    } catch (error, stackTrace) {
      debugPrint('Profile loading error: $error');
      debugPrintStack(stackTrace: stackTrace);

      if (!mounted) return;

      setState(() {
        _isLoading = false;
        _errorMessage =
            'Unable to load profile. Please try again.';
      });
    }
  }

  // ============================================================
  // COMING SOON
  // ============================================================

  void _showComingSoon(String feature) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('$feature is coming soon! 🚀'),
        behavior: SnackBarBehavior.floating,
        backgroundColor: primary,
      ),
    );
  }

  // ============================================================
  // LOGOUT
  // ============================================================

  Future<void> _logout() async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (dialogContext) {
        return AlertDialog(
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(20),
          ),
          title: const Text(
            'Logout',
            style: TextStyle(
              fontWeight: FontWeight.w800,
            ),
          ),
          content: const Text(
            'Are you sure you want to logout?',
          ),
          actions: [
            TextButton(
              onPressed: () {
                Navigator.pop(dialogContext, false);
              },
              child: const Text('Cancel'),
            ),
            FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: Colors.red,
              ),
              onPressed: () {
                Navigator.pop(dialogContext, true);
              },
              child: const Text('Logout'),
            ),
          ],
        );
      },
    );

    if (confirm != true || !mounted) return;

    try {
      await FirebaseAuth.instance.signOut();

      if (!mounted) return;

      Navigator.of(context).pushNamedAndRemoveUntil(
        '/login',
        (route) => false,
      );
    } catch (error) {
      if (!mounted) return;

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Logout failed: $error'),
          backgroundColor: Colors.red,
        ),
      );
    }
  }

  // ============================================================
  // THREE DOT MENU
  // ============================================================

  Widget _buildMenu() {
    return PopupMenuButton<String>(
      icon: const Icon(
        Icons.more_vert_rounded,
        color: textDark,
        size: 27,
      ),
      color: Colors.white,
      elevation: 5,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
      ),
      onSelected: (value) {
        switch (value) {
          case 'compare':
            Navigator.push(
            context,
            MaterialPageRoute(
            builder: (context) => const CompareScreen(),
           ),
           );
          break;

          case 'leaderboard':
            Navigator.push(
            context,
            MaterialPageRoute(
             builder: (context) => const LeaderBoardScreen(),
            ),
           );
          break;
          case 'logout':
            _logout();
            break;
        }
      },
      itemBuilder: (context) => [
        const PopupMenuItem(
          value: 'compare',
          child: Row(
            children: [
              Icon(
                Icons.people_outline_rounded,
                color: primary,
              ),
              SizedBox(width: 12),
              Text('Compare'),
            ],
          ),
        ),
        const PopupMenuItem(
          value: 'leaderboard',
          child: Row(
            children: [
              Icon(
                Icons.emoji_events_outlined,
                color: primary,
              ),
              SizedBox(width: 12),
              Text('Leaderboard'),
            ],
          ),
        ),
        const PopupMenuDivider(),
        const PopupMenuItem(
          value: 'logout',
          child: Row(
            children: [
              Icon(
                Icons.logout_rounded,
                color: Colors.red,
              ),
              SizedBox(width: 12),
              Text(
                'Logout',
                style: TextStyle(
                  color: Colors.red,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  // ============================================================
  // MAIN BUILD
  // ============================================================

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: background,
      body: SafeArea(
        child: Column(
          children: [
            _buildHeader(),

            Expanded(
              child: _isLoading
                  ? const Center(
                      child: CircularProgressIndicator(
                        color: primary,
                      ),
                    )
                  : _errorMessage != null
                      ? _buildError()
                      : _buildProfileContent(),
            ),
          ],
        ),
      ),
    );
  }

  // ============================================================
  // HEADER
  // ============================================================

  Widget _buildHeader() {
    return Container(
      padding: const EdgeInsets.fromLTRB(18, 12, 12, 12),
      decoration: const BoxDecoration(
        color: Colors.white,
        border: Border(
          bottom: BorderSide(
            color: Color(0xFFE7E8EE),
          ),
        ),
      ),
      child: Row(
        children: [
          IconButton(
            onPressed: () {
              Navigator.pop(context);
            },
            icon: const Icon(
              Icons.arrow_back_rounded,
              color: textDark,
            ),
          ),

          const Expanded(
            child: Text(
              'My Profile',
              style: TextStyle(
                fontSize: 20,
                fontWeight: FontWeight.w800,
                color: textDark,
              ),
            ),
          ),

          _buildMenu(),
        ],
      ),
    );
  }

  // ============================================================
  // PROFILE CONTENT
  // ============================================================

  Widget _buildProfileContent() {
    return RefreshIndicator(
      color: primary,
      onRefresh: _loadProfileData,
      child: SingleChildScrollView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(18, 20, 18, 30),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _buildUserCard(),

            const SizedBox(height: 18),

            _buildRankCard(),

            const SizedBox(height: 18),

            _buildSolvedCard(),

            const SizedBox(height: 22),

            _buildSectionTitle('Difficulty-wise Progress'),

            const SizedBox(height: 12),

            _buildDifficultyCard(
              title: 'Easy',
              solved: _easySolved,
              total: _easyTotal,
              color: const Color(0xFF16A34A),
              backgroundColor: const Color(0xFFDCFCE7),
            ),

            const SizedBox(height: 10),

            _buildDifficultyCard(
              title: 'Medium',
              solved: _mediumSolved,
              total: _mediumTotal,
              color: const Color(0xFFD97706),
              backgroundColor: const Color(0xFFFFF4C7),
            ),

            const SizedBox(height: 10),

            _buildDifficultyCard(
              title: 'Hard',
              solved: _hardSolved,
              total: _hardTotal,
              color: const Color(0xFFDC2626),
              backgroundColor: const Color(0xFFFEE2E2),
            ),

            const SizedBox(height: 24),

            _buildTopicDropdown(),
          ],
        ),
      ),
    );
  }

  // ============================================================
  // USER CARD
  // ============================================================

  Widget _buildUserCard() {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 17),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: const Color(0xFFE7E8EE),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            _userName,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              color: textDark,
              fontSize: 19,
              fontWeight: FontWeight.w800,
            ),
          ),
          if (_email.isNotEmpty) ...[
            const SizedBox(height: 5),
            Text(
              _email,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                color: textGrey,
                fontSize: 12,
              ),
            ),
          ],
        ],
      ),
    );
  }

  // ============================================================
  // RANK CARD
  // ============================================================

  Widget _buildRankCard() {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 18),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          colors: [
            Color(0xFF4F46E5),
            Color(0xFF7770F2),
          ],
        ),
        borderRadius: BorderRadius.circular(18),
        boxShadow: [
          BoxShadow(
            color: primary.withOpacity(0.16),
            blurRadius: 14,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Aptitude Quotient',
            style: TextStyle(
              color: Colors.white,
              fontSize: 15,
              fontWeight: FontWeight.w700,
              letterSpacing: 0.2,
            ),
          ),
          const SizedBox(height: 16),
          Row(
            children: [
              Text(
                _rank == null || _rank! <= 0 ? '—' : '#$_rank',
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 27,
                  fontWeight: FontWeight.w900,
                ),
              ),
              const SizedBox(width: 20),
              const Expanded(
                child: Text(
                  'AQ Points',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              Text(
                '$_aq',
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 27,
                  fontWeight: FontWeight.w900,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  // ============================================================
  // TOTAL SOLVED CARD
  // ============================================================

  Widget _buildSolvedCard() {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(19),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: const Color(0xFFE7E8EE),
        ),
      ),
      child: Row(
        children: [
          Container(
            width: 48,
            height: 48,
            decoration: BoxDecoration(
              color: const Color(0xFFEDEBFF),
              borderRadius: BorderRadius.circular(14),
            ),
            child: const Icon(
              Icons.task_alt_rounded,
              color: primary,
              size: 27,
            ),
          ),

          const SizedBox(width: 14),

          const Expanded(
            child: Text(
              'Questions Solved',
              style: TextStyle(
                color: textGrey,
                fontSize: 14,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),

          Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Text(
                '$_solvedCount / $_totalQuestions',
                style: const TextStyle(
                  color: textDark,
                  fontSize: 21,
                  fontWeight: FontWeight.w900,
                ),
              ),
              const Text(
                'Completed',
                style: TextStyle(
                  color: textGrey,
                  fontSize: 10,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  // ============================================================
  // SECTION TITLE
  // ============================================================

  Widget _buildSectionTitle(String title) {
    return Text(
      title,
      style: const TextStyle(
        color: textDark,
        fontSize: 18,
        fontWeight: FontWeight.w800,
      ),
    );
  }

  // ============================================================
  // DIFFICULTY CARD
  // ============================================================

  Widget _buildDifficultyCard({
    required String title,
    required int solved,
    required int total,
    required Color color,
    required Color backgroundColor,
  }) {
    final progress = total == 0
        ? 0.0
        : (solved / total).clamp(0.0, 1.0);

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: const Color(0xFFE7E8EE),
        ),
      ),
      child: Column(
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 7,
                ),
                decoration: BoxDecoration(
                  color: backgroundColor,
                  borderRadius: BorderRadius.circular(9),
                ),
                child: Text(
                  title,
                  style: TextStyle(
                    color: color,
                    fontWeight: FontWeight.w800,
                    fontSize: 12,
                  ),
                ),
              ),

              const Spacer(),

              Text(
                '$solved / $total',
                style: const TextStyle(
                  color: textDark,
                  fontSize: 15,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ],
          ),

          const SizedBox(height: 13),

          ClipRRect(
            borderRadius: BorderRadius.circular(20),
            child: LinearProgressIndicator(
              value: progress,
              minHeight: 8,
              backgroundColor: backgroundColor,
              valueColor: AlwaysStoppedAnimation<Color>(color),
            ),
          ),
        ],
      ),
    );
  }

  // ============================================================
  // TOPIC-WISE PROGRESS DROPDOWN
  // ============================================================

  Widget _buildTopicDropdown() {
    final topicCount = _topicProgress.length;

    return Container(
      width: double.infinity,
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(17),
        border: Border.all(
          color: const Color(0xFFE7E8EE),
        ),
      ),
      child: Theme(
        data: Theme.of(context).copyWith(
          dividerColor: Colors.transparent,
        ),
        child: ExpansionTile(
          initiallyExpanded: false,
          tilePadding: const EdgeInsets.symmetric(
            horizontal: 17,
            vertical: 5,
          ),
          childrenPadding: const EdgeInsets.fromLTRB(
            15,
            0,
            15,
            10,
          ),
          leading: Container(
            width: 42,
            height: 42,
            decoration: BoxDecoration(
              color: const Color(0xFFEDEBFF),
              borderRadius: BorderRadius.circular(12),
            ),
            child: const Icon(
              Icons.category_rounded,
              color: primary,
              size: 22,
            ),
          ),
          title: const Text(
            'Topic-wise Progress',
            style: TextStyle(
              color: textDark,
              fontSize: 16,
              fontWeight: FontWeight.w800,
            ),
          ),
          subtitle: Text(
            '$topicCount topics • $_solvedCount questions solved',
            style: const TextStyle(
              color: textGrey,
              fontSize: 11,
            ),
          ),
          iconColor: primary,
          collapsedIconColor: textGrey,
          children: [
            const Divider(
              color: Color(0xFFE7E8EE),
              height: 1,
            ),

            const SizedBox(height: 12),

            if (_topicProgress.isEmpty)
              const Padding(
                padding: EdgeInsets.all(20),
                child: Text(
                  'No topic progress available yet.',
                  style: TextStyle(
                    color: textGrey,
                    fontSize: 13,
                  ),
                ),
              )
            else
              ..._topicProgress.asMap().entries.map((entry) {
                final index = entry.key;
                final topic = entry.value;

                return _buildTopicCard(
                  topic: topic,
                  index: index,
                );
              }),
          ],
        ),
      ),
    );
  }

  // ============================================================
  // INDIVIDUAL TOPIC CARD
  // ============================================================

  Widget _buildTopicCard({
    required Map<String, dynamic> topic,
    required int index,
  }) {
    final name = topic['name'].toString();
    final solved = topic['solved'] as int;
    final total = topic['total'] as int;

    final progress = total == 0
        ? 0.0
        : (solved / total).clamp(0.0, 1.0);

    return Container(
      width: double.infinity,
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: const Color(0xFFFAFAFD),
        borderRadius: BorderRadius.circular(13),
        border: Border.all(
          color: const Color(0xFFE9E9F0),
        ),
      ),
      child: Column(
        children: [
          Row(
            children: [
              Container(
                width: 27,
                height: 27,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: const Color(0xFFEDEBFF),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  '${index + 1}',
                  style: const TextStyle(
                    color: primary,
                    fontSize: 11,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),

              const SizedBox(width: 10),

              Expanded(
                child: Text(
                  name,
                  style: const TextStyle(
                    color: textDark,
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),

              Text(
                '$solved / $total',
                style: const TextStyle(
                  color: primary,
                  fontSize: 13,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ],
          ),

          const SizedBox(height: 11),

          ClipRRect(
            borderRadius: BorderRadius.circular(20),
            child: LinearProgressIndicator(
              value: progress,
              minHeight: 7,
              backgroundColor: const Color(0xFFEDEBFF),
              valueColor:
                  const AlwaysStoppedAnimation<Color>(primary),
            ),
          ),
        ],
      ),
    );
  }

  // ============================================================
  // ERROR SCREEN
  // ============================================================

  Widget _buildError() {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(25),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(
              Icons.cloud_off_rounded,
              size: 50,
              color: textGrey,
            ),

            const SizedBox(height: 15),

            Text(
              _errorMessage ?? 'Something went wrong.',
              textAlign: TextAlign.center,
              style: const TextStyle(
                color: textDark,
                fontSize: 14,
              ),
            ),

            const SizedBox(height: 18),

            ElevatedButton(
              onPressed: _loadProfileData,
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
}
