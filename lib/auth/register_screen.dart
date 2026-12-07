import 'dart:async';
import 'dart:convert';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';

// =====================================================
// NAME ALREADY EXISTS EXCEPTION
// =====================================================

class _NameAlreadyTakenException implements Exception {}

// =====================================================
// REGISTER SCREEN
// =====================================================

class RegisterScreen extends StatefulWidget {
  const RegisterScreen({super.key});

  @override
  State<RegisterScreen> createState() => _RegisterScreenState();
}

class _RegisterScreenState extends State<RegisterScreen> {
  final nameController = TextEditingController();
  final emailController = TextEditingController();
  final passwordController = TextEditingController();
  final confirmPasswordController = TextEditingController();

  bool isLoading = false;
  bool obscurePassword = true;
  bool obscureConfirmPassword = true;

  // Name availability state
  String? nameError;
  bool isCheckingName = false;

  Timer? nameCheckTimer;
  int nameCheckRequest = 0;

  // =====================================================
  // NORMALIZE NAME
  // =====================================================

  String normalizeName(String name) {
    return name.trim().toLowerCase();
  }

  // =====================================================
  // GENERATE FIRESTORE DOCUMENT ID
  // =====================================================

  String getNameDocumentId(String normalizedName) {
    return base64Url.encode(
      utf8.encode(normalizedName),
    );
  }

  // =====================================================
  // LIVE NAME AVAILABILITY CHECK
  // =====================================================

  void checkNameAvailability(String value) {
    nameCheckTimer?.cancel();

    final int currentRequest = ++nameCheckRequest;

    final String name = value.trim();

    if (name.isEmpty) {
      setState(() {
        nameError = null;
        isCheckingName = false;
      });
      return;
    }

    setState(() {
      nameError = null;
      isCheckingName = true;
    });

    nameCheckTimer = Timer(
      const Duration(milliseconds: 400),
      () async {
        try {
          final String normalizedName = normalizeName(name);

          final String documentId =
              getNameDocumentId(normalizedName);

          final snapshot = await FirebaseFirestore.instance
              .collection('usernames')
              .doc(documentId)
              .get();

          if (!mounted ||
              currentRequest != nameCheckRequest) {
            return;
          }

          // Ignore outdated results.
          if (normalizeName(nameController.text) !=
              normalizedName) {
            return;
          }

          setState(() {
            nameError = snapshot.exists
                ? 'Already exist username'
                : null;

            isCheckingName = false;
          });
        } catch (e) {
          debugPrint('NAME CHECK ERROR: $e');

          if (!mounted ||
              currentRequest != nameCheckRequest) {
            return;
          }

          setState(() {
            nameError =
                'Could not verify name. Please try again.';
            isCheckingName = false;
          });
        }
      },
    );
  }

  // =====================================================
  // FINAL NAME AVAILABILITY CHECK
  // =====================================================

  Future<bool> verifyNameAvailability(
    String normalizedName,
  ) async {
    final String documentId =
        getNameDocumentId(normalizedName);

    final snapshot = await FirebaseFirestore.instance
        .collection('usernames')
        .doc(documentId)
        .get();

    if (snapshot.exists) {
      if (mounted) {
        setState(() {
          nameError = 'Already exist username';
          isCheckingName = false;
        });
      }

      return false;
    }

    if (mounted) {
      setState(() {
        nameError = null;
        isCheckingName = false;
      });
    }

    return true;
  }

  // =====================================================
  // REGISTER
  // =====================================================

