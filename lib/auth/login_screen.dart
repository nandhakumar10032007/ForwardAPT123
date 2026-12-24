
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';

import '../services/auth_session_service.dart';

class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key});

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  final TextEditingController emailController =
      TextEditingController();

  final TextEditingController passwordController =
      TextEditingController();

  final AuthSessionService _session =
      AuthSessionService.instance;

  bool isLoading = false;
  bool obscurePassword = true;

  // =====================================================
  // LOGIN
  // =====================================================

  Future<void> login() async {
    // Prevent multiple simultaneous login requests.

    if (isLoading) return;

    final String email = emailController.text.trim();
    final String password = passwordController.text;

    // Validate fields.

    if (email.isEmpty || password.isEmpty) {
      showMessage('Please enter email and password.');
      return;
    }

    setState(() {
      isLoading = true;
    });

    try {
      // AuthSessionService handles:
      //
      // 1. Firebase email/password authentication.
      // 2. Online account verification.
      // 3. Firestore user role.
      // 4. Daily +2 login AQ.
      // 5. Existing streak checking.
      // 6. Saving verified role locally.

      final String role = await _session.signIn(
        email: email,
        password: password,
      );

      if (!mounted) return;

      // Clear the password after successful login.

      passwordController.clear();

      // Both named routes now use AuthGate.
      //
      // If this LoginScreen is already inside AuthGate,
      // the authentication listener handles navigation
      // automatically.

      final String? currentRoute =
          ModalRoute.of(context)?.settings.name;

      if (currentRoute == '/') {
        return;
      }

      // Handle login screens opened through named routes.

      Navigator.pushNamedAndRemoveUntil(
        context,
        role == 'admin'
            ? '/admin-dashboard'
            : '/home',
        (route) => false,
      );
    }

    // ===================================================
    // FIREBASE AUTHENTICATION ERRORS
    // ===================================================

    on FirebaseAuthException catch (e) {
      String message = 'Login failed.';

      if (e.code == 'invalid-credential') {
        message = 'Invalid email or password.';
      } else if (e.code == 'user-not-found') {
        message = 'No account found with this email.';
      } else if (e.code == 'wrong-password') {
        message = 'Incorrect password.';
      } else if (e.code == 'invalid-email') {
        message = 'Please enter a valid email.';
      } else if (e.code == 'user-disabled') {
        message = 'This account has been disabled.';
      } else if (e.code == 'too-many-requests') {
        message = 'Too many attempts. Please try again later.';
      } else if (e.code == 'network-request-failed') {
        message =
            'Network error. Please check your internet connection.';
      } else if (e.code == 'user-token-expired' ||
          e.code == 'invalid-user-token') {
        message = 'Your session has expired. Please login again.';
      }

      if (mounted) {
        showMessage(message);
      }
    }

    // ===================================================
    // FIRESTORE AND OTHER FIREBASE ERRORS
    // ===================================================

    on FirebaseException catch (e) {
      String message = 'Unable to verify your account.';

      if (e.code == 'unavailable' ||
          e.code == 'deadline-exceeded') {
        message =
            'Network error. Please check your internet connection.';
      } else if (e.code == 'permission-denied') {
        message = 'Unable to access your account.';
      }

      debugPrint('LOGIN FIREBASE ERROR: $e');

      if (mounted) {
        showMessage(message);
      }
    }

    // ===================================================
    // ACCOUNT VERIFICATION ERRORS
    // ===================================================

    on StateError catch (e) {
      debugPrint('LOGIN SESSION ERROR: $e');

      if (mounted) {
        showMessage(e.message);
      }
    }

    // ===================================================
    // OTHER ERRORS
    // ===================================================

    catch (e) {
      debugPrint('LOGIN ERROR: $e');

      if (mounted) {
        showMessage('Error: $e');
      }
    }

    // ===================================================
    // STOP LOADING
    // ===================================================

    finally {
      if (mounted) {
        setState(() {
          isLoading = false;
        });
      }
    }
  }

  // =====================================================
  // SHOW SNACKBAR MESSAGE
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
    emailController.dispose();
    passwordController.dispose();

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
                  // Logo.
                  const Icon(
                    Icons.school_rounded,
                    size: 80,
                  ),

                  const SizedBox(height: 20),

                  // App Name.
                  const Text(
                    'ForwardAPT',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 32,
                      fontWeight: FontWeight.bold,
                    ),
                  ),

                  const SizedBox(height: 8),

                  // Subtitle.
                  const Text(
                    'Aptitude practice made simple.',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 16,
                    ),
                  ),

                  const SizedBox(height: 40),

                  // Email.
                  TextField(
                    controller: emailController,
                    keyboardType: TextInputType.emailAddress,
                    textInputAction: TextInputAction.next,
                    decoration: const InputDecoration(
                      labelText: 'Email',
                      hintText: 'Enter your email',
                      prefixIcon: Icon(Icons.email_outlined),
                      border: OutlineInputBorder(),
                    ),
                  ),

                  const SizedBox(height: 16),

                  // Password.
                  TextField(
                    controller: passwordController,
                    obscureText: obscurePassword,
                    textInputAction: TextInputAction.done,
                    onSubmitted: (_) {
                      if (!isLoading) {
                        login();
                      }
                    },
                    decoration: InputDecoration(
                      labelText: 'Password',
                      hintText: 'Enter your password',
                      prefixIcon: const Icon(Icons.lock_outline),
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

                  const SizedBox(height: 24),

                  // Login Button.
                  SizedBox(
                    height: 52,
                    child: FilledButton(
                      onPressed: isLoading ? null : login,
                      child: isLoading
                          ? const SizedBox(
                              height: 24,
                              width: 24,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                              ),
                            )
                          : const Text(
                              'Login',
                              style: TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                    ),
                  ),

                  const SizedBox(height: 16),

                  // Register Button.
                  TextButton(
                    onPressed: isLoading
                        ? null
                        : () {
                            Navigator.pushReplacementNamed(
                              context,
                              '/register',
                            );
                          },
                    child: const Text(
                      "Don't have an account? Register",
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
