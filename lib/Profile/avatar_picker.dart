
import 'package:flutter/material.dart';

// ============================================================
// AVATAR CONFIGURATION
// ============================================================

class ProfileAvatars {
  ProfileAvatars._();

  static const List<String> ids = [
    'Avatar_01',
    'Avatar_02',
    'Avatar_03',
    'Avatar_04',
    'Avatar_05',
    'Avatar_06',
    'Avatar_07',
    'Avatar_08',
    'Avatar_09',
    'Avatar_10',
  ];

  static bool isValid(String? avatarId) {
    return avatarId != null && ids.contains(avatarId);
  }

  static String? normalize(dynamic value) {
    if (value is String && isValid(value)) {
      return value;
    }

    return null;
  }

  static String assetPath(String avatarId) {
    return 'assets/Avatars/$avatarId.webp';
  }

  static String initial(String username) {
    final name = username.trim();

    if (name.isEmpty) {
      return '?';
    }

    return String.fromCharCode(
      name.runes.first,
    ).toUpperCase();
  }
}

// ============================================================
// REUSABLE PROFILE AVATAR WIDGET
// ============================================================

class UserProfileAvatar extends StatelessWidget {
  final String username;
  final String? avatarId;
  final double size;
  final VoidCallback? onTap;

  const UserProfileAvatar({
    super.key,
    required this.username,
    this.avatarId,
    this.size = 82,
    this.onTap,
  });

  static const Color primary = Color(0xFF4F46E5);
  static const Color avatarBackground = Color(0xFFE5E7FF);

