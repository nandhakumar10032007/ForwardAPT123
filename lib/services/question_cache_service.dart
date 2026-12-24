
import 'dart:async';
import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

class QuestionCacheService {
  QuestionCacheService._();

  static final QuestionCacheService instance =
      QuestionCacheService._();

  static const int batchSize = 25;

  final SharedPreferencesAsync _prefs =
      SharedPreferencesAsync();

  // ============================================================
  // USER-SPECIFIC CACHE KEYS
  // ============================================================

  // Preserve existing keys for backward compatibility.

  String _questionsKey(String uid) =>
      'forwardapt_questions_v1_$uid';

  String _solvedKey(String uid) =>
      'forwardapt_solved_v1_$uid';

  // New keys for offline practice.

  String _activeBatchKey(String uid) =>
      'forwardapt_active_batch_v1_$uid';

  String _localSolvedKey(String uid) =>
      'forwardapt_local_solved_v1_$uid';

  // ============================================================
  // SERIALIZE CACHE OPERATIONS
  // ============================================================

  // Prevent simultaneous read-modify-write operations from
  // overwriting each other's changes.

  Future<void> _operationQueue = Future<void>.value();

  Future<T> _runExclusive<T>(
    Future<T> Function() operation,
  ) {
    final result = _operationQueue.then(
      (_) => operation(),
    );

    _operationQueue = result.then<void>(
      (_) {},
      onError: (Object error, StackTrace stackTrace) {},
    );

    return result;
  }

  // ============================================================
  // UNIQUE QUESTION IDENTIFIER
  // ============================================================

  String questionKey(Map<String, dynamic> question) {
    return createQuestionKey(
      question['topic'].toString(),
      question['documentId'].toString(),
    );
  }

  String createQuestionKey(
    String topic,
    String documentId,
  ) {
    return jsonEncode([topic, documentId]);
  }

  bool _hasValidIdentity(
    Map<String, dynamic> question,
  ) {
    final topic =
        question['topic']?.toString().trim() ?? '';

    final documentId =
        question['documentId']?.toString().trim() ?? '';

    return topic.isNotEmpty && documentId.isNotEmpty;
  }

  // ============================================================
  // CHECK OFFLINE QUESTION AVAILABILITY
  // ============================================================

  bool hasOfflineAnswer(
    Map<String, dynamic> question,
  ) {
    final correctAnswer =
        question['correctAnswer']?.toString().trim() ?? '';

    final answerType =
        question['answerType']?.toString().trim() ?? '';

    return _hasValidIdentity(question) &&
        correctAnswer.isNotEmpty &&
        answerType.isNotEmpty;
  }

  // ============================================================
  // LOAD CACHED QUESTIONS
  // ============================================================

  Future<List<Map<String, dynamic>>> _loadQuestions(
    String uid,
  ) async {
    final raw = await _prefs.getString(
      _questionsKey(uid),
    );

    if (raw == null || raw.isEmpty) {
      return [];
    }

    try {
      final decoded = jsonDecode(raw);

      if (decoded is! List) {
        return [];
      }

      return decoded
          .whereType<Map>()
          .map(
            (item) => Map<String, dynamic>.from(item),
          )
          .where(_hasValidIdentity)
          .toList();
    } on FormatException {
      return [];
    }
  }

  Future<List<Map<String, dynamic>>> loadQuestions(
    String uid,
  ) {
    return _runExclusive(
      () => _loadQuestions(uid),
    );
  }

  // ============================================================
  // SAVE QUESTIONS
  // ============================================================

  Future<void> _saveQuestions(
    String uid,
    List<Map<String, dynamic>> questions,
  ) async {
    final uniqueQuestions =
        <String, Map<String, dynamic>>{};

    for (final question in questions) {
      if (!_hasValidIdentity(question)) {
        continue;
      }

      uniqueQuestions[questionKey(question)] =
          Map<String, dynamic>.from(question);
    }

    await _prefs.setString(
      _questionsKey(uid),
      jsonEncode(
        uniqueQuestions.values.toList(),
      ),
    );
  }

  Future<void> saveQuestions(
    String uid,
    List<Map<String, dynamic>> questions,
  ) {
    return _runExclusive(
      () => _saveQuestions(uid, questions),
    );
  }

