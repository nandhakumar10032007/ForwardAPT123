import 'dart:async';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';

import '../Topics.dart';
import '../Group_test/group_test_home_screen.dart';
import '../Group_test/group_test_dashboard.dart';
import '../Group_test/group_test_waiting_lobby_screen.dart';
import '../services/custom_test_session_service.dart';
import '../services/connectivity_service.dart';
import '../services/group_test_session_service.dart';
import 'custom_test_dashboard.dart';
import 'custom_test_history_screen.dart';

class CustomTestHomeScreen extends StatefulWidget {
  final bool isActive;

  const CustomTestHomeScreen({super.key, this.isActive = true});

  @override
  State<CustomTestHomeScreen> createState() => _CustomTestHomeScreenState();
}

class _CustomTestHomeScreenState extends State<CustomTestHomeScreen> {
  static const Color _primary = Color(0xFF4F46E5);
  static const Color _background = Color(0xFFF7F8FC);
  static const Color _text = Color(0xFF171923);
  static const Color _muted = Color(0xFF777A87);
  static const Color _border = Color(0xFFE7E8EE);

  final FirebaseFirestore _db = FirebaseFirestore.instance;

  final ConnectivityService _connectivity = ConnectivityService.instance;
  StreamSubscription<InternetStatus>? _connectionSubscription;
  bool _offline = false;

  bool _isNetworkError(Object error) => error is TimeoutException ||
      (error is FirebaseException && const {
        'unavailable', 'deadline-exceeded', 'network-request-failed',
      }.contains(error.code));

  Set<String> _selectedTopics = Topics.all.toSet();

  int _totalQuestions = 20;
  int _easyCount = 10;
  int _mediumCount = 5;
  int _hardCount = 5;
  int _duration = 30;

  String _userName = '';
  int _testNumber = 0;

  String? _activeTestId;
  String? _activeGroupTestId;
  String? _activeGroupTeamId;
  String? _groupStatus;
  int _loadVersion = 0;
  String? _status;

  bool _showGroupTest = false;

  bool _loading = true;
  bool _busy = false;
  bool _openingTest = false;
  String? _loadError;

  static const List<int> _questionOptions = [10, 15, 20, 25, 30];

  static const List<int> _timeOptions = [30, 45, 60, 90];

  DocumentReference<Map<String, dynamic>> get _userRef {
    final user = FirebaseAuth.instance.currentUser;

    if (user == null) {
      throw StateError('Please log in first.');
    }

    return _db.collection('users').doc(user.uid);
  }

  CollectionReference<Map<String, dynamic>> get _testCollection =>
      _userRef.collection('CustomTest');

  bool get _created => _activeTestId != null;

  bool get _locked =>
      _offline ||
      _loading ||
      _busy ||
      _created ||
      _loadError != null ||
      _activeGroupTestId != null;

  int get _allocated => _easyCount + _mediumCount + _hardCount;

  double get _maximumScore =>
      _easyCount + (_mediumCount * 1.5) + (_hardCount * 2.0);

  String get _nextTestId =>
      '${_userName}_${(_testNumber + 1).toString().padLeft(2, '0')}';

  String get _displayTestId =>
      _activeTestId ?? (_userName.isEmpty ? 'Loading...' : _nextTestId);

  bool get _validConfiguration =>
      _selectedTopics.isNotEmpty &&
      _totalQuestions >= 1 &&
      _totalQuestions <= 30 &&
      _duration >= 1 &&
      _duration <= 90 &&
      _allocated == _totalQuestions;

  @override
  void initState() {
    super.initState();
    _offline = _connectivity.isOffline;
    _connectionSubscription = _connectivity.statusStream.listen((status) {
      if (!mounted) return;
      if (status == InternetStatus.offline) {
        ++_loadVersion;
        setState(() {
          _offline = true;
          _loading = false;
          _loadError = null;
        });
      } else if (status == InternetStatus.online && _offline) {
        setState(() {
          _offline = false;
          _loading = true;
        });
        if (!_busy && !_openingTest && widget.isActive) {
          unawaited(_loadUserData());
        }
      }
    });
    _loadUserData();
  }

