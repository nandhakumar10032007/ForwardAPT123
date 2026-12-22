import 'dart:math';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';

enum GroupJoinStatus {
  success,
  invalidCode,
  groupFull,
  alreadyStarted,
  blocked,
  activeSingleTest,
  activeGroupTest,
}

class GroupJoinResult {
  final GroupJoinStatus status;
  final String? testId;
  final String? teamId;

  const GroupJoinResult({required this.status, this.testId, this.teamId});

  bool get isSuccess => status == GroupJoinStatus.success;

  String get message {
    switch (status) {
      case GroupJoinStatus.success:
        return 'Successfully joined Group Test.';

      case GroupJoinStatus.invalidCode:
        return 'Invalid Team Code.';

      case GroupJoinStatus.groupFull:
        return "Group is full. You can't join this Group Test.";

      case GroupJoinStatus.alreadyStarted:
        return 'This Group Test has already started.';

      case GroupJoinStatus.blocked:
        return 'You are blocked from joining this Group Test.';

      case GroupJoinStatus.activeSingleTest:
        return 'Complete or cancel your active Single Test first.';

      case GroupJoinStatus.activeGroupTest:
        return '';
    }
  }
}

class GroupTestLobbyService {
  final FirebaseFirestore _db;
  final FirebaseAuth _auth;

  GroupTestLobbyService({FirebaseFirestore? firestore, FirebaseAuth? auth})
    : _db = firestore ?? FirebaseFirestore.instance,
      _auth = auth ?? FirebaseAuth.instance;

  static const int maxParticipants = 24;

  String get _uid {
    final user = _auth.currentUser;

    if (user == null) {
      throw StateError('Please log in first.');
    }

    return user.uid;
  }

  bool _hasActiveTest(dynamic value) {
    return value != null && value.toString().trim().isNotEmpty;
  }

  // ==========================================================
  // JOIN GROUP TEST
  // ==========================================================