  // ============================================================
  // MERGE NEW QUESTIONS WITH EXISTING CACHE
  // ============================================================

  Future<void> _mergeQuestions(
    String uid,
    List<Map<String, dynamic>> newQuestions,
  ) async {
    final existingQuestions =
        await _loadQuestions(uid);

    final merged =
        <String, Map<String, dynamic>>{};

    for (final question in existingQuestions) {
      merged[questionKey(question)] = question;
    }

    for (final question in newQuestions) {
      if (!_hasValidIdentity(question)) {
        continue;
      }

      final key = questionKey(question);

      final previous = merged[key];

      // Preserve previously cached fields when incoming
      // question data does not contain those fields.

      merged[key] = <String, dynamic>{
        if (previous != null) ...previous,
        ...question,
      };
    }

    await _saveQuestions(
      uid,
      merged.values.toList(),
    );
  }

  Future<void> mergeQuestions(
    String uid,
    List<Map<String, dynamic>> newQuestions,
  ) {
    return _runExclusive(
      () => _mergeQuestions(uid, newQuestions),
    );
  }

  // ============================================================
  // LOAD INDIVIDUAL CACHED QUESTION
  // ============================================================

  Future<Map<String, dynamic>?> getQuestion({
    required String uid,
    required String topic,
    required String documentId,
  }) {
    return _runExclusive(() async {
      final key = createQuestionKey(
        topic,
        documentId,
      );

      final questions =
          await _loadQuestions(uid);

      final confirmed =
          await _loadConfirmedSolvedIds(uid);

      final local =
          await _loadLocalSolvedIds(uid);

      for (final question in questions) {
        if (questionKey(question) == key) {
          return _withSolvedStatus(
            question,
            confirmed,
            local,
          );
        }
      }

      return null;
    });
  }

  // ============================================================
  // FIREBASE-CONFIRMED SOLVED IDS
  // ============================================================

  Future<Set<String>> _loadConfirmedSolvedIds(
    String uid,
  ) async {
    final ids = await _prefs.getStringList(
      _solvedKey(uid),
    );

    return ids?.toSet() ?? <String>{};
  }

  Future<Set<String>> loadConfirmedSolvedIds(
    String uid,
  ) {
    return _runExclusive(
      () => _loadConfirmedSolvedIds(uid),
    );
  }

  Future<void> _saveConfirmedSolvedIds(
    String uid,
    Set<String> solvedIds,
  ) async {
    await _prefs.setStringList(
      _solvedKey(uid),
      solvedIds.toList(),
    );
  }

  // ============================================================
  // LOCALLY SOLVED QUESTION IDS
  // ============================================================

  Future<Set<String>> _loadLocalSolvedIds(
    String uid,
  ) async {
    final ids = await _prefs.getStringList(
      _localSolvedKey(uid),
    );

    return ids?.toSet() ?? <String>{};
  }

  Future<Set<String>> loadLocalSolvedIds(
    String uid,
  ) {
    return _runExclusive(
      () => _loadLocalSolvedIds(uid),
    );
  }

  Future<void> _saveLocalSolvedIds(
    String uid,
    Set<String> solvedIds,
  ) async {
    await _prefs.setStringList(
      _localSolvedKey(uid),
      solvedIds.toList(),
    );
  }

  // ============================================================
  // LOAD ALL SOLVED IDS
  // ============================================================

  // Existing public method retained.
  //
  // Returns both Firebase-confirmed and locally solved IDs.

  Future<Set<String>> loadSolvedIds(
    String uid,
  ) {
    return _runExclusive(() async {
      final confirmed =
          await _loadConfirmedSolvedIds(uid);

      final local =
          await _loadLocalSolvedIds(uid);

      return <String>{
        ...confirmed,
        ...local,
      };
    });
  }

  // ============================================================
  // SAVE FIREBASE SOLVED IDS
  // ============================================================

  // Existing public method retained.
  //
  // Incoming Firebase data must not overwrite locally
  // solved questions awaiting synchronization.

  Future<void> saveSolvedIds(
    String uid,
    Set<String> solvedIds,
  ) {
    return _runExclusive(() async {
      final confirmed =
          await _loadConfirmedSolvedIds(uid);

      final local =
          await _loadLocalSolvedIds(uid);

      // Preserve existing confirmed records.
      // Do not promote pending local IDs to confirmed
      // merely because a caller passes a combined set.

      confirmed.addAll(
        solvedIds.where(
          (key) => !local.contains(key),
        ),
      );

      await _saveConfirmedSolvedIds(
        uid,
        confirmed,
      );
    });
  }

