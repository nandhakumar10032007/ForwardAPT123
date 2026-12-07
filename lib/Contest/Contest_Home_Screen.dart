import 'dart:async';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';

import 'Contest_Dashboard.dart';
import '../services/contest_cache_service.dart';

class ContestHomeScreen extends StatefulWidget {
  const ContestHomeScreen({super.key});

  @override
  State<ContestHomeScreen> createState() => _ContestHomeScreenState();
}

class _ContestHomeScreenState extends State<ContestHomeScreen> {
  static const Color _primary = Color(0xFF4F46E5);
  static const Color _background = Color(0xFFF7F8FC);
  static const Color _text = Color(0xFF171923);
  static const Color _muted = Color(0xFF777A87);
  static const Color _border = Color(0xFFE7E8EE);

  final FirebaseFirestore _firestore = FirebaseFirestore.instance;
  Timer? _timer;
  DateTime _now = DateTime.now();
  bool _isRegistering = false;
  bool _isEnteringContest = false;

  User? get _user => FirebaseAuth.instance.currentUser;

  final _cache = ContestCacheService.instance;
  final _clock = ValueNotifier<DateTime>(DateTime.now());
  late Stream<QuerySnapshot<Map<String, dynamic>>> _upcomingStream;
  late Future<List<_ContestRow>> _historyFuture;
  Stream<QuerySnapshot<Map<String, dynamic>>>? _scoreStream;
  String? _scoreKey;
  String? _registrationKey;
  Stream<DocumentSnapshot<Map<String, dynamic>>>? _registrationListener;
  DateTime? _startBoundary;
  DateTime? _endBoundary;
  String _day = '';

  String _istDay(DateTime date) => date.toUtc()
      .add(const Duration(hours: 5, minutes: 30))
      .toIso8601String().substring(0, 10);

  void _loadUpcoming() {
    _upcomingStream = _firestore.collection('Contest_Questions')
        .where('End_Time', isGreaterThan: Timestamp.fromDate(_now))
        .snapshots();
  }

  void _loadHistory({bool force = false}) {
    _historyFuture = _cache.getPreviousContests(forceRefresh: force)
        .then((rows) => rows.map((row) => _ContestRow(
          row['id'] as String, Map<String, dynamic>.from(row['data'] as Map),
        )).toList());
  }

