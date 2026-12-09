import 'package:cloud_firestore/cloud_firestore.dart';

import 'leaderboard_cache_service.dart';

class LeaderboardEntry {
  final String userId;
  final String username;
  final int aq;
  final int rank;
  final String? profileAvatar;
  final DateTime? lastSubmissionAt;

  const LeaderboardEntry({
    required this.userId,
    required this.username,
    required this.aq,
    required this.rank,
    this.lastSubmissionAt,
    this.profileAvatar,
  });

  static String? _readAvatar(dynamic value) {
    return value is String &&
            RegExp(r"^Avatar_(0[1-9]|10)$").hasMatch(value)
        ? value
        : null;
  }

  // =========================================================
  // FIRESTORE TO LEADERBOARD ENTRY
  // =========================================================

  factory LeaderboardEntry.fromFirestore(
    DocumentSnapshot<Map<String, dynamic>> doc,
  ) {
    final data = doc.data() ?? {};
    final submissionTime = data['LastSubmissionAt'];

    return LeaderboardEntry(
      userId: doc.id,
      username: (data['Username'] ?? 'Student').toString(),
      aq: (data['AQ'] as num?)?.toInt() ?? 0,
      rank: (data['Rank'] as num?)?.toInt() ?? 0,
      profileAvatar: _readAvatar(data['profileAvatar']),
      lastSubmissionAt: submissionTime is Timestamp
          ? submissionTime.toDate()
          : null,
    );
  }

  // =========================================================
  // CACHE TO LEADERBOARD ENTRY
  // =========================================================

  factory LeaderboardEntry.fromCache(
    Map<String, dynamic> data,
  ) {
    final submissionTime = data['lastSubmissionAt'];

    return LeaderboardEntry(
      userId: data['userId'].toString(),
      username: (data['username'] ?? 'Student').toString(),
      aq: (data['aq'] as num?)?.toInt() ?? 0,
      rank: (data['rank'] as num?)?.toInt() ?? 0,
      profileAvatar: _readAvatar(data['profileAvatar']),
      lastSubmissionAt: submissionTime is int
          ? DateTime.fromMillisecondsSinceEpoch(
              submissionTime,
            )
          : null,
    );
  }

  // =========================================================
  // LEADERBOARD ENTRY TO CACHE
  // =========================================================

  Map<String, dynamic> toCache() {
    return {
      'userId': userId,
      'username': username,
      'aq': aq,
      'rank': rank,
      'profileAvatar': profileAvatar ?? '',
      'lastSubmissionAt':
          lastSubmissionAt?.millisecondsSinceEpoch,
    };
  }
}

class LeaderboardService {
  final FirebaseFirestore _firestore =
      FirebaseFirestore.instance;

  final LeaderboardCacheService _cache =
      LeaderboardCacheService.instance;

  static const int topLimit = 15;

  static const int maxRankDocuments = 450;

  // Prevent duplicate refresh requests within the app.
  static Future<Map<String, dynamic>>? _pendingLoad;

  // Keep entries and refresh information consistent.
  Map<String, dynamic>? _loadedData;

  CollectionReference<Map<String, dynamic>> get _usersRef =>
      _firestore.collection('users');

  CollectionReference<Map<String, dynamic>> get _rankRef =>
      _firestore.collection('AQ_Rank');

  DocumentReference<Map<String, dynamic>> get _metadataRef =>
      _rankRef.doc('_metadata');

  // =========================================================
  // GET TOP 15
  // =========================================================

  Future<List<LeaderboardEntry>> getTop15() async {
    final data = await _loadLeaderboardData();

    _loadedData = data;

    final entries = (data['entries'] as List)
        .map(
          (item) => LeaderboardEntry.fromCache(
            Map<String, dynamic>.from(item as Map),
          ),
        )
        .toList();

    entries.sort(
      (a, b) => a.rank.compareTo(b.rank),
    );

    return entries.take(topLimit).toList();
  }

  // =========================================================
  // SHARED LOADING REQUEST
  // =========================================================

  Future<Map<String, dynamic>> _loadLeaderboardData() async {
    final pending = _pendingLoad;

    if (pending != null) {
      return pending;
    }

    final request = _loadFromCacheOrFirebase();

    _pendingLoad = request;

    try {
      return await request;
    } finally {
      if (identical(_pendingLoad, request)) {
        _pendingLoad = null;
      }
    }
  }