  // ============================================================
  // RECONCILE VERIFIED FIREBASE SOLVED IDS
  // ============================================================

  // Use only when IDs have been verified directly
  // against Firebase server data.

  Future<void> reconcileConfirmedSolvedIds(
    String uid,
    Set<String> serverSolvedIds,
  ) {
    return _runExclusive(() async {
      final confirmed =
          await _loadConfirmedSolvedIds(uid);

      final local =
          await _loadLocalSolvedIds(uid);

      confirmed.addAll(serverSolvedIds);

      await _saveConfirmedSolvedIds(
        uid,
        confirmed,
      );

      local.removeAll(serverSolvedIds);

      await _saveLocalSolvedIds(
        uid,
        local,
      );

      // Active batch is intentionally not changed here.
    });
  }

  // ============================================================
  // CHECK WHETHER A QUESTION IS SOLVED
  // ============================================================

  Future<bool> isQuestionSolved({
    required String uid,
    required String topic,
    required String documentId,
  }) {
    return _runExclusive(() async {
      final key = createQuestionKey(
        topic,
        documentId,
      );

      final confirmed =
          await _loadConfirmedSolvedIds(uid);

      if (confirmed.contains(key)) {
        return true;
      }

      final local =
          await _loadLocalSolvedIds(uid);

      return local.contains(key);
    });
  }

  Future<bool> isQuestionConfirmedSolved({
    required String uid,
    required String topic,
    required String documentId,
  }) {
    return _runExclusive(() async {
      final key = createQuestionKey(
        topic,
        documentId,
      );

      final confirmed =
          await _loadConfirmedSolvedIds(uid);

      return confirmed.contains(key);
    });
  }

  // ============================================================
  // MARK QUESTION AS LOCALLY SOLVED
  // ============================================================

  // Call only after the pending submission has been
  // successfully persisted by the offline submission service.

  Future<void> markQuestionLocallySolved({
    required String uid,
    required String topic,
    required String documentId,
  }) {
    return _runExclusive(() async {
      final key = createQuestionKey(
        topic,
        documentId,
      );

      final confirmed =
          await _loadConfirmedSolvedIds(uid);

      if (confirmed.contains(key)) {
        return;
      }

      final local =
          await _loadLocalSolvedIds(uid);

      local.add(key);

      await _saveLocalSolvedIds(
        uid,
        local,
      );

      // IMPORTANT:
      // Do not remove this question from the active batch.
      // All 25 questions must remain visible offline.
    });
  }

  // ============================================================
  // MARK QUESTION AS FIREBASE-CONFIRMED SOLVED
  // ============================================================

  // Existing public method retained.
  //
  // Call only after Firebase confirms a successful
  // submission or an existing solved record.

  Future<void> markQuestionSolved({
    required String uid,
    required String topic,
    required String documentId,
  }) {
    return _runExclusive(() async {
      final key = createQuestionKey(
        topic,
        documentId,
      );

      final confirmed =
          await _loadConfirmedSolvedIds(uid);

      confirmed.add(key);

      await _saveConfirmedSolvedIds(
        uid,
        confirmed,
      );

      final local =
          await _loadLocalSolvedIds(uid);

      local.remove(key);

      await _saveLocalSolvedIds(
        uid,
        local,
      );

      final questions =
          await _loadQuestions(uid);

      for (final question in questions) {
        if (questionKey(question) == key) {
          question['isSolved'] = true;
        }
      }

      await _saveQuestions(
        uid,
        questions,
      );

      // Batch removal happens separately after
      // successful online synchronization.
    });
  }

  // ============================================================
  // REMOVE REJECTED LOCAL SOLVED STATUS
  // ============================================================

  // Used when a pending submission is permanently rejected
  // by authoritative online validation.

  Future<void> removeLocalSolvedStatus({
    required String uid,
    required String topic,
    required String documentId,
  }) {
    return _runExclusive(() async {
      final key = createQuestionKey(
        topic,
        documentId,
      );

      final local =
          await _loadLocalSolvedIds(uid);

      local.remove(key);

      await _saveLocalSolvedIds(
        uid,
        local,
      );

      // Keep the question in the active batch.
    });
  }

