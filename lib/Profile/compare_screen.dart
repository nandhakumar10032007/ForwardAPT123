import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';

class CompareScreen extends StatefulWidget {
  const CompareScreen({super.key});

  @override
  State<CompareScreen> createState() => _CompareScreenState();
}

class _CompareUser {
  final String id;
  final String userName;

  const _CompareUser({required this.id, required this.userName});
}

class _CompareField {
  final TextEditingController controller = TextEditingController();
  String? selectedId;
  String? selectedName;
  String query = '';
  bool showSuggestions = false;

  void dispose() => controller.dispose();

  void clearSelection() {
    selectedId = null;
    selectedName = null;
  }
}

class _CompareScreenState extends State<CompareScreen> {
  static const Color primary = Color(0xFF4F46E5);
  static const Color background = Color(0xFFF7F8FC);
  static const Color textDark = Color(0xFF171923);
  static const Color textGrey = Color(0xFF777A87);

  late Future<List<_CompareUser>> _usersFuture;
  final _CompareField _user1 = _CompareField();
  final _CompareField _user2 = _CompareField();

  bool get _canCompare =>
      _user1.selectedId != null &&
      _user2.selectedId != null &&
      _user1.selectedId != _user2.selectedId;

  @override
  void initState() {
    super.initState();
    _usersFuture = _loadUsers();
  }

  @override
  void dispose() {
    _user1.dispose();
    _user2.dispose();
    super.dispose();
  }

  Future<List<_CompareUser>> _loadUsers() async {
    final current = FirebaseAuth.instance.currentUser;
    if (current == null) {
      throw Exception('Please login to compare users.');
    }

    final snapshot = await FirebaseFirestore.instance.collection('users').get();

    final users = snapshot.docs.map((doc) {
      final rawName = (doc.data()['userName'] ?? '').toString().trim();
      return _CompareUser(
        id: doc.id,
        userName: rawName.isEmpty ? 'Unnamed User' : rawName,
      );
    }).toList()
      ..sort((a, b) =>
          a.userName.toLowerCase().compareTo(b.userName.toLowerCase()));

    _CompareUser? signedIn;
    for (final user in users) {
      if (user.id == current.uid) {
        signedIn = user;
        break;
      }
    }

    if (signedIn == null) {
      throw Exception('Your user profile was not found in the users collection.');
    }

    // Automatically select the currently signed-in user as User 1.
    _user1
      ..selectedId = signedIn.id
      ..selectedName = signedIn.userName
      ..query = signedIn.userName
      ..controller.text = signedIn.userName;

    return users;
  }

  List<_CompareUser> _suggestions(
    List<_CompareUser> users,
    _CompareField field,
    String? otherUserId,
  ) {
    final query = field.query.trim().toLowerCase();
    if (query.isEmpty || !field.showSuggestions) return [];

    return users.where((user) {
      return user.id != otherUserId &&
          user.userName.toLowerCase().contains(query);
    }).take(8).toList();
  }

  void _onTextChanged(_CompareField field, String value) {
    setState(() {
      field.query = value;
      field.showSuggestions = true;

      // Any manual edit invalidates the previous selection.
      if (field.selectedId != null &&
          value.trim() != field.selectedName) {
        field.clearSelection();
      }
    });
  }

  void _selectUser(
    _CompareField field,
    _CompareField other,
    _CompareUser user,
  ) {
    setState(() {
      field
        ..selectedId = user.id
        ..selectedName = user.userName
        ..query = user.userName
        ..showSuggestions = false;
      field.controller.text = user.userName;
      field.controller.selection = TextSelection.collapsed(
        offset: field.controller.text.length,
      );

      // Same Firestore account cannot be selected in both fields.
      if (other.selectedId == user.id) {
        other
          ..clearSelection()
          ..query = ''
          ..showSuggestions = false;
        other.controller.clear();
      }
    });
  }