  @override
  void initState() {
    super.initState();
    _day = _istDay(_now);
    _loadUpcoming();
    _loadHistory();
    _timer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) return;
      final now = DateTime.now();
      final ended = _endBoundary != null && !now.isBefore(_endBoundary!);
      final started = _startBoundary != null && !now.isBefore(_startBoundary!);
      final newDay = _istDay(now) != _day;
      _now = now;
      _clock.value = now;
      if (ended || started || newDay) {
        setState(() {
          if (started) _startBoundary = null;
          if (ended) {
            _endBoundary = null;
            _loadUpcoming();
          }
          if (ended || newDay) _loadHistory(force: ended);
          _day = _istDay(now);
        });
      }
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    _clock.dispose();
    super.dispose();
  }

  DateTime? _dateValue(dynamic value) => ContestCacheService.dateValue(value);

  String _stringValue(dynamic value, {String fallback = ''}) =>
      value == null ? fallback : value.toString();

  int _intValue(dynamic value, {int fallback = 0}) {
    if (value is num) return value.toInt();
    return int.tryParse(value?.toString() ?? '') ?? fallback;
  }

  String _formatDate(DateTime date) {
    const weekdays = [
      'Monday', 'Tuesday', 'Wednesday', 'Thursday',
      'Friday', 'Saturday', 'Sunday'
    ];
    const months = [
      'January', 'February', 'March', 'April', 'May', 'June',
      'July', 'August', 'September', 'October', 'November', 'December'
    ];
    return '${weekdays[date.weekday - 1]}, ${date.day} '
        '${months[date.month - 1]} ${date.year}';
  }

  String _formatTime(DateTime date) {
    final hour = date.hour % 12 == 0 ? 12 : date.hour % 12;
    final minute = date.minute.toString().padLeft(2, '0');
    return '$hour:$minute ${date.hour >= 12 ? 'PM' : 'AM'}';
  }

  String _formatDuration(Duration duration) {
    if (duration.isNegative) duration = Duration.zero;
    return '${duration.inHours.toString().padLeft(2, '0')} : '
        '${duration.inMinutes.remainder(60).toString().padLeft(2, '0')} : '
        '${duration.inSeconds.remainder(60).toString().padLeft(2, '0')}';
  }

  List<String> _topics(dynamic value) {
    if (value is Iterable) {
      return value.map((e) => e.toString().trim())
          .where((e) => e.isNotEmpty).toList();
    }
    if (value is String && value.trim().isNotEmpty) {
      return value.split(',').map((e) => e.trim())
          .where((e) => e.isNotEmpty).toList();
    }
    return [];
  }

  _ContestRow? _nextContest(QuerySnapshot<Map<String, dynamic>> snapshot) {
    final rows = snapshot.docs.map((doc) => _ContestRow(doc.id, doc.data()))
        .where((row) {
          final end = _dateValue(row.data()['End_Time']);
          return end != null && _now.isBefore(end);
        }).toList();
    rows.sort((a, b) => (_dateValue(a.data()['Start_Time']) ?? DateTime.fromMillisecondsSinceEpoch(0))
        .compareTo(_dateValue(b.data()['Start_Time']) ?? DateTime.fromMillisecondsSinceEpoch(0)));
    final next = rows.isEmpty ? null : rows.first;
    final start = _dateValue(next?.data()['Start_Time']);
    _startBoundary = start != null && _now.isBefore(start) ? start : null;
    _endBoundary = _dateValue(next?.data()['End_Time']);
    return next;
  }

  Stream<DocumentSnapshot<Map<String, dynamic>>>? _registrationStream(String contestId) {
    final uid = _user?.uid;
    if (uid == null) return null;
    final key = '$uid/$contestId';
    if (_registrationKey != key) {
      _registrationKey = key;
      _registrationListener = _firestore.collection('Contest_Questions').doc(contestId)
          .collection('Registered').doc(uid).snapshots();
    }
    return _registrationListener;
  }

  Stream<QuerySnapshot<Map<String, dynamic>>>? _resultsStream(List<_ContestRow> rows) {
    final uid = _user?.uid;
    if (uid == null || rows.isEmpty) return null;
    final ids = rows.map((row) => row.id).toList()..sort();
    final key = '$uid/${ids.join(',')}';
    if (_scoreKey != key) {
      _scoreKey = key;
      _scoreStream = _firestore.collection('users').doc(uid)
          .collection('Contest_Result').where(FieldPath.documentId, whereIn: ids).snapshots();
    }
    return _scoreStream;
  }

  String _scoreFor(String contestId, Map<String, dynamic>? result) {
    if (result == null) return '—';
    final raw = result['Score'] ?? result['score'] ??
        result['Final_Score'] ?? result['finalScore'] ??
        result['Total_Score'] ?? result['totalScore'];
    if (raw == null) return '—';
    final score = raw is num ? raw.toDouble() : double.tryParse('$raw');
    if (score == null) return '—';
    return score == score.roundToDouble()
        ? score.toStringAsFixed(0)
        : score.toStringAsFixed(1);
  }