  Future<void> register() async {
    final String name = nameController.text.trim();

    final String email = emailController.text.trim();

    final String password = passwordController.text;

    final String confirmPassword =
        confirmPasswordController.text;

    // -----------------------------------------------------
    // 1. FIELD VALIDATION
    // -----------------------------------------------------

    if (name.isEmpty ||
        email.isEmpty ||
        password.isEmpty ||
        confirmPassword.isEmpty) {
      showMessage('Please fill in all fields.');
      return;
    }

    if (password.length < 6) {
      showMessage('Password must be at least 6 characters.');
      return;
    }

    if (password != confirmPassword) {
      showMessage('Passwords do not match.');
      return;
    }

    final String normalizedName = normalizeName(name);

    if (normalizedName.isEmpty) {
      showMessage('Please enter a valid name.');
      return;
    }

    if (isLoading) return;

    nameCheckTimer?.cancel();
    nameCheckRequest++;

    setState(() {
      isLoading = true;
      isCheckingName = false;
    });

    User? createdUser;

    final String nameDocumentId =
        getNameDocumentId(normalizedName);

    try {
      // -----------------------------------------------------
      // 2. CHECK NAME BEFORE CREATING ACCOUNT
      // -----------------------------------------------------

      final bool isNameAvailable =
          await verifyNameAvailability(normalizedName);

      if (!isNameAvailable) {
        showMessage('This name is already taken.');
        return;
      }

      // -----------------------------------------------------
      // 3. CREATE FIREBASE AUTHENTICATION ACCOUNT
      // -----------------------------------------------------

      final credential =
          await FirebaseAuth.instance.createUserWithEmailAndPassword(
        email: email,
        password: password,
      );

      createdUser = credential.user;

      if (createdUser == null) {
        throw Exception('User account could not be created.');
      }

      // -----------------------------------------------------
      // 4. UPDATE DISPLAY NAME
      // -----------------------------------------------------

      await createdUser.updateDisplayName(name);

      // -----------------------------------------------------
      // 5. FIRESTORE REFERENCES
      // -----------------------------------------------------

      final firestore = FirebaseFirestore.instance;

      final nameRef = firestore
          .collection('usernames')
          .doc(nameDocumentId);

      final userRef = firestore
          .collection('users')
          .doc(createdUser.uid);

      // -----------------------------------------------------
      // 6. ATOMIC NAME CHECK AND USER REGISTRATION
      // -----------------------------------------------------

      await firestore.runTransaction((transaction) async {
        final nameSnapshot =
            await transaction.get(nameRef);

        // Final duplicate protection.
        if (nameSnapshot.exists) {
          throw _NameAlreadyTakenException();
        }

        // Save unique name index.
        transaction.set(nameRef, {
          'uid': createdUser!.uid,
          'name': name,
          'createdAt': FieldValue.serverTimestamp(),
        });

        // Existing users collection structure.
        transaction.set(userRef, {
          'userName': name,
          'gmail': email,
          'createdAt': FieldValue.serverTimestamp(),
          'streak': 0,
          'lastSubmissionAt': null,
          'problemSolvedCount': 0,
          'easySolvedCount': 0,
          'mediumSolvedCount': 0,
          'hardSolvedCount': 0,
          'AQ': 0,
          'role': 'user',
        });
      });

      // -----------------------------------------------------
      // 7. REGISTRATION SUCCESS
      // -----------------------------------------------------

      if (!mounted) return;

      showMessage('Account created successfully!');

      // -----------------------------------------------------
      // 8. NAVIGATE TO STUDENT HOME
      // -----------------------------------------------------

      Navigator.pushReplacementNamed(context, '/home');

    } on _NameAlreadyTakenException {
      // -----------------------------------------------------
      // DUPLICATE NAME
      // -----------------------------------------------------

      await rollbackRegistration(
        createdUser,
        nameDocumentId,
      );

      if (mounted) {
        setState(() {
          nameError = 'Already exist username';
        });

        showMessage('This name is already taken.');
      }

    } on FirebaseAuthException catch (e) {
      // -----------------------------------------------------
      // FIREBASE AUTHENTICATION ERRORS
      // -----------------------------------------------------

      await rollbackRegistration(
        createdUser,
        nameDocumentId,
      );

      String message = 'Registration failed.';

      if (e.code == 'email-already-in-use') {
        message = 'An account already exists with this Gmail.';
      } else if (e.code == 'invalid-email') {
        message = 'Please enter a valid email.';
      } else if (e.code == 'weak-password') {
        message = 'Password is too weak.';
      } else if (e.code == 'network-request-failed') {
        message =
            'Network error. Please check your internet connection.';
      }

      if (mounted) {
        showMessage(message);
      }

    } catch (e) {
      // -----------------------------------------------------
      // OTHER ERRORS
      // -----------------------------------------------------

      debugPrint('REGISTRATION ERROR: $e');

      await rollbackRegistration(
        createdUser,
        nameDocumentId,
      );

      if (mounted) {
        showMessage(
          'Could not create your account. Please try again.',
        );
      }

    } finally {
      if (mounted) {
        setState(() {
          isLoading = false;
        });
      }
    }
  }

  // =====================================================
  // ROLLBACK FAILED REGISTRATION
  // =====================================================

  Future<void> rollbackRegistration(
    User? user,
    String nameDocumentId,
  ) async {
    if (user == null) return;

    final firestore = FirebaseFirestore.instance;

    final nameRef = firestore
        .collection('usernames')
        .doc(nameDocumentId);

    final userRef = firestore
        .collection('users')
        .doc(user.uid);

    // Remove only records owned by this account.
    try {
      await firestore.runTransaction((transaction) async {
        final nameSnapshot =
            await transaction.get(nameRef);

        final userSnapshot =
            await transaction.get(userRef);

        if (nameSnapshot.exists &&
            nameSnapshot.data()?['uid'] == user.uid) {
          transaction.delete(nameRef);
        }

        if (userSnapshot.exists) {
          transaction.delete(userRef);
        }
      });
    } catch (e) {
      debugPrint('FIRESTORE ROLLBACK ERROR: $e');
    }

    // Delete newly created authentication account.
    try {
      await user.delete();
    } catch (e) {
      debugPrint('AUTH ROLLBACK ERROR: $e');
    }
  }