  // ============================================================
  // ATTACH SOLVED STATUS TO QUESTION DATA
  // ============================================================

  Map<String, dynamic> _withSolvedStatus(
    Map<String, dynamic> question,
    Set<String> confirmed,
    Set<String> local,
  ) {
    final key = questionKey(question);

    final isConfirmed = confirmed.contains(key);

    final isLocallySolved = local.contains(key);

    return <String, dynamic>{
      ...question,
      'isSolved': isConfirmed || isLocallySolved,
      'isConfirmedSolved': isConfirmed,
      'isLocallySolved': isLocallySolved,
      'isPendingSync':
          isLocallySolved && !isConfirmed,
      'isOfflineReady': hasOfflineAnswer(question),
    };
  }

  // ============================================================
  // LOAD ACTIVE BATCH IDS
  // ============================================================

  Future<List<String>> _loadActiveBatchIds(
    String uid,
  ) async {
    final ids = await _prefs.getStringList(
      _activeBatchKey(uid),
    );

    return (ids ?? <String>[])
        .toSet()
        .take(batchSize)
        .toList();
  }

  Future<List<String>> loadActiveBatchIds(
    String uid,
  ) {
    return _runExclusive(
      () => _loadActiveBatchIds(uid),
    );
  }

  Future<bool> hasActiveBatch(
    String uid,
  ) {
    return _runExclusive(() async {
      final ids = await _prefs.getStringList(
        _activeBatchKey(uid),
      );

      return ids != null;
    });
  }

  // ============================================================
  // SAVE ACTIVE BATCH IDS
  // ============================================================

  Future<void> _saveActiveBatchIds(
    String uid,
    List<String> ids,
  ) async {
    final uniqueIds = ids
        .toSet()
        .take(batchSize)
        .toList();

    await _prefs.setStringList(
      _activeBatchKey(uid),
      uniqueIds,
    );
  }

  // ============================================================
  // INITIALIZE ACTIVE BATCH
  // ============================================================

  // Called during the first successful online preparation.
  //
  // Existing active batches are never replaced here.
  // Only questions containing offline answer data are selected.

  Future<int> initializeActiveBatch(
    String uid,
  ) {
    return _runExclusive(() async {
      final existingIds =
          await _prefs.getStringList(
        _activeBatchKey(uid),
      );

      if (existingIds != null) {
        return existingIds
            .toSet()
            .take(batchSize)
            .length;
      }

      final questions =
          await _loadQuestions(uid);

      final confirmed =
          await _loadConfirmedSolvedIds(uid);

      final local =
          await _loadLocalSolvedIds(uid);

      final selected = <String>[];

      for (final question in questions) {
        if (selected.length >= batchSize) {
          break;
        }

        if (!hasOfflineAnswer(question)) {
          continue;
        }

        final key = questionKey(question);

        if (confirmed.contains(key) ||
            local.contains(key) ||
            selected.contains(key)) {
          continue;
        }

        selected.add(key);
      }

      await _saveActiveBatchIds(
        uid,
        selected,
      );

      return selected.length;
    });
  }

  // ============================================================
  // LOAD ACTIVE BATCH QUESTIONS
  // ============================================================

  // Returns every available question in the fixed batch.
  //
  // Both solved and unsolved questions are returned.
  // Original batch order is preserved.

  Future<List<Map<String, dynamic>>> loadActiveBatch(
    String uid,
  ) {
    return _runExclusive(() async {
      final ids =
          await _loadActiveBatchIds(uid);

      final questions =
          await _loadQuestions(uid);

      final confirmed =
          await _loadConfirmedSolvedIds(uid);

      final local =
          await _loadLocalSolvedIds(uid);

      final questionMap =
          <String, Map<String, dynamic>>{
        for (final question in questions)
          questionKey(question): question,
      };

      final result =
          <Map<String, dynamic>>[];

      for (final key in ids) {
        final question = questionMap[key];

        if (question == null) {
          continue;
        }

        result.add(
          _withSolvedStatus(
            question,
            confirmed,
            local,
          ),
        );
      }

      return result;
    });
  }