  // =========================================================
  // LOAD CACHE OR FIREBASE
  // =========================================================

  Future<Map<String, dynamic>>
      _loadFromCacheOrFirebase() async {
    final cachedData = await _cache.loadCache();

    // Same hour: no Firestore reads.
    if (cachedData != null &&
        _cache.isCacheValid(cachedData)) {
      return cachedData;
    }

    try {
      final currentHour =
          LeaderboardCacheService.currentHour();

      // Existing global ranking refresh.
      await _refreshLeaderboardIfNeeded(currentHour);

      // Fetch only Top 15 users.
      // Metadata has no Rank field and is excluded
      // automatically by orderBy.
      final snapshot = await _rankRef
          .orderBy('Rank')
          .limit(topLimit)
          .get(
            const GetOptions(source: Source.server),
          );

      final entries = snapshot.docs
          .where((doc) => doc.id != '_metadata')
          .map(LeaderboardEntry.fromFirestore)
          .toList();

      entries.sort(
        (a, b) => a.rank.compareTo(b.rank),
      );

      // Fetch actual refresh information.
      final metadataSnapshot = await _metadataRef.get(
        const GetOptions(source: Source.server),
      );

      final metadata = metadataSnapshot.data();

      final lastUpdate = metadata?['LastUpdateAt'];
      final nextUpdate = metadata?['NextUpdateAt'];

      if (lastUpdate is! Timestamp ||
          nextUpdate is! Timestamp) {
        throw StateError(
          'Leaderboard refresh metadata is missing.',
        );
      }

      final lastUpdateAt = lastUpdate.toDate();
      final nextUpdateAt = nextUpdate.toDate();

      // Avoid caching data under the wrong hourly window
      // if another refresh occurred during loading.
      if (!lastUpdateAt.isAtSameMomentAs(currentHour)) {
        throw StateError(
          'Leaderboard hour changed during loading. '
          'Please reopen the leaderboard.',
        );
      }

      final serializedEntries = entries
          .map((entry) => entry.toCache())
          .toList();

      final data = <String, dynamic>{
        'hour': currentHour.millisecondsSinceEpoch,
        'lastUpdateAt':
            lastUpdateAt.millisecondsSinceEpoch,
        'nextUpdateAt':
            nextUpdateAt.millisecondsSinceEpoch,
        'entries': serializedEntries,
      };

      // Replace the previous cache only after
      // successful Firebase loading.
      try {
        await _cache.saveCache(
          entries: serializedEntries,
          hour: currentHour,
          lastUpdateAt: lastUpdateAt,
          nextUpdateAt: nextUpdateAt,
        );
      } catch (_) {
        // Local storage failure must not prevent
        // successfully fetched rankings from displaying.
      }

      return data;
    } catch (_) {
      // If Firebase fails, preserve previous results.
      // The old cache remains expired so the next
      // visit can attempt a refresh again.
      if (cachedData != null) {
        return cachedData;
      }

      rethrow;
    }
  }

  // =========================================================
  // HOURLY GLOBAL RANKING REFRESH
  // =========================================================