Future<bool> _register(
  String contestId, {
  bool showAlreadyRegisteredMessage = true,
}) async {
  final user = FirebaseAuth.instance.currentUser;

  if (user == null) {
    _message('Please sign in to register.', error: true);
    return false;
  }

  if (_isRegistering) return false;
  setState(() => _isRegistering = true);

  try {
    final contestRef =
        _firestore.collection('Contest_Questions').doc(contestId);
    final registrationRef =
        contestRef.collection('Registered').doc(user.uid);
    final profileRef = _firestore.collection('users').doc(user.uid);
    final resultCollection = registrationRef.collection('Result');
    final summaryRef = resultCollection.doc('Summary');
    final studentSummaryRef =
        profileRef.collection('Contest_Result').doc(contestId);

    // Read the actual uploaded question document IDs for this contest.
    // This supports IDs such as E06-E10, M06-M10 and H04-H06.
    final questionsSnapshot =
        await contestRef.collection('Questions').get();

    if (questionsSnapshot.docs.isEmpty) {
      throw StateError('No questions found for this contest.');
    }

    final questionIds = questionsSnapshot.docs.map((doc) => doc.id).toList()
      ..sort();

    final questionRefs = <String, DocumentReference<Map<String, dynamic>>>{
      for (final questionId in questionIds)
        questionId: resultCollection.doc(questionId),
    };

    final wasRegistered = await _firestore.runTransaction<bool>(
      (transaction) async {
        // Complete every transaction read before performing any writes.
        final contestSnapshot = await transaction.get(contestRef);
        final registrationSnapshot =
            await transaction.get(registrationRef);
        final profileSnapshot = await transaction.get(profileRef);
        final summarySnapshot = await transaction.get(summaryRef);
        final studentSummarySnapshot =
            await transaction.get(studentSummaryRef);

        final progressSnapshots =
            <String, DocumentSnapshot<Map<String, dynamic>>>{};

        for (final entry in questionRefs.entries) {
          progressSnapshots[entry.key] =
              await transaction.get(entry.value);
        }

        if (!contestSnapshot.exists) {
          throw StateError('This contest is no longer available.');
        }

        final contestData = contestSnapshot.data()!;
        final end = _dateValue(contestData['End_Time']);
        if (end == null || !DateTime.now().isBefore(end)) {
          throw StateError('Registration for this contest has closed.');
        }

        final alreadyRegistered = registrationSnapshot.exists;
        final profileData = profileSnapshot.data() ?? <String, dynamic>{};

        final userName =
            profileData['userName'] ??
            profileData['username'] ??
            profileData['Username'] ??
            profileData['name'] ??
            profileData['Name'] ??
            profileData['fullName'] ??
            profileData['Full_Name'] ??
            user.displayName ??
            user.email?.split('@').first ??
            'Student';

        // Create the registration only for a new registrant.
        if (!alreadyRegistered) {
          transaction.set(registrationRef, {
            'User_ID': user.uid,
            'User_Name': userName.toString(),
            'Registered_At': FieldValue.serverTimestamp(),
          });

          // Award +5 AQ only once, on the first successful registration.
          final currentAQ = (profileData['AQ'] as num?)?.toInt() ?? 0;
          transaction.set(
            profileRef,
            {'AQ': currentAQ + 5},
            SetOptions(merge: true),
          );
        }

        // Create missing result documents for every actual contest question.
        // Existing progress is preserved and never reset.
        for (final questionId in questionIds) {
          if (!(progressSnapshots[questionId]?.exists ?? false)) {
            final difficulty = questionId.startsWith('E')
                ? 'Easy'
                : questionId.startsWith('M')
                    ? 'Medium'
                    : questionId.startsWith('H')
                        ? 'Hard'
                        : 'Unknown';

            if (difficulty == 'Unknown') {
              throw StateError(
                'Unsupported contest question ID: $questionId',
              );
            }

            transaction.set(questionRefs[questionId]!, {
              'Question_ID': questionId,
              'Difficulty': difficulty,
              'Penalty_Count': 0,
              'Status': 'Unsolved',
            });
          }
        }

        if (!summarySnapshot.exists) {
          transaction.set(summaryRef, {
            'Bonus_Point': 0,
            'Easy_Total_Mark': 0.0,
            'Medium_Total_Mark': 0.0,
            'Hard_Total_Mark': 0.0,
            'Easy_Total_Penalty_Mark': 0.0,
            'Medium_Total_Penalty_Mark': 0.0,
            'Hard_Total_Penalty_Mark': 0.0,
            'Final_Score': 0.0,
            'Last_Submission_Time': null,
            'Solved_Questions': <String>[],
          });
        }

        if (!studentSummarySnapshot.exists) {
          transaction.set(studentSummaryRef, {
            'Contest_ID': contestId,
            'Solved_Questions': <String>[],
            'Final_Score': 0.0,
          });
        }

        // Return true only when this was a brand-new registration.
        // Existing registrations are still repaired with any missing result docs.
        transaction.set(registrationRef, {'Result_Initialized': true}, SetOptions(merge: true));
        return !alreadyRegistered;
      },
    );

    if (mounted) {
      if (wasRegistered) {
        _message('Registration successful for Contest $contestId.');
      } else if (showAlreadyRegisteredMessage) {
        _message(
          'You are already registered. Contest result records have been checked.',
        );
      }
    }
    return true;
  } catch (e) {
    if (mounted) {
      _message('Registration failed: ${e.toString()}', error: true);
    }
    return false;
  } finally {
    if (mounted) setState(() => _isRegistering = false);
  }
}

