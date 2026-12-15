
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';

import '../services/custom_test_session_service.dart';

class CustomTestQuestionsScreen extends StatefulWidget {
  final CustomTestSessionService session;
  final VoidCallback onExit;
  final ValueChanged<String> onQuestionSelected;

  const CustomTestQuestionsScreen({
    super.key,
    required this.session,
    required this.onExit,
    required this.onQuestionSelected,
  });

  @override
  State<CustomTestQuestionsScreen> createState() =>
      _CustomTestQuestionsScreenState();
}

class _CustomTestQuestionsScreenState
    extends State<CustomTestQuestionsScreen> {
  static const Color _primary = Color(0xFF4F46E5);
  static const Color _background = Color(0xFFF7F8FC);
  static const Color _text = Color(0xFF171923);
  static const Color _muted = Color(0xFF777A87);
  static const Color _green = Color(0xFF15803D);
  static const Color _red = Color(0xFFDC2626);

  final TextEditingController _searchController =
      TextEditingController();

  final Map<String, Map<String, dynamic>> _questionDetails = {};

  final Set<String> _loadingQuestions = {};
  final Set<String> _failedQuestions = {};

  bool _endingTest = false;

  CustomTestSessionService get _session => widget.session;

  // ==========================================================
  // INITIALIZATION
  // ==========================================================

  @override
  void initState() {
    super.initState();

    _session.addListener(_onSessionChanged);

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _session.initialize();
      _onSessionChanged();
    });
  }

  @override
  void didUpdateWidget(
    covariant CustomTestQuestionsScreen oldWidget,
  ) {
    super.didUpdateWidget(oldWidget);

    if (!identical(oldWidget.session, widget.session)) {
      oldWidget.session.removeListener(_onSessionChanged);

      _questionDetails.clear();
      _loadingQuestions.clear();
      _failedQuestions.clear();

      _session.addListener(_onSessionChanged);

      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        _session.initialize();
        _onSessionChanged();
      });
    }
  }

  void _onSessionChanged() {
    if (!mounted) return;

    _loadMissingQuestions();

    setState(() {});
  }

  // ==========================================================
  // LOAD ORIGINAL QUESTION DETAILS
  // ==========================================================

  void _loadMissingQuestions() {
    if (_session.isLoading || _session.error != null) {
      return;
    }

    for (final question in _session.questions) {
      final id = question['id'].toString();

      if (_questionDetails.containsKey(id) ||
          _loadingQuestions.contains(id) ||
          _failedQuestions.contains(id)) {
        continue;
      }

      _loadQuestion(id);
    }
  }

  Future<void> _loadQuestion(String questionId) async {
    final currentSession = _session;

    _loadingQuestions.add(questionId);

    try {
      final details = await currentSession.loadQuestionDetails(
        questionId,
      );

      if (!mounted ||
          !identical(currentSession, _session)) {
        return;
      }

      setState(() {
        _questionDetails[questionId] = details;
        _loadingQuestions.remove(questionId);
        _failedQuestions.remove(questionId);
      });
    } catch (_) {
      if (!mounted ||
          !identical(currentSession, _session)) {
        return;
      }

      setState(() {
        _loadingQuestions.remove(questionId);
        _failedQuestions.add(questionId);
      });
    }
  }

  void _retryQuestion(String questionId) {
    if (_loadingQuestions.contains(questionId)) return;

    setState(() {
      _failedQuestions.remove(questionId);
    });

    _loadQuestion(questionId);
  }

  // ==========================================================
  // PREPARE QUESTION DATA
  // ==========================================================

  List<Map<String, dynamic>> _prepareQuestions() {
    return _session.questions.map((question) {
      final id = question['id'].toString();

      final details = _questionDetails[id];

      final reference = question['questionRef'];

      String topic = 'General';

      if (reference is DocumentReference) {
        final topicDocument = reference.parent.parent;

        if (topicDocument != null) {
          topic = topicDocument.id;
        }
      }

      final storedTopic =
          (details?['topic'] ?? '').toString().trim();

      if (storedTopic.isNotEmpty) {
        topic = storedTopic;
      }

      final penaltyValue = question['penaltyCount'];

      final penalty = penaltyValue is num
          ? penaltyValue.toInt()
          : int.tryParse(
                penaltyValue?.toString() ?? '',
              ) ??
              0;

      return <String, dynamic>{
        'documentId': id,
        'number': id,
        'title': details?['title'] ?? 'Loading question...',
        'description': details?['question'] ?? '',
        'topic': topic,
        'difficulty': question['difficulty'] ?? 'Easy',
        'answerType': details?['answerType'] ?? '',
        'status': question['status'] ?? 'Unsolved',
        'penalty': penalty < 0 ? 0 : penalty,
        'isLoading': details == null &&
            !_failedQuestions.contains(id),
        'hasError': _failedQuestions.contains(id),
      };
    }).toList();
  }

  // ==========================================================
  // SEARCH QUESTIONS
  // ==========================================================

  List<Map<String, dynamic>> _searchQuestions(
    List<Map<String, dynamic>> questions,
  ) {
    final search =
        _searchController.text.trim().toLowerCase();

    if (search.isEmpty) return questions;

    return questions.where((question) {
      final title =
          question['title'].toString().toLowerCase();

      final description =
          question['description'].toString().toLowerCase();

      final topic =
          question['topic'].toString().toLowerCase();

      final number =
          question['number'].toString().toLowerCase();

      final difficulty =
          question['difficulty'].toString().toLowerCase();

      return title.contains(search) ||
          description.contains(search) ||
          topic.contains(search) ||
          number.contains(search) ||
          difficulty.contains(search);
    }).toList();
  }

  // ==========================================================
  // END TEST
  // ==========================================================

  Future<void> _confirmEndTest() async {
    if (_endingTest ||
        _session.isWriting ||
        !_session.isRunning) {
      return;
    }

    final confirmed = await showDialog<bool>(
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
              Icon(
                Icons.warning_amber_rounded,
                color: _red,
                size: 28,
              ),
              SizedBox(width: 10),
              Expanded(
                child: Text(
                  'End Test?',
                  style: TextStyle(
                    color: _text,
                    fontSize: 20,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
            ],
          ),
          content: const Text(
            'Are you sure you want to end this test?\n\n'
            'Your current score and progress will be saved. '
            'You cannot submit any more answers after ending '
            'the test.',
            style: TextStyle(
              color: _muted,
              fontSize: 14,
              height: 1.5,
            ),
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
                backgroundColor: _red,
                foregroundColor: Colors.white,
              ),
              onPressed: () {
                Navigator.pop(dialogContext, true);
              },
              child: const Text('End Test'),
            ),
          ],
        );
      },
    );

    if (!mounted || confirmed != true) return;

    if (!_session.isRunning ||
        _session.isWriting ||
        _endingTest) {
      return;
    }

    setState(() {
      _endingTest = true;
    });

    try {
      await _session.endTest();

      if (!mounted) return;

      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Test completion saved successfully.',
          ),
          backgroundColor: _green,
        ),
      );
    } catch (_) {
      if (!mounted) return;

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            _session.writeError ??
                'Could not end the test. Please try again.',
          ),
          backgroundColor: _red,
        ),
      );
    } finally {
      if (mounted) {
        setState(() {
          _endingTest = false;
        });
      }
    }
  }

  // ==========================================================
  // MAIN BUILD
  // ==========================================================

  @override
  Widget build(BuildContext context) {
    return Container(
      color: _background,
      child: SafeArea(
        bottom: false,
        child: Column(
          children: [
            _buildHeader(),
            Expanded(
              child: _buildBody(),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildBody() {
    if (_session.error != null) {
      return _buildErrorState(
        _session.error!,
      );
    }

    if (_session.isLoading) {
      return const Center(
        child: CircularProgressIndicator(
          color: _primary,
        ),
      );
    }

    final allQuestions = _prepareQuestions();

    final questions = _searchQuestions(allQuestions);

    return CustomScrollView(
      physics: const BouncingScrollPhysics(),
      slivers: [
        SliverToBoxAdapter(
          child: _buildTestInformation(),
        ),
        SliverToBoxAdapter(
          child: _buildSearchBar(),
        ),
        SliverToBoxAdapter(
          child: _buildQuestionsTitle(
            questions.length,
          ),
        ),
        _buildQuestionList(questions),
        const SliverToBoxAdapter(
          child: SizedBox(height: 28),
        ),
      ],
    );
  }

  // ==========================================================
  // HEADER
  // ==========================================================

  Widget _buildHeader() {
    return Container(
      padding: const EdgeInsets.fromLTRB(
        20,
        14,
        12,
        14,
      ),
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
          Image.asset(
            'assets/app_icon.png',
            width: 38,
            height: 38,
            fit: BoxFit.cover,
          ),
          const SizedBox(width: 12),
          const Expanded(
            child: Text(
              'Custom Test Questions',
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: _text,
                fontSize: 19,
                fontWeight: FontWeight.w800,
              ),
            ),
          ),
          IconButton(
            tooltip: 'Exit test',
            onPressed: _endingTest || _session.isWriting
                ? null
                : widget.onExit,
            icon: const Icon(
              Icons.exit_to_app_rounded,
              color: _primary,
              size: 25,
            ),
          ),
        ],
      ),
    );
  }

  // ==========================================================
  // TEST ID AND COUNTDOWN
  // ==========================================================

  Widget _buildTestInformation() {
    final completed = _session.isCompleted;

    final urgent =
        _session.isRunning &&
        _session.remainingSeconds <= 300;

    final timerColor = completed
        ? _green
        : urgent
            ? _red
            : _primary;

    return Padding(
      padding: const EdgeInsets.fromLTRB(
        20,
        20,
        20,
        18,
      ),
      child: Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: const Color(0xFFE5E6EB),
          ),
        ),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment:
                    CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Test ID',
                    style: TextStyle(
                      color: _muted,
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 7),
                  Text(
                    _session.testId,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: _text,
                      fontSize: 18,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 12),
            Column(
              crossAxisAlignment:
                  CrossAxisAlignment.end,
              children: [
                Text(
                  completed
                      ? 'Test Status'
                      : 'Remaining Time',
                  style: const TextStyle(
                    color: _muted,
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 6),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      completed
                          ? Icons.check_circle_rounded
                          : Icons.timer_outlined,
                      color: timerColor,
                      size: 21,
                    ),
                    const SizedBox(width: 6),
                    Text(
                      completed
                          ? 'Completed'
                          : _session.formattedRemainingTime,
                      style: TextStyle(
                        color: timerColor,
                        fontSize: completed ? 16 : 23,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  // ==========================================================
  // SEARCH BAR
  // ==========================================================

  Widget _buildSearchBar() {
    return Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: 20,
      ),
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
          onChanged: (_) {
            setState(() {});
          },
          decoration: InputDecoration(
            hintText: 'Search custom test questions...',
            hintStyle: const TextStyle(
              color: Color(0xFF9A9DA8),
              fontSize: 13,
            ),
            prefixIcon: const Icon(
              Icons.search_rounded,
              color: _muted,
              size: 26,
            ),
            suffixIcon: _searchController.text.isNotEmpty
                ? IconButton(
                    onPressed: () {
                      _searchController.clear();
                      setState(() {});
                    },
                    icon: const Icon(
                      Icons.close_rounded,
                      size: 19,
                    ),
                  )
                : null,
            border: InputBorder.none,
            contentPadding:
                const EdgeInsets.symmetric(
              vertical: 17,
            ),
          ),
        ),
      ),
    );
  }

  // ==========================================================
  // QUESTIONS TITLE AND END TEST BUTTON
  // ==========================================================

  Widget _buildQuestionsTitle(int count) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        24,
        24,
        20,
        14,
      ),
      child: Row(
        children: [
          Expanded(
            child: Wrap(
              spacing: 8,
              runSpacing: 4,
              crossAxisAlignment:
                  WrapCrossAlignment.center,
              children: [
                const Text(
                  'Questions',
                  style: TextStyle(
                    color: _text,
                    fontSize: 21,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                Text(
                  '$count shown',
                  style: const TextStyle(
                    color: Color(0xFF858894),
                    fontSize: 12,
                  ),
                ),
              ],
            ),
          ),
          if (_session.isRunning) ...[
            const SizedBox(width: 8),
            OutlinedButton(
              onPressed: _endingTest ||
                      _session.isWriting
                  ? null
                  : _confirmEndTest,
              style: OutlinedButton.styleFrom(
                foregroundColor: _red,
                side: const BorderSide(
                  color: _red,
                ),
                padding:
                    const EdgeInsets.symmetric(
                  horizontal: 13,
                  vertical: 10,
                ),
                shape: RoundedRectangleBorder(
                  borderRadius:
                      BorderRadius.circular(10),
                ),
              ),
              child: _endingTest
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: _red,
                      ),
                    )
                  : const Text(
                      'End Test',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
            ),
          ],
        ],
      ),
    );
  }

  // ==========================================================
  // QUESTION LIST
  // ==========================================================

  Widget _buildQuestionList(
    List<Map<String, dynamic>> questions,
  ) {
    if (questions.isEmpty) {
      return SliverToBoxAdapter(
        child: Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: 20,
          ),
          child: Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(
              horizontal: 20,
              vertical: 38,
            ),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(18),
              border: Border.all(
                color: const Color(0xFFE5E6EB),
              ),
            ),
            child: const Column(
              children: [
                Icon(
                  Icons.search_off_rounded,
                  size: 46,
                  color: Color(0xFFB0B3BE),
                ),
                SizedBox(height: 13),
                Text(
                  'No questions found',
                  style: TextStyle(
                    color: Color(0xFF252733),
                    fontSize: 17,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                SizedBox(height: 6),
                Text(
                  'Try another search.',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: Color(0xFF858894),
                    fontSize: 13,
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    return SliverPadding(
      padding: const EdgeInsets.symmetric(
        horizontal: 20,
      ),
      sliver: SliverList(
        delegate: SliverChildBuilderDelegate(
          (context, index) {
            final question = questions[index];

            final id =
                question['documentId'].toString();

            final isLoading =
                question['isLoading'] == true;

            final hasError =
                question['hasError'] == true;

            return Padding(
              key: ValueKey(id),
              padding: const EdgeInsets.only(
                bottom: 14,
              ),
              child: Material(
                color: Colors.transparent,
                child: InkWell(
                  borderRadius:
                      BorderRadius.circular(18),
                  onTap: isLoading
                      ? null
                      : hasError
                          ? () => _retryQuestion(id)
                          : () {
                              widget.onQuestionSelected(
                                id,
                              );
                            },
                  child: _buildQuestionCard(
                    question,
                  ),
                ),
              ),
            );
          },
          childCount: questions.length,
        ),
      ),
    );
  }

  // ==========================================================
  // QUESTION CARD
  // ==========================================================

  Widget _buildQuestionCard(
    Map<String, dynamic> question,
  ) {
    final id =
        question['documentId'].toString();

    final difficulty =
        question['difficulty'].toString();

    final isSolved =
        question['status'] == 'Solved';

    final penalty =
        question['penalty'] as int;

    final isLoading =
        question['isLoading'] == true;

    final hasError =
        question['hasError'] == true;

    Color difficultyColor;
    Color difficultyBackground;

    switch (difficulty.toLowerCase()) {
      case 'easy':
        difficultyColor =
            const Color(0xFF15803D);
        difficultyBackground =
            const Color(0xFFDCFCE7);
        break;

      case 'medium':
        difficultyColor =
            const Color(0xFFB45309);
        difficultyBackground =
            const Color(0xFFFFF4C7);
        break;

      default:
        difficultyColor =
            const Color(0xFFDC2626);
        difficultyBackground =
            const Color(0xFFFEE2E2);
    }

    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: const Color(0xFFE5E6EB),
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(
              alpha: 0.025,
            ),
            blurRadius: 8,
            offset: const Offset(0, 3),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment:
            CrossAxisAlignment.start,
        children: [
          // Question ID, solved status and penalty.
          Row(
            children: [
              Container(
                padding:
                    const EdgeInsets.symmetric(
                  horizontal: 11,
                  vertical: 7,
                ),
                decoration: BoxDecoration(
                  color: difficultyBackground,
                  borderRadius:
                      BorderRadius.circular(9),
                ),
                child: Text(
                  id,
                  style: TextStyle(
                    color: difficultyColor,
                    fontSize: 12,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
              const Spacer(),
              if (isSolved)
                const Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.check_circle_rounded,
                      color: Color(0xFF16A34A),
                      size: 15,
                    ),
                    SizedBox(width: 4),
                    Text(
                      'Solved',
                      style: TextStyle(
                        color: _green,
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                ),
              const Spacer(),
              if (penalty > 0)
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(
                      Icons.warning_amber_rounded,
                      color: _red,
                      size: 15,
                    ),
                    const SizedBox(width: 4),
                    Text(
                      'Penalty $penalty',
                      style: const TextStyle(
                        color: _red,
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                ),
            ],
          ),

          const SizedBox(height: 16),

          // Question loading state.
          if (isLoading)
            const Padding(
              padding: EdgeInsets.symmetric(
                vertical: 12,
              ),
              child: Row(
                children: [
                  SizedBox(
                    width: 17,
                    height: 17,
                    child: CircularProgressIndicator(
                      color: _primary,
                      strokeWidth: 2,
                    ),
                  ),
                  SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      'Loading question...',
                      style: TextStyle(
                        color: _muted,
                        fontSize: 13,
                      ),
                    ),
                  ),
                ],
              ),
            )
          else if (hasError)
            const Padding(
              padding: EdgeInsets.symmetric(
                vertical: 10,
              ),
              child: Row(
                children: [
                  Icon(
                    Icons.refresh_rounded,
                    color: _red,
                    size: 20,
                  ),
                  SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Could not load question. '
                      'Tap to retry.',
                      style: TextStyle(
                        color: _red,
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ),
            )
          else ...[
            // Question title.
            Text(
              question['title'].toString(),
              style: const TextStyle(
                color: _text,
                fontSize: 17,
                fontWeight: FontWeight.w700,
              ),
            ),

            const SizedBox(height: 7),

            // Question description.
            Text(
              question['description'].toString(),
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                color: _muted,
                fontSize: 13,
                height: 1.45,
              ),
            ),
          ],

          const SizedBox(height: 15),

          // Topic and completion status.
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
                    color: _muted,
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              if (!isLoading && !hasError) ...[
                const SizedBox(width: 8),
                Text(
                  isSolved
                      ? 'Completed'
                      : _session.isCompleted
                          ? 'View'
                          : 'Solve',
                  style: TextStyle(
                    color: isSolved
                        ? _green
                        : _primary,
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(width: 5),
                Icon(
                  isSolved
                      ? Icons.check_rounded
                      : _session.isCompleted
                          ? Icons.visibility_outlined
                          : Icons.flag_outlined,
                  size: 15,
                  color: isSolved
                      ? _green
                      : _primary,
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }

  // ==========================================================
  // ERROR STATE
  // ==========================================================

  Widget _buildErrorState(String message) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(
              Icons.cloud_off_rounded,
              size: 45,
              color: Color(0xFF858894),
            ),
            const SizedBox(height: 13),
            Text(
              message,
              textAlign: TextAlign.center,
              style: const TextStyle(
                color: _muted,
                fontSize: 14,
                height: 1.5,
              ),
            ),
          ],
        ),
      ),
    );
  }

  // ==========================================================
  // DISPOSE
  // ==========================================================

  @override
  void dispose() {
    _session.removeListener(_onSessionChanged);
    _searchController.dispose();

    super.dispose();
  }
}
