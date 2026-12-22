import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:firebase_auth/firebase_auth.dart';
import '../services/group_test_creation_service.dart';
import '../Topics.dart';
import '../services/group_test_lobby_service.dart';
import 'group_test_waiting_lobby_screen.dart';

/// Group Test configuration and creation.
class GroupTestHomeScreen extends StatefulWidget {
  const GroupTestHomeScreen({super.key});

  @override
  State<GroupTestHomeScreen> createState() => _GroupTestHomeScreenState();
}

class _GroupTestHomeScreenState extends State<GroupTestHomeScreen> {
  static const Color _primary = Color(0xFF4F46E5);
  static const Color _background = Color(0xFFF7F8FC);
  static const Color _text = Color(0xFF171923);
  static const Color _muted = Color(0xFF777A87);
  static const Color _border = Color(0xFFE7E8EE);
  static const List<int> _questionOptions = [10, 15, 20, 25, 30];
  static const List<int> _timeOptions = [30, 45, 60, 90];
  final TextEditingController _codeController = TextEditingController();
  Set<String> _selectedTopics = Topics.all.toSet();
  int _totalQuestions = 20;
  int _easyCount = 10;
  int _mediumCount = 5;
  int _hardCount = 5;
  int _duration = 30;
  int _teamMaxSize = 2;
  int get _allocated => _easyCount + _mediumCount + _hardCount;
  double get _maximumScore =>
      _easyCount + _mediumCount * 1.5 + _hardCount * 2.0;

  final _service = GroupTestCreationService();
  final _lobbyService = GroupTestLobbyService();
  bool _joining = false;
  bool _loading = true;
  bool _busy = false;
  bool _creationUnconfirmed = false;
  String? _error;
  String? _testId;
  String? _teamCode;
  String? _status;
  bool _isCreator = false;

  bool get _created => _testId != null;
  bool get _locked => _loading || _busy || _created || _error != null;
  bool get _valid =>
      _selectedTopics.isNotEmpty &&
      _totalQuestions >= 1 &&
      _totalQuestions <= 30 &&
      _duration >= 1 &&
      _duration <= 90 &&
      _allocated == _totalQuestions;

  @override
  void initState() {
    super.initState();
    _loadActive();
  }