Future<void> _enterContest(String contestId) async {
    if (_isEnteringContest) return;

    setState(() => _isEnteringContest = true);
    try {
      final uid = _user?.uid;
      if (uid == null) return;
      final contestRef = _firestore.collection('Contest_Questions').doc(contestId);
      final docs = await Future.wait([
        contestRef.get(const GetOptions(source: Source.server)),
        contestRef.collection('Registered').doc(uid).get(const GetOptions(source: Source.server)),
      ]);
      final start = _dateValue(docs[0].data()?['Start_Time']);
      final end = _dateValue(docs[0].data()?['End_Time']);
      final now = DateTime.now();
      if (!docs[0].exists || start == null || end == null || now.isBefore(start) || !now.isBefore(end)) {
        _message('Contest is not live.', error: true);
        return;
      }
      if (!docs[1].exists) {
        _message('Please register first.', error: true);
        return;
      }
      if (!mounted || _user?.uid != uid) return;
      if (docs[1].data()?['Result_Initialized'] != true) {
        final ready = await _register(contestId, showAlreadyRegisteredMessage: false);
        if (!ready || !mounted) return;
      }
      if (!mounted || _user?.uid != uid || !DateTime.now().isBefore(end)) return;

      await Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => ContestDashboard(contestId: contestId),
        ),
      );
    } catch (e) {
      _message('Unable to enter contest: $e', error: true);
    } finally {
      if (mounted) {
        setState(() => _isEnteringContest = false);
      }
    }
  }

  // Previous contests open in read-only practice mode.
  // The dashboard will accept this flag in the next integration step.
  void _enterPreviousContest(String contestId) {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => ContestDashboard(
          contestId: contestId,
          isPracticeMode: true,
        ),
      ),
    );
  }

  void _message(String message, {bool error = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(
        content: Text(message),
        backgroundColor: error ? Colors.red.shade700 : const Color(0xFF15803D),
        behavior: SnackBarBehavior.floating,
      ));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: _background,
      appBar: AppBar(
        backgroundColor: Colors.white,
        surfaceTintColor: Colors.white,
        elevation: 0,
        automaticallyImplyLeading: false,
        title: Row(
  children: [
   Image.asset(
     'assets/app_icon.png',
      width: 38,
      height: 38,
      fit: BoxFit.cover,
    ),

    const SizedBox(width: 10),

    const Text(
      'ForwardAPT Contest',
      style: TextStyle(
        color: _text,
        fontSize: 21,
        fontWeight: FontWeight.w800,
      ),
    ),
  ],
),
        actions: [
          IconButton(
            onPressed: () {},
            icon: const Icon(Icons.notifications_none_rounded, color: _text),
          ),
        ],
        bottom: const PreferredSize(
          preferredSize: Size.fromHeight(1),
          child: Divider(height: 1, color: _border),
        ),
      ),
      body: SafeArea(
        top: false,
        child: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
          stream: _upcomingStream,
          builder: (context, contestSnapshot) {
            if (contestSnapshot.hasError) {
              return _messageState('Unable to load contests. ${contestSnapshot.error}', Icons.cloud_off_outlined);
            }
            if (!contestSnapshot.hasData) return const Center(child: CircularProgressIndicator());
            final next = _nextContest(contestSnapshot.data!);
            return FutureBuilder<List<_ContestRow>>(
              future: _historyFuture,
              builder: (context, history) {
                final previous = history.data ?? <_ContestRow>[];
                return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
                  key: ValueKey('${_user?.uid}/${previous.map((e) => e.id).join(',')}'),
                  stream: _resultsStream(previous),
                  builder: (context, resultSnapshot) {
                    final results = <String, Map<String, dynamic>>{
                      for (final doc in resultSnapshot.data?.docs ?? []) doc.id: doc.data(),
                    };
                    return SingleChildScrollView(
                      physics: const BouncingScrollPhysics(),
                      padding: const EdgeInsets.fromLTRB(18, 20, 18, 28),
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        _upcomingSection(next),
                        const SizedBox(height: 28),
                        if (history.hasError)
                          TextButton(onPressed: () => setState(() => _loadHistory(force: true)), child: const Text('Retry previous contests'))
                        else if (!history.hasData)
                          const Center(child: CircularProgressIndicator())
                        else
                          _previousSection(previous, results),
                      ]),
                    );
                  },
                );
              },
            );
          },
        ),
      ),
    );
  }

  Widget _upcomingSection(
    _ContestRow? contest,
  ) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text('Upcoming Contest', style: TextStyle(
          color: _text, fontSize: 19, fontWeight: FontWeight.w800,
        )),
        const SizedBox(height: 14),
        contest == null ? _emptyUpcoming() : _contestCard(contest),
      ],
    );
  }

  Widget _emptyUpcoming() {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(24),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(21),
        border: Border.all(color: _border),
      ),
      child: const Column(
        children: [
          Icon(Icons.event_available_outlined, size: 42, color: _primary),
          SizedBox(height: 12),
          Text('No upcoming contest', style: TextStyle(
            color: _text, fontSize: 17, fontWeight: FontWeight.w800,
          )),
          SizedBox(height: 6),
          Text(
            'The next weekly contest will appear here once it is uploaded.',
            textAlign: TextAlign.center,
            style: TextStyle(color: _muted, fontSize: 13),
          ),
        ],
      ),
    );
  }

  Widget _contestCard(_ContestRow contest) {
    final data = contest.data();
    final id = _stringValue(data['Contest_ID'], fallback: contest.id);
    final start = _dateValue(data['Start_Time']);
    final end = _dateValue(data['End_Time']);
    final completed = end != null && !_now.isBefore(end);
    final live = start != null && end != null &&
        !_now.isBefore(start) && _now.isBefore(end);
    final target = live ? end : start;
    final duration = _intValue(data['Duration_Minutes'], fallback: 30);
    final questionCount = _intValue(data['Question_Count'], fallback: 13);

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(19),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(21),
        border: Border.all(color: _border),
        boxShadow: [BoxShadow(
          color: Colors.black.withValues(alpha: 0.025),
          blurRadius: 14,
          offset: const Offset(0, 4),
        )],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 7),
                decoration: BoxDecoration(
                  color: const Color(0xFFEDEBFF),
                  borderRadius: BorderRadius.circular(9),
                ),
                child: Text('CONTEST #$id', style: const TextStyle(
                  color: _primary, fontSize: 12, fontWeight: FontWeight.w800,
                )),
              ),
              _statusBadge(completed: completed, live: live),
            ],
          ),
          const SizedBox(height: 20),
          const Text('Weekly Coding Challenge', style: TextStyle(
            color: _text, fontSize: 19, fontWeight: FontWeight.w800,
          )),
          const SizedBox(height: 13),
          _informationRow(
            icon: Icons.category_outlined,
            title: 'Topics',
            value: _topics(data['Topics']).join(', ').isEmpty
                ? 'Topics will be announced'
                : _topics(data['Topics']).join(', '),
          ),
          const SizedBox(height: 13),
          _informationRow(
            icon: Icons.calendar_month_outlined,
            title: 'Date',
            value: start == null ? 'Date not available' : _formatDate(start),
          ),
          const SizedBox(height: 13),
          _informationRow(
            icon: Icons.access_time_rounded,
            title: 'Time',
            value: start == null || end == null
                ? 'Time not available'
                : '${_formatTime(start)} - ${_formatTime(end)} IST',
          ),
          const SizedBox(height: 13),
          Row(children: [
            _detailChip(Icons.timer_outlined, '$duration Minutes'),
            const SizedBox(width: 8),
            _detailChip(Icons.quiz_outlined, '$questionCount Questions'),
            const SizedBox(width: 8),
            _detailChip(Icons.stars_rounded, '30 Marks'),
          ]),
          const SizedBox(height: 20),
          _countdownCard(
            title: completed ? 'Contest has ended'
                : live ? 'Contest ends in' : 'Contest starts in',
            target: target,
          ),
          const SizedBox(height: 18),
          SizedBox(
            width: double.infinity,
            child: _contestActionButton(contest.id, completed, live),
          ),
        ],
      ),
    );
  }

  Widget _contestActionButton(
    String contestId,
    bool completed,
    bool live,
  ) {
    if (completed) {
      return _actionButton(
        title: 'Contest Completed',
        icon: Icons.check_circle_outline_rounded,
        enabled: false,
        onTap: () {},
      );
    }
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) {
      return _actionButton(
        title: 'Sign in to Register',
        icon: Icons.login_rounded,
        enabled: false,
        onTap: () {},
      );
    }
    return StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
      key: ValueKey('${user.uid}/$contestId'),
      stream: _registrationStream(contestId),
      builder: (context, registrationSnapshot) {
        if (registrationSnapshot.hasError) {
          return _actionButton(
            title: 'Registration unavailable',
            icon: Icons.error_outline,
            enabled: false,
            onTap: () {},
          );
        }
        if (registrationSnapshot.connectionState == ConnectionState.waiting &&
            !registrationSnapshot.hasData) {
          return _actionButton(
            title: 'Checking registration...',
            icon: Icons.hourglass_top_rounded,
            enabled: false,
            onTap: () {},
          );
        }

        final registered = registrationSnapshot.data?.exists ?? false;

        if (_isRegistering || _isEnteringContest) {
          return _actionButton(
            title: _isEnteringContest ? 'Entering...' : 'Registering...',
            icon: Icons.hourglass_top_rounded,
            enabled: false,
            onTap: () {},
          );
        }
        if (live && registered) {
          return _actionButton(
            title: 'Enter Contest',
            icon: Icons.play_arrow_rounded,
            enabled: true,
            onTap: () => _enterContest(contestId),
          );
        }
        if (registered) {
          return _actionButton(
            title: 'Registered Successfully',
            icon: Icons.check_circle_rounded,
            enabled: false,
            onTap: () {},
          );
        }
        return _actionButton(
          title: live ? 'Register to Enter' : 'Register for Contest',
          icon: Icons.how_to_reg_rounded,
          enabled: true,
          onTap: () => _register(contestId),
        );
      },
    );
  }

  Widget _statusBadge({required bool completed, required bool live}) {
    final label = completed ? 'Completed' : live ? 'LIVE' : 'Upcoming';
    final color = completed ? _muted
        : live ? const Color(0xFF15803D) : const Color(0xFFB45309);
    final background = completed ? const Color(0xFFF0F1F5)
        : live ? const Color(0xFFDCFCE7) : const Color(0xFFFEF3C7);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Text(label, style: TextStyle(
        color: color, fontSize: 11, fontWeight: FontWeight.w800,
      )),
    );
  }

  Widget _countdownCard({
    required String title,
    required DateTime? target,
  }) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: const Color(0xFFF5F3FF),
        borderRadius: BorderRadius.circular(15),
        border: Border.all(color: const Color(0xFFE4E0FF)),
      ),
      child: Column(children: [
        Text(title, style: const TextStyle(
          color: _muted, fontSize: 12, fontWeight: FontWeight.w600,
        )),
        const SizedBox(height: 9),
        ValueListenableBuilder<DateTime>(valueListenable: _clock, builder: (context, now, child) => Text(_formatDuration(target?.difference(now) ?? Duration.zero), style: const TextStyle(
          color: _primary, fontSize: 27, fontWeight: FontWeight.w900,
          letterSpacing: 1.5,
        ))),
        const SizedBox(height: 4),
        const Text('Hours : Minutes : Seconds',
            style: TextStyle(color: _muted, fontSize: 10)),
      ]),
    );
  }

  Widget _previousSection(
    List<_ContestRow> previous,
    Map<String, Map<String, dynamic>> results,
  ) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            const Text('Previous Contests', style: TextStyle(
              color: _text, fontSize: 19, fontWeight: FontWeight.w800,
            )),
            if (previous.length >= 5)
              TextButton(
                onPressed: () => _showAllPrevious(previous, results),
                child: const Text('View All', style: TextStyle(
                  color: _primary, fontWeight: FontWeight.w700,
                )),
              ),
          ],
        ),
        const SizedBox(height: 10),
        if (previous.isEmpty)
          _emptyPrevious()
        else
          ...previous.take(5).map((doc) =>
              _previousCard(doc, results[doc.id])),
      ],
    );
  }

  Widget _emptyPrevious() {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: _border),
      ),
      child: const Text(
        'No previous contests yet. Completed contests will appear here.',
        style: TextStyle(color: _muted, fontSize: 13),
      ),
    );
  }

  void _showAllPrevious(List<_ContestRow> previous, Map<String, Map<String, dynamic>> results) {
    Navigator.push(context, MaterialPageRoute(builder: (_) => _AllPreviousContestsScreen(
      formatDate: _formatDate, scoreForContest: _scoreFor,
      onContestSelected: _enterPreviousContest,
    )));
  }

  Widget _previousCard(
    _ContestRow contest,
    Map<String, dynamic>? result,
  ) {
    final data = contest.data();
    final id = _stringValue(data['Contest_ID'], fallback: contest.id);
    final date = _dateValue(data['Contest_Date']) ?? _dateValue(data['Start_Time']);
    final topics = _topics(data['Topics']);
    return Material(
      color: Colors.white,
      borderRadius: BorderRadius.circular(16),
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: () => _enterPreviousContest(contest.id),
        child: Container(
          width: double.infinity,
          margin: const EdgeInsets.only(bottom: 12),
          padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: _border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text('Contest #$id', style: const TextStyle(
                color: _text, fontSize: 15, fontWeight: FontWeight.w800,
              )),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
                decoration: BoxDecoration(
                  color: const Color(0xFFDCFCE7),
                  borderRadius: BorderRadius.circular(20),
                ),
                child: const Text('Completed', style: TextStyle(
                  color: Color(0xFF15803D), fontSize: 10,
                  fontWeight: FontWeight.w700,
                )),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Text(topics.isEmpty ? 'Topics not available' : topics.join(', '),
              style: const TextStyle(color: _muted, fontSize: 13)),
          const SizedBox(height: 12),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Expanded(child: Text(
                date == null ? 'Date unavailable' : _formatDate(date),
                style: const TextStyle(color: _muted, fontSize: 11),
              )),
              Text('Your score: ${_scoreFor(contest.id, result)}',
                  style: const TextStyle(
                    color: _primary, fontSize: 12, fontWeight: FontWeight.w800,
                  )),
            ],
          ),
          ],
        ),
      ),
    ),
  );
  }

  Widget _informationRow({
    required IconData icon,
    required String title,
    required String value,
  }) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, size: 19, color: _primary),
        const SizedBox(width: 10),
        Expanded(child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title, style: const TextStyle(
              color: _muted, fontSize: 11, fontWeight: FontWeight.w600,
            )),
            const SizedBox(height: 3),
            Text(value, style: const TextStyle(
              color: _text, fontSize: 13, fontWeight: FontWeight.w700,
            )),
          ],
        )),
      ],
    );
  }

  Widget _detailChip(IconData icon, String label) {
    return Expanded(child: Container(
      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 9),
      decoration: BoxDecoration(
        color: _background,
        borderRadius: BorderRadius.circular(9),
      ),
      child: Column(children: [
        Icon(icon, color: _primary, size: 17),
        const SizedBox(height: 5),
        Text(label, textAlign: TextAlign.center, style: const TextStyle(
          color: _text, fontSize: 9, fontWeight: FontWeight.w700,
        )),
      ]),
    ));
  }

  Widget _actionButton({
    required String title,
    required IconData icon,
    required bool enabled,
    required VoidCallback onTap,
  }) {
    return SizedBox(
      height: 49,
      child: ElevatedButton.icon(
        onPressed: enabled ? onTap : null,
        icon: Icon(icon, size: 19),
        label: Text(title, style: const TextStyle(
          fontSize: 14, fontWeight: FontWeight.w800,
        )),
        style: ElevatedButton.styleFrom(
          backgroundColor: _primary,
          foregroundColor: Colors.white,
          disabledBackgroundColor: const Color(0xFFE5E7EB),
          disabledForegroundColor: _muted,
          elevation: 0,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(13),
          ),
        ),
      ),
    );
  }

  Widget _messageState(String message, IconData icon) {
    return Center(child: Padding(
      padding: const EdgeInsets.all(24),
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        Icon(icon, size: 42, color: _muted),
        const SizedBox(height: 12),
        Text(message, textAlign: TextAlign.center,
            style: const TextStyle(color: _muted)),
      ]),
    ));
  }
}

