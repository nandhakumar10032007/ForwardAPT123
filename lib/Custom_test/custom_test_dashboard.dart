import 'package:flutter/material.dart';

import '../services/custom_test_session_service.dart';
import 'custom_test_questions_screen.dart';
import 'custom_test_solving_screen.dart';
import 'custom_test_result_screen.dart';

class CustomTestDashboard extends StatefulWidget {
  final String testId;
  final int initialIndex;

  const CustomTestDashboard({
    super.key,
    required this.testId,
    this.initialIndex = 0,
  });

  @override
  State<CustomTestDashboard> createState() => _CustomTestDashboardState();
}

class _CustomTestDashboardState extends State<CustomTestDashboard> {
  // ==========================================================
  // COLORS
  // ==========================================================

  static const Color _primary = Color(0xFF4F46E5);
  static const Color _background = Color(0xFFF7F8FC);
  static const Color _text = Color(0xFF171923);
  static const Color _muted = Color(0xFF777A87);
  static const Color _indicator = Color(0xFFEDEBFF);
  static const Color _border = Color(0xFFE7E8EE);

  // ==========================================================
  // DASHBOARD STATE
  // ==========================================================

  int _currentIndex = 0;

  String? _selectedQuestionId;

  int _selectionVersion = 0;

  bool _exitDialogOpen = false;

  late final CustomTestSessionService _session;

  final Set<int> _loadedTabs = {0};

  // ==========================================================
  // INITIALIZATION
  // ==========================================================

