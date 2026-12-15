import 'package:flutter/material.dart';

import '../Contest/Contest_Home_Screen.dart';
import '../Custom_test/custom_test_home_screen.dart';
import '../Daily_question/daily_question_solving_screen.dart';
import 'home_screen.dart';

class Dashboard extends StatefulWidget {
  const Dashboard({super.key});

  @override
  State<Dashboard> createState() => _DashboardState();
}

class _DashboardState extends State<Dashboard> {
  int _currentIndex = 0;

  void _onNavigationItemSelected(int index) {
    setState(() {
      _currentIndex = index;
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFF7F8FC),

      body: IndexedStack(
        index: _currentIndex,
        children: [
          const HomeScreen(),

          const ContestHomeScreen(),

          CustomTestHomeScreen(
            isActive: _currentIndex == 2,
          ),

          const DailyQuestionSolvingScreen(),
        ],
      ),

      bottomNavigationBar: _buildBottomNavigationBar(),
    );
  }

  // ============================================================
  // BOTTOM NAVIGATION
  // ============================================================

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

        child: NavigationBar(
          height: 72,

          backgroundColor: Colors.white,

          elevation: 0,

          selectedIndex: _currentIndex,

          onDestinationSelected: _onNavigationItemSelected,

          indicatorColor: const Color(0xFFEDEBFF),

          labelBehavior:
              NavigationDestinationLabelBehavior.alwaysShow,

          destinations: const [

            // HOME
            NavigationDestination(
              icon: Icon(
                Icons.home_outlined,
                color: Color(0xFF777A87),
              ),
              selectedIcon: Icon(
                Icons.home_rounded,
                color: Color(0xFF4F46E5),
              ),
              label: 'Home',
            ),

            // CONTEST
            NavigationDestination(
              icon: Icon(
                Icons.emoji_events_outlined,
                color: Color(0xFF777A87),
              ),
              selectedIcon: Icon(
                Icons.emoji_events_rounded,
                color: Color(0xFF4F46E5),
              ),
              label: 'Contest',
            ),

            // CUSTOM TEST
            NavigationDestination(
              icon: Icon(
                Icons.edit_note_outlined,
                color: Color(0xFF777A87),
              ),
              selectedIcon: Icon(
                Icons.edit_note_rounded,
                color: Color(0xFF4F46E5),
              ),
              label: 'Custom Test',
            ),

            // DAILY QUESTIONS
            NavigationDestination(
              icon: Icon(
                Icons.today_outlined,
                color: Color(0xFF777A87),
              ),
              selectedIcon: Icon(
                Icons.today_rounded,
                color: Color(0xFF4F46E5),
              ),
              label: 'Daily',
            ),
          ],
        ),
      ),
    );
  }
}