class _ContestRow {
  const _ContestRow(this.id, this._data);
  final String id;
  final Map<String, dynamic> _data;
  Map<String, dynamic> data() => _data;
}

class _AllPreviousContestsScreen extends StatefulWidget {
  const _AllPreviousContestsScreen({required this.formatDate, required this.scoreForContest, required this.onContestSelected});
  final String Function(DateTime) formatDate;
  final String Function(String, Map<String, dynamic>?) scoreForContest;
  final ValueChanged<String> onContestSelected;
  @override
  State<_AllPreviousContestsScreen> createState() => _AllPreviousContestsScreenState();
}

class _AllPreviousContestsScreenState extends State<_AllPreviousContestsScreen> {
  final _cutoff = Timestamp.now();
  final _rows = <_ContestRow>[];
  final _scores = <String, Map<String, dynamic>>{};
  DocumentSnapshot<Map<String, dynamic>>? _cursor;
  bool _loading = false;
  bool _more = true;
  String? _error;
  @override
  void initState() { super.initState(); _load(); }
  Future<void> _load() async {
    if (_loading || !_more) return;
    setState(() { _loading = true; _error = null; });
    try {
      final page = await ContestCacheService.instance.getOlderContests(completedBefore: _cutoff, after: _cursor);
      final uid = FirebaseAuth.instance.currentUser?.uid;
      final scores = <String, Map<String, dynamic>>{};
      if (uid != null && page.docs.isNotEmpty) {
        final result = await FirebaseFirestore.instance.collection('users').doc(uid).collection('Contest_Result')
            .where(FieldPath.documentId, whereIn: page.docs.map((d) => d.id).toList()).get();
        for (final doc in result.docs) { scores[doc.id] = doc.data(); }
      }
      if (!mounted) return;
      setState(() {
        _rows.addAll(page.docs.map((d) => _ContestRow(d.id, d.data())));
        _scores.addAll(scores);
        if (page.docs.isNotEmpty) _cursor = page.docs.last;
        _more = page.docs.length == 10;
      });
    } catch (e) {
      if (mounted) setState(() => _error = 'Unable to load contests: $e');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }
  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: const Color(0xFFF7F8FC),
    appBar: AppBar(title: const Text('Previous Contests'), backgroundColor: Colors.white, surfaceTintColor: Colors.white),
    body: ListView(padding: const EdgeInsets.all(18), children: [
      for (final contest in _rows) _tile(contest),
      if (_error != null) Text(_error!),
      if (_loading) const Center(child: CircularProgressIndicator())
      else if (_more) TextButton(onPressed: _load, child: Text(_error == null ? 'Load More' : 'Retry')),
    ]),
  );
  Widget _tile(_ContestRow contest) {
    final data = contest.data();
    final id = (data['Contest_ID'] ?? contest.id).toString();
    final raw = data['Topics'];
    final topics = raw is Iterable ? raw.join(', ') : (raw?.toString() ?? '');
    final date = ContestCacheService.dateValue(data['Contest_Date'] ?? data['Start_Time']);
    return Card(color: Colors.white, margin: const EdgeInsets.only(bottom: 12), child: ListTile(
      onTap: () => widget.onContestSelected(contest.id),
      title: Text('Contest #$id', style: const TextStyle(fontWeight: FontWeight.w800)),
      subtitle: Text('$topics\n${date == null ? 'Date unavailable' : widget.formatDate(date)}'),
      isThreeLine: true,
      trailing: Text(widget.scoreForContest(contest.id, _scores[contest.id]), style: const TextStyle(color: Color(0xFF4F46E5), fontWeight: FontWeight.w800)),
    ));
  }
}