  @override
  void initState() {
    super.initState();

    _currentIndex = widget.initialIndex.clamp(0, 2).toInt();
    _loadedTabs.add(_currentIndex);

    _session = CustomTestSessionService(testId: widget.testId);

    _session.addListener(_onSessionChanged);

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;

      _session.initialize();
    });
  }

  // ==========================================================
  // SESSION LISTENER
  // ==========================================================

  void _onSessionChanged() {
    if (!mounted) return;

    // Select the first question by default.
    if (_selectedQuestionId == null && _session.questions.isNotEmpty) {
      setState(() {
        _selectedQuestionId = _session.questions.first['id'].toString();
      });
    }
  }

  // ==========================================================
  // BOTTOM NAVIGATION
  // ==========================================================

  void _onNavigationItemSelected(int index) {
    if (_currentIndex == index) return;

    setState(() {
      _currentIndex = index;

      _loadedTabs.add(index);
    });
  }

  // ==========================================================
  // QUESTION SELECTION
  // ==========================================================

  void _onQuestionSelected(String questionId) {
    setState(() {
      _selectedQuestionId = questionId;
      _selectionVersion++;

      _currentIndex = 1;

      _loadedTabs.add(1);
    });
  }

  // ==========================================================
  // EXIT TEST
  // ==========================================================

  Future<void> _exitTest() async {
    if (_exitDialogOpen || _session.isWriting) {
      return;
    }

    if (_session.isCompleted) {
      if (mounted) {
        Navigator.of(context).pop();
      }

      return;
    }

    _exitDialogOpen = true;

    bool? confirmed;

    try {
      confirmed = await showDialog<bool>(
        context: context,
        barrierDismissible: true,
        builder: (dialogContext) {
          return AlertDialog(
            backgroundColor: Colors.white,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(20),
            ),
            title: const Row(
              children: [
                Icon(Icons.exit_to_app_rounded, color: _primary, size: 27),
                SizedBox(width: 10),
                Expanded(
                  child: Text(
                    'Exit Custom Test?',
                    style: TextStyle(
                      color: _text,
                      fontSize: 19,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
              ],
            ),
            content: const Text(
              'Your progress will be saved.\n\n'
              'The test timer will continue running '
              'even after you exit. You can resume '
              'the test from the Custom Test page.',
              style: TextStyle(color: _muted, fontSize: 14, height: 1.5),
            ),
            actions: [
              TextButton(
                onPressed: () {
                  Navigator.pop(dialogContext, false);
                },
                child: const Text(
                  'Continue Test',
                  style: TextStyle(
                    color: _primary,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              FilledButton(
                style: FilledButton.styleFrom(
                  backgroundColor: _primary,
                  foregroundColor: Colors.white,
                ),
                onPressed: () {
                  Navigator.pop(dialogContext, true);
                },
                child: const Text('Exit'),
              ),
            ],
          );
        },
      );
    } finally {
      _exitDialogOpen = false;
    }

    if (!mounted || confirmed != true) return;

    if (_session.isWriting) return;

    Navigator.of(context).pop();
  }

  // ==========================================================
  // QUESTIONS SCREEN
  // ==========================================================

  Widget _buildQuestionsScreen() {
    return CustomTestQuestionsScreen(
      session: _session,
      onExit: _exitTest,
      onQuestionSelected: _onQuestionSelected,
    );
  }

  // ==========================================================
  // DOING SCREEN
  // ==========================================================

  Widget _buildDoingScreen() {
    if (!_loadedTabs.contains(1)) {
      return const SizedBox.shrink();
    }

    return CustomTestSolvingScreen(
      session: _session,
      initialQuestionId: _selectedQuestionId,
      selectionVersion: _selectionVersion,
    );
  }

  // ==========================================================
  // RESULT SCREEN
  // ==========================================================

  Widget _buildResultScreen() {
    if (!_loadedTabs.contains(2)) {
      return const SizedBox.shrink();
    }
    return TickerMode(
      enabled: _currentIndex == 2,
      child: CustomTestResultScreen(
        session: _session,
        onExit: _exitTest,
        onBackToQuestions: () => _onNavigationItemSelected(0),
      ),
    );
  }

  // ==========================================================
  // BOTTOM NAVIGATION BAR
  // ==========================================================

  Widget _buildBottomNavigationBar() {
    return Container(
      decoration: const BoxDecoration(
        color: Colors.white,
        border: Border(top: BorderSide(color: _border)),
      ),
      child: NavigationBarTheme(
        data: NavigationBarThemeData(
          height: 72,
          backgroundColor: Colors.white,
          indicatorColor: _indicator,
          elevation: 0,
          surfaceTintColor: Colors.transparent,
          labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
          iconTheme: WidgetStateProperty.resolveWith<IconThemeData>((states) {
            final selected = states.contains(WidgetState.selected);

            return IconThemeData(color: selected ? _primary : _muted, size: 24);
          }),
          labelTextStyle: WidgetStateProperty.resolveWith<TextStyle>((states) {
            final selected = states.contains(WidgetState.selected);

            return TextStyle(
              color: selected ? _primary : _muted,
              fontSize: 12,
              fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
            );
          }),
        ),
        child: NavigationBar(
          selectedIndex: _currentIndex,
          onDestinationSelected: _onNavigationItemSelected,
          destinations: const [
            NavigationDestination(
              icon: Icon(Icons.format_list_bulleted_rounded),
              selectedIcon: Icon(Icons.format_list_bulleted_rounded),
              label: 'Questions',
            ),
            NavigationDestination(
              icon: Icon(Icons.edit_note_rounded),
              selectedIcon: Icon(Icons.edit_note_rounded),
              label: 'Doing',
            ),
            NavigationDestination(
              icon: Icon(Icons.bar_chart_outlined),
              selectedIcon: Icon(Icons.bar_chart_rounded),
              label: 'Result',
            ),
          ],
        ),
      ),
    );
  }

  // ==========================================================
  // MAIN BUILD
  // ==========================================================

  @override
  Widget build(BuildContext context) {
    return PopScope<Object?>(
      canPop: false,
      onPopInvokedWithResult: (didPop, result) {
        if (didPop) return;

        _exitTest();
      },
      child: Scaffold(
        backgroundColor: _background,
        body: IndexedStack(
          index: _currentIndex,
          children: [
            _buildQuestionsScreen(),
            _buildDoingScreen(),
            _buildResultScreen(),
          ],
        ),
        bottomNavigationBar: _buildBottomNavigationBar(),
      ),
    );
  }

  // ==========================================================
  // DISPOSE
  // ==========================================================

  @override
  void dispose() {
    _session.removeListener(_onSessionChanged);

    _session.dispose();

    super.dispose();
  }
}