  Future<GroupJoinResult> joinTest(String enteredCode) async {
    final uid = _uid;
    final code = enteredCode.trim().toUpperCase();

    if (!RegExp(r'^[A-HJ-NP-Z2-9]{6}$').hasMatch(code)) {
      return const GroupJoinResult(status: GroupJoinStatus.invalidCode);
    }

    final userRef = _db.collection('users').doc(uid);

    final codeRef = _db.collection('GroupTestCodes').doc(code);

    final codeSnapshot = await codeRef.get(
      const GetOptions(source: Source.server),
    );

    final codeData = codeSnapshot.data();

    if (codeData == null) {
      return const GroupJoinResult(status: GroupJoinStatus.invalidCode);
    }

    final testId = codeData['testId']?.toString() ?? '';

    if (testId.isEmpty || testId.contains('/')) {
      return const GroupJoinResult(status: GroupJoinStatus.invalidCode);
    }

    final testRef = _db.collection('GroupTest').doc(testId);

    final teamsRef = testRef.collection('Teams');

    // Preliminary validation avoids unnecessary team reads.

    final profileSnapshot = await userRef.get(
      const GetOptions(source: Source.server),
    );

    final profile = profileSnapshot.data();

    if (profile == null) {
      throw StateError('User profile not found.');
    }

    final activeResult = _checkActiveTests(profile);

    if (activeResult != null) {
      return activeResult;
    }

    final groupSnapshot = await testRef.get(
      const GetOptions(source: Source.server),
    );

    final group = groupSnapshot.data();

    final validation = _validateGroup(group: group, uid: uid, code: code);

    if (validation != null) {
      return validation;
    }

    // Retry if another participant changes the team
    // structure while this user is joining.

    for (int attempt = 0; attempt < 5; attempt++) {
      final teamsSnapshot = await teamsRef.get(
        const GetOptions(source: Source.server),
      );

      final teamReferences = teamsSnapshot.docs
          .map((doc) => doc.reference)
          .toList();

      try {
        return await _db.runTransaction<GroupJoinResult>((transaction) async {
          // ================================================
          // READ ALL REQUIRED DOCUMENTS
          // ================================================

          final freshUser = await transaction.get(userRef);
          final freshCode = await transaction.get(codeRef);
          final freshGroup = await transaction.get(testRef);

          final userData = freshUser.data();
          final currentCode = freshCode.data();
          final groupData = freshGroup.data();

          if (userData == null) {
            throw StateError('User profile not found.');
          }

          final activeCheck = _checkActiveTests(userData);

          if (activeCheck != null) {
            return activeCheck;
          }

          if (currentCode == null || currentCode['testId'] != testId) {
            return const GroupJoinResult(status: GroupJoinStatus.invalidCode);
          }

          final groupCheck = _validateGroup(
            group: groupData,
            uid: uid,
            code: code,
          );

          if (groupCheck != null) {
            return groupCheck;
          }

          final data = groupData!;

          final participantCount = (data['participantCount'] as num).toInt();

          final teamCount = (data['teamCount'] as num).toInt();

          final teamMaxSize = (data['teamMaxSize'] as num).toInt();

          final maxTeams = (data['maxTeams'] as num).toInt();

          if (![1, 2, 3, 4].contains(teamMaxSize) ||
              maxTeams * teamMaxSize != maxParticipants) {
            throw StateError('Invalid Group Test configuration.');
          }

          final userName = (userData['userName'] ?? '').toString().trim();

          if (userName.isEmpty) {
            throw StateError('Invalid username.');
          }

          if (teamReferences.length != teamCount) {
            throw const _TeamStructureChanged();
          }

          final teams = <DocumentSnapshot<Map<String, dynamic>>>[];

          for (final reference in teamReferences) {
            final snapshot = await transaction.get(reference);

            if (!snapshot.exists) {
              throw const _TeamStructureChanged();
            }

            teams.add(snapshot);
          }

          // Sort by teamNumber, NOT document ID.

          teams.sort((a, b) {
            final aNumber = (a.data()!['teamNumber'] as num).toInt();

            final bNumber = (b.data()!['teamNumber'] as num).toInt();

            return aNumber.compareTo(bNumber);
          });

          int countedParticipants = 0;

          for (int i = 0; i < teams.length; i++) {
            final teamData = teams[i].data()!;

            final memberUids = List<String>.from(teamData['memberUids'] ?? []);

            final memberCount = (teamData['memberCount'] as num).toInt();

            final teamNumber = (teamData['teamNumber'] as num).toInt();

            if (memberCount != memberUids.length ||
                memberCount < 1 ||
                memberCount > teamMaxSize ||
                teamNumber != i + 1) {
              throw StateError('Invalid team membership data.');
            }

            countedParticipants += memberCount;

            if (memberUids.contains(uid)) {
              throw StateError('Existing membership requires restoration.');
            }
          }

          if (countedParticipants != participantCount) {
            throw const _TeamStructureChanged();
          }

          // ================================================
          // AUTOMATIC TEAM ALLOCATION
          // ================================================

          final bool createNewTeam = teamCount < maxTeams;

          late DocumentReference<Map<String, dynamic>> targetTeamRef;

          Map<String, dynamic>? targetTeamData;

          String? newTeamName;
          int? nextTeamSerial;

          if (createNewTeam) {
            // Permanent team IDs are independent
            // of the visible teamNumber.

            int serial = (data['nextTeamSerial'] as num?)?.toInt() ?? 2;

            for (final team in teams) {
              final match = RegExp(r'^Team(\d+)$').firstMatch(team.id);

              if (match != null) {
                final existingSerial = int.parse(match.group(1)!);

                if (serial <= existingSerial) {
                  serial = existingSerial + 1;
                }
              }
            }

            targetTeamRef = teamsRef.doc('Team$serial');

            final existingTeam = await transaction.get(targetTeamRef);

            if (existingTeam.exists) {
              throw const _TeamStructureChanged();
            }

            nextTeamSerial = serial + 1;

            // Avoid duplicate names after renumbering.

            final existingNames = teams.map((team) {
              final t = team.data()!;

              return (t['teamName'] ?? 'Team ${t['teamNumber']}')
                  .toString()
                  .trim()
                  .toLowerCase();
            }).toSet();

            int nameNumber = teamCount + 1;

            while (existingNames.contains('team $nameNumber')) {
              nameNumber++;
            }

            newTeamName = 'Team $nameNumber';
          } else {
            // Maximum team count reached.
            // Find first available slot in ascending
            // teamNumber order.

            DocumentSnapshot<Map<String, dynamic>>? selectedTeam;

            for (final team in teams) {
              final t = team.data()!;

              final memberCount = (t['memberCount'] as num).toInt();

              if (memberCount < teamMaxSize) {
                selectedTeam = team;
                break;
              }
            }

            if (selectedTeam == null) {
              return const GroupJoinResult(status: GroupJoinStatus.groupFull);
            }

            targetTeamRef = selectedTeam.reference;
            targetTeamData = selectedTeam.data()!;
          }

          final memberRef = targetTeamRef.collection('Members').doc(uid);

          final existingMember = await transaction.get(memberRef);

          if (existingMember.exists) {
            throw StateError('Participant membership already exists.');
          }

          // ================================================
          // WRITE GROUP TEST DOCUMENT
          // ================================================

          transaction.update(testRef, {
            'participantCount': participantCount + 1,
            if (createNewTeam) 'teamCount': teamCount + 1,
            if (createNewTeam) 'nextTeamSerial': nextTeamSerial,
          });

          // ================================================
          // CREATE OR UPDATE TEAM DOCUMENT
          // ================================================

          if (createNewTeam) {
            transaction.set(targetTeamRef, {
              'teamId': targetTeamRef.id,
              'teamNumber': teamCount + 1,
              'teamName': newTeamName,

              'memberCount': 1,
              'memberUids': [uid],

              'teamSize': null,
              'freeAttemptsPerQuestion': null,

              'teamScore': 0,
              'totalSolved': 0,
              'totalPenalty': 0,

              'solvedQuestions': <String>[],
              'wrongAttempts': <String, dynamic>{},
              'lastSubmission': null,

              'status': 'waiting',
              'completedAt': null,
            });
          } else {
            final t = targetTeamData!;

            final members = List<String>.from(t['memberUids'] ?? []);

            members.add(uid);

            transaction.update(targetTeamRef, {
              'memberCount': members.length,
              'memberUids': members,
            });
          }

          // ================================================
          // CREATE PARTICIPANT MEMBER DOCUMENT
          // ================================================

          transaction.set(memberRef, {
            'uid': uid,
            'userName': userName,
            'joinedAt': FieldValue.serverTimestamp(),

            'isReady': false,

            'solved': <String>[],
            'solvedCount': 0,

            'easyPenalty': 0,
            'mediumPenalty': 0,
            'hardPenalty': 0,
            'totalPenalty': 0,

            'score': 0,
            'lastSubmission': null,

            'currentQuestionId': null,
            'lastSeenAt': null,
          });

          // ================================================
          // UPDATE USER PROFILE
          // ================================================

          transaction.update(userRef, {
            'activeGroupTestId': testId,
            'activeGroupTeamId': targetTeamRef.id,
          });

          return GroupJoinResult(
            status: GroupJoinStatus.success,
            testId: testId,
            teamId: targetTeamRef.id,
          );
        });
      } on _TeamStructureChanged {
        if (attempt == 4) {
          throw StateError('Lobby is changing. Please try joining again.');
        }
      }
    }

    throw StateError('Unable to join Group Test.');
  }

