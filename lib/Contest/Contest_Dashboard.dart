
import 'package:flutter/material.dart';

import '../services/contest_session_service.dart';
import 'Contest_Questions_Screen.dart';
import 'Contest_Solving_Screen.dart';
import 'Contest_Result.dart';
import 'Contest_Leaderboard_Screen.dart';

// =========================================================
// SHARED CONTEST SESSION SCOPE
// =========================================================

class ContestSessionScope extends InheritedWidget {
  final ContestSessionService session;

  const ContestSessionScope({
    super.key,
    required this.session,
    required super.child,
  });

  static ContestSessionService of(BuildContext context) {
    final scope = context
        .dependOnInheritedWidgetOfExactType<ContestSessionScope>();

    if (scope == null) {
      throw StateError(
        'ContestSessionScope was not found.',
      );
    }

    return scope.session;
  }

  @override
  bool updateShouldNotify(ContestSessionScope oldWidget) {
    return !identical(session, oldWidget.session);
  }
}

// =========================================================
// CONTEST DASHBOARD
// =========================================================

class ContestDashboard extends StatefulWidget {
  final String contestId;

  /// Practice mode is read-only.
  /// It must never update registration, progress,
  /// penalties, scores, or leaderboard data.

  final bool isPracticeMode;

  const ContestDashboard({
    super.key,
    required this.contestId,
    this.isPracticeMode = false,
  });

  @override
  State<ContestDashboard> createState() =>
      _ContestDashboardState();
}

class _ContestDashboardState extends State<ContestDashboard> {
  static const Color _primary = Color(0xFF4F46E5);
  static const Color _background = Color(0xFFF7F8FC);
  static const Color _muted = Color(0xFF777A87);

  // Always open Questions first.
  int _selectedIndex = 0;

  String? _selectedQuestionId;

  // One shared session for this contest dashboard.
  late final ContestSessionService _session;

  // Only the Questions tab is initialized on entry.
  final Set<int> _loadedTabs = <int>{0};

  static const List<Map<String, dynamic>> _navigationItems = [
    {
      'title': 'Questions',
      'icon': Icons.list_alt_outlined,
      'selectedIcon': Icons.list_alt_rounded,
    },
    {
      'title': 'Doing',
      'icon': Icons.edit_note_outlined,
      'selectedIcon': Icons.edit_note_rounded,
    },
    {
      'title': 'Result',
      'icon': Icons.assessment_outlined,
      'selectedIcon': Icons.assessment_rounded,
    },
    {
      'title': 'Leaderboard',
      'icon': Icons.emoji_events_outlined,
      'selectedIcon': Icons.emoji_events_rounded,
    },
  ];

  // =========================================================
  // INITIALIZE CONTEST SESSION
  // =========================================================

  @override
  void initState() {
    super.initState();

    _session = ContestSessionService(
      contestId: widget.contestId,
      isPracticeMode: widget.isPracticeMode,
    );

    // The updated Questions and Solving screens will call
    // session.initialize() when they first use the session.
    //
    // This prevents duplicate Firestore listeners while
    // the existing screens are being migrated.
  }

  // =========================================================
  // DISPOSE CONTEST SESSION
  // =========================================================

  @override
  void dispose() {
    _session.dispose();
    super.dispose();
  }

  // =========================================================
  // BOTTOM NAVIGATION
  // =========================================================

  void _onNavigationSelected(int index) {
    if (index < 0 || index >= _navigationItems.length) {
      return;
    }

    if (_selectedIndex == index) {
      return;
    }

    setState(() {
      // Directly opening Doing from another tab
      // retains the original navigation behavior.
      if (index == 1 && _selectedIndex != 1) {
        _selectedQuestionId = null;
      }

      // Initialize this tab only on its first visit.
      _loadedTabs.add(index);

      _selectedIndex = index;
    });
  }

  // =========================================================
  // OPEN SELECTED QUESTION
  // =========================================================

  void _openSelectedQuestion(String questionId) {
    setState(() {
      _selectedQuestionId = questionId;

      // Initialize Doing if it has not been opened.
      _loadedTabs.add(1);

      _selectedIndex = 1;
    });
  }

  // =========================================================
  // EXIT CONTEST
  // =========================================================

  void _goToContestHome() {
    Navigator.of(context).pop();
  }

