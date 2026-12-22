import 'dart:async';

import 'package:flutter/material.dart';

import '../services/group_test_session_service.dart';
import 'group_test_questions_screen.dart';
import 'group_test_solving_screen.dart';
import 'group_test_result_screen.dart';
import 'group_test_leaderboard_screen.dart';

class GroupTestDashboard extends StatefulWidget {
  final String testId;
  final String teamId;

  const GroupTestDashboard({
    super.key,
    required this.testId,
    required this.teamId,
  });

  @override
  State<GroupTestDashboard> createState() => _GroupTestDashboardState();
}

class _GroupTestDashboardState extends State<GroupTestDashboard>
    with WidgetsBindingObserver {
  static const Color _primary = Color(0xFF4F46E5);
  static const Color _background = Color(0xFFF7F8FC);
  static const Color _muted = Color(0xFF777A87);

  late final GroupTestSessionService _session;

  int _selectedIndex = 0;
  String? _selectedQuestionId;

  bool _appActive = true;
  bool _exiting = false;

  @override
  void initState() {
    super.initState();

    WidgetsBinding.instance.addObserver(this);

    _session = GroupTestSessionService(
      testId: widget.testId,
      teamId: widget.teamId,
    );

    _session.initialize();
  }

  void _updatePresence() {
    unawaited(
      _session.setViewingQuestion(
        _selectedIndex == 1 && _appActive && !_exiting
            ? _selectedQuestionId
            : null,
      ),
    );
  }

  Future<void> _exitTest() async {
    if (_exiting || !mounted) return;

    setState(() => _exiting = true);

    try {
      if (!_session.isCompleted) {
        final confirmed = await showDialog<bool>(
          context: context,
          builder: (dialogContext) => AlertDialog(
            title: const Text('Exit Group Test?'),
            content: const Text(
              'Your test will continue running until it ends. '
              'Your team, score and progress will be preserved. '
              'You can resume from the Custom Test tab.',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialogContext, false),
                child: const Text('Cancel'),
              ),
              TextButton(
                onPressed: () => Navigator.pop(dialogContext, true),
                child: const Text('Exit'),
              ),
            ],
          ),
        );

        if (confirmed != true || !mounted) return;
      }

      if (!mounted || ModalRoute.of(context)?.isCurrent != true) return;

      // Questions tab already clears presence;
      // do not block exit on network IO.
      if (_session.isRunning) {
        unawaited(_session.setViewingQuestion(null));
      }

      // Explicit pop is intentional:
      // system back remains disabled by PopScope.
      final navigator = Navigator.of(context);

      if (navigator.canPop()) {
        navigator.pop();
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('No previous screen to return to.')),
        );
      }
    } finally {
      if (mounted) {
        setState(() => _exiting = false);
      }
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _appActive = state == AppLifecycleState.resumed;

    _updatePresence();
  }

  void _selectQuestion(String questionId) {
    setState(() {
      _selectedQuestionId = questionId;
      _selectedIndex = 1;
    });

    _updatePresence();
  }

  void _changeTab(int index) {
    if (_selectedIndex == index) return;

    setState(() {
      if (index == 1 && _selectedQuestionId == null) {
        final questions = _session.questions;

        if (questions.isNotEmpty) {
          _selectedQuestionId = questions.first['id'].toString();
        }
      }

      _selectedIndex = index;
    });

    _updatePresence();
  }

  Widget _buildDoing() {
    return GroupTestSolvingScreen(
      session: _session,
      questionId: _selectedQuestionId,
      isActive: _selectedIndex == 1,
      onQuestionSelected: _selectQuestion,
    );
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      child: Scaffold(
        backgroundColor: _background,

        body: SafeArea(
          child: IndexedStack(
            index: _selectedIndex,
            children: [
              // TAB 1: QUESTIONS
              GroupTestQuestionsScreen(
                session: _session,
                onQuestionSelected: _selectQuestion,
                onExit: _exitTest,
              ),

              // TAB 2: DOING
              _buildDoing(),

              // TAB 3: RESULT
              GroupTestResultScreen(session: _session),

              // TAB 4: LEADERBOARD
              GroupTestLeaderboardScreen(session: _session),
            ],
          ),
        ),

        bottomNavigationBar: BottomNavigationBar(
          currentIndex: _selectedIndex,
          onTap: _changeTab,
          type: BottomNavigationBarType.fixed,
          backgroundColor: Colors.white,
          selectedItemColor: _primary,
          unselectedItemColor: _muted,
          selectedFontSize: 12,
          unselectedFontSize: 11,
          elevation: 0,
          items: const [
            BottomNavigationBarItem(
              icon: Icon(Icons.list_alt),
              label: 'Questions',
            ),
            BottomNavigationBarItem(
              icon: Icon(Icons.edit_note),
              label: 'Doing',
            ),
            BottomNavigationBarItem(
              icon: Icon(Icons.bar_chart),
              label: 'Result',
            ),
            BottomNavigationBarItem(
              icon: Icon(Icons.emoji_events_outlined),
              label: 'Leaderboard',
            ),
          ],
        ),
      ),
    );
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);

    _session.dispose();

    super.dispose();
  }
}