  Widget _buildSuggestions({
    required List<_CompareUser> suggestions,
    required ValueChanged<_CompareUser> onSelected,
  }) {
    if (suggestions.isEmpty) return const SizedBox.shrink();

    return Container(
      margin: const EdgeInsets.only(top: 6),
      constraints: const BoxConstraints(maxHeight: 220),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0xFFE7E8EE)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withOpacity(0.06),
            blurRadius: 10,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: ListView.separated(
        shrinkWrap: true,
        padding: const EdgeInsets.symmetric(vertical: 5),
        itemCount: suggestions.length,
        separatorBuilder: (_, __) => const Divider(
          height: 1,
          indent: 12,
          endIndent: 12,
          color: Color(0xFFEDEEF2),
        ),
        itemBuilder: (context, index) {
          final user = suggestions[index];
          return ListTile(
            dense: true,
            leading: const CircleAvatar(
              radius: 16,
              backgroundColor: Color(0xFFEEEEFF),
              child: Icon(Icons.person_rounded, size: 18, color: primary),
            ),
            title: Text(
              user.userName,
              style: const TextStyle(
                color: textDark,
                fontSize: 13,
                fontWeight: FontWeight.w600,
              ),
            ),
            onTap: () => onSelected(user),
          );
        },
      ),
    );
  }

  Widget _buildSearchField({
    required String label,
    required String hint,
    required _CompareField field,
    required _CompareField other,
    required List<_CompareUser> users,
  }) {
    final suggestions = _suggestions(users, field, other.selectedId);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: const TextStyle(
          color: textDark,
          fontSize: 14,
          fontWeight: FontWeight.w700,
        )),
        const SizedBox(height: 9),
        TextField(
          controller: field.controller,
          onChanged: (value) => _onTextChanged(field, value),
          style: const TextStyle(
            color: textDark,
            fontSize: 14,
            fontWeight: FontWeight.w600,
          ),
          decoration: InputDecoration(
            hintText: hint,
            hintStyle: const TextStyle(
              color: textGrey,
              fontSize: 13,
              fontWeight: FontWeight.normal,
            ),
            prefixIcon: const Icon(Icons.search_rounded, color: textGrey, size: 20),
            suffixIcon: field.controller.text.isNotEmpty
                ? IconButton(
                    tooltip: 'Clear',
                    icon: const Icon(Icons.close_rounded, color: textGrey, size: 19),
                    onPressed: () {
                      field.controller.clear();
                      _onTextChanged(field, '');
                    },
                  )
                : null,
            filled: true,
            fillColor: const Color(0xFFFAFAFD),
            contentPadding: const EdgeInsets.symmetric(horizontal: 15, vertical: 16),
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(13),
              borderSide: const BorderSide(color: Color(0xFFE7E8EE)),
            ),
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(13),
              borderSide: const BorderSide(color: Color(0xFFE7E8EE)),
            ),
            focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(13),
              borderSide: const BorderSide(color: primary, width: 1.5),
            ),
          ),
        ),
        if (field.selectedId != null)
          const Padding(
            padding: EdgeInsets.only(top: 6, left: 3),
            child: Row(children: [
              Icon(Icons.check_circle_rounded, color: Color(0xFF16A34A), size: 14),
              SizedBox(width: 5),
              Text('User selected', style: TextStyle(
                color: Color(0xFF16A34A),
                fontSize: 11,
                fontWeight: FontWeight.w600,
              )),
            ]),
          ),
        _buildSuggestions(
          suggestions: suggestions,
          onSelected: (user) => _selectUser(field, other, user),
        ),
      ],
    );
  }

  void _compareUsers() {
    if (!_canCompare) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Please select two different users from the suggestions.'),
          behavior: SnackBarBehavior.floating,
        ),
      );
      return;
    }

    Navigator.pushNamed(
      context,
      '/compare-results',
      arguments: {
        'user1Id': _user1.selectedId,
        'user1Name': _user1.selectedName,
        'user2Id': _user2.selectedId,
        'user2Name': _user2.selectedName,
      },
    );
  }

  Widget _buildCompareButton() {
    return SizedBox(
      width: double.infinity,
      height: 53,
      child: ElevatedButton(
        // Keep the button tappable; show a helpful message if selection is incomplete.
        onPressed: _compareUsers,
        style: ElevatedButton.styleFrom(
          backgroundColor: primary,
          disabledBackgroundColor: const Color(0xFFB9B7E8),
          foregroundColor: Colors.white,
          elevation: 0,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        ),
        child: const Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(Icons.compare_arrows_rounded, size: 21),
            SizedBox(width: 9),
            Text('Compare', style: TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w800,
            )),
          ],
        ),
      ),
    );
  }

  Widget _buildSelectionCard(List<_CompareUser> users) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: const Color(0xFFE7E8EE)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withOpacity(0.035),
            blurRadius: 14,
            offset: const Offset(0, 5),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _buildSearchField(
            label: 'User 1',
            hint: 'Search or change your username',
            field: _user1,
            other: _user2,
            users: users,
          ),
          const SizedBox(height: 22),
          _buildSearchField(
            label: 'User 2',
            hint: 'Search another username',
            field: _user2,
            other: _user1,
            users: users,
          ),
          const SizedBox(height: 30),
          _buildCompareButton(),
        ],
      ),
    );
  }

  Widget _buildHeader() {
    return Container(
      padding: const EdgeInsets.fromLTRB(18, 12, 18, 15),
      decoration: const BoxDecoration(
        color: Colors.white,
        border: Border(bottom: BorderSide(color: Color(0xFFE7E8EE))),
      ),
      child: Row(children: [
        IconButton(
          onPressed: () => Navigator.pop(context),
          icon: const Icon(Icons.arrow_back_rounded, color: textDark),
        ),
        const Expanded(child: Text('Compare', style: TextStyle(
          color: textDark,
          fontSize: 20,
          fontWeight: FontWeight.w800,
        ))),
      ]),
    );
  }

  Widget _buildError(String message) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.cloud_off_rounded, color: textGrey, size: 45),
            const SizedBox(height: 12),
            const Text('Unable to load users.', style: TextStyle(
              color: textDark,
              fontWeight: FontWeight.w700,
            )),
            const SizedBox(height: 6),
            Text(message, textAlign: TextAlign.center, style: const TextStyle(
              color: textGrey,
              fontSize: 12,
            )),
            const SizedBox(height: 16),
            ElevatedButton(
              onPressed: () {
                setState(() {
                  _user1.clearSelection();
                  _user2.clearSelection();
                  _user1.controller.clear();
                  _user2.controller.clear();
                  _usersFuture = _loadUsers();
                });
              },
              style: ElevatedButton.styleFrom(
                backgroundColor: primary,
                foregroundColor: Colors.white,
              ),
              child: const Text('Try Again'),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: background,
      body: SafeArea(
        child: Column(
          children: [
            _buildHeader(),
            Expanded(
              child: FutureBuilder<List<_CompareUser>>(
                future: _usersFuture,
                builder: (context, snapshot) {
                  if (snapshot.connectionState == ConnectionState.waiting) {
                    return const Center(child: CircularProgressIndicator(color: primary));
                  }
                  if (snapshot.hasError) return _buildError(snapshot.error.toString());

                  final users = snapshot.data ?? [];
                  if (users.length < 2) {
                    return const Center(
                      child: Padding(
                        padding: EdgeInsets.all(24),
                        child: Text(
                          'At least two registered users are needed to compare.',
                          textAlign: TextAlign.center,
                          style: TextStyle(color: textGrey, fontSize: 14),
                        ),
                      ),
                    );
                  }

                  return SingleChildScrollView(
                    padding: const EdgeInsets.fromLTRB(18, 25, 18, 30),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text('Compare your performance', style: TextStyle(
                          color: textDark,
                          fontSize: 19,
                          fontWeight: FontWeight.w800,
                        )),
                        const SizedBox(height: 7),
                        const Text(
                          'Choose two users to compare their ForwardAPT progress.',
                          style: TextStyle(color: textGrey, fontSize: 13, height: 1.45),
                        ),
                        const SizedBox(height: 22),
                        _buildSelectionCard(users),
                      ],
                    ),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}
