
import 'package:cloud_firestore/cloud_firestore.dart';

class LeaderboardEntry {
  final String userId;
  final String username;
  final int aq;
  final int rank;
  final DateTime? lastSubmissionAt;

  const LeaderboardEntry({
    required this.userId,
    required this.username,
    required this.aq,
    required this.rank,
    this.lastSubmissionAt,
  });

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
      lastSubmissionAt: submissionTime is Timestamp
          ? submissionTime.toDate()
          : null,
    );
  }
}

class LeaderboardService {
  final FirebaseFirestore _firestore =
      FirebaseFirestore.instance;

  static const int topLimit = 15;

  // Firestore transactions have a 500-write limit.
  // Keep some room for metadata and deletions.
  static const int maxRankDocuments = 450;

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
    await _refreshLeaderboardIfNeeded();

    final snapshot = await _rankRef.get();

    final entries = snapshot.docs
        .where((doc) => doc.id != '_metadata')
        .map(LeaderboardEntry.fromFirestore)
        .toList();

    entries.sort((a, b) => a.rank.compareTo(b.rank));

    return entries.take(topLimit).toList();
  }

  // =========================================================
  // HOURLY REFRESH
  // =========================================================

  Future<void> _refreshLeaderboardIfNeeded() async {
    final now = DateTime.now();

    // Current hour boundary.
    // Example: 12:15 PM becomes 12:00 PM.
    final currentHour = DateTime(
      now.year,
      now.month,
      now.day,
      now.hour,
    );

    final nextHour = currentHour.add(
      const Duration(hours: 1),
    );

    // -------------------------------------------------------
    // 1. CHECK WHETHER REFRESH IS REQUIRED
    // -------------------------------------------------------

    final metadataSnapshot = await _metadataRef.get();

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

    final usersSnapshot = await _usersRef.get();

    final users = usersSnapshot.docs.map((doc) {
      final data = doc.data();

      final submissionTime = data['lastSubmissionAt'];

      return <String, dynamic>{
        'userId': doc.id,
        'username': (data['userName'] ?? 'Student')
            .toString()
            .trim(),
        'aq': (data['AQ'] as num?)?.toInt() ?? 0,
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

    final existingRanks = await _rankRef.get();

    // -------------------------------------------------------
    // 5. SAVE ALL RANKS AND REFRESH METADATA
    // -------------------------------------------------------

    await _firestore.runTransaction((transaction) async {
      // Read metadata before performing any writes.
      final metadata = await transaction.get(_metadataRef);

      // Another user may have completed this hour's refresh.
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

      // Delete rank documents for users who no longer exist.
      for (final doc in existingRanks.docs) {
        if (doc.id == '_metadata') {
          continue;
        }

        if (!currentUserIds.contains(doc.id)) {
          transaction.delete(doc.reference);
        }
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
            'LastSubmissionAt':
                user['lastSubmissionAt'],
          },
        );
      }

      // Save hourly refresh information.
      transaction.set(_metadataRef, {
        'LastUpdateAt': Timestamp.fromDate(currentHour),
        'NextUpdateAt': Timestamp.fromDate(nextHour),
      });
    });
  }

  // =========================================================
  // GET REFRESH INFORMATION
  // =========================================================

  Future<Map<String, DateTime?>> getRefreshInformation() async {
    final snapshot = await _metadataRef.get();

    if (!snapshot.exists) {
      return {
        'LastUpdateAt': null,
        'NextUpdateAt': null,
      };
    }

    final data = snapshot.data()!;

    final lastUpdate = data['LastUpdateAt'];
    final nextUpdate = data['NextUpdateAt'];

    return {
      'LastUpdateAt': lastUpdate is Timestamp
          ? lastUpdate.toDate()
          : null,
      'NextUpdateAt': nextUpdate is Timestamp
          ? nextUpdate.toDate()
          : null,
    };
  }
}