  Future<void> _refreshLeaderboardIfNeeded(
    DateTime currentHour,
  ) async {
    final nextHour = currentHour.add(
      const Duration(hours: 1),
    );

    // -------------------------------------------------------
    // 1. CHECK WHETHER REFRESH IS REQUIRED
    // -------------------------------------------------------

    final metadataSnapshot = await _metadataRef.get(
      const GetOptions(source: Source.server),
    );

    if (metadataSnapshot.exists) {
      final lastUpdate =
          metadataSnapshot.data()?['LastUpdateAt'];

      if (lastUpdate is Timestamp &&
          !lastUpdate.toDate().isBefore(currentHour)) {
        return;
      }
    }

    // -------------------------------------------------------
    // 2. FETCH ALL USERS
    // -------------------------------------------------------

    final usersSnapshot = await _usersRef.get(
      const GetOptions(source: Source.server),
    );

    final users = usersSnapshot.docs.map((doc) {
      final data = doc.data();

      final submissionTime = data['lastSubmissionAt'];

      return <String, dynamic>{
        'userId': doc.id,
        'username': (data['userName'] ?? 'Student')
            .toString()
            .trim(),
        'aq': (data['AQ'] as num?)?.toInt() ?? 0,
        'profileAvatar': LeaderboardEntry._readAvatar(data['profileAvatar']) ?? '',
        'lastSubmissionAt': submissionTime is Timestamp
            ? submissionTime
            : null,
      };
    }).toList();

    // -------------------------------------------------------
    // 3. SORT ALL USERS
    //
    // Priority:
    // 1. Highest AQ first.
    // 2. Most recent correct submission first.
    // 3. Username alphabetical.
    // -------------------------------------------------------

    users.sort((a, b) {
      final aqComparison =
          (b['aq'] as int).compareTo(a['aq'] as int);

      if (aqComparison != 0) {
        return aqComparison;
      }

      final aTime =
          a['lastSubmissionAt'] as Timestamp?;

      final bTime =
          b['lastSubmissionAt'] as Timestamp?;

      final aMilliseconds =
          aTime?.millisecondsSinceEpoch ?? 0;

      final bMilliseconds =
          bTime?.millisecondsSinceEpoch ?? 0;

      final timeComparison =
          bMilliseconds.compareTo(aMilliseconds);

      if (timeComparison != 0) {
        return timeComparison;
      }

      return (a['username'] as String)
          .toLowerCase()
          .compareTo(
            (b['username'] as String).toLowerCase(),
          );
    });

    // Rank every user, not only the Top 15.
    if (users.length > maxRankDocuments) {
      throw Exception(
        'Too many users for one leaderboard transaction. '
        'A chunked refresh strategy is required.',
      );
    }

    // -------------------------------------------------------
    // 4. FETCH EXISTING RANK DOCUMENTS
    // -------------------------------------------------------

    final existingRanks = await _rankRef.get(
      const GetOptions(source: Source.server),
    );

    // -------------------------------------------------------
    // 5. SAVE ALL RANKS AND REFRESH METADATA
    // -------------------------------------------------------

    await _firestore.runTransaction((transaction) async {
      final metadata =
          await transaction.get(_metadataRef);

      // Another user may have completed this hour's
      // refresh while this request was loading.
      if (metadata.exists) {
        final lastUpdate =
            metadata.data()?['LastUpdateAt'];

        if (lastUpdate is Timestamp &&
            !lastUpdate.toDate().isBefore(currentHour)) {
          return;
        }
      }

      final currentUserIds = users
          .map((user) => user['userId'] as String)
          .toSet();

      final obsoleteRanks = existingRanks.docs
          .where(
            (doc) =>
                doc.id != '_metadata' &&
                !currentUserIds.contains(doc.id),
          )
          .toList();

      // Include deletions and metadata in the write count.
      final totalWrites =
          users.length + obsoleteRanks.length + 1;

      if (totalWrites > 500) {
        throw StateError(
          'Leaderboard refresh exceeds the '
          'transaction write limit.',
        );
      }

      // Delete ranks of users who no longer exist.
      for (final doc in obsoleteRanks) {
        transaction.delete(doc.reference);
      }

      // Save the rank of EVERY user.
      for (var i = 0; i < users.length; i++) {
        final user = users[i];

        final userId = user['userId'] as String;

        transaction.set(
          _rankRef.doc(userId),
          {
            'Username': user['username'],
            'AQ': user['aq'],
            'Rank': i + 1,
            'profileAvatar': user['profileAvatar'],
            'LastSubmissionAt':
                user['lastSubmissionAt'],
          },
        );
      }

      // Save hourly refresh information.
      transaction.set(
        _metadataRef,
        {
          'LastUpdateAt':
              Timestamp.fromDate(currentHour),
          'NextUpdateAt':
              Timestamp.fromDate(nextHour),
        },
      );
    });
  }

  // =========================================================
  // GET REFRESH INFORMATION
  // =========================================================

  Future<Map<String, DateTime?>>
      getRefreshInformation() async {
    // Reuse the same data returned by getTop15().
    // No additional Firestore request is needed.
    final data =
        _loadedData ?? await _loadLeaderboardData();

    final lastUpdate = data['lastUpdateAt'];
    final nextUpdate = data['nextUpdateAt'];

    return {
      'LastUpdateAt': lastUpdate is int
          ? DateTime.fromMillisecondsSinceEpoch(
              lastUpdate,
            )
          : null,
      'NextUpdateAt': nextUpdate is int
          ? DateTime.fromMillisecondsSinceEpoch(
              nextUpdate,
            )
          : null,
    };
  }
}