  // ==========================================================
  // ACTIVE TEST VALIDATION
  // ==========================================================

  GroupJoinResult? _checkActiveTests(Map<String, dynamic> profile) {
    if (_hasActiveTest(profile['activeGroupTestId'])) {
      // Internal protection only.
      // UI should restore the existing Group Test.

      return GroupJoinResult(
        status: GroupJoinStatus.activeGroupTest,
        testId: profile['activeGroupTestId'].toString(),
      );
    }

    if (_hasActiveTest(profile['activeTestId'])) {
      return const GroupJoinResult(status: GroupJoinStatus.activeSingleTest);
    }

    return null;
  }

  // ==========================================================
  // GROUP TEST VALIDATION
  // ==========================================================

  GroupJoinResult? _validateGroup({
    required Map<String, dynamic>? group,
    required String uid,
    required String code,
  }) {
    if (group == null || group['teamCode'] != code) {
      return const GroupJoinResult(status: GroupJoinStatus.invalidCode);
    }

    if (group['status'] == 'cancelled' || group['status'] == 'completed') {
      return const GroupJoinResult(status: GroupJoinStatus.invalidCode);
    }

    if (group['status'] != 'notStarted') {
      return const GroupJoinResult(status: GroupJoinStatus.alreadyStarted);
    }

    final blockedUids = List<String>.from(group['blockedUids'] ?? []);

    if (blockedUids.contains(uid)) {
      return const GroupJoinResult(status: GroupJoinStatus.blocked);
    }

    final participantCount = (group['participantCount'] as num).toInt();

    if (participantCount >= maxParticipants) {
      return const GroupJoinResult(status: GroupJoinStatus.groupFull);
    }

    return null;
  }