  void _message(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _loadActive() async {
    if (!mounted) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final data = await _service.loadActiveTest();
      if (!mounted) return;
      setState(() {
        if (data == null) {
          if (_created) _restoreDefaults();
          _testId = null;
          _teamCode = null;
          _status = null;
          _isCreator = false;
        } else {
          _testId = data['testId'] as String;
          _teamCode = data['teamCode'] as String;
          _status = data['status'] as String;
          _isCreator =
              data['creatorUid'] == FirebaseAuth.instance.currentUser?.uid;
          _selectedTopics = List<String>.from(data['topics'] as List).toSet();
          _totalQuestions = data['totalQuestions'] as int;
          _easyCount = data['easyCount'] as int;
          _mediumCount = data['mediumCount'] as int;
          _hardCount = data['hardCount'] as int;
          _duration = data['durationMinutes'] as int;
          _teamMaxSize = data['teamMaxSize'] as int;
        }
      });
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _showJoinError(String message) async {
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Unable to Join'),
        content: Text(message),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('OK'),
          ),
        ],
      ),
    );
  }

  Future<void> _join() async {
    if (_locked) return;
    final code = _codeController.text.trim().toUpperCase();
    if (!RegExp(r'^[A-HJ-NP-Z2-9]{6}$').hasMatch(code)) {
      await _showJoinError('Invalid Team Code.');
      return;
    }
    setState(() {
      _busy = true;
      _joining = true;
    });
    try {
      final result = await _lobbyService.joinTest(code);
      if (!mounted) return;
      if (result.isSuccess ||
          result.status == GroupJoinStatus.activeGroupTest) {
        await _loadActive();
        if (!mounted) return;
        final id = _testId;
        if (_error == null && id != null && _status == 'notStarted') {
          _codeController.clear();
          await _pushLobby(id);
        } else if (_error == null) {
          await _showJoinError(
            'Your active Group Test cannot open the waiting lobby.',
          );
        }
      } else {
        await _showJoinError(result.message);
      }
    } catch (e) {
      if (!mounted) return;
      await _showJoinError(e.toString());
      await _loadActive();
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _joining = false;
        });
      }
    }
  }

  Future<void> _pushLobby(String id) async {
    if (!mounted || ModalRoute.of(context)?.isCurrent != true) return;
    await Navigator.of(context, rootNavigator: true).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => GroupTestWaitingLobbyScreen(testId: id),
      ),
    );
    if (mounted) await _loadActive();
  }

  Future<void> _goToLobby() async {
    final id = _testId;
    if (_busy ||
        _loading ||
        _error != null ||
        id == null ||
        _status != 'notStarted') {
      return;
    }
    setState(() => _busy = true);
    try {
      await _pushLobby(id);
    } catch (e) {
      _message(e.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _create() async {
    if (_locked || !_valid) return;
    setState(() => _busy = true);
    try {
      final result = await _service
          .createTest(
            topics: _selectedTopics.toList(),
            totalQuestions: _totalQuestions,
            easyCount: _easyCount,
            mediumCount: _mediumCount,
            hardCount: _hardCount,
            durationMinutes: _duration,
            teamMaxSize: _teamMaxSize,
          )
          .timeout(const Duration(seconds: 90));
      if (!mounted) return;
      setState(() {
        _testId = result.testId;
        _teamCode = result.teamCode;
        _status = 'notStarted';
        _isCreator = true;
      });
      _message('Group Test created successfully!');
    } on TimeoutException {
      if (mounted) {
        setState(() {
          _creationUnconfirmed = true;
          _error =
              'Creation did not return a result. The transaction may still be pending. Close and restart the app to check your active test before trying again.';
        });
      }
    } catch (e) {
      _message(e.toString());
      await _loadActive();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _cancel() async {
    if (_busy ||
        _loading ||
        _error != null ||
        !_isCreator ||
        _status != 'notStarted') {
      return;
    }
    final id = _testId;
    if (id == null) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Cancel Group Test?'),
        content: const Text(
          'The created test and Team Code will be deleted. The yearly counter will not be reduced.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Keep Test'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text(
              'Cancel Test',
              style: TextStyle(color: Colors.red),
            ),
          ),
        ],
      ),
    );
    if (!mounted || confirmed != true || _busy || _testId != id) return;
    setState(() => _busy = true);
    try {
      await _service.cancelTest(testId: id);
      if (!mounted) return;
      setState(() {
        _restoreDefaults();
        _testId = null;
        _teamCode = null;
        _status = null;
        _isCreator = false;
      });
      _message('Group Test cancelled successfully.');
    } catch (e) {
      _message(e.toString());
      await _loadActive();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _copyCode() async {
    final code = _teamCode;
    if (code == null) return;
    try {
      await Clipboard.setData(ClipboardData(text: code));
      _message('Team Code copied.');
    } catch (e) {
      _message(e.toString());
    }
  }

  @override
  void dispose() {
    _codeController.dispose();
    super.dispose();
  }

  void _reset() {
    if (_locked) return;
    setState(_restoreDefaults);
  }

  void _restoreDefaults() {
    _codeController.clear();
    _selectedTopics = Topics.all.toSet();
    _totalQuestions = 20;
    _easyCount = 10;
    _mediumCount = 5;
    _hardCount = 5;
    _duration = 30;
    _teamMaxSize = 2;
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const Center(child: CircularProgressIndicator(color: _primary));
    }
    if (_error != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(_error!, textAlign: TextAlign.center),
              const SizedBox(height: 16),
              OutlinedButton(
                onPressed: _busy || _creationUnconfirmed ? null : _loadActive,
                child: const Text('Try Again'),
              ),
            ],
          ),
        ),
      );
    }
    return ColoredBox(
      color: _background,
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(20),
        child: Center(
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: MediaQuery.sizeOf(context).width >= 840 ? 1100 : 650,
            ),
            child: Column(
              children: [
                _buildJoinPanel(),
                const SizedBox(height: 18),
                _buildConfiguration(),
                const SizedBox(height: 18),
                _buildActions(),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildJoinPanel() => _configurationPanel([
    _sectionTitle('Join Group Test'),
    Row(
      children: [
        Expanded(
          child: TextField(
            controller: _codeController,
            enabled: !_locked,
            textCapitalization: TextCapitalization.characters,
            decoration: const InputDecoration(
              labelText: 'Team Code',
              hintText: 'Enter Team Code',
              border: OutlineInputBorder(borderRadius: BorderRadius.zero),
              isDense: true,
            ),
          ),
        ),
        const SizedBox(width: 12),
        SizedBox(
          height: 48,
          child: ElevatedButton(
            onPressed: _locked ? null : _join,
            style: _primaryButtonStyle(),
            child: Text(_joining ? 'Joining...' : 'Join'),
          ),
        ),
      ],
    ),
  ]);

  Widget _buildActions() => Row(
    children: [
      Expanded(
        child: SizedBox(
          height: 48,
          child: OutlinedButton.icon(
            onPressed: _busy || _loading || _error != null
                ? null
                : _created
                ? (_isCreator && _status == 'notStarted' ? _cancel : null)
                : _reset,
            style: OutlinedButton.styleFrom(
              foregroundColor: _created ? Colors.red : _primary,
              side: BorderSide(color: _created ? Colors.red : _primary),
              shape: const RoundedRectangleBorder(
                borderRadius: BorderRadius.zero,
              ),
            ),
            icon: Icon(_created ? Icons.close : Icons.refresh_rounded),
            label: Text(_created ? 'Cancel Test' : 'Reset'),
          ),
        ),
      ),
      const SizedBox(width: 14),
      Expanded(
        flex: 2,
        child: SizedBox(
          height: 48,
          child: ElevatedButton(
            onPressed: _busy || _loading || _error != null
                ? null
                : _created
                ? (_status == 'notStarted' ? _goToLobby : null)
                : _valid
                ? _create
                : null,
            style: _primaryButtonStyle(),
            child: _busy
                ? const SizedBox(
                    width: 21,
                    height: 21,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : Text(
                    _created ? 'Go to Lobby' : 'Create Group Test',
                    textAlign: TextAlign.center,
                  ),
          ),
        ),
      ),
    ],
  );

  ButtonStyle _primaryButtonStyle() => ElevatedButton.styleFrom(
    backgroundColor: _primary,
    foregroundColor: Colors.white,
    elevation: 0,
    shape: const RoundedRectangleBorder(borderRadius: BorderRadius.zero),
  );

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
        'Team Max Size',
        _dropdown(
          value: _teamMaxSize,
          options: const [1, 2, 3, 4],
          onChanged: (value) => setState(() => _teamMaxSize = value),
        ),
      ),
      const SizedBox(height: 18),
      _fieldRow('Maximum Participants', const Text('24')),
      const SizedBox(height: 18),
      _fieldRow('Maximum Teams', Text('${24 ~/ _teamMaxSize}')),
      const SizedBox(height: 18),
      _fieldRow(
        'Group Test ID',
        Text(
          _testId ?? 'Not generated',
          style: const TextStyle(color: _muted),
          textAlign: TextAlign.right,
        ),
      ),
      const SizedBox(height: 18),
      _fieldRow(
        'Team Code',
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Flexible(
              child: Text(
                _teamCode ?? 'Not generated',
                style: const TextStyle(color: _muted),
                textAlign: TextAlign.right,
              ),
            ),
            if (_teamCode != null)
              IconButton(
                tooltip: 'Copy Team Code',
                onPressed: _busy ? null : _copyCode,
                icon: const Icon(Icons.copy, size: 18),
              ),
          ],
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

  Widget _dropdown({
    required int value,
    required List<int> options,
    required ValueChanged<int> onChanged,
    String suffix = '',
  }) {
    return DropdownButton<int>(
      value: value,
      isExpanded: true,
      underline: const SizedBox.shrink(),
      items: options.map((option) {
        return DropdownMenuItem<int>(
          value: option,
          child: Text('$option$suffix'),
        );
      }).toList(),
      onChanged: _locked
          ? null
          : (value) {
              if (value != null) onChanged(value);
            },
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
            decoration: const InputDecoration(
              border: InputBorder.none,
              isDense: true,
              contentPadding: EdgeInsets.symmetric(vertical: 12),
            ).copyWith(suffixText: widget.suffix.trim().isEmpty
                ? null
                : widget.suffix),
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