  // =========================================================
  // MAIN BUILD
  // =========================================================

  @override
  Widget build(BuildContext context) {
    return ContestSessionScope(
      session: _session,
      child: Scaffold(
        backgroundColor: _background,
        body: SafeArea(
          bottom: false,
          child: _buildMainContent(),
        ),
        bottomNavigationBar: _buildBottomNavigationBar(),
      ),
    );
  }

  // =========================================================
  // LAZY-LOADED TAB CONTENT
  // =========================================================

  Widget _buildMainContent() {
    return IndexedStack(
      index: _selectedIndex,
      children: [
        // TAB 1: QUESTIONS
        _buildLazyTab(
          index: 0,
          builder: () => ContestQuestionsScreen(
            contestId: widget.contestId,
            onExit: _goToContestHome,
            onQuestionSelected: _openSelectedQuestion,
            isPracticeMode: widget.isPracticeMode,
          ),
        ),

        // TAB 2: DOING
        _buildLazyTab(
          index: 1,
          builder: () => ContestSolvingScreen(
            contestId: widget.contestId,
            initialQuestionId: _selectedQuestionId,
            isPracticeMode: widget.isPracticeMode,
          ),
        ),

        // TAB 3: RESULT
        _buildLazyTab(
          index: 2,
          builder: () => ContestResult(
            contestId: widget.contestId,
            isPracticeMode: widget.isPracticeMode,
          ),
        ),

        // TAB 4: LEADERBOARD
        _buildLazyTab(
          index: 3,
          builder: () => ContestLeaderboardScreen(
            contestId: widget.contestId,
            isPracticeMode: widget.isPracticeMode,
          ),
        ),
      ],
    );
  }

  // =========================================================
  // INITIALIZE EACH TAB ONLY WHEN REQUIRED
  // =========================================================

  Widget _buildLazyTab({
    required int index,
    required Widget Function() builder,
  }) {
    if (!_loadedTabs.contains(index)) {
      return const SizedBox.shrink();
    }

    return TickerMode(
      key: ValueKey<int>(index),
      enabled: _selectedIndex == index,
      child: builder(),
    );
  }

  // =========================================================
  // BOTTOM NAVIGATION BAR
  // =========================================================

  Widget _buildBottomNavigationBar() {
    return Container(
      decoration: const BoxDecoration(
        color: Colors.white,
        border: Border(
          top: BorderSide(
            color: Color(0xFFE7E8EE),
            width: 1,
          ),
        ),
      ),
      child: SafeArea(
        top: false,
        child: SizedBox(
          height: 72,
          child: Row(
            children: List.generate(
              _navigationItems.length,
              (index) {
                final item = _navigationItems[index];
                final isSelected = _selectedIndex == index;

                return Expanded(
                  child: _buildNavigationItem(
                    title: item['title'] as String,
                    icon: item['icon'] as IconData,
                    selectedIcon:
                        item['selectedIcon'] as IconData,
                    isSelected: isSelected,
                    onTap: () => _onNavigationSelected(index),
                  ),
                );
              },
            ),
          ),
        ),
      ),
    );
  }

  // =========================================================
  // INDIVIDUAL NAVIGATION ITEM
  // =========================================================

  Widget _buildNavigationItem({
    required String title,
    required IconData icon,
    required IconData selectedIcon,
    required bool isSelected,
    required VoidCallback onTap,
  }) {
    return InkWell(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        curve: Curves.easeInOut,
        padding: const EdgeInsets.symmetric(
          vertical: 7,
          horizontal: 2,
        ),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          mainAxisSize: MainAxisSize.min,
          children: [
            AnimatedContainer(
              duration: const Duration(milliseconds: 180),
              padding: const EdgeInsets.symmetric(
                horizontal: 16,
                vertical: 4,
              ),
              decoration: BoxDecoration(
                color: isSelected
                    ? const Color(0xFFEDEBFF)
                    : Colors.transparent,
                borderRadius: BorderRadius.circular(20),
              ),
              child: Icon(
                isSelected ? selectedIcon : icon,
                size: 23,
                color: isSelected ? _primary : _muted,
              ),
            ),
            const SizedBox(height: 3),
            Text(
              title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: isSelected ? _primary : _muted,
                fontSize: 10,
                fontWeight: isSelected
                    ? FontWeight.w800
                    : FontWeight.w600,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