  // ==========================================================
  // LIVE LOBBY DATA
  // ==========================================================

  // All roster mutations read a consistent snapshot before writing.
  Future<void> _editLobby(
    String testId,
    String action, {
    String? memberUid,
    String? targetTeamId,
    String? swapUid,
    String? name,
    bool ready = false,
    bool block = false,
  }) async {
    final actor = _uid;
    final groupRef = _db.collection('GroupTest').doc(testId);
    final teamsRef = groupRef.collection('Teams');
    for (var attempt = 0; attempt < 5; attempt++) {
      final listed = await teamsRef.get(
        const GetOptions(source: Source.server),
      );
      try {
        await _db.runTransaction<void>((tx) async {
          final g = (await tx.get(groupRef)).data();
          if (g == null || g['status'] != 'notStarted') {
            throw StateError('Lobby is no longer waiting.');
          }
          final creator = g['creatorUid'] as String;
          final host = actor == creator;
          final capacity = g['teamMaxSize'] as int;
          final maxTeams = g['maxTeams'] as int;
          final teams = <String, Map<String, dynamic>>{};
          final original = <String, List<String>>{};
          final locations = <String, String>{};
          for (final item in listed.docs) {
            final d = (await tx.get(item.reference)).data();
            if (d == null) throw const _TeamStructureChanged();
            teams[item.id] = d;
            final roster = List<String>.from(d['memberUids']);
            original[item.id] = roster;
            for (final uid in roster) {
              if (locations.containsKey(uid)) {
                throw StateError('Duplicate member.');
              }
              locations[uid] = item.id;
            }
          }
          if (teams.length != g['teamCount'] ||
              locations.length != g['participantCount']) {
            throw const _TeamStructureChanged();
          }
          if (!locations.containsKey(actor) || locations[creator] != 'Team1') {
            throw StateError('Invalid lobby membership.');
          }
          final subject = memberUid ?? actor;
          final source = locations[subject];
          if (source == null) throw StateError('Member has left.');
          if (!host && subject != actor) {
            throw StateError('Creator permission required.');
          }
          final roster = original.map(
            (k, v) => MapEntry(k, List<String>.of(v)),
          );
          final blocked = List<String>.from(g['blockedUids'] ?? []);
          int serial = g['nextTeamSerial'] as int;
          String? newId;
          if (action == 'ready') {
            if (host || subject != actor) {
              throw StateError('Creator is exempt from readiness.');
            }
            final ref = teamsRef.doc(source).collection('Members').doc(actor);
            if (!(await tx.get(ref)).exists) {
              throw StateError('Member missing.');
            }
            tx.update(ref, {'isReady': ready});
            return;
          }
          if (action == 'rename') {
            final target = targetTeamId;
            final value = name!.trim();
            if (target == null ||
                !teams.containsKey(target) ||
                (!host && target != source)) {
              throw StateError('Cannot rename this team.');
            }
            if (value.isEmpty ||
                value.length > 25 ||
                teams.entries.any(
                  (e) =>
                      e.key != target &&
                      e.value['teamName'].toString().trim().toLowerCase() ==
                          value.toLowerCase(),
                )) {
              throw StateError('Enter a unique team name (1–25 characters).');
            }
            tx.update(teamsRef.doc(target), {'teamName': value});
            return;
          }
          if (subject == creator && action != 'shuffle' && action != 'cancel') {
            throw StateError('Creator must remain in Team 1.');
          }
          switch (action) {
            case 'move':
              if (targetTeamId == source ||
                  !roster.containsKey(targetTeamId) ||
                  roster[targetTeamId]!.length >= capacity) {
                throw StateError('Destination unavailable.');
              }
              roster[source]!.remove(subject);
              roster[targetTeamId]!.add(subject);
              break;
            case 'new':
              if (roster[source]!.length < 2 || roster.length >= maxTeams) {
                throw StateError('Cannot create another team.');
              }
              newId = 'Team$serial';
              if ((await tx.get(teamsRef.doc(newId))).exists) {
                throw StateError('Team ID already exists.');
              }
              serial++;
              roster[source]!.remove(subject);
              roster[newId] = [subject];
              break;
            case 'swap':
              if (!host || swapUid == null || swapUid == creator) {
                throw StateError('Invalid swap.');
              }
              final dest = locations[swapUid];
              if (dest == null ||
                  dest == source ||
                  roster[dest]!.length != capacity) {
                throw StateError('Select a member of another full team.');
              }
              roster[source]!.remove(subject);
              roster[dest]!.remove(swapUid);
              roster[source]!.add(swapUid);
              roster[dest]!.add(subject);
              break;
            case 'remove':
            case 'exit':
              if (action == 'remove' && !host ||
                  action == 'exit' && subject != actor) {
                throw StateError('Not permitted.');
              }
              roster[source]!.remove(subject);
              if (block && !blocked.contains(subject)) blocked.add(subject);
              break;
            case 'shuffle':
              if (!host) throw StateError('Creator permission required.');
              final pool = locations.keys.where((u) => u != creator).toList()
                ..shuffle(Random.secure());
              // Randomize occupants while preserving existing team sizes.
              for (final id in roster.keys) {
                final size = roster[id]!.length;
                roster[id] = [if (id == 'Team1') creator];
                while (roster[id]!.length < size) {
                  roster[id]!.add(pool.removeLast());
                }
              }
              break;
            case 'cancel':
              if (!host) throw StateError('Creator permission required.');
              roster.clear();
              break;
            default:
              throw StateError('Unknown lobby action.');
          }
          roster.removeWhere((k, v) => v.isEmpty);
          final nextLocations = <String, String>{};
          for (final e in roster.entries) {
            for (final uid in e.value) {
              nextLocations[uid] = e.key;
            }
          }
          final changed = locations.keys
              .where((u) => locations[u] != nextLocations[u])
              .toList();
          final memberData = <String, Map<String, dynamic>>{};
          for (final uid in changed) {
            final oldRef = teamsRef
                .doc(locations[uid]!)
                .collection('Members')
                .doc(uid);
            final data = (await tx.get(oldRef)).data();
            if (data == null) throw StateError('Member record missing.');
            memberData[uid] = data;
            final profile = (await tx.get(
              _db.collection('users').doc(uid),
            )).data();
            if (profile == null || profile['activeGroupTestId'] != testId) {
              throw StateError('Profile membership changed.');
            }
            final dest = nextLocations[uid];
            if (dest != null &&
                (await tx.get(
                  teamsRef.doc(dest).collection('Members').doc(uid),
                )).exists) {
              throw StateError('Destination member already exists.');
            }
          }
          // No reads after this point.
          for (final uid in changed) {
            tx.delete(
              teamsRef.doc(locations[uid]!).collection('Members').doc(uid),
            );
            final dest = nextLocations[uid];
            final profileRef = _db.collection('users').doc(uid);
            if (dest == null) {
              tx.update(profileRef, {
                'activeGroupTestId': FieldValue.delete(),
                'activeGroupTeamId': FieldValue.delete(),
              });
            } else {
              tx.set(teamsRef.doc(dest).collection('Members').doc(uid), {
                ...memberData[uid]!,
                'isReady': false,
              });
              tx.update(profileRef, {'activeGroupTeamId': dest});
            }
          }
          for (final id in teams.keys) {
            if (!roster.containsKey(id)) tx.delete(teamsRef.doc(id));
          }
          final ids = roster.keys.toList()
            ..sort(
              (a, b) => (teams[a]?['teamNumber'] as int? ?? 999).compareTo(
                teams[b]?['teamNumber'] as int? ?? 999,
              ),
            );
          for (var i = 0; i < ids.length; i++) {
            final id = ids[i];
            final members = roster[id]!;
            if (id == newId) {
              var n = i + 1;
              final names = teams.values
                  .map((t) => t['teamName'].toString().toLowerCase())
                  .toSet();
              while (names.contains('team $n')) {
                n++;
              }
              tx.set(teamsRef.doc(id), {
                'teamId': id,
                'teamNumber': i + 1,
                'teamName': 'Team $n',
                'memberCount': members.length,
                'memberUids': members,
                'teamSize': null,
                'freeAttemptsPerQuestion': null,
                'teamScore': 0,
                'totalSolved': 0,
                'totalPenalty': 0,
                'solvedQuestions': <String>[],
                'wrongAttempts': <String, dynamic>{},
                'lastSubmission': null,
                'status': 'waiting',
                'completedAt': null,
              });
            } else if (teams[id]!['teamNumber'] != i + 1 ||
                original[id]!.join('|') != members.join('|')) {
              tx.update(teamsRef.doc(id), {
                'teamNumber': i + 1,
                'memberCount': members.length,
                'memberUids': members,
              });
            }
          }
          if (action == 'cancel') {
            for (var i = 1; i <= (g['totalQuestions'] as int); i++) {
              tx.delete(
                groupRef
                    .collection('Questions')
                    .doc('Q${i.toString().padLeft(2, '0')}'),
              );
            }
            tx.delete(
              _db.collection('GroupTestCodes').doc(g['teamCode'] as String),
            );
            tx.delete(groupRef);
          } else {
            tx.update(groupRef, {
              'participantCount': nextLocations.length,
              'teamCount': roster.length,
              'nextTeamSerial': serial,
              'blockedUids': blocked,
            });
          }
        });
        return;
      } on _TeamStructureChanged {
        if (attempt == 4) rethrow;
      }
    }
  }

