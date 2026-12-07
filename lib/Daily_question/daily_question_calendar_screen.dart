
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import '../services/daily_question_cache_service.dart';

class DailyQuestionCalendarScreen extends StatefulWidget {
  final DateTime? initialDate;

  const DailyQuestionCalendarScreen({
    super.key,
    this.initialDate,
  });

  @override
  State<DailyQuestionCalendarScreen> createState() =>
      _DailyQuestionCalendarScreenState();
}

class _DailyQuestionCalendarScreenState
    extends State<DailyQuestionCalendarScreen> {
  // ============================================================
  // COLORS
  // ============================================================

  static const Color primary = Color(0xFF4F46E5);
  static const Color background = Color(0xFFF7F8FC);
  static const Color darkText = Color(0xFF171923);
  static const Color muted = Color(0xFF777A87);

  // Active streak - GOLDEN
  static const Color goldenBackground = Color(0xFFFEF3C7);
  static const Color goldenText = Color(0xFFB45309);

  // Previous broken streak - GREEN
  static const Color greenBackground = Color(0xFFDCFCE7);
  static const Color greenText = Color(0xFF15803D);

  // Retrospectively solved - LIGHT BLUE
  static const Color blueBackground = Color(0xFFBAE6FD);
  static const Color blueText = Color(0xFF0369A1);

  // Available but unsolved
  static const Color availableBackground = Color(0xFFEDEBFF);

  // Unavailable
  static const Color unavailableBackground = Color(0xFFF0F1F5);

  // ============================================================
  // MONTH SETTINGS
  // ============================================================

  static final DateTime minimumMonth = DateTime(2026, 11);

  late DateTime currentMonth;
  late Future<Set<String>> _availableDatesFuture;
  Stream<QuerySnapshot<Map<String, dynamic>>>? _solvedStream;
  final _cache = DailyQuestionCacheService.instance;

  static const List<String> months = [
    'January',
    'February',
    'March',
    'April',
    'May',
    'June',
    'July',
    'August',
    'September',
    'October',
    'November',
    'December',
  ];

  User? get currentUser => FirebaseAuth.instance.currentUser;

  DateTime get today => DailyQuestionCacheService.today;

  // ============================================================
  // DATE HELPERS
  // ============================================================

  DateTime _dateOnly(DateTime date) {
    return DateTime(date.year, date.month, date.day);
  }

  String _dateId(DateTime date) {
    return '${date.year.toString().padLeft(4, '0')}-'
        '${date.month.toString().padLeft(2, '0')}-'
        '${date.day.toString().padLeft(2, '0')}';
  }

  DateTime? _parseDate(String value) {
    final date = DateTime.tryParse(value);
    if (date == null) return null;
    return _dateOnly(date);
  }

  bool _isSameDate(DateTime first, DateTime second) {
    return first.year == second.year &&
        first.month == second.month &&
        first.day == second.day;
  }

  bool _isAfter(DateTime first, DateTime second) {
    return _dateOnly(first).isAfter(_dateOnly(second));
  }

  bool _isAtOrAfterMinimum(DateTime date) {
    return !DateTime(date.year, date.month)
        .isBefore(minimumMonth);
  }

  @override
  void initState() {
    super.initState();
    _loadCalendar();
  }

  void _loadCalendar() {
    final now = today;
    currentMonth = DateTime(now.year, now.month);
    _availableDatesFuture = _cache.getAvailableDates();
    final user = currentUser;
    _solvedStream = user == null ? null : FirebaseFirestore.instance
        .collection('users')
        .doc(user.uid)
        .collection('DailyQuestionSolved')
        .where(FieldPath.documentId,
            isGreaterThanOrEqualTo: _dateId(currentMonth))
        .where(FieldPath.documentId,
            isLessThanOrEqualTo: _dateId(now))
        .snapshots();
  }

  // ============================================================
  // OPEN QUESTION
  // ============================================================

  void _selectDate(DateTime date, Set<String> availableDates) {
    final selected = _dateOnly(date);

    // No questions for this date.
    if (!availableDates.contains(_dateId(selected))) return;

    // Never open a future question.
    if (!DailyQuestionCacheService.isAllowedDate(selected)) return;

    // Never go before November 2026.
    if (!_isAtOrAfterMinimum(selected)) return;

    Navigator.pop(context, selected);
  }

  // ============================================================
  // SOLVED QUESTION STATUS
  // ============================================================

  /// Uses the status saved on each DailyQuestionSolved document.
  /// current_streak = gold, broken_streak = green,
  /// previous_question_solved = light blue.
  Map<String, String> _getSolvedStatuses(
    List<QueryDocumentSnapshot<Map<String, dynamic>>> documents,
  ) {
    final result = <String, String>{};

    for (final document in documents) {
      final data = document.data();
      final date = _parseDate((data['date'] ?? document.id).toString());
      if (date == null) continue;

      final status = (data['status'] ?? '').toString().trim();
      if (status.isEmpty) continue;

      result[_dateId(date)] = status;
    }

    return result;
  }

  void _showColorLegend() {
    showDialog<void>(
      context: context,
      builder: (dialogContext) {
        return AlertDialog(
          backgroundColor: Colors.white,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(20),
          ),
          title: const Row(
            children: [
              Icon(Icons.palette_outlined, color: primary),
              SizedBox(width: 10),
              Text(
                'Calendar Colors',
                style: TextStyle(
                  color: darkText,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ],
          ),
          content: Wrap(
            spacing: 18,
            runSpacing: 16,
            children: [
              _legendItem(goldenBackground, goldenText, 'Active streak'),
              _legendItem(greenBackground, greenText, 'Broken streak'),
              _legendItem(blueBackground, blueText, 'Past solved'),
              _legendItem(availableBackground, primary, 'Available'),
              _legendItem(
                unavailableBackground,
                muted,
                'Unavailable',
                icon: Icons.lock_rounded,
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('Close'),
            ),
          ],
        );
      },
    );
  }

  // ============================================================
  // BUILD
  // ============================================================

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: background,

      appBar: AppBar(
        backgroundColor: Colors.white,
        elevation: 0,
        surfaceTintColor: Colors.white,
        automaticallyImplyLeading: false,
        toolbarHeight: 68,
        titleSpacing: 16,
        title: Row(
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(9),
              child: Image.asset(
                'assets/app_icon.png',
                width: 42,
                height: 42,
                fit: BoxFit.cover,
              ),
            ),
            const SizedBox(width: 11),
            const Expanded(
              child: Text(
                'ForwardAPT Daily Questions',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: darkText,
                  fontWeight: FontWeight.w800,
                  fontSize: 17,
                ),
              ),
            ),
          ],
        ),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 12),
            child: IconButton.filledTonal(
              tooltip: "Today's question",
              onPressed: () => Navigator.pop(context, _dateOnly(today)),
              style: IconButton.styleFrom(
                backgroundColor: const Color(0xFFEDEBFF),
                foregroundColor: primary,
              ),
              icon: const Icon(Icons.exit_to_app_rounded),
            ),
          ),
        ],
        bottom: const PreferredSize(
          preferredSize: Size.fromHeight(1),
          child: Divider(height: 1, color: Color(0xFFE7E8EE)),
        ),
      ),

      body: FutureBuilder<Set<String>>(
        future: _availableDatesFuture,
        builder: (context, questionSnapshot) {
          if (questionSnapshot.connectionState == ConnectionState.waiting) {
            return const Center(child: CircularProgressIndicator(color: primary));
          }
          if (questionSnapshot.hasError) {
            return _errorMessage('Unable to load questions.');
          }
          final availableDates = (questionSnapshot.data ?? <String>{})
              .where((id) {
                final date = _parseDate(id);
                return date != null && _isAtOrAfterMinimum(date) &&
                    DailyQuestionCacheService.isAllowedDate(date);
              }).toSet();
          if (_solvedStream == null) {
            return _buildCalendar(availableDates: availableDates, solvedStatuses: {});
          }
          return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
            stream: _solvedStream,
            builder: (context, solvedSnapshot) {
              if (solvedSnapshot.hasError) {
                return _errorMessage('Unable to load solved questions.');
              }
              if (solvedSnapshot.connectionState == ConnectionState.waiting &&
                  !solvedSnapshot.hasData) {
                return const Center(child: CircularProgressIndicator(color: primary));
              }
              return _buildCalendar(
                availableDates: availableDates,
                solvedStatuses: _getSolvedStatuses(solvedSnapshot.data?.docs ?? []),
              );
            },
          );
        },
      ),
    );
  }

  // ============================================================
  // CALENDAR CONTENT
  // ============================================================

  Widget _buildCalendar({
    required Set<String> availableDates,
    required Map<String, String> solvedStatuses,
  }) {
    final firstDay = DateTime(currentMonth.year, currentMonth.month, 1);
    final totalDays = DateTime(currentMonth.year, currentMonth.month + 1, 0).day;
    final startingOffset = firstDay.weekday - 1;
    final totalCells = ((startingOffset + totalDays + 6) ~/ 7) * 7;

    final monthPrefix =
        '${currentMonth.year.toString().padLeft(4, '0')}-'
        '${currentMonth.month.toString().padLeft(2, '0')}-';
    final monthStatuses = Map<String, String>.fromEntries(
      solvedStatuses.entries.where((entry) => entry.key.startsWith(monthPrefix)),
    );
    final solvedCount = monthStatuses.keys.where(availableDates.contains).length;

    return LayoutBuilder(
      builder: (context, constraints) {
        return SingleChildScrollView(
          physics: const BouncingScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 18),
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: constraints.maxHeight - 34),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // Month and year on one row, with the color-help icon.
                Container(
                  padding: const EdgeInsets.symmetric(
                    vertical: 10,
                    horizontal: 14,
                  ),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(18),
                    border: Border.all(color: const Color(0xFFE5E6EB)),
                  ),
                  child: Row(
                    children: [
                      const Spacer(),
                      Text(
                        '${months[currentMonth.month - 1]} ${currentMonth.year}',
                        style: const TextStyle(
                          color: darkText,
                          fontSize: 21,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      const Spacer(),
                      IconButton(
                        tooltip: 'Explain calendar colors',
                        onPressed: _showColorLegend,
                        icon: const Icon(
                          Icons.info_outline_rounded,
                          color: primary,
                          size: 25,
                        ),
                      ),
                    ],
                  ),
                ),

                const SizedBox(height: 15),

                // Solved progress.
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    const Icon(Icons.check_circle_rounded,
                        color: Color(0xFF15803D), size: 18),
                    const SizedBox(width: 7),
                    Text(
                      'Solved ($solvedCount/${availableDates.length})',
                      style: const TextStyle(
                        color: darkText,
                        fontSize: 16,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ],
                ),

                const SizedBox(height: 16),

                // Calendar grid.
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(color: const Color(0xFFE5E6EB)),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withValues(alpha: 0.025),
                        blurRadius: 12,
                        offset: const Offset(0, 4),
                      ),
                    ],
                  ),
                  child: Column(
                    children: [
                      Row(
                        children: [
                          for (final day in const [
                            'MON', 'TUE', 'WED', 'THU', 'FRI', 'SAT', 'SUN'
                          ])
                            Expanded(
                              child: Center(
                                child: Text(
                                  day,
                                  style: const TextStyle(
                                    color: muted,
                                    fontSize: 10,
                                    fontWeight: FontWeight.w800,
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                      const SizedBox(height: 13),
                      GridView.builder(
                        shrinkWrap: true,
                        physics: const NeverScrollableScrollPhysics(),
                        itemCount: totalCells,
                        gridDelegate:
                            const SliverGridDelegateWithFixedCrossAxisCount(
                          crossAxisCount: 7,
                          mainAxisSpacing: 8,
                          crossAxisSpacing: 5,
                          childAspectRatio: 0.85,
                        ),
                        itemBuilder: (context, index) {
                          final day = index - startingOffset + 1;
                          if (day < 1 || day > totalDays) {
                            return const SizedBox.shrink();
                          }

                          final date = DateTime(
                            currentMonth.year, currentMonth.month, day);
                          final id = _dateId(date);
                          final isAvailable = availableDates.contains(id);
                          final isFuture = _isAfter(date, today);
                          final isBeforeStart = !_isAtOrAfterMinimum(date);
                          final solvedStatus = solvedStatuses[id];
                          final isSolved = solvedStatus != null;
                          final isActiveStreak =
                              solvedStatus == 'current_streak';
                          final isBrokenStreak =
                              solvedStatus == 'broken_streak';
                          final isRetrospective =
                              solvedStatus == 'previous_question_solved';
                          final isToday = _isSameDate(date, today);
                          final isLocked =
                              !isAvailable || isFuture || isBeforeStart ||
                               !DailyQuestionCacheService.isCurrentMonth(date);

                          return _dayCell(
                            day: day,
                            isAvailable: isAvailable,
                            isLocked: isLocked,
                            isSolved: isSolved,
                            isActiveStreak: isActiveStreak,
                            isBrokenStreak: isBrokenStreak,
                            isRetrospective: isRetrospective,
                            isToday: isToday,
                            onTap: isLocked
                                ? null
                                : () => _selectDate(date, availableDates),
                          );
                        },
                      ),
                    ],
                  ),
                ),

                const SizedBox(height: 15),

              ],
            ),
          ),
        );
      },
    );
  }

  Widget _legendItem(
    Color bg,
    Color fg,
    String label, {
    IconData? icon,
  }) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 13,
          height: 13,

          decoration: BoxDecoration(
            color: bg,
            borderRadius: BorderRadius.circular(4),
            border: Border.all(
              color: fg.withValues(alpha: 0.5),
            ),
          ),

          child: icon == null
              ? null
              : Icon(
                  icon,
                  size: 9,
                  color: fg,
                ),
        ),

        const SizedBox(width: 5),

        Text(
          label,
          style: const TextStyle(
            color: muted,
            fontSize: 10,
            fontWeight: FontWeight.w600,
          ),
        ),
      ],
    );
  }

  // ============================================================
  // DATE CELL
  // ============================================================

  Widget _dayCell({
    required int day,
    required bool isAvailable,
    required bool isLocked,
    required bool isSolved,
    required bool isActiveStreak,
    required bool isBrokenStreak,
    required bool isRetrospective,
    required bool isToday,
    required VoidCallback? onTap,
  }) {
    Color cellColor;
    Color textColor;

    if (isLocked) {
      cellColor = unavailableBackground;
      textColor = muted;
    } else if (isActiveStreak) {
      cellColor = goldenBackground;
      textColor = goldenText;
    } else if (isBrokenStreak) {
      cellColor = greenBackground;
      textColor = greenText;
    } else if (isRetrospective) {
      cellColor = blueBackground;
      textColor = blueText;
    } else {
      cellColor = availableBackground;
      textColor = primary;
    }

    return Material(
      color: cellColor,
      borderRadius: BorderRadius.circular(11),

      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(11),

        child: Container(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(11),

            border: isToday && !isLocked
                ? Border.all(
                    color: const Color(0xFFF97316),
                    width: 2,
                  )
                : null,
          ),

          child: Stack(
            alignment: Alignment.center,
            children: [
              // UNAVAILABLE = LOCK
              if (isLocked)
                Icon(
                  Icons.lock_rounded,
                  color: Colors.grey.shade400,
                  size: 17,
                )
              else
                Text(
                  '$day',
                  style: TextStyle(
                    color: textColor,
                    fontSize: 15,
                    fontWeight: FontWeight.w800,
                  ),
                ),

              // SOLVED CHECKMARK
              if (isSolved && !isLocked)
                Positioned(
                  top: 3,
                  right: 3,
                  child: Icon(
                    Icons.check_circle_rounded,
                    color: textColor,
                    size: 10,
                  ),
                ),

              // TODAY LABEL
              if (isToday && !isLocked)
                const Positioned(
                  bottom: 3,
                  child: Text(
                    'TODAY',
                    style: TextStyle(
                      color: Color(0xFFF97316),
                      fontSize: 6,
                      fontWeight: FontWeight.w900,
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  // ============================================================
  // ERROR MESSAGE
  // ============================================================

  Widget _errorMessage(String message) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(25),

        child: Column(
          mainAxisSize: MainAxisSize.min,

          children: [
            const Icon(
              Icons.cloud_off_rounded,
              size: 45,
              color: muted,
            ),

            const SizedBox(height: 14),

            Text(
              message,
              textAlign: TextAlign.center,
              style: const TextStyle(
                color: darkText,
                fontSize: 16,
                fontWeight: FontWeight.w700,
              ),
            ),

            const SizedBox(height: 12),

            ElevatedButton.icon(
              onPressed: () => setState(_loadCalendar),
              icon: const Icon(Icons.refresh_rounded),
              label: const Text('Retry'),
            ),
          ],
        ),
      ),
    );
  }
}
