import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import '../screens/question_detailed_view_screen.dart';
import '../Topics.dart';
import '../services/question_cache_service.dart';
import '../services/connectivity_service.dart';
import '../services/offline_sync_service.dart';
import 'widgets/home_filter_widget.dart';
import '../Profile/profile_screen.dart';
import '../Profile/avatar_picker.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  final TextEditingController _searchController =
      TextEditingController();

  String _selectedDifficulty = 'All';
  String _selectedTopic = 'All Topics';
  String _selectedStatus = 'Unsolved';
  Timer? _searchDebounce;

  String _userName = 'Username';
  String? _profileAvatar;
  int _streak = 0;

  List<Map<String, dynamic>> _questions = [];

  bool _isLoadingQuestions = true;
  String? _questionLoadError;

  StreamSubscription<DocumentSnapshot<Map<String, dynamic>>>? _userSubscription;
  final _cache = QuestionCacheService.instance;
  final _connectivity = ConnectivityService.instance;
  final _sync = OfflineSyncService.instance;
  StreamSubscription<String>? _cacheSubscription;
  StreamSubscription<InternetStatus>? _connectionSubscription;
  StreamSubscription<OfflineSyncResult>? _syncSubscription;
  Future<void>? _solvedRefresh;
  final Set<String> _searchedTopics = {};
  String? _syncedUid;
  Future<void> _loadQueue = Future<void>.value();
  int _requestId = 0;

  @override
  void initState() {
    super.initState();

    _listenToUser();
    _cacheSubscription = _sync.cacheChangedStream.listen((uid) {
      if (mounted && FirebaseAuth.instance.currentUser?.uid == uid) {
        _refreshFromCache();
      }
    });
    _connectionSubscription = _connectivity.statusStream.listen((status) {
      if (mounted) _refreshFromCache();
    });
    _syncSubscription = _sync.resultStream.listen((result) {
      if (mounted && result.uid == FirebaseAuth.instance.currentUser?.uid) {
        _refreshFromCache();
      }
    });
    _sync.setQuestionFetcher(_fetchReplacementQuestions);
    _loadRandomUnsolvedQuestions();
  }

  // ============================================================
  // USER DETAILS
  // ============================================================

  void _listenToUser() {
    final user = FirebaseAuth.instance.currentUser;

    if (user == null) return;

    _userSubscription = FirebaseFirestore.instance
        .collection('users')
        .doc(user.uid)
        .snapshots().listen((snapshot) {
      if (!mounted || !snapshot.exists) return;

      final data = snapshot.data();

      final name = data?['userName']?.toString().trim();

      final streak = _readInt(data?['streak']);

      setState(() {
        _userName =
            name != null && name.isNotEmpty ? name : 'Username';

        _streak = streak < 0 ? 0 : streak;
        _profileAvatar = ProfileAvatars.normalize(data?['profileAvatar']);
      });
    }, onError: (Object error) {
      debugPrint('User profile stream: $error');
    });
  }

  // Convert Firestore values safely into integers.
  int _readInt(dynamic value) {
    if (value is int) return value;
    if (value is num) return value.toInt();

    return int.tryParse(value?.toString() ?? '') ?? 0;
  }

  // ============================================================
  // LOAD RANDOM UNSOLVED QUESTIONS
  // ============================================================

  Future<void> _loadRandomUnsolvedQuestions() {
    _searchDebounce?.cancel();
    final request = ++_requestId;
    final topic = _selectedTopic;
    final difficulty = _selectedDifficulty;
    final status = _selectedStatus;
    final search = _searchController.text.trim();
    if (mounted) {
      setState(() {
        _isLoadingQuestions = true;
        _questionLoadError = null;
      });
    }
    _loadQueue = _loadQueue.then((_) async {
      if (!mounted || request != _requestId) return;
      await _loadBatch(request, topic, difficulty, status, search);
    });
    return _loadQueue;
  }

  CollectionReference<Map<String, dynamic>> _topicQuestions(String topic) =>
      FirebaseFirestore.instance.collection('Common_questions')
          .doc(topic).collection('questions');

  Map<String, dynamic> _questionData(
    String topic, QueryDocumentSnapshot<Map<String, dynamic>> doc,
  ) {
    final data = doc.data();
    final difficulty = (data['difficulty'] ?? '').toString();
    return {
      'documentId': doc.id,
      'number': (data['questionNo'] ?? '').toString(),
      'title': (data['title'] ?? 'Untitled Question').toString(),
      'description': (data['question'] ?? '').toString(),
      'topic': topic,
      'difficulty': difficulty.isEmpty ? 'Easy' : difficulty,
      'answerType': (data['answerType'] ?? '').toString(),
      'correctAnswer': (data['correctAnswer'] ?? '').toString(),
    };
  }

  bool _isDefaultView(String topic, String difficulty, String status,
      String search) => topic == 'All Topics' && difficulty == 'All' &&
      status == 'Unsolved' && search.isEmpty;

  Future<List<Map<String, dynamic>>> _readLocalView(String uid,
      String topic, String difficulty, String status, String search) async {
    final defaultView = _isDefaultView(topic, difficulty, status, search);
    if (defaultView) return _cache.loadActiveBatch(uid);
    return _cache.getFilteredQuestions(
      uid: uid, topic: topic, difficulty: difficulty, status: status,
      search: search, activeBatchOnly: !_connectivity.isOnline,
    );
  }

  void _refreshFromCache() {
    final request = _requestId;
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null) return;
    _loadQueue = _loadQueue.then((_) async {
      if (!mounted || request != _requestId ||
          FirebaseAuth.instance.currentUser?.uid != uid) return;
      try {
        final result = await _readLocalView(uid, _selectedTopic,
            _selectedDifficulty, _selectedStatus, _searchController.text.trim());
        if (!mounted || request != _requestId ||
            FirebaseAuth.instance.currentUser?.uid != uid) return;
        setState(() {
          _questions = result;
          _isLoadingQuestions = false;
          _questionLoadError = null;
        });
      } catch (error) {
        debugPrint('Cache refresh failed: $error');
      }
    });
  }

  Future<void> _refreshServerSolved(String uid) async {
    if (_syncedUid == uid) return;
    final running = _solvedRefresh;
    if (running != null) return running;
    final operation = _readServerSolved(uid);
    _solvedRefresh = operation;
    try {
      await operation;
    } finally {
      _solvedRefresh = null;
    }
  }

  Future<void> _readServerSolved(String uid) async {
    final snapshots = await Future.wait(Topics.all.map((t) =>
        FirebaseFirestore.instance.collection('users').doc(uid)
            .collection('solved').doc(t).collection('questions')
            .get(const GetOptions(source: Source.server))
            .timeout(const Duration(seconds: 10))));
    final ids = <String>{};
    for (var i = 0; i < Topics.all.length; i++) {
      for (final doc in snapshots[i].docs) {
        ids.add(_cache.createQuestionKey(Topics.all[i], doc.id));
      }
    }
    await _cache.reconcileConfirmedSolvedIds(uid, ids);
    _syncedUid = uid;
  }

  Future<List<Map<String, dynamic>>> _fetchReplacementQuestions({
    required String uid,
    required int requiredCount,
    required Set<String> excludedQuestionKeys,
  }) async {
    bool active() => mounted && _connectivity.isOnline &&
        FirebaseAuth.instance.currentUser?.uid == uid;
    if (requiredCount <= 0 || !active()) return [];
    await _refreshServerSolved(uid);
    final excluded = <String>{...excludedQuestionKeys,
      ...await _cache.loadSolvedIds(uid)};
    final result = <Map<String, dynamic>>[];
    void consider(Map<String, dynamic> question) {
      if (result.length < requiredCount && _cache.hasOfflineAnswer(question) &&
          excluded.add(_cache.questionKey(question))) {
        result.add(question);
      }
    }
    // Reuse eligible cached records before spending Firestore reads.
    final stored = await _cache.loadQuestions(uid);
    stored.shuffle(Random());
    for (final question in stored) {
      consider(question);
    }
    final topics = Topics.all.toList()..shuffle(Random());
    final cursors = <String, String>{};
    final exhausted = <String>{};
    while (active() && result.length < requiredCount &&
        exhausted.length < topics.length) {
      for (final topic in topics) {
        if (!active() || result.length >= requiredCount) break;
        if (exhausted.contains(topic)) continue;
        Query<Map<String, dynamic>> query =
            _topicQuestions(topic).orderBy(FieldPath.documentId);
        if (cursors.containsKey(topic)) {
          query = query.startAfter([cursors[topic]!]);
        }
        final page = await query.limit(min(5, requiredCount - result.length))
            .get(const GetOptions(source: Source.server))
            .timeout(const Duration(seconds: 10));
        if (!active()) return [];
        if (page.docs.isEmpty) {
          exhausted.add(topic);
          continue;
        }
        cursors[topic] = page.docs.last.id;
        for (final doc in page.docs) {
          consider(_questionData(topic, doc));
        }
      }
    }
    return active() ? result : [];
  }

  Future<void> _loadBatch(int request, String topic, String difficulty,
      String status, String search) async {
    final uid = FirebaseAuth.instance.currentUser?.uid;
    bool active() => mounted && request == _requestId &&
        FirebaseAuth.instance.currentUser?.uid == uid;
    if (uid == null) {
      if (active()) {
        setState(() {
          _questions = [];
          _isLoadingQuestions = false;
          _questionLoadError = 'Please log in to view questions.';
        });
      }
      return;
    }
    try {
      final local = await _readLocalView(uid, topic, difficulty, status, search);
      if (!active()) return;
      setState(() {
        _questions = local;
        _isLoadingQuestions = false;
        _questionLoadError = null;
      });
      if (!_connectivity.isInitialized) await _connectivity.initialize();
      if (!active()) return;
      if (!_connectivity.isOnline) return;
      if (_isDefaultView(topic, difficulty, status, search)) {
        // The coordinator alone owns active-batch removal and refill.
        await _sync.synchronize();
        final refreshed = await _cache.loadActiveBatch(uid);
        if (!active()) return;
        setState(() => _questions = refreshed);
      } else {
        await _loadOnlineFiltered(request, topic, difficulty, status, search);
      }
    } catch (error) {
      debugPrint('Question loading failed: $error');
      if (!active()) return;
      setState(() {
        _isLoadingQuestions = false;
        _questionLoadError = _questions.isEmpty
            ? 'Could not load questions. Please try again.' : null;
      });
    }
  }

  Future<void> _loadOnlineFiltered(int request, String topic, String difficulty,
      String status, String search) async {
    final user = FirebaseAuth.instance.currentUser;
    bool active() => mounted && _connectivity.isOnline && request == _requestId &&
        FirebaseAuth.instance.currentUser?.uid == user?.uid;
    if (user == null) {
      if (active()) setState(() {
        _questions = [];
        _isLoadingQuestions = false;
        _questionLoadError = 'Please log in to view questions.';
      });
      return;
    }
    final uid = user.uid;
    final topics = topic == 'All Topics' ? Topics.all.toList() : [topic];
    Future<List<Map<String, dynamic>>> filtered(String mode) =>
        _cache.getFilteredQuestions(uid: uid, topic: topic,
            difficulty: difficulty, status: mode, search: search);
    try {
      await _refreshServerSolved(uid);
      if (!active()) return;
      final solvedIds = await _cache.loadSolvedIds(uid);
      final stored = await _cache.loadQuestions(uid);
      final known = {for (final q in stored) _cache.questionKey(q)};

      // Full substring search is retained. Fetch each relevant topic at
      // most once per Home session, then search its local data.
      if (search.isNotEmpty) {
        for (final t in topics) {
          if (!active()) return;
          if (_searchedTopics.contains(t)) continue;
          final snapshot = await _topicQuestions(t)
              .get(const GetOptions(source: Source.server));
          await _cache.mergeQuestions(uid,
              snapshot.docs.map((d) => _questionData(t, d)).toList());
          _searchedTopics.add(t);
        }
      } else {
        // Refill unsolved questions first. Scan small pages and keep
        // every fetched question so other filters can reuse them.
        if (status != 'Solved') {
          final order = topics.toList()..shuffle(Random());
          final cursors = <String, String>{};
          for (final q in stored) {
            final t = q['topic'].toString();
            final id = q['documentId'].toString();
            if (!cursors.containsKey(t) || id.compareTo(cursors[t]!) > 0) {
              cursors[t] = id;
            }
          }
          final exhausted = <String>{};
          final wrapped = <String>{};
          while (active() && exhausted.length < order.length) {
            final count = (await filtered('Unsolved')).length;
            if (count >= QuestionCacheService.batchSize) break;
            for (final t in order) {
              if (!active()) return;
              if (exhausted.contains(t)) continue;
              final remaining = QuestionCacheService.batchSize -
                  (await filtered('Unsolved')).length;
              if (remaining <= 0) break;
              Query<Map<String, dynamic>> query = _topicQuestions(t)
                  .orderBy(FieldPath.documentId);
              if (cursors.containsKey(t)) {
                query = query.startAfter([cursors[t]!]);
              }
              final page = await query.limit(min(remaining, 5))
                  .get(const GetOptions(source: Source.server));
              if (page.docs.isEmpty) {
                if (wrapped.add(t) && cursors.containsKey(t)) {
                  cursors.remove(t);
                } else {
                  exhausted.add(t);
                }
                continue;
              }
              cursors[t] = page.docs.last.id;
              final fresh = <Map<String, dynamic>>[];
              for (final doc in page.docs) {
                final q = _questionData(t, doc);
                if (known.add(_cache.questionKey(q))) fresh.add(q);
              }
              if (fresh.isNotEmpty) await _cache.mergeQuestions(uid, fresh);
            }
          }
        }
        // Solved/Both: fetch missing question details by known solved ID,
        // without downloading the entire question bank.
        if (status != 'Unsolved') {
          final ids = solvedIds.toList()..shuffle(Random());
          for (final t in topics) {
            for (final key in ids) {
              if (!active()) return;
              if ((await filtered(status)).length >=
                  QuestionCacheService.batchSize) break;
              if (known.contains(key)) continue;
              // The cache service encodes keys as JSON [topic, documentId].
              final parts = jsonDecode(key) as List;
              if (parts[0] != t) continue;
              final doc = await _topicQuestions(t).doc(parts[1].toString())
                  .get(const GetOptions(source: Source.server));
              known.add(key);
              if (!doc.exists) continue;
              final data = doc.data()!;
              final d = (data['difficulty'] ?? '').toString();
              await _cache.mergeQuestions(uid, [{
                'documentId': doc.id,
                'number': (data['questionNo'] ?? '').toString(),
                'title': (data['title'] ?? 'Untitled Question').toString(),
                'description': (data['question'] ?? '').toString(),
                'topic': t,
                'difficulty': d.isEmpty ? 'Easy' : d,
                'answerType': (data['answerType'] ?? '').toString(),
      'correctAnswer': (data['correctAnswer'] ?? '').toString(),
              }]);
            }
          }
        }
      }
      final result = await filtered(status);
      if (!active()) return;
      setState(() {
        _questions = result;
        _isLoadingQuestions = false;
        _questionLoadError = null;
      });
    } catch (error, stackTrace) {
      debugPrint('Error loading questions: $error');
      debugPrintStack(stackTrace: stackTrace);
      if (!mounted || request != _requestId) return;
      List<Map<String, dynamic>> fallback = [];
      try { fallback = await _readLocalView(uid, topic, difficulty, status, search); } catch (_) {}
      if (!mounted || request != _requestId) return;
      setState(() {
        _questions = fallback;
        _isLoadingQuestions = false;
        _questionLoadError = fallback.isEmpty
            ? 'Could not load questions. Please try again.' : null;
      });
    }
  }

  Future<void> _refreshVisibleSolvedStatuses(
      Map<String, dynamic> question) async {
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null) return;
    final topic = question['topic'].toString();
    final id = question['documentId'].toString();
    try {
      final solved = await _cache.isQuestionSolved(
          uid: uid, topic: topic, documentId: id);
      if (!mounted || FirebaseAuth.instance.currentUser?.uid != uid) return;
      setState(() {
        for (final q in _questions) {
          if (q['topic'] == topic && q['documentId'] == id) {
            q['isSolved'] = solved;
          }
        }
      });
      if (_connectivity.isOnline) {
        unawaited(_sync.synchronize().then<void>((_) {}, onError: (Object e) {
          debugPrint('Synchronization request failed: $e');
        }));
      }
    } catch (error) {
      debugPrint('Error refreshing solved status: $error');
    }
  }

  void _onSearchChanged(String value) {
    ++_requestId;
    _searchDebounce?.cancel();
    _searchDebounce = Timer(
      const Duration(milliseconds: 450),
      _loadRandomUnsolvedQuestions,
    );
    setState(() {});
  }

  @override
  void dispose() {
    _searchDebounce?.cancel();
    _userSubscription?.cancel();
    _cacheSubscription?.cancel();
    _connectionSubscription?.cancel();
    _syncSubscription?.cancel();
    _sync.clearQuestionFetcher();
    _searchController.dispose();
    super.dispose();
  }

  // ============================================================
  // FILTER QUESTIONS
  // ============================================================

  List<Map<String, dynamic>> get _filteredQuestions => _questions;

  // ============================================================
  // MAIN BUILD
  // ============================================================

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFF7F8FC),
      body: SafeArea(
        child: CustomScrollView(
          physics: const BouncingScrollPhysics(),
          slivers: [
            SliverToBoxAdapter(child: _buildHeader()),
            SliverToBoxAdapter(child: _buildGreeting()),
            SliverToBoxAdapter(child: _buildSearchBar()),
            SliverToBoxAdapter(child: _buildQuestionsTitle()),
            _buildQuestionList(),
            const SliverToBoxAdapter(
              child: SizedBox(height: 30),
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
      padding: const EdgeInsets.fromLTRB(20, 14, 16, 14),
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
          SizedBox(
           width: 38,
           height: 38,
            child: Image.asset(
             'assets/app_icon.png',
              fit: BoxFit.cover,
            ),
          ),

          const SizedBox(width: 12),

          const Expanded(
            child: Text(
              'ForwardAPT',
              style: TextStyle(
                color: Color(0xFF171923),
                fontSize: 21,
                fontWeight: FontWeight.w800,
              ),
            ),
          ),

          GestureDetector(
            onTap: _showStreakDialog,
            child: Container(
              padding: const EdgeInsets.symmetric(
                horizontal: 13,
                vertical: 10,
              ),
              decoration: BoxDecoration(
                color: const Color(0xFFFFF5E8),
                borderRadius: BorderRadius.circular(24),
              ),
              child: Row(
                children: [
                  const Text('🔥'),
                  const SizedBox(width: 5),
                  Text(
                    '$_streak',
                    style: const TextStyle(
                      color: Color(0xFFB45309),
                      fontSize: 14,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ],
              ),
            ),
          ),

          const SizedBox(width: 10),

          GestureDetector(
            onTap: () {
              Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (context) => const ProfileScreen(),
                ),
              );
            },
            child: Container(
              width: 46,
              height: 46,
              decoration: BoxDecoration(
                color: const Color(0xFFF0EEFF),
                shape: BoxShape.circle,
                border: Border.all(
                  color: const Color(0xFFDCD8FF),
                ),
              ),
              child: UserProfileAvatar(
                username: _userName,
                avatarId: _profileAvatar,
                size: 44,
              ),
            ),
          ),
        ],
      ),
    );
  }

  // ============================================================
  // GREETING
  // ============================================================

  Widget _buildGreeting() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 28, 20, 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Hello, $_userName 👋',
            style: const TextStyle(
              color: Color(0xFF171923),
              fontSize: 28,
              fontWeight: FontWeight.w800,
            ),
          ),

          const SizedBox(height: 8),

          Text(
            'Ready to sharpen your aptitude skills today?',
            style: TextStyle(
              color: Colors.grey.shade600,
              fontSize: 15,
              height: 1.4,
            ),
          ),

        ],
      ),
    );
  }

  // ============================================================
  // SEARCH BAR AND FILTER BUTTON
  // ============================================================

  Widget _buildSearchBar() {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20),
      child: Row(
        children: [
          Expanded(
            child: Container(
              height: 54,
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(15),
                border: Border.all(
                  color: const Color(0xFFE0E1E7),
                ),
              ),
              child: TextField(
                controller: _searchController,
                onChanged: _onSearchChanged,
                decoration: InputDecoration(
                  hintText: 'Search questions...',
                  hintStyle: const TextStyle(
                    color: Color(0xFF9A9DA8),
                    fontSize: 14,
                  ),
                  prefixIcon: const Icon(
                    Icons.search_rounded,
                    color: Color(0xFF777A87),
                    size: 27,
                  ),
                  suffixIcon: _searchController.text.isNotEmpty
                      ? IconButton(
                          onPressed: () {
                            _searchController.clear();
                            _loadRandomUnsolvedQuestions();
                          },
                          icon: const Icon(
                            Icons.close_rounded,
                            size: 19,
                          ),
                        )
                      : null,
                  border: InputBorder.none,
                  contentPadding: const EdgeInsets.symmetric(
                    vertical: 17,
                  ),
                ),
              ),
            ),
          ),

          const SizedBox(width: 12),

          GestureDetector(
            onTap: _showFilterSheet,
            child: Container(
              width: 54,
              height: 54,
              decoration: BoxDecoration(
                color: const Color(0xFF4F46E5),
                borderRadius: BorderRadius.circular(15),
              ),
              child: const Icon(
                Icons.tune_rounded,
                color: Colors.white,
                size: 25,
              ),
            ),
          ),
        ],
      ),
    );
  }

  // ============================================================
  // QUESTIONS TITLE
  // ============================================================

  Widget _buildQuestionsTitle() {
    final hasFilter = _selectedDifficulty != 'All' ||
        _selectedTopic != 'All Topics' || _selectedStatus != 'Unsolved';

    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 28, 20, 14),
      child: Row(
        children: [
          const Expanded(
            child: Text(
              'Questions',
              style: TextStyle(
                color: Color(0xFF171923),
                fontSize: 21,
                fontWeight: FontWeight.w800,
              ),
            ),
          ),

          if (!_isLoadingQuestions && _questionLoadError == null)
            Text(
              '${_filteredQuestions.length} shown',
              style: const TextStyle(
                color: Color(0xFF858894),
                fontSize: 12,
              ),
            ),

          if (hasFilter)
            TextButton(
              onPressed: () {
                setState(() {
                  _selectedDifficulty = 'All';
                  _selectedTopic = 'All Topics';
                  _selectedStatus = 'Unsolved';
                });
                _loadRandomUnsolvedQuestions();
              },
              child: const Text('Clear filters'),
            ),
        ],
      ),
    );
  }

  // ============================================================
  // QUESTION LIST
  // ============================================================

  Widget _buildQuestionList() {
    if (_isLoadingQuestions) {
      return const SliverToBoxAdapter(
        child: Padding(
          padding: EdgeInsets.all(45),
          child: Center(
            child: CircularProgressIndicator(
              color: Color(0xFF4F46E5),
            ),
          ),
        ),
      );
    }

    if (_questionLoadError != null) {
      return SliverToBoxAdapter(
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Container(
            padding: const EdgeInsets.all(24),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(18),
            ),
            child: Column(
              children: [
                const Icon(
                  Icons.cloud_off_rounded,
                  size: 44,
                  color: Color(0xFF858894),
                ),

                const SizedBox(height: 12),

                Text(
                  _questionLoadError!,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    color: Color(0xFF353743),
                    fontSize: 14,
                  ),
                ),

                const SizedBox(height: 14),

                ElevatedButton(
                  onPressed: _loadRandomUnsolvedQuestions,
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF4F46E5),
                    foregroundColor: Colors.white,
                  ),
                  child: const Text('Try Again'),
                ),
              ],
            ),
          ),
        ),
      );
    }

    final questions = _filteredQuestions;

    if (questions.isEmpty) {
      return SliverToBoxAdapter(
        child: _buildEmptyState(),
      );
    }

    return SliverPadding(
      padding: const EdgeInsets.symmetric(horizontal: 20),
      sliver: SliverList(
        delegate: SliverChildBuilderDelegate(
          (context, index) {
            return Padding(
              padding: const EdgeInsets.only(bottom: 14),
              child: _buildQuestionCard(questions[index]),
            );
          },
          childCount: questions.length,
        ),
      ),
    );
  }

  // ============================================================
  // QUESTION CARD
  // ============================================================

  Widget _buildQuestionCard(Map<String, dynamic> question) {
    final difficulty = question['difficulty'].toString();

    Color difficultyColor;
    Color difficultyBackground;

    switch (difficulty) {
      case 'Easy':
        difficultyColor = const Color(0xFF15803D);
        difficultyBackground = const Color(0xFFDCFCE7);
        break;

      case 'Medium':
        difficultyColor = const Color(0xFFB45309);
        difficultyBackground = const Color(0xFFFFF4C7);
        break;

      default:
        difficultyColor = const Color(0xFFDC2626);
        difficultyBackground = const Color(0xFFFEE2E2);
    }

    return GestureDetector(
      onTap: () async {
        await Navigator.push(
          context,
          MaterialPageRoute(
            builder: (context) => QuestionDetailedViewScreen(
              questionId: question['documentId'].toString(),
              questionNo: int.tryParse(
                    question['number'].toString(),
                  ) ??
                  0,
              title: question['title'].toString(),
              question: question['description'].toString(),
              topic: question['topic'].toString(),
              difficulty: question['difficulty'].toString(),
              answerType: question['answerType'].toString(),
            ),
          ),
        );

        // Refresh only the solved labels when returning.
        // Keep the current list visible even if the selected filter is
        // "Unsolved". The next filter/search refresh applies the filter again.
        if (mounted) {
          _loadQueue = _loadQueue.then((_) =>
              _refreshVisibleSolvedStatuses(question));
          await _loadQueue;
        }
      },
      child: Container(
        padding: const EdgeInsets.all(18),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(
            color: const Color(0xFFE5E6EB),
          ),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.025),
              blurRadius: 8,
              offset: const Offset(0, 3),
            ),
          ],
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 11,
                    vertical: 7,
                  ),
                  decoration: BoxDecoration(
                    color: const Color(0xFFEDEBFF),
                    borderRadius: BorderRadius.circular(9),
                  ),
                  child: Text(
                    'Q${question['number']}',
                    style: const TextStyle(
                      color: Color(0xFF4F46E5),
                      fontSize: 12,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),

                Expanded(
                  child: question['isSolved'] == true
                      ? const Center(
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                Icons.check_circle_rounded,
                                color: Color(0xFF16A34A),
                                size: 14,
                              ),
                              SizedBox(width: 5),
                              Text(
                                'Solved',
                                style: TextStyle(
                                  color: Color(0xFF15803D),
                                  fontSize: 11,
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                            ],
                          ),
                        )
                      : const SizedBox.shrink(),
                ),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 9,
                    vertical: 7,
                  ),
                  decoration: BoxDecoration(
                    color: difficultyBackground,
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Text(
                    difficulty,
                    style: TextStyle(
                      color: difficultyColor,
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ],
            ),

            const SizedBox(height: 16),

            Text(
              question['title'].toString(),
              style: const TextStyle(
                color: Color(0xFF171923),
                fontSize: 17,
                fontWeight: FontWeight.w700,
              ),
            ),

            const SizedBox(height: 7),

            Text(
              question['description'].toString(),
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                color: Color(0xFF777A87),
                fontSize: 13,
                height: 1.45,
              ),
            ),

            const SizedBox(height: 15),

            Row(
              children: [
                const Icon(
                  Icons.category_outlined,
                  size: 16,
                  color: Color(0xFF858894),
                ),

                const SizedBox(width: 6),

                Expanded(
                  child: Text(
                    question['topic'].toString(),
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: Color(0xFF777A87),
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),

                if (question['isSolved'] == true) ...[
                  const Icon(
                    Icons.check_rounded,
                    size: 15,
                    color: Color(0xFF15803D),
                  ),
                  const SizedBox(width: 4),
                  const Text(
                    'Completed',
                    style: TextStyle(
                      color: Color(0xFF15803D),
                      fontSize: 12,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ],
              ],
            ),
          ],
        ),
      ),
    );
  }

  // ============================================================
  // EMPTY STATE
  // ============================================================

  Widget _buildEmptyState() {
    final message = _questions.isEmpty
        ? 'No questions match your current filters or search.'
        : 'Try another search or change your filters.';

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20),
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(
          horizontal: 20,
          vertical: 40,
        ),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(
            color: const Color(0xFFE5E6EB),
          ),
        ),
        child: Column(
          children: [
            const Icon(
              Icons.search_off_rounded,
              size: 48,
              color: Color(0xFFB0B3BE),
            ),

            const SizedBox(height: 14),

            const Text(
              'No questions found',
              style: TextStyle(
                color: Color(0xFF252733),
                fontSize: 17,
                fontWeight: FontWeight.w700,
              ),
            ),

            const SizedBox(height: 6),

            Text(
              message,
              textAlign: TextAlign.center,
              style: const TextStyle(
                color: Color(0xFF858894),
                fontSize: 13,
              ),
            ),

            if (_questions.isEmpty) ...[
              const SizedBox(height: 16),

              OutlinedButton(
                onPressed: _loadRandomUnsolvedQuestions,
                child: const Text('Load Again'),
              ),
            ],
          ],
        ),
      ),
    );
  }

  // ============================================================
  // FILTER SHEET
  // ============================================================

  void _showFilterSheet() {
    String tempDifficulty = _selectedDifficulty;
    String tempTopic = _selectedTopic;
    String tempStatus = _selectedStatus;

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (sheetContext) {
        return StatefulBuilder(
          builder: (context, setSheetState) {
            return Container(
              padding: EdgeInsets.fromLTRB(
                20, 20, 20,
                MediaQuery.of(context).viewInsets.bottom + 24,
              ),
              decoration: const BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.vertical(
                  top: Radius.circular(26),
                ),
              ),
              child: SafeArea(
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      HomeFilterWidget(
                        topics: Topics.all,
                        selectedTopic: tempTopic,
                        selectedDifficulty: tempDifficulty,
                        selectedStatus: tempStatus,
                        onTopicChanged: (value) {
                          setSheetState(() => tempTopic = value);
                        },
                        onDifficultyChanged: (value) {
                          setSheetState(() => tempDifficulty = value);
                        },
                        onStatusChanged: (value) {
                          setSheetState(() => tempStatus = value);
                        },
                      ),
                      const SizedBox(height: 18),
                      SizedBox(
                        width: double.infinity,
                        height: 50,
                        child: ElevatedButton(
                          onPressed: () {
                            setState(() {
                              _selectedTopic = tempTopic;
                              _selectedDifficulty = tempDifficulty;
                              _selectedStatus = tempStatus;
                            });
                            Navigator.pop(sheetContext);
                            _loadRandomUnsolvedQuestions();
                          },
                          style: ElevatedButton.styleFrom(
                            backgroundColor: const Color(0xFF4F46E5),
                            foregroundColor: Colors.white,
                            elevation: 0,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(13),
                            ),
                          ),
                          child: const Text(
                            'Apply Filters',
                            style: TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            );
          },
        );
      },
    );
  }

  // ============================================================
  // FILTER CHIP
  // ============================================================

  Widget _filterChip({
    required String label,
    required bool selected,
    required VoidCallback onTap,
  }) {
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        padding: const EdgeInsets.symmetric(
          horizontal: 15,
          vertical: 9,
        ),
        decoration: BoxDecoration(
          color: selected
              ? const Color(0xFF4F46E5)
              : const Color(0xFFF4F4F7),
          borderRadius: BorderRadius.circular(20),
        ),
        child: Text(
          label,
          style: TextStyle(
            color: selected
                ? Colors.white
                : const Color(0xFF656875),
            fontSize: 12,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
    );
  }

  // ============================================================
  // SMALL TAG
  // ============================================================

  Widget _smallTag(IconData icon, String text) {
    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: 10,
        vertical: 7,
      ),
      decoration: BoxDecoration(
        color: const Color(0xFFF5F5F8),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            icon,
            size: 14,
            color: const Color(0xFF777A87),
          ),

          const SizedBox(width: 5),

          Text(
            text,
            style: const TextStyle(
              color: Color(0xFF666975),
              fontSize: 11,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }

  // ============================================================
  // STREAK DIALOG
  // ============================================================

  void _showStreakDialog() {
    showDialog(
      context: context,
      builder: (dialogContext) {
        return AlertDialog(
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(20),
          ),
          title: Row(
            children: [
              const Text(
                '🔥',
                style: TextStyle(fontSize: 25),
              ),

              const SizedBox(width: 8),

              Text(
                '$_streak Day Streak',
                style: const TextStyle(
                  fontSize: 19,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ],
          ),
          content: Text(
            _streak == 0
                ? 'Start solving questions today to build your streak! Keep moving forward 🚀'
                : 'You have solved questions for $_streak days in a row. Keep your streak alive!',
            style: const TextStyle(
              color: Color(0xFF686B77),
              height: 1.5,
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text(
                'Keep Going',
                style: TextStyle(
                  color: Color(0xFF4F46E5),
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}