  Widget _buildInitial() {
    return Container(
      color: avatarBackground,
      alignment: Alignment.center,
      child: Text(
        ProfileAvatars.initial(username),
        style: TextStyle(
          color: primary,
          fontSize: size * 0.39,
          fontWeight: FontWeight.w800,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final validAvatar = ProfileAvatars.isValid(avatarId);

    final avatar = Container(
      width: size,
      height: size,
      decoration: const BoxDecoration(
        shape: BoxShape.circle,
        color: avatarBackground,
      ),
      child: ClipOval(
        child: validAvatar
            ? Image.asset(
                ProfileAvatars.assetPath(avatarId!),
                width: size,
                height: size,
                fit: BoxFit.cover,
                filterQuality: FilterQuality.medium,
                errorBuilder: (context, error, stackTrace) {
                  return _buildInitial();
                },
              )
            : _buildInitial(),
      ),
    );

    if (onTap == null) {
      return avatar;
    }

    return Tooltip(
      message: 'Change profile avatar',
      child: Semantics(
        button: true,
        label: 'Change profile avatar',
        child: Material(
          color: Colors.transparent,
          shape: const CircleBorder(),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            customBorder: const CircleBorder(),
            onTap: onTap,
            child: avatar,
          ),
        ),
      ),
    );
  }
}

// ============================================================
// AVATAR PICKER RESULT
// ============================================================

// A null result means Cancel.
// A result with a null avatarId means Remove Avatar.

class AvatarPickerResult {
  final String? avatarId;

  const AvatarPickerResult({
    required this.avatarId,
  });

  String get firestoreValue => avatarId ?? '';
}

// ============================================================
// AVATAR PICKER DIALOG
// ============================================================

class AvatarPicker extends StatefulWidget {
  final String username;
  final String? currentAvatar;

  const AvatarPicker({
    super.key,
    required this.username,
    this.currentAvatar,
  });

  static Future<AvatarPickerResult?> show({
    required BuildContext context,
    required String username,
    String? currentAvatar,
  }) {
    return showDialog<AvatarPickerResult>(
      context: context,
      barrierDismissible: true,
      builder: (context) {
        return AvatarPicker(
          username: username,
          currentAvatar: currentAvatar,
        );
      },
    );
  }

  @override
  State<AvatarPicker> createState() => _AvatarPickerState();
}

class _AvatarPickerState extends State<AvatarPicker> {
  // ============================================================
  // COLORS
  // ============================================================

  static const Color primary = Color(0xFF4F46E5);
  static const Color background = Color(0xFFF7F8FC);
  static const Color textDark = Color(0xFF171923);
  static const Color textGrey = Color(0xFF777A87);
  static const Color borderColor = Color(0xFFE7E8EE);

  String? _selectedAvatar;

  @override
  void initState() {
    super.initState();

    _selectedAvatar = ProfileAvatars.normalize(
      widget.currentAvatar,
    );
  }

  // ============================================================
  // SELECT AVATAR
  // ============================================================

  void _selectAvatar(String? avatarId) {
    setState(() {
      _selectedAvatar = avatarId;
    });
  }

  // ============================================================
  // SAVE AVATAR
  // ============================================================

  void _saveAvatar() {
    Navigator.of(context).pop(
      AvatarPickerResult(
        avatarId: _selectedAvatar,
      ),
    );
  }

  // ============================================================
  // CANCEL
  // ============================================================

  void _cancel() {
    Navigator.of(context).pop();
  }

  // ============================================================
  // MAIN BUILD
  // ============================================================

  @override
  Widget build(BuildContext context) {
    return Dialog(
      backgroundColor: Colors.white,
      insetPadding: const EdgeInsets.symmetric(
        horizontal: 16,
        vertical: 20,
      ),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(22),
      ),
      clipBehavior: Clip.antiAlias,
      child: ConstrainedBox(
        constraints: const BoxConstraints(
          maxWidth: 540,
        ),
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _buildHeader(),

              const SizedBox(height: 20),

              _buildSelectedPreview(),

              const SizedBox(height: 22),

              const Text(
                'Available avatars',
                style: TextStyle(
                  color: textDark,
                  fontSize: 15,
                  fontWeight: FontWeight.w800,
                ),
              ),

              const SizedBox(height: 12),

              _buildAvatarGrid(),

              const SizedBox(height: 18),

              _buildDefaultAvatarOption(),

              const SizedBox(height: 22),

              _buildActionButtons(),
            ],
          ),
        ),
      ),
    );
  }

  // ============================================================
  // HEADER
  // ============================================================

  Widget _buildHeader() {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Choose Profile Avatar',
                style: TextStyle(
                  color: textDark,
                  fontSize: 20,
                  fontWeight: FontWeight.w800,
                ),
              ),

              SizedBox(height: 5),

              Text(
                'Select an avatar that represents you.',
                style: TextStyle(
                  color: textGrey,
                  fontSize: 12,
                ),
              ),
            ],
          ),
        ),

        IconButton(
          tooltip: 'Close',
          onPressed: _cancel,
          icon: const Icon(
            Icons.close_rounded,
            color: textGrey,
          ),
        ),
      ],
    );
  }

  // ============================================================
  // SELECTED AVATAR PREVIEW
  // ============================================================

  Widget _buildSelectedPreview() {
    return Container(
      padding: const EdgeInsets.symmetric(
        vertical: 18,
        horizontal: 12,
      ),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(
        children: [
          Container(
            padding: const EdgeInsets.all(4),
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              border: Border.all(
                color: primary,
                width: 2,
              ),
            ),
            child: UserProfileAvatar(
              username: widget.username,
              avatarId: _selectedAvatar,
              size: 90,
            ),
          ),

          const SizedBox(height: 10),

          Text(
            widget.username,
            textAlign: TextAlign.center,
            style: const TextStyle(
              color: textDark,
              fontSize: 17,
              fontWeight: FontWeight.w800,
            ),
          ),

          const SizedBox(height: 4),

          const Text(
            'Current selection',
            style: TextStyle(
              color: textGrey,
              fontSize: 12,
            ),
          ),
        ],
      ),
    );
  }

  // ============================================================
  // AVATAR GRID
  // ============================================================

  Widget _buildAvatarGrid() {
    return LayoutBuilder(
      builder: (context, constraints) {
        final int columns =
            constraints.maxWidth >= 350 ? 5 : 3;

        return GridView.builder(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          itemCount: ProfileAvatars.ids.length,
          gridDelegate:
              SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: columns,
            crossAxisSpacing: 10,
            mainAxisSpacing: 12,
            childAspectRatio: 0.85,
          ),
          itemBuilder: (context, index) {
            final avatarId = ProfileAvatars.ids[index];

            return _buildAvatarItem(
              avatarId: avatarId,
              index: index,
            );
          },
        );
      },
    );
  }

  // ============================================================
  // INDIVIDUAL AVATAR
  // ============================================================

  Widget _buildAvatarItem({
    required String avatarId,
    required int index,
  }) {
    final bool isSelected = _selectedAvatar == avatarId;

    return Semantics(
      button: true,
      selected: isSelected,
      label: 'Avatar ${index + 1}',
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: () => _selectAvatar(avatarId),
        child: Column(
          children: [
            Expanded(
              child: Center(
                child: AspectRatio(
                  aspectRatio: 1,
                  child: Stack(
                    clipBehavior: Clip.none,
                    children: [
                      Positioned.fill(
                        child: AnimatedContainer(
                          duration: const Duration(
                            milliseconds: 150,
                          ),
                          padding: const EdgeInsets.all(3),
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            border: Border.all(
                              color: isSelected
                                  ? primary
                                  : Colors.transparent,
                              width: 2.5,
                            ),
                          ),
                          child: ClipOval(
                            child: Image.asset(
                              ProfileAvatars.assetPath(
                                avatarId,
                              ),
                              fit: BoxFit.cover,
                              filterQuality:
                                  FilterQuality.medium,
                              errorBuilder: (
                                context,
                                error,
                                stackTrace,
                              ) {
                                return Container(
                                  color: background,
                                  alignment: Alignment.center,
                                  child: const Icon(
                                    Icons.person_rounded,
                                    color: textGrey,
                                  ),
                                );
                              },
                            ),
                          ),
                        ),
                      ),

                      if (isSelected)
                        Positioned(
                          right: 0,
                          bottom: 0,
                          child: Container(
                            padding: const EdgeInsets.all(2),
                            decoration: const BoxDecoration(
                              color: Colors.white,
                              shape: BoxShape.circle,
                            ),
                            child: const Icon(
                              Icons.check_circle_rounded,
                              color: primary,
                              size: 21,
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),

            const SizedBox(height: 5),

            Text(
              (index + 1).toString().padLeft(2, '0'),
              style: TextStyle(
                color: isSelected ? primary : textGrey,
                fontSize: 11,
                fontWeight: isSelected
                    ? FontWeight.w800
                    : FontWeight.w500,
              ),
            ),
          ],
        ),
      ),
    );
  }

  // ============================================================
  // DEFAULT AVATAR OPTION
  // ============================================================

  Widget _buildDefaultAvatarOption() {
    final bool isSelected = _selectedAvatar == null;

    return Semantics(
      button: true,
      selected: isSelected,
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: () => _selectAvatar(null),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 150),
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: isSelected
                ? const Color(0xFFF0F1FF)
                : Colors.white,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: isSelected ? primary : borderColor,
              width: isSelected ? 1.8 : 1,
            ),
          ),
          child: Row(
            children: [
              UserProfileAvatar(
                username: widget.username,
                size: 44,
              ),

              const SizedBox(width: 12),

              const Expanded(
                child: Column(
                  crossAxisAlignment:
                      CrossAxisAlignment.start,
                  children: [
                    Text(
                      'No profile image',
                      style: TextStyle(
                        color: textDark,
                        fontSize: 14,
                        fontWeight: FontWeight.w800,
                      ),
                    ),

                    SizedBox(height: 3),

                    Text(
                      "Use your username's first letter",
                      style: TextStyle(
                        color: textGrey,
                        fontSize: 11,
                      ),
                    ),
                  ],
                ),
              ),

              const SizedBox(width: 8),

              Icon(
                isSelected
                    ? Icons.check_circle_rounded
                    : Icons.radio_button_unchecked_rounded,
                color: isSelected ? primary : textGrey,
                size: 23,
              ),
            ],
          ),
        ),
      ),
    );
  }

  // ============================================================
  // ACTION BUTTONS
  // ============================================================

  Widget _buildActionButtons() {
    return Row(
      children: [
        Expanded(
          child: OutlinedButton(
            onPressed: _cancel,
            style: OutlinedButton.styleFrom(
              foregroundColor: textDark,
              side: const BorderSide(
                color: borderColor,
              ),
              minimumSize: const Size(0, 48),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
            ),
            child: const Text(
              'Cancel',
              style: TextStyle(
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ),

        const SizedBox(width: 12),

        Expanded(
          child: FilledButton(
            onPressed: _saveAvatar,
            style: FilledButton.styleFrom(
              backgroundColor: primary,
              foregroundColor: Colors.white,
              minimumSize: const Size(0, 48),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
            ),
            child: const Text(
              'Save Avatar',
              style: TextStyle(
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ),
      ],
    );
  }
}