  // ============================================================
  // REMOVE CONFIRMED SOLVED QUESTIONS FROM ACTIVE BATCH
  // ============================================================

  // ONLINE ONLY:
  //
  // The synchronization coordinator must call this method
  // only after successful Firebase synchronization.
  //
  // Locally solved questions are never removed.

  Future<int> removeConfirmedSolvedFromActiveBatch(
    String uid,
  ) {
    return _runExclusive(() async {
      final ids =
          await _loadActiveBatchIds(uid);

      final confirmed =
          await _loadConfirmedSolvedIds(uid);

      final remaining = ids
          .where(
            (key) => !confirmed.contains(key),
          )
          .toList();

      final removedCount =
          ids.length - remaining.length;

      if (removedCount > 0) {
        await _saveActiveBatchIds(
          uid,
          remaining,
        );
      }

      // Keep solved questions in the broader cache
      // for solved-question history and filtering.

      return removedCount;
    });
  }

  // ============================================================
  // ADD NEW QUESTIONS TO ACTIVE BATCH
  // ============================================================

  // ONLINE ONLY:
  //
  // Accepts new questions fetched by the Home screen
  // or synchronization coordinator.
  //
  // Existing active questions are preserved.
  // The batch can never exceed 25 questions.

  Future<int> addQuestionsToActiveBatch({
    required String uid,
    required List<Map<String, dynamic>> newQuestions,
  }) {
    return _runExclusive(() async {
      final ids =
          await _loadActiveBatchIds(uid);

      final confirmed =
          await _loadConfirmedSolvedIds(uid);

      final local =
          await _loadLocalSolvedIds(uid);

      final availableSlots =
          requiredQuestionCount(ids.length);

      if (availableSlots == 0) {
        return 0;
      }

      final selected =
          <Map<String, dynamic>>[];

      final selectedIds = <String>{};

      for (final question in newQuestions) {
        if (selected.length >= availableSlots) {
          break;
        }

        if (!hasOfflineAnswer(question)) {
          continue;
        }

        final key = questionKey(question);

        if (ids.contains(key) ||
            confirmed.contains(key) ||
            local.contains(key) ||
            selectedIds.contains(key)) {
          continue;
        }

        selected.add(question);
        selectedIds.add(key);
      }

      if (selected.isEmpty) {
        return 0;
      }

      // Persist question data before adding references
      // to the active batch.

      await _mergeQuestions(
        uid,
        selected,
      );

      ids.addAll(selectedIds);

      await _saveActiveBatchIds(
        uid,
        ids,
      );

      return selected.length;
    });
  }

  // ============================================================
  // GET ACTIVE BATCH QUESTION COUNT
  // ============================================================

  Future<int> getActiveBatchCount(
    String uid,
  ) {
    return _runExclusive(() async {
      final ids =
          await _loadActiveBatchIds(uid);

      return ids.length;
    });
  }

  // ============================================================
  // GET REQUIRED NEW QUESTION COUNT
  // ============================================================

  Future<int> getRequiredActiveQuestionCount(
    String uid,
  ) {
    return _runExclusive(() async {
      final ids =
          await _loadActiveBatchIds(uid);

      return requiredQuestionCount(
        ids.length,
      );
    });
  }

  // ============================================================
  // GET ACTIVE BATCH STATISTICS
  // ============================================================

  Future<Map<String, int>> getActiveBatchStats(
    String uid,
  ) {
    return _runExclusive(() async {
      final ids =
          await _loadActiveBatchIds(uid);

      final confirmed =
          await _loadConfirmedSolvedIds(uid);

      final local =
          await _loadLocalSolvedIds(uid);

      var solvedCount = 0;
      var pendingCount = 0;
      var confirmedCount = 0;

      for (final key in ids) {
        if (confirmed.contains(key)) {
          confirmedCount++;
          solvedCount++;
        } else if (local.contains(key)) {
          pendingCount++;
          solvedCount++;
        }
      }

      return <String, int>{
        'total': ids.length,
        'solved': solvedCount,
        'unsolved': ids.length - solvedCount,
        'pending': pendingCount,
        'confirmed': confirmedCount,
        'required': requiredQuestionCount(ids.length),
      };
    });
  }

  // ============================================================
  // GET FILTERED CACHED QUESTIONS
  // ============================================================