  @override
  void dispose() {
    ++_loadVersion;
    _connectionSubscription?.cancel();
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant CustomTestHomeScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.isActive && !oldWidget.isActive && !_openingTest && !_busy) {
      _loadUserData();
    }
  }

  // ==========================================================
  // LOAD USER METADATA AND EXISTING TEST
  // ==========================================================

  Future<void> _loadUserData({bool autoResume = true}) async {
    final version = ++_loadVersion;
    if (_connectivity.isOffline) {
      if (mounted) {
        setState(() {
          _offline = true;
          _loading = false;
          _loadError = null;
        });
      }
      return;
    }
    if (mounted) {
      setState(() {
        _loading = true;
        _loadError = null;
      });
    }

    try {
      if (!_connectivity.isInitialized) {
        await _connectivity.initialize();
      }
      if (!mounted || version != _loadVersion) return;
      if (_connectivity.isOffline) {
        setState(() {
          _offline = true;
          _loading = false;
        });
        return;
      }
      final userRef = _userRef;

      final snapshot = await userRef.get(
        const GetOptions(source: Source.server),
      );

      final data = snapshot.data();

      if (data == null) {
        throw StateError('User profile not found.');
      }

      final name = (data['userName'] ?? '').toString().trim();

      if (name.isEmpty || name.contains('/')) {
        throw StateError('Invalid username.');
      }

      final number = (data['testNumber'] as num?)?.toInt() ?? 0;

      final rawId = data['activeTestId']?.toString();

      final activeId = rawId == null || rawId.isEmpty ? null : rawId;

      final rawGroupId = data['activeGroupTestId']?.toString().trim();
      String? groupId = rawGroupId == null || rawGroupId.isEmpty
          ? null
          : rawGroupId;
      String? groupTeamId = data['activeGroupTeamId']?.toString().trim();
      bool groupReleased = false;
      String? groupStatus;
      if (groupId != null) {
        final group = await _db
            .collection('GroupTest')
            .doc(groupId)
            .get(const GetOptions(source: Source.server));
        groupStatus = group.data()?['status']?.toString();
        if (groupStatus == null) {
          throw StateError('Active Group Test record not found.');
        }
        final groupData = group.data()!;
        final start = groupData['startedAt'];
        final duration = groupData['durationMinutes'];
        final expired =
            groupStatus == 'started' &&
            start is Timestamp &&
            duration is int &&
            duration > 0 &&
            !DateTime.now().isBefore(
              start.toDate().add(Duration(minutes: duration)),
            );
        if (expired || groupStatus == 'completed') {
          final completed = await GroupTestSessionService.finalizeExpiredTest(
            testId: groupId,
            firestore: _db,
          );
          if (!completed) {
            throw StateError('Group Test completion is pending. Please retry.');
          }
          final refreshed = await userRef.get(
            const GetOptions(source: Source.server),
          );
          final profile = refreshed.data();
          if (profile == null) {
            throw StateError('User profile not found.');
          }
          if (profile['activeGroupTestId'] != null ||
              profile['activeGroupTeamId'] != null ||
              profile['activeTestId'] != data['activeTestId']) {
            throw StateError(
              'Active test changed or cleanup is pending. Please retry.',
            );
          }
          groupId = null;
          groupTeamId = null;
          groupStatus = null;
          groupReleased = true;
        }
      }

      Map<String, dynamic>? testData;

      if (activeId != null) {
        final test = await userRef
            .collection('CustomTest')
            .doc(activeId)
            .get(const GetOptions(source: Source.server));

        testData = test.data();

        if (testData == null) {
          throw StateError('Active test record not found.');
        }
      }

      if (!mounted || version != _loadVersion) return;

      setState(() {
        if (groupReleased) _showGroupTest = false;
        _activeGroupTestId = groupId;
        _activeGroupTeamId = groupTeamId;
        _groupStatus = groupStatus;
        _userName = name;
        _testNumber = number;
        _activeTestId = activeId;
        _status = testData?['status']?.toString();

        if (testData != null) {
          _selectedTopics = List<String>.from(testData['topics']).toSet();

          _totalQuestions = (testData['totalQuestions'] as num).toInt();

          _easyCount = (testData['easyCount'] as num).toInt();

          _mediumCount = (testData['mediumCount'] as num).toInt();

          _hardCount = (testData['hardCount'] as num).toInt();

          _duration = (testData['durationMinutes'] as num).toInt();
        }

        _offline = false;
        _loading = false;
      });
      if (groupId != null) {
        if (autoResume &&
            widget.isActive &&
            (groupStatus == 'notStarted' || groupStatus == 'started')) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted && version == _loadVersion) {
              _openGroupTest();
            }
          });
        }
        return;
      }
      if (autoResume && widget.isActive && _status == 'running') {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted &&
              widget.isActive &&
              !_busy &&
              !_openingTest &&
              _status == 'running' &&
              ModalRoute.of(context)?.isCurrent == true) {
            _startOrResumeTest();
          }
        });
      }
    } catch (error) {
      if (!mounted || version != _loadVersion) return;

      setState(() {
        _loading = false;
        _offline = _isNetworkError(error);
        _loadError = _offline ? null : error.toString();
      });
      if (_offline) _connectivity.reportNetworkFailure();
    }
  }

  Future<void> _openGroupTest() async {
    final id = _activeGroupTestId;
    final teamId = _activeGroupTeamId;
    final started = _groupStatus == 'started';
    if (!mounted ||
        _offline ||
        id == null ||
        (!started && _groupStatus != 'notStarted') ||
        _loading ||
        _busy ||
        _openingTest ||
        _loadError != null ||
        !widget.isActive ||
        ModalRoute.of(context)?.isCurrent != true) {
      return;
    }
    if (started && (teamId == null || teamId.isEmpty)) {
      _showMessage('Group Test team membership not found.');
      return;
    }
    setState(() => _openingTest = true);
    try {
      await Navigator.of(context).push<void>(
        MaterialPageRoute<void>(
          builder: (_) => started
              ? GroupTestDashboard(testId: id, teamId: teamId!)
              : GroupTestWaitingLobbyScreen(testId: id),
        ),
      );
    } catch (error) {
      if (mounted) _showMessage(_isNetworkError(error)
            ? 'Connect to the internet to access Custom Tests.'
            : error.toString());
    } finally {
      if (mounted) {
        await _loadUserData(autoResume: false);
        if (mounted) setState(() => _openingTest = false);
      }
    }
  }

  Widget _buildActiveGroup() {
    final waiting = _groupStatus == 'notStarted';
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              'Active Group Test: $_activeGroupTestId',
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 16),
            if (waiting || _groupStatus == 'started')
              ElevatedButton(
                onPressed: _openingTest || _busy ? null : _openGroupTest,
                child: Text(waiting ? 'Go to Lobby' : 'Resume Test'),
              )
            else
              const Text(
                'Group Test navigation is not available in this stage.',
                textAlign: TextAlign.center,
              ),
            const SizedBox(height: 12),
            OutlinedButton(
              onPressed: _openingTest || _busy ? null : _loadUserData,
              child: const Text('Refresh'),
            ),
          ],
        ),
      ),
    );
  }

  // Start once, or resume without changing the original start timestamp.
  Future<void> _startOrResumeTest() async {
    final id = _activeTestId;
    if (_offline || id == null ||
        _activeGroupTestId != null ||
        _busy ||
        _loading ||
        _openingTest ||
        _loadError != null ||
        !widget.isActive ||
        (_status != 'created' && _status != 'running')) {
      return;
    }
    setState(() {
      _openingTest = true;
      _busy = true;
    });
    try {
      if (_status == 'created') {
        final session = CustomTestSessionService(testId: id);
        try {
          await session.startTest();
        } finally {
          session.dispose();
        }
      }
      if (!mounted) return;
      setState(() => _status = 'running');
      if (!widget.isActive || ModalRoute.of(context)?.isCurrent != true) {
        return;
      }
      await Navigator.of(context).push<void>(
        MaterialPageRoute<void>(
          builder: (_) => CustomTestDashboard(testId: id),
        ),
      );
    } catch (error) {
      if (mounted) {
        _showMessage(_isNetworkError(error)
            ? 'Connect to the internet to access Custom Tests.'
            : error.toString());
      }
    } finally {
      if (mounted) {
        await _loadUserData(autoResume: false);
        if (mounted) {
          setState(() {
            _openingTest = false;
            _busy = false;
          });
        }
      }
    }
  }

  // ==========================================================
  // MARKING SYSTEM
  // ==========================================================

  double _marks(String difficulty) {
    switch (difficulty) {
      case 'Easy':
        return 1.0;
      case 'Medium':
        return 1.5;
      case 'Hard':
        return 2.0;
      default:
        throw StateError('Invalid difficulty.');
    }
  }

  double _penalty(String difficulty) {
    switch (difficulty) {
      case 'Easy':
        return 0.25;
      case 'Medium':
        return 0.4;
      case 'Hard':
        return 0.5;
      default:
        throw StateError('Invalid difficulty.');
    }
  }

  // ==========================================================
  // FETCH QUESTIONS WITH LIMITED READS
  // ==========================================================

  Future<List<Map<String, dynamic>>> _selectQuestions(
    String difficulty,
    int requiredCount,
    List<String> selectedTopics,
  ) async {
    if (requiredCount == 0) return [];

    final random = Random();

    final topics = selectedTopics.toList()..shuffle(random);

    final questions = <Map<String, dynamic>>[];

    final cursors = <String, DocumentSnapshot<Map<String, dynamic>>>{};

    final exhausted = <String>{};

    while (questions.length < requiredCount &&
        exhausted.length < topics.length) {
      for (final topic in topics) {
        if (questions.length >= requiredCount) break;
        if (exhausted.contains(topic)) continue;

        Query<Map<String, dynamic>> query = _db
            .collection('Common_questions')
            .doc(topic)
            .collection('questions')
            .where('difficulty', isEqualTo: difficulty)
            .orderBy(FieldPath.documentId);

        final cursor = cursors[topic];

        if (cursor != null) {
          query = query.startAfterDocument(cursor);
        }

        final remaining = requiredCount - questions.length;

        final pageSize = min(remaining, 3);

        final snapshot = await query
            .limit(pageSize)
            .get(const GetOptions(source: Source.server));

        if (snapshot.docs.isEmpty) {
          exhausted.add(topic);
          continue;
        }

        cursors[topic] = snapshot.docs.last;

        if (snapshot.docs.length < pageSize) {
          exhausted.add(topic);
        }

        for (final doc in snapshot.docs) {
          questions.add({
            'questionRef': doc.reference,
            'difficulty': difficulty,
            'maximumScore': _marks(difficulty),
            'penaltyScore': _penalty(difficulty),
            'penaltyCount': 0,
            'status': 'Unsolved',
          });
        }
      }
    }

    if (questions.length != requiredCount) {
      throw StateError(
        'Not enough $difficulty questions. '
        'Required: $requiredCount, '
        'Available: ${questions.length}. '
        'Please select more topics or reduce the count.',
      );
    }

    return questions;
  }

  // ==========================================================
  // CREATE TEST
  // ==========================================================

  Future<void> _createTest() async {
    if (_locked || !_validConfiguration) return;

    setState(() => _busy = true);

    try {
      final userRef = _userRef;

      // Check before fetching questions to avoid unnecessary reads.
      final profile = await userRef.get(
        const GetOptions(source: Source.server),
      );
      final profileData = profile.data();
      if (profileData == null) {
        throw StateError('User profile not found.');
      }
      final groupId = profileData['activeGroupTestId'];
      if (groupId != null && groupId.toString().trim().isNotEmpty) {
        throw StateError(
          'You already have an active Group Test. '
          'Please finish or cancel it first.',
        );
      }

      final topics = _selectedTopics.toList()..sort();

      final easyQuestions = await _selectQuestions('Easy', _easyCount, topics);

      final mediumQuestions = await _selectQuestions(
        'Medium',
        _mediumCount,
        topics,
      );

      final hardQuestions = await _selectQuestions('Hard', _hardCount, topics);

      final questions = [...easyQuestions, ...mediumQuestions, ...hardQuestions]
        ..shuffle(Random());

      final testId = await _db.runTransaction<String>((transaction) async {
        final userSnapshot = await transaction.get(userRef);

        final userData = userSnapshot.data();

        if (userData == null) {
          throw StateError('User profile not found.');
        }

        final activeId = userData['activeTestId'];

        if (activeId != null && activeId.toString().isNotEmpty) {
          throw StateError('You already have an unfinished test.');
        }

        // Recheck inside the transaction to prevent concurrent creation.
        final activeGroupId = userData['activeGroupTestId'];
        if (activeGroupId != null &&
            activeGroupId.toString().trim().isNotEmpty) {
          throw StateError(
            'You already have an active Group Test. '
            'Please finish or cancel it first.',
          );
        }

        final currentNumber = (userData['testNumber'] as num?)?.toInt() ?? 0;

        final nextNumber = currentNumber + 1;

        final username = (userData['userName'] ?? '').toString().trim();

        if (username.isEmpty || username.contains('/')) {
          throw StateError('Invalid username.');
        }

        final id = '${username}_${nextNumber.toString().padLeft(2, '0')}';

        final testRef = userRef.collection('CustomTest').doc(id);

        final existingTest = await transaction.get(testRef);

        if (existingTest.exists) {
          throw StateError('Test ID already exists.');
        }

        transaction.set(testRef, {
          'testId': id,
          'mode': 'Single',
          'topics': topics,
          'totalQuestions': _totalQuestions,
          'easyCount': _easyCount,
          'mediumCount': _mediumCount,
          'hardCount': _hardCount,
          'durationMinutes': _duration,
          'status': 'created',
          'createdAt': FieldValue.serverTimestamp(),
          'startedAt': null,
          'endedAt': null,
        });

        for (int i = 0; i < questions.length; i++) {
          final questionId = 'Q${(i + 1).toString().padLeft(2, '0')}';

          transaction.set(testRef.collection('Questions').doc(questionId), {
            ...questions[i],
            'questionNumber': i + 1,
          });
        }

        transaction.set(testRef.collection('Result').doc('Score'), {
          'finalScore': 0,
          'solvedQuestions': 0,
          'totalPenalty': 0,
        });

        transaction.update(userRef, {
          'testNumber': nextNumber,
          'activeTestId': id,
          if (!userData.containsKey('highScore')) 'highScore': null,
        });

        return id;
      });

      if (!mounted) return;

      setState(() {
        _activeTestId = testId;
        _status = 'created';
      });

      await _loadUserData();

      if (mounted && _loadError == null) {
        _showMessage('Test created successfully!');
      }
    } catch (error) {
      if (mounted) {
        _showMessage(_isNetworkError(error)
            ? 'Connect to the internet to access Custom Tests.'
            : error.toString());
        await _loadUserData();
      }
    } finally {
      if (mounted) {
        setState(() => _busy = false);
      }
    }
  }

  // ==========================================================
  // RESTORE DEFAULT CONFIGURATION
  // ==========================================================

  void _restoreDefaults() {
    setState(() {
      _selectedTopics = Topics.all.toSet();

      _totalQuestions = 20;
      _easyCount = 10;
      _mediumCount = 5;
      _hardCount = 5;
      _duration = 30;

      _activeTestId = null;
      _status = null;
    });
  }

  // ==========================================================
  // RESET TEST - OPTION B
  // ==========================================================

  Future<void> _resetTest() async {
    if (_offline || _busy || _loading || _loadError != null) return;

    if (!_created) {
      _restoreDefaults();
      return;
    }

    if (_status != 'created') return;

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) {
        return AlertDialog(
          title: const Text('Reset Custom Test?'),
          content: const Text(
            'The created test will be deleted. '
            'You can create a new test using the same Test ID.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: const Text('Cancel'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, true),
              child: const Text('Reset', style: TextStyle(color: Colors.red)),
            ),
          ],
        );
      },
    );

    if (confirmed != true || !mounted || _busy || _offline) return;

    setState(() => _busy = true);

    try {
      final userRef = _userRef;
      final id = _activeTestId!;
      final testRef = _testCollection.doc(id);

      final questions = await testRef
          .collection('Questions')
          .get(const GetOptions(source: Source.server));

      final results = await testRef
          .collection('Result')
          .get(const GetOptions(source: Source.server));

      await _db.runTransaction<void>((transaction) async {
        final userSnapshot = await transaction.get(userRef);

        final testSnapshot = await transaction.get(testRef);

        final userData = userSnapshot.data();
        final testData = testSnapshot.data();

        if (userData == null || testData == null) {
          throw StateError('Test record not found.');
        }

        if (userData['activeTestId'] != id || testData['status'] != 'created') {
          throw StateError('Only an unstarted active test can be reset.');
        }

        final number = (userData['testNumber'] as num?)?.toInt() ?? 0;

        if (number <= 0) {
          throw StateError('Invalid test number.');
        }

        for (final doc in questions.docs) {
          transaction.delete(doc.reference);
        }

        for (final doc in results.docs) {
          transaction.delete(doc.reference);
        }

        transaction.delete(testRef);

        transaction.update(userRef, {
          'testNumber': number - 1,
          'activeTestId': null,
        });
      });

      if (!mounted) return;

      _restoreDefaults();
      await _loadUserData();

      if (mounted && _loadError == null) {
        _showMessage('Test reset successfully.');
      }
    } catch (error) {
      if (mounted) {
        _showMessage(_isNetworkError(error)
            ? 'Connect to the internet to access Custom Tests.'
            : error.toString());
        await _loadUserData();
      }
    } finally {
      if (mounted) {
        setState(() => _busy = false);
      }
    }
  }

  // ==========================================================
  // TOPIC MULTI-SELECTION
  // ==========================================================

  Future<void> _selectTopics() async {
    final temporary = _selectedTopics.toSet();

    final result = await showDialog<Set<String>>(
      context: context,
      builder: (dialogContext) {
        return StatefulBuilder(
          builder: (context, updateDialog) {
            return AlertDialog(
              title: const Text('Select Topics'),
              content: SizedBox(
                width: 420,
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      CheckboxListTile(
                        activeColor: _primary,
                        title: const Text(
                          'All Topics',
                          style: TextStyle(fontWeight: FontWeight.bold),
                        ),
                        value: temporary.length == Topics.all.length,
                        onChanged: (value) {
                          updateDialog(() {
                            temporary.clear();

                            if (value == true) {
                              temporary.addAll(Topics.all);
                            }
                          });
                        },
                      ),
                      const Divider(),
                      ...Topics.all.map(
                        (topic) => CheckboxListTile(
                          activeColor: _primary,
                          title: Text(topic),
                          value: temporary.contains(topic),
                          onChanged: (value) {
                            updateDialog(() {
                              if (value == true) {
                                temporary.add(topic);
                              } else {
                                temporary.remove(topic);
                              }
                            });
                          },
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(dialogContext),
                  child: const Text('Cancel'),
                ),
                TextButton(
                  onPressed: temporary.isEmpty
                      ? null
                      : () => Navigator.pop(dialogContext, temporary.toSet()),
                  child: const Text('Done'),
                ),
              ],
            );
          },
        );
      },
    );

    if (result != null && mounted && !_locked) {
      setState(() => _selectedTopics = result);
    }
  }

  void _showMessage(String message) {
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(message)));
  }

  // ==========================================================
  // MAIN UI
  // ==========================================================

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: _background,
      body: SafeArea(
        child: Column(
          children: [
            _buildHeader(),
            if (_offline || _activeGroupTestId == null) _buildTestTabs(),
            Expanded(
              child: _offline
                  ? _buildOfflineMessage()
                  : _loading
                  ? const Center(
                      child: CircularProgressIndicator(color: _primary),
                    )
                  : _loadError != null
                  ? Center(
                      child: Padding(
                        padding: const EdgeInsets.all(24),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(_loadError!, textAlign: TextAlign.center),
                            const SizedBox(height: 16),
                            OutlinedButton(
                              onPressed: _busy ? null : _loadUserData,
                              child: const Text('Try Again'),
                            ),
                          ],
                        ),
                      ),
                    )
                  : _activeGroupTestId != null
                  ? _buildActiveGroup()
                  : _showGroupTest
                  ? const GroupTestHomeScreen()
                  : SingleChildScrollView(
                      padding: const EdgeInsets.all(20),
                      child: Center(
                        child: ConstrainedBox(
                          constraints: BoxConstraints(
                            maxWidth: MediaQuery.sizeOf(context).width >= 840
                                ? 1100
                                : 650,
                          ),
                          child: Column(
                            children: [
                              _buildConfiguration(),
                              const SizedBox(height: 18),
                              _buildActionButtons(),
                            ],
                          ),
                        ),
                      ),
                    ),
            ),
          ],
        ),
      ),
    );
  }

  // ==========================================================
  // HEADER
  // ==========================================================

  Widget _buildOfflineMessage() {
    return const Center(
      child: Padding(
        padding: EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.wifi_off_rounded, size: 48, color: _muted),
            SizedBox(height: 16),
            Text("You're Offline", style: TextStyle(
              color: _text, fontSize: 20, fontWeight: FontWeight.w700,
            )),
            SizedBox(height: 8),
            Text('Connect to the internet to access Custom Tests.',
              textAlign: TextAlign.center, style: TextStyle(color: _muted)),
          ],
        ),
      ),
    );
  }

  Widget _buildTestTabs() {
    return Container(
      color: Colors.white,
      child: Row(
        children: [
          Expanded(child: _buildTestTab('Single Test', false)),
          Expanded(child: _buildTestTab('Group Test', true)),
        ],
      ),
    );
  }

  Widget _buildTestTab(String label, bool group) {
    final selected = _showGroupTest == group;
    return Material(
      color: Colors.white,
      child: InkWell(
        onTap:
            _offline ||
                _loading ||
                _busy ||
                _openingTest ||
                _loadError != null ||
                _activeGroupTestId != null
            ? null
            : () async {
                setState(() => _showGroupTest = group);
                if (!group) await _loadUserData();
              },
        child: Container(
          alignment: Alignment.center,
          padding: const EdgeInsets.symmetric(vertical: 16),
          decoration: BoxDecoration(
            border: Border(
              bottom: BorderSide(
                color: selected ? _primary : _border,
                width: 3,
              ),
            ),
          ),
          child: Text(
            label,
            style: TextStyle(
              color: selected ? _primary : _muted,
              fontSize: 15,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildHeader() {
    return Container(
      padding: const EdgeInsets.fromLTRB(20, 14, 16, 14),
      decoration: const BoxDecoration(
        color: Colors.white,
        border: Border(bottom: BorderSide(color: _border)),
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
              'ForwardAPT',
              style: TextStyle(
                color: _text,
                fontSize: 21,
                fontWeight: FontWeight.w800,
              ),
            ),
          ),
          IconButton(
            tooltip: 'Test History',
            onPressed: () {
              Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => const CustomTestHistoryScreen(),
                ),
              );
            },
            icon: const Icon(Icons.history_rounded, color: _primary, size: 27),
          ),
        ],
      ),
    );
  }

  // ==========================================================
  // CONFIGURATION
  // ==========================================================

  Widget _buildConfiguration() {
    final selection = <Widget>[
      _fieldRow(
        'Topics',
        OutlinedButton(
          onPressed: _locked ? null : _selectTopics,
          child: Text(
            _selectedTopics.length == Topics.all.length
                ? 'All Topics'
                : '${_selectedTopics.length} Selected',
          ),
        ),
      ),
      const SizedBox(height: 14),

      _fieldRow(
        'Total Questions',
        _editableDropdown(
          value: _totalQuestions,
          options: _questionOptions,
          maximum: 30,
          onChanged: (value) {
            setState(() {
              _totalQuestions = value;
              _easyCount = value ~/ 2;
              _mediumCount = value ~/ 4;
              _hardCount = value - _easyCount - _mediumCount;
            });
          },
        ),
      ),
    ];
    final difficulty = <Widget>[
      _difficultyRow(
        'Easy',
        _easyCount,
        const Color(0xFF15803D),
        (value) => setState(() => _easyCount = value),
      ),

      const SizedBox(height: 14),

      _difficultyRow(
        'Medium',
        _mediumCount,
        const Color(0xFFB45309),
        (value) => setState(() => _mediumCount = value),
      ),

      const SizedBox(height: 14),

      _difficultyRow(
        'Hard',
        _hardCount,
        const Color(0xFFDC2626),
        (value) => setState(() => _hardCount = value),
      ),

      const SizedBox(height: 18),

      _fieldRow(
        'Allocated Questions',
        Text(
          '$_allocated / $_totalQuestions',
          style: TextStyle(
            color: _allocated == _totalQuestions ? Colors.green : Colors.red,
            fontWeight: FontWeight.w800,
          ),
        ),
      ),
    ];
    final summary = <Widget>[
      _fieldRow(
        'Time',
        _editableDropdown(
          value: _duration,
          options: _timeOptions,
          maximum: 90,
          suffix: ' mins',
          onChanged: (value) {
            setState(() => _duration = value);
          },
        ),
      ),

      const SizedBox(height: 18),

      _fieldRow(
        'Maximum Score',
        Text(
          _maximumScore.toStringAsFixed(1),
          style: const TextStyle(
            color: _primary,
            fontSize: 17,
            fontWeight: FontWeight.w800,
          ),
        ),
      ),

      const SizedBox(height: 18),

      _fieldRow(
        'Test ID',
        Text(
          _displayTestId,
          textAlign: TextAlign.right,
          style: const TextStyle(color: _muted, fontWeight: FontWeight.w600),
        ),
      ),

      const SizedBox(height: 24),

      SizedBox(
        width: double.infinity,
        height: 48,
        child: ElevatedButton(
          onPressed: _locked || !_validConfiguration ? null : _createTest,
          style: _primaryButtonStyle(),
          child: _busy
              ? const SizedBox(
                  width: 21,
                  height: 21,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : Text(
                  _created ? 'Test Created' : 'Create Test',
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
        ),
      ),
    ];
    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth < 800) {
          return _configurationPanel([
            ...selection,
            const Divider(height: 32),
            ...difficulty,
            const Divider(height: 32),
            ...summary,
          ]);
        }
        return Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: _configurationPanel([
                _sectionTitle('Question Configuration'),
                ...selection,
                const Divider(height: 32),
                ...difficulty,
              ]),
            ),
            const SizedBox(width: 20),
            Expanded(
              child: _configurationPanel([
                _sectionTitle('Test Settings'),
                ...summary,
              ]),
            ),
          ],
        );
      },
    );
  }

  Widget _sectionTitle(String title) => Padding(
    padding: const EdgeInsets.only(bottom: 18),
    child: Align(
      alignment: Alignment.centerLeft,
      child: Text(
        title,
        style: const TextStyle(
          color: _text,
          fontSize: 18,
          fontWeight: FontWeight.w800,
        ),
      ),
    ),
  );

  Widget _configurationPanel(List<Widget> children) => Container(
    padding: const EdgeInsets.all(18),
    decoration: BoxDecoration(
      color: Colors.white,
      border: Border.all(color: _border),
    ),
    child: Column(children: children),
  );

  Widget _fieldRow(String label, Widget value) {
    return Row(
      children: [
        Expanded(
          child: Text(
            label,
            style: const TextStyle(
              color: _text,
              fontSize: 14,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
        const SizedBox(width: 10),
        Flexible(child: value),
      ],
    );
  }

  Widget _editableDropdown({
    required int value,
    required List<int> options,
    required int maximum,
    required ValueChanged<int> onChanged,
    String suffix = '',
  }) {
    return _EditableTestNumber(
      value: value,
      options: options,
      maximum: maximum,
      enabled: !_locked,
      onChanged: onChanged,
      suffix: suffix,
    );
  }

  Widget _difficultyRow(
    String label,
    int count,
    Color color,
    ValueChanged<int> onChanged,
  ) {
    return Row(
      children: [
        Expanded(
          child: Text(
            label,
            style: TextStyle(color: color, fontWeight: FontWeight.w700),
          ),
        ),
        IconButton(
          onPressed: _locked || count == 0 ? null : () => onChanged(count - 1),
          icon: const Icon(Icons.remove_circle_outline),
        ),
        SizedBox(
          width: 36,
          child: Text(
            '$count',
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
          ),
        ),
        IconButton(
          onPressed: _locked || count >= _totalQuestions
              ? null
              : () => onChanged(count + 1),
          icon: const Icon(Icons.add_circle_outline),
        ),
      ],
    );
  }

  // ==========================================================
  // RESET AND START
  // ==========================================================

  Widget _buildActionButtons() {
    return Row(
      children: [
        Expanded(
          child: SizedBox(
            height: 48,
            child: OutlinedButton.icon(
              onPressed: _busy || (_created && _status != 'created')
                  ? null
                  : _resetTest,
              style: OutlinedButton.styleFrom(
                foregroundColor: _primary,
                side: const BorderSide(color: _primary),
                shape: const RoundedRectangleBorder(
                  borderRadius: BorderRadius.zero,
                ),
              ),
              icon: const Icon(Icons.refresh_rounded),
              label: const Text('Reset'),
            ),
          ),
        ),
        const SizedBox(width: 14),
        Expanded(
          child: SizedBox(
            height: 48,
            child: ElevatedButton.icon(
              onPressed:
                  _busy ||
                      _loading ||
                      _loadError != null ||
                      !_created ||
                      (_status != 'created' && _status != 'running')
                  ? null
                  : _startOrResumeTest,
              style: _primaryButtonStyle(),
              icon: const Icon(Icons.play_arrow_rounded),
              label: Text(_status == 'running' ? 'Resume' : 'Start'),
            ),
          ),
        ),
      ],
    );
  }

  ButtonStyle _primaryButtonStyle() {
    return ElevatedButton.styleFrom(
      backgroundColor: _primary,
      foregroundColor: Colors.white,
      elevation: 0,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.zero),
    );
  }
}

/// An inline number editor with an independent preset menu.
class _EditableTestNumber extends StatefulWidget {
  const _EditableTestNumber({
    required this.value,
    required this.options,
    required this.maximum,
    required this.enabled,
    required this.onChanged,
    required this.suffix,
  });

  final int value;
  final List<int> options;
  final int maximum;
  final bool enabled;
  final ValueChanged<int> onChanged;
  final String suffix;

  @override
  State<_EditableTestNumber> createState() => _EditableTestNumberState();
}

class _EditableTestNumberState extends State<_EditableTestNumber> {
  late final TextEditingController _controller;

  String get _displayValue => widget.value == 0 ? '' : '${widget.value}';

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: _displayValue);
  }

  @override
  void didUpdateWidget(covariant _EditableTestNumber oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_controller.text != _displayValue) {
      _controller.value = TextEditingValue(
        text: _displayValue,
        selection: TextSelection.collapsed(offset: _displayValue.length),
      );
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Expanded(
          child: TextField(
            controller: _controller,
            enabled: widget.enabled,
            keyboardType: TextInputType.number,
            inputFormatters: [
              TextInputFormatter.withFunction((oldValue, newValue) {
                if (newValue.text.isEmpty) return newValue;
                if (!RegExp(r'^[0-9]+$').hasMatch(newValue.text)) {
                  return oldValue;
                }
                final number = int.tryParse(newValue.text);
                if (number == null || number < 1 || number > widget.maximum) {
                  return oldValue;
                }
                return newValue;
              }),
            ],
            style: const TextStyle(fontSize: 16),
            decoration:
                const InputDecoration(
                  border: InputBorder.none,
                  isDense: true,
                  contentPadding: EdgeInsets.symmetric(vertical: 12),
                ).copyWith(
                  suffixText: widget.suffix.trim().isEmpty
                      ? null
                      : widget.suffix,
                ),
            onChanged: (text) => widget.onChanged(int.tryParse(text) ?? 0),
          ),
        ),
        PopupMenuButton<int>(
          enabled: widget.enabled,
          tooltip: 'Select preset',
          icon: const Icon(Icons.arrow_drop_down),
          padding: EdgeInsets.zero,
          onSelected: (value) {
            if (!widget.enabled) return;
            _controller.text = '$value';
            widget.onChanged(value);
          },
          itemBuilder: (context) => widget.options.map((value) {
            return PopupMenuItem<int>(
              value: value,
              child: Text('$value${widget.suffix}'),
            );
          }).toList(),
        ),
      ],
    );
  }
}