  Future<void> startTest({required String testId}) async {
    final actor = _uid;
    final groupRef = _db.collection('GroupTest').doc(testId);
    final teamsRef = groupRef.collection('Teams');

    for (int attempt = 0; attempt < 5; attempt++) {
      final listed = await teamsRef.get(
        const GetOptions(source: Source.server),
      );

      try {
        await _db.runTransaction<void>((tx) async {
          final group = (await tx.get(groupRef)).data();

          if (group == null) {
            throw StateError('Group Test not found.');
          }

          if (group['creatorUid'] != actor) {
            throw StateError('Only the creator can start the test.');
          }

          if (group['status'] != 'notStarted') {
            throw StateError('Group Test has already started.');
          }

          if (listed.docs.length != group['teamCount']) {
            throw const _TeamStructureChanged();
          }

          if (listed.docs.length < 2) {
            throw StateError('At least two nonempty teams are required.');
          }

          final teamSizes = <DocumentReference<Map<String, dynamic>>, int>{};

          final participantUids = <String>{};

          for (final item in listed.docs) {
            final team = (await tx.get(item.reference)).data();

            if (team == null) {
              throw const _TeamStructureChanged();
            }

            final members = List<String>.from(team['memberUids'] ?? []);

            if (members.isEmpty ||
                members.length != team['memberCount'] ||
                members.length > (group['teamMaxSize'] as int) ||
                team['status'] != 'waiting') {
              throw StateError('Invalid team configuration.');
            }

            for (final uid in members) {
              if (!participantUids.add(uid)) {
                throw StateError('Duplicate participant.');
              }

              final memberRef = item.reference.collection('Members').doc(uid);

              final member = (await tx.get(memberRef)).data();

              if (member == null || member['uid'] != uid) {
                throw StateError('Participant record missing.');
              }

              if (uid == actor && item.id != 'Team1') {
                throw StateError('Creator must remain in Team 1.');
              }

              if (uid != actor && member['isReady'] != true) {
                throw StateError('All participants must be ready.');
              }
            }

            teamSizes[item.reference] = members.length;
          }

          if (!participantUids.contains(actor) ||
              participantUids.length != group['participantCount']) {
            throw const _TeamStructureChanged();
          }

          // All transaction reads are completed above.

          for (final entry in teamSizes.entries) {
            tx.update(entry.key, {
              'teamSize': entry.value,
              'freeAttemptsPerQuestion': entry.value - 1,
              'status': 'started',
            });
          }

          tx.update(groupRef, {
            'status': 'started',
            'startedAt': FieldValue.serverTimestamp(),
          });
        });

        return;
      } on _TeamStructureChanged {
        if (attempt == 4) {
          throw StateError('Lobby is changing. Please try again.');
        }
      }
    }
  }

