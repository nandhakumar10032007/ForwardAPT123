import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'group_test_dashboard.dart';
import '../services/group_test_lobby_service.dart';
import '../services/group_test_creation_service.dart';

class GroupTestWaitingLobbyScreen extends StatefulWidget {
  final String testId;

  const GroupTestWaitingLobbyScreen({super.key, required this.testId});

  @override
  State<GroupTestWaitingLobbyScreen> createState() =>
      _GroupTestWaitingLobbyScreenState();
}

class _GroupTestWaitingLobbyScreenState
    extends State<GroupTestWaitingLobbyScreen> {
  static const Color _primary = Color(0xFF4F46E5);
  static const Color _background = Color(0xFFF7F8FC);
  static const Color _text = Color(0xFF171923);
  static const Color _muted = Color(0xFF777A87);
  static const Color _border = Color(0xFFE7E8EE);
  static const Color _green = Color(0xFF15803D);
  static const Color _red = Color(0xFFDC2626);

  final GroupTestLobbyService _service = GroupTestLobbyService();

  late final Stream<DocumentSnapshot<Map<String, dynamic>>> _testStream;

  late final Stream<QuerySnapshot<Map<String, dynamic>>> _teamsStream;

  final Map<String, Stream<QuerySnapshot<Map<String, dynamic>>>>
  _memberStreams = {};

  bool _busy = false;
  bool get _locked => _busy || _closing || _cancelling;
  Future<void> _act(Future<void> Function() action) async {
    if (_locked || !mounted) return;
    setState(() => _busy = true);
    try {
      await action();
    } catch (e) {
      _showMessage(e.toString());
    } finally {
      if (mounted && !_closing) setState(() => _busy = false);
    }
  }

  Future<void> _rename(String id, String name) async {
    String draft = name;
    final value = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Rename Team'),
        content: TextFormField(
          initialValue: name,
          maxLength: 25,
          autofocus: true,
          onChanged: (v) => draft = v,
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, draft.trim()),
            child: const Text('Save'),
          ),
        ],
      ),
    );
    if (value != null && mounted) {
      await _act(
        () => _service.renameTeam(
          testId: widget.testId,
          teamId: id,
          teamName: value,
        ),
      );
    }
  }

  Future<void> _startTest() async {
    await _act(() => _service.startTest(testId: widget.testId));
  }

  Future<void> _exit() async {
    final yes = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Exit Test?'),
        content: const Text('You will leave this Group Test.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Exit Test'),
          ),
        ],
      ),
    );
    if (yes == true && mounted) {
      await _act(() async {
        await _service.exitTest(testId: widget.testId);
        _closeLobby();
      });
    }
  }

  bool _closing = false;
  bool _cancelling = false;

  String get _uid => FirebaseAuth.instance.currentUser?.uid ?? '';

  @override
  void initState() {
    super.initState();

    _testStream = _service.watchTest(widget.testId);
    _teamsStream = _service.watchTeams(widget.testId);
  }

  Stream<QuerySnapshot<Map<String, dynamic>>> _membersStream(String teamId) {
    return _memberStreams.putIfAbsent(
      teamId,
      () => _service.watchMembers(testId: widget.testId, teamId: teamId),
    );
  }

  // ==========================================================
  // COMMON HELPERS
  // ==========================================================

  int _number(dynamic value) {
    return value is num ? value.toInt() : 0;
  }

  void _showMessage(String message) {
    if (!mounted) return;

    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _copyCode(String code) async {
    if (code.isEmpty) return;

    await Clipboard.setData(ClipboardData(text: code));

    _showMessage('Team Code copied.');
  }

  Future<void> _cancelTest() async {
    if (_locked || !mounted) return;
    setState(() => _cancelling = true);

    try {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: const Text('Cancel Group Test?'),
          content: const Text(
            'This will permanently delete this Group Test and its Team Code. '
            'This action cannot be undone.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: const Text('Keep Test'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, true),
              child: const Text('Cancel Test', style: TextStyle(color: _red)),
            ),
          ],
        ),
      );
      if (!mounted || confirmed != true) return;

      await GroupTestCreationService().cancelTest(testId: widget.testId);
      if (!mounted) return;
      _showMessage('Group Test cancelled successfully.');
      _closeLobby();
    } catch (error) {
      if (mounted) {
        await showDialog<void>(
          context: context,
          builder: (dialogContext) => AlertDialog(
            title: const Text('Unable to Cancel'),
            content: Text(error.toString()),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialogContext),
                child: const Text('OK'),
              ),
            ],
          ),
        );
      }
    } finally {
      if (mounted && !_closing) {
        setState(() => _cancelling = false);
      }
    }
  }

  void _closeLobby() {
    if (_closing || !mounted) return;

    setState(() => _closing = true);

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        Navigator.of(context).pop();
      }
    });
  }

  // ==========================================================
  // MAIN SCREEN
  // ==========================================================

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: _closing,
      child: Scaffold(
        backgroundColor: _background,
        body: SafeArea(
          child: StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
            stream: _testStream,
            builder: (context, testSnapshot) {
              if (testSnapshot.hasError) {
                return _statusScreen(
                  Icons.error_outline,
                  'Unable to load Group Test.',
                  testSnapshot.error.toString(),
                );
              }

              if (!testSnapshot.hasData) {
                return _loadingScreen();
              }

              final document = testSnapshot.data!;

              final group = document.data();

              if (group == null) {
                return _closedScreen('Group Test is no longer available.');
              }

              final status = group['status']?.toString() ?? '';

              if (status == 'cancelled' || status == 'completed') {
                return _closedScreen('This Group Test has ended.');
              }

              if (status == 'started') {
                return StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
                  stream: FirebaseFirestore.instance
                      .collection('users')
                      .doc(_uid)
                      .snapshots(),
                  builder: (context, snapshot) {
                    if (snapshot.hasError) {
                      return _statusScreen(
                        Icons.error_outline,
                        'Unable to restore Group Test.',
                        snapshot.error.toString(),
                      );
                    }

                    if (!snapshot.hasData) {
                      return _loadingScreen();
                    }

                    final profile = snapshot.data!.data();

                    final teamId = profile?['activeGroupTeamId']?.toString();

                    if (profile?['activeGroupTestId'] != widget.testId ||
                        teamId == null ||
                        teamId.isEmpty) {
                      return _closedScreen('Group Test membership not found.');
                    }

                    return GroupTestDashboard(
                      key: ValueKey('${widget.testId}_$teamId'),
                      testId: widget.testId,
                      teamId: teamId,
                    );
                  },
                );
              }

              if (status != 'notStarted') {
                return _statusScreen(
                  Icons.error_outline,
                  'Unknown Group Test status.',
                  status,
                );
              }

              final creatorUid = group['creatorUid']?.toString() ?? '';

              final isCreator = creatorUid == _uid;

              return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
                stream: _teamsStream,
                builder: (context, teamsSnapshot) {
                  if (teamsSnapshot.hasError) {
                    return _statusScreen(
                      Icons.error_outline,
                      'Unable to load teams.',
                      teamsSnapshot.error.toString(),
                    );
                  }

                  if (!teamsSnapshot.hasData) {
                    return _loadingScreen();
                  }

                  final teams = teamsSnapshot.data!.docs;

                  String? currentTeamId;

                  int currentTeamMemberCount = 0;

                  for (final team in teams) {
                    final data = team.data();

                    final members = List<String>.from(data['memberUids'] ?? []);

                    if (members.contains(_uid)) {
                      currentTeamId = team.id;

                      currentTeamMemberCount = _number(data['memberCount']);

                      break;
                    }
                  }

                  if (currentTeamId == null) {
                    if (teamsSnapshot.data!.metadata.isFromCache) {
                      return _loadingScreen();
                    }

                    return _closedScreen(
                      'You are no longer a member '
                      'of this Group Test.',
                    );
                  }

                  final activeTeamIds = teams.map((team) => team.id).toSet();

                  _memberStreams.removeWhere(
                    (id, stream) => !activeTeamIds.contains(id),
                  );

                  return _buildLobby(
                    group: group,
                    teams: teams,
                    isCreator: isCreator,
                    creatorUid: creatorUid,
                    currentTeamId: currentTeamId,
                    currentTeamMemberCount: currentTeamMemberCount,
                  );
                },
              );
            },
          ),
        ),
      ),
    );
  }

  // ==========================================================
  // LOBBY LAYOUT
  // ==========================================================

  Widget _buildLobby({
    required Map<String, dynamic> group,
    required List<QueryDocumentSnapshot<Map<String, dynamic>>> teams,
    required bool isCreator,
    required String creatorUid,
    required String currentTeamId,
    required int currentTeamMemberCount,
  }) {
    final teamMaxSize = _number(group['teamMaxSize']);

    final maxTeams = _number(group['maxTeams']);

    final canCreateTeam = currentTeamMemberCount > 1 && teams.length < maxTeams;

    return Column(
      children: [
        _buildHeader(group),

        Expanded(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 1100),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _buildCodeCard(group),

                    const SizedBox(height: 16),

                    _buildTestDetails(group),

                    const SizedBox(height: 16),

                    _buildStatistics(
                      group: group,
                      teams: teams,
                      creatorUid: creatorUid,
                    ),

                    const SizedBox(height: 20),

                    _buildTeamControls(
                      isCreator: isCreator,
                      canCreateTeam: canCreateTeam,
                    ),

                    const SizedBox(height: 14),

                    LayoutBuilder(
                      builder: (context, constraints) {
                        final columns = constraints.maxWidth >= 850 ? 2 : 1;

                        final cardWidth =
                            (constraints.maxWidth - (columns - 1) * 14) /
                            columns;

                        return Wrap(
                          spacing: 14,
                          runSpacing: 14,
                          children: teams.map((team) {
                            return SizedBox(
                              width: cardWidth,
                              child: _buildTeamCard(
                                team: team,
                                teams: teams,
                                maxTeams: maxTeams,
                                teamMaxSize: teamMaxSize,
                                creatorUid: creatorUid,
                                isCreator: isCreator,
                                currentTeamId: currentTeamId,
                              ),
                            );
                          }).toList(),
                        );
                      },
                    ),

                    const SizedBox(height: 16),
                  ],
                ),
              ),
            ),
          ),
        ),

        _buildBottomActions(
          isCreator: isCreator,
          teams: teams,
          creatorUid: creatorUid,
          currentTeamId: currentTeamId,
        ),
      ],
    );
  }

  // ==========================================================
  // HEADER
  // ==========================================================

  Widget _buildHeader(Map<String, dynamic> group) {
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 12, 8, 12),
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

          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'ForwardAPT Group Test',
                  style: TextStyle(
                    color: _text,
                    fontSize: 18,
                    fontWeight: FontWeight.w800,
                  ),
                ),

                const SizedBox(height: 3),

                Text(
                  '${widget.testId}  •  Waiting Lobby',
                  style: const TextStyle(
                    color: _muted,
                    fontSize: 12,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ],
            ),
          ),

          IconButton(
            tooltip: 'Lobby Information',
            onPressed: () => _showLobbyInfo(group),
            icon: const Icon(Icons.info_outline, color: _primary),
          ),
        ],
      ),
    );
  }

  // ==========================================================
  // TEAM CODE
  // ==========================================================

  Widget _buildCodeCard(Map<String, dynamic> group) {
    final code = group['teamCode']?.toString() ?? '';

    return Container(
      padding: const EdgeInsets.all(20),
      color: _primary,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'TEAM CODE',
            style: TextStyle(
              color: Colors.white70,
              fontSize: 12,
              fontWeight: FontWeight.w700,
              letterSpacing: 1.2,
            ),
          ),

          const SizedBox(height: 8),

          Row(
            children: [
              Expanded(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: Text(
                    code,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 34,
                      letterSpacing: 5,
                      fontWeight: FontWeight.w900,
                    ),
                  ),
                ),
              ),

              IconButton(
                tooltip: 'Copy Team Code',
                onPressed: () => _copyCode(code),
                icon: const Icon(Icons.copy_rounded, color: Colors.white),
              ),
            ],
          ),

          const SizedBox(height: 8),

          const Text(
            'Share this code with your friends to join.',
            style: TextStyle(color: Colors.white70, fontSize: 13),
          ),
        ],
      ),
    );
  }

  // ==========================================================
  // TEST DETAILS
  // ==========================================================

  Widget _buildTestDetails(Map<String, dynamic> group) {
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 18, horizontal: 8),
      decoration: _panelDecoration(),
      child: Row(
        children: [
          Expanded(
            child: _detailItem(
              Icons.quiz_outlined,
              '${_number(group['totalQuestions'])}',
              'Questions',
            ),
          ),

          _verticalDivider(),

          Expanded(
            child: _detailItem(
              Icons.timer_outlined,
              '${_number(group['durationMinutes'])} min',
              'Duration',
            ),
          ),

          _verticalDivider(),

          Expanded(
            child: _detailItem(
              Icons.groups_outlined,
              '${_number(group['teamMaxSize'])}',
              'Max Team Size',
            ),
          ),
        ],
      ),
    );
  }

  Widget _detailItem(IconData icon, String value, String label) {
    return Column(
      children: [
        Icon(icon, color: _primary, size: 24),

        const SizedBox(height: 8),

        Text(
          value,
          style: const TextStyle(
            color: _text,
            fontSize: 19,
            fontWeight: FontWeight.w800,
          ),
        ),

        const SizedBox(height: 4),

        Text(
          label,
          textAlign: TextAlign.center,
          style: const TextStyle(color: _muted, fontSize: 11),
        ),
      ],
    );
  }

  Widget _verticalDivider() {
    return Container(height: 55, width: 1, color: _border);
  }

  // ==========================================================
  // LIVE READINESS DATA
  // ==========================================================

  Widget _withMemberData({
    required List<QueryDocumentSnapshot<Map<String, dynamic>>> teams,
    required Widget Function(List<Map<String, dynamic>> members, bool loaded)
    builder,
    int index = 0,
    List<Map<String, dynamic>> members = const [],
    bool loaded = true,
  }) {
    if (index >= teams.length) {
      return builder(members, loaded);
    }

    return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
      key: ValueKey('readiness_${teams[index].id}'),
      stream: _membersStream(teams[index].id),
      builder: (context, snapshot) {
        final teamMembers = snapshot.hasData
            ? snapshot.data!.docs.map((doc) => doc.data()).toList()
            : <Map<String, dynamic>>[];

        final expectedUids = List<String>.from(
          teams[index].data()['memberUids'] ?? [],
        ).toSet();

        final actualUids = teamMembers
            .map((member) => member['uid'].toString())
            .toSet();

        final validRoster =
            expectedUids.length == actualUids.length &&
            expectedUids.containsAll(actualUids);

        return _withMemberData(
          teams: teams,
          builder: builder,
          index: index + 1,
          members: [...members, ...teamMembers],
          loaded:
              loaded && snapshot.hasData && !snapshot.hasError && validRoster,
        );
      },
    );
  }

  // ==========================================================
  // PARTICIPANTS / TEAMS / READY
  // ==========================================================

  Widget _buildStatistics({
    required Map<String, dynamic> group,
    required List<QueryDocumentSnapshot<Map<String, dynamic>>> teams,
    required String creatorUid,
  }) {
    final participants = _number(group['participantCount']);

    final maxParticipants = _number(group['maxParticipants']);

    final maxTeams = _number(group['maxTeams']);

    return _withMemberData(
      teams: teams,
      builder: (members, loaded) {
        final readyCount = members.where((member) {
          return member['uid'] != creatorUid && member['isReady'] == true;
        }).length;

        final requiredReady = participants > 0 ? participants - 1 : 0;

        return Row(
          children: [
            Expanded(
              child: _statCard(
                'Participants',
                '$participants/$maxParticipants',
                _primary,
              ),
            ),

            const SizedBox(width: 10),

            Expanded(
              child: _statCard('Teams', '${teams.length}/$maxTeams', _primary),
            ),

            const SizedBox(width: 10),

            Expanded(
              child: _statCard(
                'Ready',
                loaded ? '$readyCount/$requiredReady' : '—',
                _green,
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _statCard(String label, String value, Color color) {
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 16, horizontal: 4),
      decoration: _panelDecoration(),
      child: Column(
        children: [
          Text(
            value,
            style: TextStyle(
              color: color,
              fontSize: 23,
              fontWeight: FontWeight.w800,
            ),
          ),

          const SizedBox(height: 5),

          Text(
            label,
            style: const TextStyle(
              color: _muted,
              fontSize: 12,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }

  // ==========================================================
  // TEAM MANAGEMENT CONTROLS
  // ==========================================================

  Widget _buildTeamControls({
    required bool isCreator,
    required bool canCreateTeam,
  }) {
    return Wrap(
      spacing: 10,
      runSpacing: 10,
      alignment: WrapAlignment.spaceBetween,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        const Text(
          'Teams',
          style: TextStyle(
            color: _text,
            fontSize: 20,
            fontWeight: FontWeight.w800,
          ),
        ),

        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            if (isCreator)
              OutlinedButton.icon(
                onPressed: _locked
                    ? null
                    : () => _act(
                        () => _service.shuffleTeams(testId: widget.testId),
                      ),
                icon: const Icon(Icons.shuffle),
                label: const Text('Shuffle'),
                style: _outlinedStyle(),
              ),

            if (!isCreator)
              Tooltip(
                message: canCreateTeam
                    ? 'Create a new team.'
                    : 'Requires at least two members in '
                          'your current team and a free team slot.',
                child: OutlinedButton.icon(
                  onPressed: _locked || !canCreateTeam
                      ? null
                      : () => _act(
                          () => _service.createTeam(testId: widget.testId),
                        ),
                  icon: const Icon(Icons.add),
                  label: const Text('New Team'),
                  style: _outlinedStyle(),
                ),
              ),
          ],
        ),
      ],
    );
  }

  // ==========================================================
  // TEAM CARD
  // ==========================================================

  Widget _buildTeamCard({
    required QueryDocumentSnapshot<Map<String, dynamic>> team,
    required List<QueryDocumentSnapshot<Map<String, dynamic>>> teams,
    required int maxTeams,
    required int teamMaxSize,
    required String creatorUid,
    required bool isCreator,
    required String currentTeamId,
  }) {
    final data = team.data();

    final teamNumber = _number(data['teamNumber']);

    final teamName = (data['teamName'] ?? 'Team $teamNumber').toString();

    final memberCount = _number(data['memberCount']);

    final isMyTeam = team.id == currentTeamId;

    final isFull = memberCount >= teamMaxSize;

    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        border: Border.all(
          color: isMyTeam ? _primary : _border,
          width: isMyTeam ? 1.5 : 1,
        ),
      ),
      child: Column(
        children: [
          Container(
            padding: const EdgeInsets.all(12),
            color: isMyTeam ? const Color(0xFFEEF2FF) : const Color(0xFFF9FAFB),
            child: Row(
              children: [
                Container(
                  width: 34,
                  height: 34,
                  alignment: Alignment.center,
                  color: isMyTeam ? _primary : const Color(0xFFE7E8EE),
                  child: Text(
                    '$teamNumber',
                    style: TextStyle(
                      color: isMyTeam ? Colors.white : _text,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),

                const SizedBox(width: 10),

                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        teamName,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: _text,
                          fontSize: 16,
                          fontWeight: FontWeight.w800,
                        ),
                      ),

                      if (isMyTeam)
                        const Text(
                          'Your Team',
                          style: TextStyle(
                            color: _primary,
                            fontSize: 11,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                    ],
                  ),
                ),

                if (isMyTeam || isCreator)
                  IconButton(
                    tooltip: 'Rename Team',
                    onPressed: _locked
                        ? null
                        : () => _rename(team.id, teamName),
                    icon: const Icon(Icons.edit_outlined, size: 19),
                  ),

                Text(
                  '$memberCount/$teamMaxSize',
                  style: TextStyle(
                    color: isFull ? _red : _green,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ],
            ),
          ),

          StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
            stream: _membersStream(team.id),
            builder: (context, snapshot) {
              if (snapshot.hasError) {
                return const Padding(
                  padding: EdgeInsets.all(16),
                  child: Text(
                    'Unable to load members.',
                    style: TextStyle(color: _red),
                  ),
                );
              }

              if (!snapshot.hasData) {
                return const Padding(
                  padding: EdgeInsets.all(20),
                  child: CircularProgressIndicator(
                    color: _primary,
                    strokeWidth: 2,
                  ),
                );
              }

              final members = snapshot.data!.docs;

              return Column(
                children: [
                  ...members.map(
                    (member) => _buildMemberRow(
                      member: member.data(),
                      teamId: team.id,
                      teams: teams,
                      maxTeams: maxTeams,
                      teamMaxSize: teamMaxSize,
                      creatorUid: creatorUid,
                      isCreator: isCreator,
                    ),
                  ),

                  for (int i = members.length; i < teamMaxSize; i++)
                    _buildEmptySlot(),
                ],
              );
            },
          ),

          if (!isMyTeam && !isCreator)
            Padding(
              padding: const EdgeInsets.all(12),
              child: SizedBox(
                width: double.infinity,
                child: OutlinedButton(
                  onPressed: _locked || isFull
                      ? null
                      : () => _act(
                          () => _service.switchTeam(
                            testId: widget.testId,
                            teamId: team.id,
                          ),
                        ),
                  style: _outlinedStyle(),
                  child: Text(isFull ? 'Team Full' : 'Switch Here'),
                ),
              ),
            ),
        ],
      ),
    );
  }

  // ==========================================================
  // MEMBER ROW
  // ==========================================================

  Widget _buildMemberRow({
    required Map<String, dynamic> member,
    required String teamId,
    required List<QueryDocumentSnapshot<Map<String, dynamic>>> teams,
    required int maxTeams,
    required int teamMaxSize,
    required String creatorUid,
    required bool isCreator,
  }) {
    final uid = member['uid']?.toString() ?? '';

    final name = member['userName']?.toString() ?? 'Unknown';

    final isMe = uid == _uid;

    final isHost = uid == creatorUid;

    final isReady = member['isReady'] == true;

    final initial = name.trim().isEmpty
        ? '?'
        : name.trim().substring(0, 1).toUpperCase();

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
      decoration: const BoxDecoration(
        border: Border(top: BorderSide(color: _border)),
      ),
      child: Row(
        children: [
          CircleAvatar(
            radius: 17,
            backgroundColor: const Color(0xFFEEF2FF),
            child: Text(
              initial,
              style: const TextStyle(
                color: _primary,
                fontWeight: FontWeight.w800,
              ),
            ),
          ),

          const SizedBox(width: 10),

          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: Text(
                        isMe ? '$name (You)' : name,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: _text,
                          fontSize: 14,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),

                    if (isHost) ...[
                      const SizedBox(width: 5),
                      const Icon(
                        Icons.workspace_premium,
                        color: Color(0xFFD97706),
                        size: 18,
                      ),
                    ],
                  ],
                ),

                const SizedBox(height: 3),

                Text(
                  isHost
                      ? 'Creator'
                      : isReady
                      ? 'Ready'
                      : 'Not Ready',
                  style: TextStyle(
                    color: isHost
                        ? _primary
                        : isReady
                        ? _green
                        : _muted,
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          ),

          if (!isHost)
            Icon(
              isReady ? Icons.check_circle : Icons.radio_button_unchecked,
              color: isReady ? _green : _muted,
              size: 19,
            ),

          if (isCreator && !isHost) ...[
            const SizedBox(width: 4),

            PopupMenuButton<String>(
              enabled: !_locked,
              onSelected: (action) => _memberAction(
                action,
                uid,
                teamId,
                teams,
                creatorUid,
                teamMaxSize,
              ),
              itemBuilder: (_) => [
                if (teams.any(
                  (t) =>
                      t.id != teamId &&
                      _number(t.data()['memberCount']) < teamMaxSize,
                ))
                  const PopupMenuItem(value: 'move', child: Text('Move to')),
                if (teams.any(
                  (t) =>
                      t.id != teamId &&
                      _number(t.data()['memberCount']) == teamMaxSize &&
                      List<String>.from(
                        t.data()['memberUids'],
                      ).any((u) => u != creatorUid),
                ))
                  const PopupMenuItem(value: 'swap', child: Text('Swap')),
                if (teams.length < maxTeams &&
                    _number(
                          teams
                              .firstWhere((t) => t.id == teamId)
                              .data()['memberCount'],
                        ) >
                        1)
                  const PopupMenuItem(value: 'new', child: Text('New Team')),
                const PopupMenuItem(value: 'remove', child: Text('Remove')),
              ],
            ),
          ],
        ],
      ),
    );
  }

  Future<void> _memberAction(
    String action,
    String uid,
    String teamId,
    List<QueryDocumentSnapshot<Map<String, dynamic>>> teams,
    String creatorUid,
    int capacity,
  ) async {
    if (_locked) return;
    if (action == 'new') {
      await _act(
        () => _service.createTeam(testId: widget.testId, memberUid: uid),
      );
      return;
    }
    if (action == 'remove') {
      final choice = await showDialog<String>(
        context: context,
        builder: (ctx) => SimpleDialog(
          title: const Text('Remove Member'),
          children: [
            SimpleDialogOption(
              onPressed: () => Navigator.pop(ctx, 'remove'),
              child: const Text('Remove Only'),
            ),
            SimpleDialogOption(
              onPressed: () => Navigator.pop(ctx, 'block'),
              child: const Text('Remove & Block'),
            ),
            SimpleDialogOption(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Cancel'),
            ),
          ],
        ),
      );
      if (choice != null && mounted) {
        await _act(
          () => _service.removeMember(
            testId: widget.testId,
            memberUid: uid,
            block: choice == 'block',
          ),
        );
      }
      return;
    }
    final candidates = teams
        .where(
          (t) =>
              t.id != teamId &&
              (action == 'move'
                  ? _number(t.data()['memberCount']) < capacity
                  : _number(t.data()['memberCount']) == capacity &&
                        List<String>.from(
                          t.data()['memberUids'],
                        ).any((u) => u != creatorUid)),
        )
        .toList();
    final target = await showDialog<String>(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: Text(action == 'move' ? 'Move to' : 'Swap with team'),
        children: [
          for (final t in candidates)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(ctx, t.id),
              child: Text(t.data()['teamName'].toString()),
            ),
        ],
      ),
    );
    if (target == null || !mounted) return;
    if (action == 'move') {
      await _act(
        () => _service.moveMember(
          testId: widget.testId,
          memberUid: uid,
          teamId: target,
        ),
      );
      return;
    }
    try {
      final roster = await _service
          .watchMembers(testId: widget.testId, teamId: target)
          .first;
      if (!mounted) return;
      final other = await showDialog<String>(
        context: context,
        builder: (ctx) => SimpleDialog(
          title: const Text('Select Member'),
          children: [
            for (final m in roster.docs)
              if (m.id != creatorUid)
                SimpleDialogOption(
                  onPressed: () => Navigator.pop(ctx, m.id),
                  child: Text(m.data()['userName'].toString()),
                ),
          ],
        ),
      );
      if (other != null && mounted) {
        await _act(
          () => _service.swapMembers(
            testId: widget.testId,
            memberUid: uid,
            otherUid: other,
          ),
        );
      }
    } catch (e) {
      _showMessage(e.toString());
    }
  }

  Widget _buildEmptySlot() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
      decoration: const BoxDecoration(
        border: Border(top: BorderSide(color: _border)),
      ),
      child: const Row(
        children: [
          CircleAvatar(
            radius: 17,
            backgroundColor: Color(0xFFF3F4F6),
            child: Icon(
              Icons.person_add_alt_1_outlined,
              color: _muted,
              size: 17,
            ),
          ),

          SizedBox(width: 10),

          Expanded(
            child: Text(
              'Available Slot',
              style: TextStyle(color: _muted, fontSize: 13),
            ),
          ),
        ],
      ),
    );
  }

  // ==========================================================
  // FIXED BOTTOM ACTIONS
  // ==========================================================

  Widget _buildBottomActions({
    required bool isCreator,
    required List<QueryDocumentSnapshot<Map<String, dynamic>>> teams,
    required String creatorUid,
    required String currentTeamId,
  }) {
    return _withMemberData(
      teams: teams,
      builder: (members, loaded) {
        final nonEmptyTeams = teams.where((team) {
          return _number(team.data()['memberCount']) > 0;
        }).length;

        final allReady =
            loaded &&
            members
                .where((member) => member['uid'] != creatorUid)
                .every((member) => member['isReady'] == true);

        final canStart = nonEmptyTeams >= 2 && allReady;

        final isReady = members.any(
          (member) => member['uid'] == _uid && member['isReady'] == true,
        );

        String statusMessage;

        if (!loaded) {
          statusMessage = 'Loading readiness status...';
        } else if (isCreator) {
          if (nonEmptyTeams < 2) {
            statusMessage = 'At least 2 nonempty teams are required.';
          } else if (!allReady) {
            statusMessage = 'Waiting for all participants to be ready.';
          } else {
            statusMessage = 'All participants are ready.';
          }
        } else {
          statusMessage = isReady
              ? 'Waiting for the creator to start.'
              : 'Click Ready when you are prepared.';
        }

        return Container(
          width: double.infinity,
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
          decoration: const BoxDecoration(
            color: Colors.white,
            border: Border(top: BorderSide(color: _border)),
          ),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 1100),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    statusMessage,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: canStart ? _green : _muted,
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                    ),
                  ),

                  const SizedBox(height: 12),

                  Row(
                    children: [
                      Expanded(
                        child: SizedBox(
                          height: 48,
                          child: OutlinedButton.icon(
                            onPressed: _locked
                                ? null
                                : (isCreator ? _cancelTest : _exit),
                            icon: Icon(
                              isCreator ? Icons.cancel_outlined : Icons.logout,
                            ),
                            label: Text(
                              isCreator
                                  ? (_cancelling
                                        ? 'Cancelling...'
                                        : 'Cancel Test')
                                  : 'Exit Test',
                            ),
                            style: _outlinedStyle(color: _red),
                          ),
                        ),
                      ),

                      const SizedBox(width: 12),

                      Expanded(
                        child: SizedBox(
                          height: 48,
                          child: ElevatedButton.icon(
                            onPressed: _locked || !loaded
                                ? null
                                : isCreator
                                ? (canStart ? _startTest : null)
                                : () => _act(
                                    () => _service.setReady(
                                      testId: widget.testId,
                                      isReady: !isReady,
                                    ),
                                  ),
                            icon: Icon(
                              isCreator
                                  ? Icons.play_arrow
                                  : Icons.check_circle_outline,
                            ),
                            label: Text(
                              isCreator
                                  ? 'Start Test'
                                  : isReady
                                  ? 'Not Ready'
                                  : 'Ready',
                            ),
                            style: _primaryStyle(
                              color: isCreator ? _primary : _green,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  // ==========================================================
  // INFORMATION POPUP
  // ==========================================================

  Future<void> _showLobbyInfo(Map<String, dynamic> group) async {
    final topics = List<String>.from(group['topics'] ?? []);

    await showDialog<void>(
      context: context,
      builder: (dialogContext) {
        return AlertDialog(
          shape: const RoundedRectangleBorder(borderRadius: BorderRadius.zero),
          title: const Text('Group Test Information'),
          content: SizedBox(
            width: 420,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _infoRow('Test ID', widget.testId),

                  _infoRow('Creator', '${group['creator'] ?? ''}'),

                  _infoRow('Questions', '${group['totalQuestions'] ?? 0}'),

                  _infoRow('Easy', '${group['easyCount'] ?? 0}'),

                  _infoRow('Medium', '${group['mediumCount'] ?? 0}'),

                  _infoRow('Hard', '${group['hardCount'] ?? 0}'),

                  _infoRow('Maximum Score', '${group['maximumScore'] ?? 0}'),

                  _infoRow('Duration', '${group['durationMinutes']} min'),

                  const Divider(height: 28),

                  const Text(
                    'Topics',
                    style: TextStyle(color: _text, fontWeight: FontWeight.w800),
                  ),

                  const SizedBox(height: 8),

                  Text(topics.join(', ')),

                  const Divider(height: 28),

                  const Text(
                    'Lobby Rules',
                    style: TextStyle(fontWeight: FontWeight.w800),
                  ),

                  const SizedBox(height: 8),

                  const Text(
                    '• At least two nonempty teams '
                    'are required to start.\n\n'
                    '• All participants except the '
                    'creator must be ready.\n\n'
                    '• Changing teams resets your '
                    'readiness.\n\n'
                    '• Once started, the test cannot '
                    'be cancelled or exited.',
                  ),
                ],
              ),
            ),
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

  Widget _infoRow(String label, String value) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Row(
        children: [
          Expanded(
            child: Text(
              label,
              style: const TextStyle(
                color: _muted,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),

          Flexible(
            child: Text(
              value,
              textAlign: TextAlign.right,
              style: const TextStyle(color: _text, fontWeight: FontWeight.w700),
            ),
          ),
        ],
      ),
    );
  }

  // ==========================================================
  // LOADING / CLOSED / ERROR STATES
  // ==========================================================

  Widget _loadingScreen() {
    return const Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          CircularProgressIndicator(color: _primary),

          SizedBox(height: 16),

          Text('Loading Waiting Lobby...', style: TextStyle(color: _muted)),
        ],
      ),
    );
  }

  Widget _closedScreen(String message) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.groups_outlined, size: 55, color: _muted),

            const SizedBox(height: 18),

            Text(
              message,
              textAlign: TextAlign.center,
              style: const TextStyle(
                color: _text,
                fontSize: 17,
                fontWeight: FontWeight.w700,
              ),
            ),

            const SizedBox(height: 20),

            ElevatedButton(
              onPressed: _closing || _cancelling ? null : _closeLobby,
              style: _primaryStyle(),
              child: const Text('Return to Custom Test'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _statusScreen(IconData icon, String title, String message) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, color: _primary, size: 50),

            const SizedBox(height: 16),

            Text(
              title,
              textAlign: TextAlign.center,
              style: const TextStyle(
                color: _text,
                fontSize: 18,
                fontWeight: FontWeight.w800,
              ),
            ),

            const SizedBox(height: 10),

            Text(
              message,
              textAlign: TextAlign.center,
              style: const TextStyle(color: _muted),
            ),
          ],
        ),
      ),
    );
  }

  // ==========================================================
  // COMMON STYLES
  // ==========================================================

  BoxDecoration _panelDecoration() {
    return BoxDecoration(
      color: Colors.white,
      border: Border.all(color: _border),
    );
  }

  ButtonStyle _primaryStyle({Color color = _primary}) {
    return ElevatedButton.styleFrom(
      backgroundColor: color,
      foregroundColor: Colors.white,
      elevation: 0,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.zero),
    );
  }

  ButtonStyle _outlinedStyle({Color color = _primary}) {
    return OutlinedButton.styleFrom(
      foregroundColor: color,
      side: BorderSide(color: color),
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.zero),
    );
  }
}