  // Existing public method retained.
  //
  // Default behaviour remains unchanged.
  //
  // activeBatchOnly:
  //   Restrict results to the fixed active batch.
  //
  // preserveActiveBatch:
  //   Keep solved and unsolved active questions visible
  //   regardless of the selected solved-status filter.

  Future<List<Map<String, dynamic>>> getFilteredQuestions({
    required String uid,
    String topic = 'All Topics',
    String difficulty = 'All',
    String status = 'Unsolved',
    String search = '',
    bool activeBatchOnly = false,
    bool preserveActiveBatch = false,
  }) {
    return _runExclusive(() async {
      final questions =
          await _loadQuestions(uid);

      final confirmed =
          await _loadConfirmedSolvedIds(uid);

      final local =
          await _loadLocalSolvedIds(uid);

      List<Map<String, dynamic>> source = questions;

      if (activeBatchOnly || preserveActiveBatch) {
        final ids =
            await _loadActiveBatchIds(uid);

        final questionMap =
            <String, Map<String, dynamic>>{
          for (final question in questions)
            questionKey(question): question,
        };

        source = <Map<String, dynamic>>[
          for (final key in ids)
            if (questionMap.containsKey(key))
              questionMap[key]!,
        ];
      }

      final searchText =
          search.trim().toLowerCase();

      final unsolved =
          <Map<String, dynamic>>[];

      final solved =
          <Map<String, dynamic>>[];

      final matched =
          <Map<String, dynamic>>[];

      for (final question in source) {
        final questionTopic =
            question['topic']?.toString() ?? '';

        final questionDifficulty =
            question['difficulty']?.toString() ?? '';

        final title =
            question['title']
                ?.toString()
                .toLowerCase() ??
            '';

        final description =
            question['description']
                ?.toString()
                .toLowerCase() ??
            '';

        final number =
            question['number']
                ?.toString()
                .toLowerCase() ??
            '';

        // Topic filter.

        if (topic != 'All Topics' &&
            questionTopic != topic) {
          continue;
        }

        // Difficulty filter.

        if (difficulty != 'All' &&
            questionDifficulty.toLowerCase() !=
                difficulty.toLowerCase()) {
          continue;
        }

        // Search filter.

        if (searchText.isNotEmpty &&
            !title.contains(searchText) &&
            !description.contains(searchText) &&
            !number.contains(searchText)) {
          continue;
        }

        final updatedQuestion =
            _withSolvedStatus(
          question,
          confirmed,
          local,
        );

        matched.add(updatedQuestion);

        if (updatedQuestion['isSolved'] == true) {
          solved.add(updatedQuestion);
        } else {
          unsolved.add(updatedQuestion);
        }
      }

      // Offline mode:
      // Preserve solved and unsolved questions in their
      // original active batch order.

      if (preserveActiveBatch) {
        return matched.take(batchSize).toList();
      }

      // Existing online filtering behaviour.

      switch (status) {
        case 'Solved':
          return solved.take(batchSize).toList();

        case 'Both':
          return [
            ...unsolved,
            ...solved,
          ].take(batchSize).toList();

        case 'Unsolved':
        default:
          return unsolved.take(batchSize).toList();
      }
    });
  }

  // ============================================================
  // CALCULATE REQUIRED NEW QUESTIONS
  // ============================================================

  int requiredQuestionCount(
    int availableCount,
  ) {
    if (availableCount >= batchSize) {
      return 0;
    }

    if (availableCount <= 0) {
      return batchSize;
    }

    return batchSize - availableCount;
  }

  // ============================================================
  // CLEAR USER CACHE
  // ============================================================

  // Existing public method retained.
  //
  // Do not clear a user's cache while pending offline
  // submissions still require synchronization.

  Future<void> clearUserCache(
    String uid,
  ) {
    return _runExclusive(() async {
      final local =
          await _loadLocalSolvedIds(uid);

      if (local.isNotEmpty) {
        throw StateError(
          'Cannot clear question cache while offline '
          'submissions are awaiting synchronization.',
        );
      }

      await _prefs.remove(
        _questionsKey(uid),
      );

      await _prefs.remove(
        _solvedKey(uid),
      );

      await _prefs.remove(
        _activeBatchKey(uid),
      );

      await _prefs.remove(
        _localSolvedKey(uid),
      );
    });
  }
}
