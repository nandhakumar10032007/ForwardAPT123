import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'leader_board_screen.dart';
import 'compare_screen.dart';
import 'avatar_picker.dart';
import '../services/profile_cache_service.dart';
import '../services/auth_session_service.dart';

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

  bool _showAllTopics = false;
  bool _isLoading = true;
  String? _errorMessage;

  String _userName = 'Username';
  String _email = '';
  int _aq = 0;
  int? _rank;
  StreamSubscription<DocumentSnapshot<Map<String, dynamic>>>? _aqSubscription;
  StreamSubscription<DocumentSnapshot<Map<String, dynamic>>>? _rankSubscription;
  String? _listenerUid;
  bool _hasLiveAQ = false;
  String? _profileAvatar;
  bool _editingAvatar = false;
  bool _isLoggingOut = false;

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

  void _startLiveProfileListeners(String uid) {
    if (_listenerUid == uid) return;
    _aqSubscription?.cancel();
    _rankSubscription?.cancel();
    _listenerUid = uid;
    _hasLiveAQ = false;
    _profileAvatar = null;
    _aq = 0;
    _rank = null;
    final firestore = FirebaseFirestore.instance;

    _aqSubscription = firestore.collection('users').doc(uid).snapshots().listen(
      (snapshot) {
        if (!mounted || _listenerUid != uid ||
            FirebaseAuth.instance.currentUser?.uid != uid || !snapshot.exists) return;
        _hasLiveAQ = true;
        final aq = _asInt(snapshot.data()?['AQ']);
        final avatar = ProfileAvatars.normalize(snapshot.data()?['profileAvatar']);
        if (_aq != aq || _profileAvatar != avatar) {
          setState(() {
            _aq = aq;
            _profileAvatar = avatar;
          });
        }
      },
      onError: (Object error) {
        debugPrint('Live AQ listener error: $error');
      },
    );

    _rankSubscription = firestore.collection('AQ_Rank').doc(uid)
        .snapshots(includeMetadataChanges: true).listen(
      (snapshot) {
        if (!mounted || _listenerUid != uid ||
            FirebaseAuth.instance.currentUser?.uid != uid) return;
        // Do not replace a published rank with an older local cache value.
        if (snapshot.metadata.isFromCache || snapshot.metadata.hasPendingWrites) return;
        final value = _asInt(snapshot.data()?['Rank']);
        final rank = value > 0 ? value : null;
        if (_rank != rank) setState(() => _rank = rank);
      },
      onError: (Object error) {
        debugPrint('Live rank listener error: $error');
      },
    );
  }

  @override
  void dispose() {
    _aqSubscription?.cancel();
    _rankSubscription?.cancel();
    super.dispose();
  }

  // ============================================================
  // LOAD PROFILE DATA FROM FIREBASE
  // ============================================================

  static int _asInt(dynamic value) =>
      value is num ? value.toInt() : int.tryParse('$value') ?? 0;

  Future<Map<String, dynamic>> _fetchAvailableStatistics(
    FirebaseFirestore firestore,
  ) async {
    final topics = await firestore.collection('Common_questions').get(
      const GetOptions(source: Source.server),
    );
    int total = 0, easy = 0, medium = 0, hard = 0;
    final topicTotals = <String, int>{};
    // Preserve the original difficulty normalization and missing-value default.
    // One daily scan avoids relying on exact-case Firestore equality filters.
    for (final topic in topics.docs) {
      final questions = await topic.reference.collection('questions').get(
        const GetOptions(source: Source.server),
      );
      topicTotals[topic.id] = questions.docs.length;
      total += questions.docs.length;
      for (final question in questions.docs) {
        final difficulty = (question.data()['difficulty'] ?? 'Easy')
            .toString().trim().toLowerCase();
        switch (difficulty) {
          case 'easy': easy++; break;
          case 'medium': medium++; break;
          case 'hard': hard++; break;
        }
      }
    }
    return {
      'total': total, 'easy': easy, 'medium': medium, 'hard': hard,
      'topics': topicTotals,
    };
  }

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
    if (!mounted) return;
    _startLiveProfileListeners(user.uid);
    setState(() {
      _isLoading = true;
      _errorMessage = null;
    });
    try {
      final firestore = FirebaseFirestore.instance;
      final userRef = firestore.collection('users').doc(user.uid);
      final cache = ProfileCacheService.instance;
      final userSnapshot = await userRef.get();
      if (!userSnapshot.exists) {
        throw StateError('User document not found.');
      }
      final userData = userSnapshot.data()!;
      final available = await cache.getAvailableStatistics(
        fetch: () => _fetchAvailableStatistics(firestore),
      );
      final topicTotals = Map<String, dynamic>.from(available['topics'] as Map);
      final solvedByTopic = await cache.getTopicProgress(
        uid: user.uid,
        fetch: () async {
          final counts = <String, dynamic>{};
          for (final topic in topicTotals.keys) {
            final snapshot = await userRef.collection('solved').doc(topic)
                .collection('questions').count().get();
            counts[topic] = snapshot.count ?? 0;
          }
          return counts;
        },
      );
      final topicResults = <Map<String, dynamic>>[
        for (final entry in topicTotals.entries)
          if (_asInt(entry.value) > 0)
            {
              'name': entry.key,
              'solved': _asInt(solvedByTopic[entry.key]),
              'total': _asInt(entry.value),
            },
      ];
      topicResults.sort((a, b) {
        final comparison = (b['solved'] as int).compareTo(a['solved'] as int);
        return comparison != 0 ? comparison :
            a['name'].toString().compareTo(b['name'].toString());
      });
      if (!mounted || FirebaseAuth.instance.currentUser?.uid != user.uid) return;
      final name = userData['userName']?.toString().trim();
      setState(() {
        _userName = name != null && name.isNotEmpty ? name : 'Username';
        _email = user.email ?? '';
        if (!_hasLiveAQ) {
          _aq = _asInt(userData['AQ']);
          _profileAvatar = ProfileAvatars.normalize(userData['profileAvatar']);
        }
        _solvedCount = _asInt(userData['problemSolvedCount']);
        _easySolved = _asInt(userData['easySolvedCount']);
        _mediumSolved = _asInt(userData['mediumSolvedCount']);
        _hardSolved = _asInt(userData['hardSolvedCount']);
        _totalQuestions = _asInt(available['total']);
        _easyTotal = _asInt(available['easy']);
        _mediumTotal = _asInt(available['medium']);
        _hardTotal = _asInt(available['hard']);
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
        _errorMessage = 'Unable to load profile. Please try again.';
      });
    }
  }

  // ============================================================
  // LOGOUT
  // ============================================================

  Future<void> _logout() async {
    if (_isLoggingOut) return;
    final uid = FirebaseAuth.instance.currentUser?.uid;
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

    if (confirm != true || !mounted || _isLoggingOut) return;
    if (uid == null || FirebaseAuth.instance.currentUser?.uid != uid) {
      return;
    }

    _isLoggingOut = true;
    try {
      // Sign out locally without waiting for pending network operations.
      // The sync coordinator observes authentication changes.
      // Keep all UID-scoped questions and SQLite submissions intact.
      await FirebaseAuth.instance.signOut();

      try {
        await AuthSessionService.instance.clearCachedSession(uid);
      } catch (error) {
        // Authentication has already ended; do not prevent navigation
        // because local role-cache cleanup failed.
        debugPrint('Logout role cache cleanup failed: $error');
      }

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
    } finally {
      _isLoggingOut = false;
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
          case 'logout':
            _logout();
            break;
        }
      },
      itemBuilder: (context) => [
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
              'Profile & Leaderboard',
              style: TextStyle(
                fontSize: 20,
                fontWeight: FontWeight.w800,
                color: textDark,
              ),
            ),
          ),

          IconButton(
  tooltip: 'Compare',
  icon: const Icon(Icons.people_outline_rounded, color: primary),
  onPressed: () => Navigator.push(
    context,
    MaterialPageRoute(
      builder: (context) => const CompareScreen(),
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
    return LayoutBuilder(
      builder: (context, viewport) {
        final desktop = viewport.maxWidth >= 900;
        final maxWidth = desktop ? 1200.0 :
            (viewport.maxWidth >= 600 ? 820.0 : 600.0);
        return SingleChildScrollView(
          padding: EdgeInsets.fromLTRB(
            desktop ? 28 : 16, 16, desktop ? 28 : 16, 30,
          ),
          child: Center(
            child: ConstrainedBox(
              constraints: BoxConstraints(maxWidth: maxWidth),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Container(
                    padding: const EdgeInsets.all(18),
                    decoration: _cardDecoration(),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        _buildUserCard(),
                        const SizedBox(height: 16),
                        _buildRankCard(),
                      ],
                    ),
                  ),
                  const SizedBox(height: 14),
                  _buildProgressDropdown(desktop: desktop),
                  const SizedBox(height: 24),
                  const Text('Global Leaderboard', style: TextStyle(
                    fontSize: 20, fontWeight: FontWeight.w800, color: textDark,
                  )),
                  const SizedBox(height: 12),
                  const LeaderBoardScreen(embedded: true),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildProgressDropdown({required bool desktop}) {
    return Container(
      decoration: _cardDecoration(),
      child: Theme(
        data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
        child: ExpansionTile(
          initiallyExpanded: false,
          maintainState: true,
          tilePadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 5),
          childrenPadding: const EdgeInsets.fromLTRB(14, 0, 14, 14),
          expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
          leading: Container(
            width: 40, height: 40,
            decoration: BoxDecoration(
              color: const Color(0xFFEDEBFF),
              borderRadius: BorderRadius.circular(12),
            ),
            child: const Icon(Icons.bar_chart_rounded, color: primary, size: 21),
          ),
          title: const Text('My Progress', style: TextStyle(
            color: textDark, fontSize: 15, fontWeight: FontWeight.w800)),
          iconColor: primary,
          collapsedIconColor: textGrey,
          children: [
            const Divider(height: 1, color: Color(0xFFEEEEF5)),
            const SizedBox(height: 12),
            _buildSolvedCard(desktop: desktop),
            const SizedBox(height: 16),
                const Text('Difficulty-wise progress', style: TextStyle(
                  fontSize: 16, fontWeight: FontWeight.w800, color: textDark)),
                const SizedBox(height: 10),
                LayoutBuilder(builder: (context, constraints) {
                  final cards = [
                    _buildDifficultyCard('Easy', _easySolved, _easyTotal,
                      const Color(0xFF15803D), const Color(0xFFDCFCE7)),
                    _buildDifficultyCard('Medium', _mediumSolved, _mediumTotal,
                      const Color(0xFFB45309), const Color(0xFFFEF3C7)),
                    _buildDifficultyCard('Hard', _hardSolved, _hardTotal,
                      const Color(0xFFDC2626), const Color(0xFFFEE2E2)),
                  ];
                  if (constraints.maxWidth < 270 || MediaQuery.textScalerOf(context).scale(14) > 20) {
                    return Column(children: [for (final card in cards)
                      Padding(padding: const EdgeInsets.only(bottom: 8), child: card)]);
                  }
                  return Row(children: [
                    for (int i = 0; i < cards.length; i++) ...[
                      if (i > 0) const SizedBox(width: 8),
                      Expanded(child: cards[i]),
                    ],
                  ]);
                }),
                const SizedBox(height: 14),
                _buildTopicDropdown(),
          ],
        ),
      ),
    );
  }

  double _progress(int solved, int total) =>
      total <= 0 ? 0.0 : (solved / total).clamp(0.0, 1.0).toDouble();

  BoxDecoration _cardDecoration() => BoxDecoration(
    color: Colors.white,
    borderRadius: BorderRadius.circular(18),
    border: Border.all(color: const Color(0xFFEEEEF5)),
  );

  Future<void> _changeAvatar() async {
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null || _editingAvatar) return;
    setState(() => _editingAvatar = true);
    try {
      final result = await AvatarPicker.show(
        context: context,
        username: _userName,
        currentAvatar: _profileAvatar,
      );
      if (!mounted || FirebaseAuth.instance.currentUser?.uid != uid ||
          result == null || result.avatarId == _profileAvatar) return;

      await FirebaseFirestore.instance.collection('users').doc(uid).update({
        'profileAvatar': result.firestoreValue,
      });
      if (!mounted || FirebaseAuth.instance.currentUser?.uid != uid) return;
      // The existing user document listener updates the displayed avatar.
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(result.avatarId == null
            ? 'Profile avatar removed.' : 'Profile avatar saved.')),
      );
    } catch (error) {
      debugPrint('Avatar update error: $error');
      if (!mounted || FirebaseAuth.instance.currentUser?.uid != uid) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Unable to save avatar. Please try again.')),
      );
    } finally {
      if (mounted) setState(() => _editingAvatar = false);
    }
  }

  Widget _buildUserCard() {
    return Column(
      children: [
        Container(
          width: 82, height: 82,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: const Color(0xFFE5E7FF),
            shape: BoxShape.circle,
            border: Border.all(color: Colors.white, width: 4),
            boxShadow: const [BoxShadow(color: Color(0x164F46E5), blurRadius: 12, offset: Offset(0, 4))],
          ),
          child: UserProfileAvatar(
            username: _userName,
            avatarId: _profileAvatar,
            size: 74,
            onTap: _editingAvatar ? null : _changeAvatar,
          ),
        ),
        const SizedBox(height: 9),
        Text(_userName, textAlign: TextAlign.center, style: const TextStyle(
          fontSize: 21, color: textDark, fontWeight: FontWeight.w800)),
        if (_email.isNotEmpty) ...[
          const SizedBox(height: 3),
          Text(_email, textAlign: TextAlign.center, style: const TextStyle(color: textGrey, fontSize: 12)),
        ],
      ],
    );
  }

  Widget _buildRankCard() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
      decoration: BoxDecoration(
        color: primary, borderRadius: BorderRadius.circular(16),
      ),
      child: Row(children: [
        Expanded(child: _buildRankValue('AQ Points', '$_aq', CrossAxisAlignment.start)),
        const SizedBox(width: 12),
        Expanded(child: _buildRankValue('Rank', _rank == null || _rank! <= 0 ? '—' : '#$_rank', CrossAxisAlignment.end)),
      ]),
    );
  }

  Widget _buildRankValue(String label, String value, CrossAxisAlignment alignment) {
    return Column(crossAxisAlignment: alignment, children: [
      Text(label, style: const TextStyle(color: Color(0xFFE4E3FF), fontSize: 12, fontWeight: FontWeight.w600)),
      const SizedBox(height: 2),
      FittedBox(fit: BoxFit.scaleDown, child: Text(value, style: const TextStyle(
        color: Colors.white, fontSize: 28, fontWeight: FontWeight.w900))),
    ]);
  }

  Widget _buildSolvedCard({bool desktop = false}) {
    return Container(
      padding: const EdgeInsets.all(16), decoration: _cardDecoration(),
      child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
        const Text('Questions solved', style: TextStyle(color: textGrey, fontSize: 13, fontWeight: FontWeight.w600)),
        const SizedBox(height: 12),
        SizedBox(width: desktop ? 148 : 112, height: desktop ? 148 : 112, child: Stack(alignment: Alignment.center, children: [
          SizedBox.expand(child: CircularProgressIndicator(
            value: _progress(_solvedCount, _totalQuestions), strokeWidth: 10,
            backgroundColor: const Color(0xFFE5E7FF), color: primary,
            strokeCap: StrokeCap.round,
          )),
          Padding(padding: const EdgeInsets.all(16), child: FittedBox(
            fit: BoxFit.scaleDown, child: Column(mainAxisSize: MainAxisSize.min, children: [
              Text('$_solvedCount', style: const TextStyle(fontSize: 30, fontWeight: FontWeight.w900, color: textDark)),
              Text('of $_totalQuestions', style: const TextStyle(fontSize: 12, color: textGrey)),
            ]),
          )),
        ])),
      ]),
    );
  }

  Widget _buildDifficultyCard(String title, int solved, int total, Color color, Color tint) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(color: tint, borderRadius: BorderRadius.circular(13)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(title, style: TextStyle(color: color, fontSize: 12, fontWeight: FontWeight.w700)),
        const SizedBox(height: 5),
        FittedBox(fit: BoxFit.scaleDown, alignment: Alignment.centerLeft,
          child: Text.rich(TextSpan(children: [
            TextSpan(text: '$solved', style: TextStyle(color: color, fontSize: 23, fontWeight: FontWeight.w900)),
            TextSpan(text: ' / $total', style: TextStyle(color: color, fontSize: 11)),
          ]))),
        const SizedBox(height: 9),
        _buildProgressBar(_progress(solved, total), color, color.withValues(alpha: 0.13)),
      ]),
    );
  }

  Widget _buildProgressBar(double value, Color color, Color track) {
    return ClipRRect(borderRadius: BorderRadius.circular(10), child: LinearProgressIndicator(
      value: value, minHeight: 5, color: color, backgroundColor: track,
    ));
  }

  Widget _buildTopicDropdown() {
    final topicCount = _topicProgress.length;
    final visibleTopics = _showAllTopics ? _topicProgress : _topicProgress.take(6);
    return Container(
      decoration: _cardDecoration(),
      child: Theme(
        data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
        child: ExpansionTile(
          initiallyExpanded: false,
          tilePadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 5),
          childrenPadding: const EdgeInsets.fromLTRB(14, 0, 14, 14),
          leading: Container(width: 40, height: 40,
            decoration: BoxDecoration(color: const Color(0xFFEDEBFF), borderRadius: BorderRadius.circular(12)),
            child: const Icon(Icons.category_rounded, color: primary, size: 21)),
          title: const Text('Topic-wise progress', style: TextStyle(color: textDark, fontSize: 15, fontWeight: FontWeight.w800)),
          subtitle: Text('$topicCount topics • $_solvedCount questions solved', style: const TextStyle(color: textGrey, fontSize: 11)),
          iconColor: primary, collapsedIconColor: textGrey,
          children: [
            const Divider(height: 1, color: Color(0xFFEEEEF5)),
            const SizedBox(height: 8),
            if (_topicProgress.isEmpty)
              const Padding(padding: EdgeInsets.all(16), child: Text('No topic progress available yet.', style: TextStyle(color: textGrey)))
            else ...[
              for (final entry in visibleTopics.toList().asMap().entries)
                _buildTopicCard(topic: entry.value, index: entry.key),
              if (topicCount > 6) ...[
                const SizedBox(height: 6),
                SizedBox(width: double.infinity, child: TextButton(
                  style: TextButton.styleFrom(
                    foregroundColor: primary, backgroundColor: const Color(0xFFEEF0FF),
                    padding: const EdgeInsets.symmetric(vertical: 13),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                  ),
                  onPressed: () => setState(() => _showAllTopics = !_showAllTopics),
                  child: Text(_showAllTopics ? 'Show fewer topics' : 'Show all $topicCount topics',
                    style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700)),
                )),
              ],
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildTopicCard({required Map<String, dynamic> topic, required int index}) {
    final name = topic['name'].toString();
    final solved = topic['solved'] as int;
    final total = topic['total'] as int;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Container(width: 28, height: 28, alignment: Alignment.center,
          decoration: BoxDecoration(color: const Color(0xFFF0F1FF), borderRadius: BorderRadius.circular(8)),
          child: Text('${index + 1}', style: const TextStyle(color: primary, fontSize: 12, fontWeight: FontWeight.w800))),
        const SizedBox(width: 10),
        Expanded(child: Column(children: [
          Row(children: [
            Expanded(child: Text(name, style: const TextStyle(color: textDark, fontSize: 13, fontWeight: FontWeight.w700))),
            const SizedBox(width: 8),
            Text.rich(TextSpan(children: [
              TextSpan(text: '$solved', style: const TextStyle(color: primary, fontWeight: FontWeight.w800)),
              TextSpan(text: ' / $total', style: const TextStyle(color: textGrey)),
            ]), style: const TextStyle(fontSize: 12)),
          ]),
          const SizedBox(height: 7),
          _buildProgressBar(_progress(solved, total), primary, const Color(0xFFE5E7FF)),
        ])),
      ]),
    );
  }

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