  Future<void> setReady({required String testId, required bool isReady}) =>
      _editLobby(testId, 'ready', ready: isReady);
  Future<void> renameTeam({
    required String testId,
    required String teamId,
    required String teamName,
  }) => _editLobby(testId, 'rename', targetTeamId: teamId, name: teamName);
  Future<void> switchTeam({required String testId, required String teamId}) =>
      _editLobby(testId, 'move', targetTeamId: teamId);
  Future<void> createTeam({required String testId, String? memberUid}) =>
      _editLobby(testId, 'new', memberUid: memberUid);
  Future<void> moveMember({
    required String testId,
    required String memberUid,
    required String teamId,
  }) => _editLobby(testId, 'move', memberUid: memberUid, targetTeamId: teamId);
  Future<void> swapMembers({
    required String testId,
    required String memberUid,
    required String otherUid,
  }) => _editLobby(testId, 'swap', memberUid: memberUid, swapUid: otherUid);
  Future<void> removeMember({
    required String testId,
    required String memberUid,
    bool block = false,
  }) => _editLobby(testId, 'remove', memberUid: memberUid, block: block);
  Future<void> shuffleTeams({required String testId}) =>
      _editLobby(testId, 'shuffle');
  Future<void> exitTest({required String testId}) => _editLobby(testId, 'exit');
  Future<void> cancelTest({required String testId}) =>
      _editLobby(testId, 'cancel');

  Stream<DocumentSnapshot<Map<String, dynamic>>> watchTest(String testId) {
    return _db.collection('GroupTest').doc(testId).snapshots();
  }

  Stream<QuerySnapshot<Map<String, dynamic>>> watchTeams(String testId) {
    return _db
        .collection('GroupTest')
        .doc(testId)
        .collection('Teams')
        .orderBy('teamNumber')
        .snapshots();
  }

  Stream<QuerySnapshot<Map<String, dynamic>>> watchMembers({
    required String testId,
    required String teamId,
  }) {
    return _db
        .collection('GroupTest')
        .doc(testId)
        .collection('Teams')
        .doc(teamId)
        .collection('Members')
        .orderBy('joinedAt')
        .snapshots();
  }
}

class _TeamStructureChanged implements Exception {
  const _TeamStructureChanged();
}