  // =====================================================
  // SHOW MESSAGE
  // =====================================================

  void showMessage(String message) {
    if (!mounted) return;

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
      ),
    );
  }

  // =====================================================
  // DISPOSE CONTROLLERS
  // =====================================================

  @override
  void dispose() {
    nameCheckTimer?.cancel();

    nameController.dispose();
    emailController.dispose();
    passwordController.dispose();
    confirmPasswordController.dispose();

    super.dispose();
  }

  // =====================================================
  // UI
  // =====================================================

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(
                maxWidth: 420,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // Logo
                  const Icon(
                    Icons.school_rounded,
                    size: 72,
                  ),

                  const SizedBox(height: 20),

                  // App Name
                  const Text(
                    'Create Account',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 30,
                      fontWeight: FontWeight.bold,
                    ),
                  ),

                  const SizedBox(height: 8),

                  const Text(
                    'Start your aptitude journey with ForwardAPT.',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 15,
                    ),
                  ),

                  const SizedBox(height: 32),

                  // NAME WITH LIVE VALIDATION
                  TextField(
                    controller: nameController,
                    textCapitalization: TextCapitalization.words,
                    onChanged: checkNameAvailability,
                    decoration: InputDecoration(
                      labelText: 'Name',
                      labelStyle: TextStyle(
                        color: nameError != null
                            ? Colors.red
                            : null,
                      ),
                      prefixIcon: const Icon(
                        Icons.person_outline,
                      ),
                      border: const OutlineInputBorder(),
                      errorText: nameError,
                      suffixIcon: isCheckingName
                          ? const Padding(
                              padding: EdgeInsets.all(14),
                              child: SizedBox(
                                width: 18,
                                height: 18,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              ),
                            )
                          : nameError == null &&
                                  nameController.text.trim().isNotEmpty
                              ? const Icon(
                                  Icons.check_circle_outline,
                                  color: Colors.green,
                                )
                              : null,
                    ),
                  ),

                  const SizedBox(height: 16),

                  // EMAIL
                  TextField(
                    controller: emailController,
                    keyboardType: TextInputType.emailAddress,
                    decoration: const InputDecoration(
                      labelText: 'Email',
                      prefixIcon: Icon(Icons.email_outlined),
                      border: OutlineInputBorder(),
                    ),
                  ),

                  const SizedBox(height: 16),

                  // PASSWORD
                  TextField(
                    controller: passwordController,
                    obscureText: obscurePassword,
                    decoration: InputDecoration(
                      labelText: 'Password',
                      prefixIcon: const Icon(
                        Icons.lock_outline,
                      ),
                      border: const OutlineInputBorder(),
                      suffixIcon: IconButton(
                        onPressed: () {
                          setState(() {
                            obscurePassword = !obscurePassword;
                          });
                        },
                        icon: Icon(
                          obscurePassword
                              ? Icons.visibility_outlined
                              : Icons.visibility_off_outlined,
                        ),
                      ),
                    ),
                  ),

                  const SizedBox(height: 16),

                  // CONFIRM PASSWORD
                  TextField(
                    controller: confirmPasswordController,
                    obscureText: obscureConfirmPassword,
                    decoration: InputDecoration(
                      labelText: 'Confirm Password',
                      prefixIcon: const Icon(
                        Icons.lock_outline,
                      ),
                      border: const OutlineInputBorder(),
                      suffixIcon: IconButton(
                        onPressed: () {
                          setState(() {
                            obscureConfirmPassword =
                                !obscureConfirmPassword;
                          });
                        },
                        icon: Icon(
                          obscureConfirmPassword
                              ? Icons.visibility_outlined
                              : Icons.visibility_off_outlined,
                        ),
                      ),
                    ),
                  ),

                  const SizedBox(height: 24),

                  // CREATE ACCOUNT BUTTON
                  SizedBox(
                    height: 52,
                    child: FilledButton(
                      onPressed: isLoading ? null : register,
                      child: isLoading
                          ? const SizedBox(
                              height: 24,
                              width: 24,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                              ),
                            )
                          : const Text(
                              'Create Account',
                              style: TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                    ),
                  ),

                  const SizedBox(height: 16),

                  // LOGIN NAVIGATION
                  TextButton(
                    onPressed: isLoading
                        ? null
                        : () {
                            Navigator.pushReplacementNamed(
                              context,
                              '/login',
                            );
                          },
                    child: const Text(
                      'Already have an account? Login',
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
