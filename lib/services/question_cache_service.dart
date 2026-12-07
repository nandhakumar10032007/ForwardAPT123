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

  String _questionsKey(String uid) =>
      'forwardapt_questions_v1_$uid';

  String _solvedKey(String uid) =>
      'forwardapt_solved_v1_$uid';

  // ============================================================
  // UNIQUE QUESTION IDENTIFIER
  // ============================================================

  String questionKey(Map<String, dynamic> question) {
    return createQuestionKey(
      question['topic'].toString(),
      question['documentId'].toString(),
    );
  }

  String createQuestionKey(String topic, String documentId) {
    return jsonEncode([topic, documentId]);
  }

  // ============================================================
  // LOAD CACHED QUESTIONS
  // ============================================================

  Future<List<Map<String, dynamic>>> loadQuestions(
    String uid,
  ) async {
    final raw = await _prefs.getString(_questionsKey(uid));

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
          .map((item) => Map<String, dynamic>.from(item))
          .toList();
    } on FormatException {
      return [];
    }
  }

  // ============================================================
  // SAVE QUESTIONS
  // ============================================================

  Future<void> saveQuestions(
    String uid,
    List<Map<String, dynamic>> questions,
  ) async {
    final uniqueQuestions = <String, Map<String, dynamic>>{};

    for (final question in questions) {
      uniqueQuestions[questionKey(question)] = question;
    }

    await _prefs.setString(
      _questionsKey(uid),
      jsonEncode(uniqueQuestions.values.toList()),
    );
  }

  // ============================================================
  // MERGE NEW QUESTIONS WITH EXISTING CACHE
  // ============================================================

  Future<void> mergeQuestions(
    String uid,
    List<Map<String, dynamic>> newQuestions,
  ) async {
    final existingQuestions = await loadQuestions(uid);

    final merged = <String, Map<String, dynamic>>{};

    for (final question in existingQuestions) {
      merged[questionKey(question)] = question;
    }

    for (final question in newQuestions) {
      merged[questionKey(question)] = question;
    }

    await saveQuestions(uid, merged.values.toList());
  }

  // ============================================================
  // LOAD SOLVED QUESTION IDS
  // ============================================================

  Future<Set<String>> loadSolvedIds(String uid) async {
    final ids = await _prefs.getStringList(_solvedKey(uid));

    return ids?.toSet() ?? <String>{};
  }

  // ============================================================
  // SAVE SOLVED QUESTION IDS
  // ============================================================

  Future<void> saveSolvedIds(
    String uid,
    Set<String> solvedIds,
  ) async {
    await _prefs.setStringList(
      _solvedKey(uid),
      solvedIds.toList(),
    );
  }

  // ============================================================
  // MARK QUESTION AS SOLVED
  // ============================================================

  Future<void> markQuestionSolved({
    required String uid,
    required String topic,
    required String documentId,
  }) async {
    final key = createQuestionKey(topic, documentId);

    final solvedIds = await loadSolvedIds(uid);

    solvedIds.add(key);

    await saveSolvedIds(uid, solvedIds);

    final questions = await loadQuestions(uid);

    for (final question in questions) {
      if (questionKey(question) == key) {
        question['isSolved'] = true;
      }
    }

    await saveQuestions(uid, questions);
  }

  // ============================================================
  // GET FILTERED CACHED QUESTIONS
  // ============================================================

  Future<List<Map<String, dynamic>>> getFilteredQuestions({
    required String uid,
    String topic = 'All Topics',
    String difficulty = 'All',
    String status = 'Unsolved',
    String search = '',
  }) async {
    final questions = await loadQuestions(uid);
    final solvedIds = await loadSolvedIds(uid);

    final searchText = search.trim().toLowerCase();

    final unsolved = <Map<String, dynamic>>[];
    final solved = <Map<String, dynamic>>[];

    for (final question in questions) {
      final questionTopic =
          question['topic']?.toString() ?? '';

      final questionDifficulty =
          question['difficulty']?.toString() ?? '';

      final title =
          question['title']?.toString().toLowerCase() ?? '';

      final description =
          question['description']?.toString().toLowerCase() ?? '';

      final number =
          question['number']?.toString().toLowerCase() ?? '';

      // Topic filter.
      if (topic != 'All Topics' && questionTopic != topic) {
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

      final isSolved =
          solvedIds.contains(questionKey(question));

      final updatedQuestion = <String, dynamic>{
        ...question,
        'isSolved': isSolved,
      };

      if (isSolved) {
        solved.add(updatedQuestion);
      } else {
        unsolved.add(updatedQuestion);
      }
    }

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
  }

  // ============================================================
  // CALCULATE REQUIRED NEW QUESTIONS
  // ============================================================

  int requiredQuestionCount(int availableCount) {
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

  Future<void> clearUserCache(String uid) async {
    await _prefs.remove(_questionsKey(uid));
    await _prefs.remove(_solvedKey(uid));
  }
}