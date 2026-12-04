
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';

import 'firebase_options.dart';
import 'auth/login_screen.dart';
import 'auth/register_screen.dart';

// Student Dashboard
import 'home/dashboard.dart';

// Admin Dashboard
import 'admin/admin_dashboard.dart';

// Compare
import 'profile/compare_result_screen.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  await Firebase.initializeApp(
    options: DefaultFirebaseOptions.currentPlatform,
  );

  runApp(const ForwardAPT());
}

class ForwardAPT extends StatelessWidget {
  const ForwardAPT({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      title: 'ForwardAPT',

      theme: ThemeData(
        useMaterial3: true,
        colorScheme: ColorScheme.fromSeed(
          seedColor: const Color(0xFF4F46E5),
        ),
        scaffoldBackgroundColor: const Color(0xFFF7F8FC),
      ),

      home: const AuthGate(),

      routes: {
        '/login': (context) => const LoginScreen(),
        '/register': (context) => const RegisterScreen(),
        '/home': (context) => const Dashboard(),
        '/admin-dashboard': (context) => const AdminDashboard(),
      },

      // COMPARE RESULTS ROUTE
      onGenerateRoute: (settings) {
        if (settings.name == '/compare-results') {
          final args =
              settings.arguments as Map<String, dynamic>;

          return MaterialPageRoute(
            builder: (context) => CompareResultScreen(
              user1Id: args['user1Id'],
              user1Name: args['user1Name'],
              user2Id: args['user2Id'],
              user2Name: args['user2Name'],
            ),
          );
        }

        return null;
      },
    );
  }
}

// =====================================================
// AUTHENTICATION GATE
// =====================================================

class AuthGate extends StatefulWidget {
  const AuthGate({super.key});

  @override
  State<AuthGate> createState() => _AuthGateState();
}

class _AuthGateState extends State<AuthGate> {
  final Map<String, Future<String?>> _roleFutures = {};

  // =====================================================
  // GET CURRENT IST DATE
  // =====================================================

  String getTodayIST() {
    final DateTime istNow = DateTime.now()
        .toUtc()
        .add(const Duration(hours: 5, minutes: 30));

    return '${istNow.year.toString().padLeft(4, '0')}-'
        '${istNow.month.toString().padLeft(2, '0')}-'
        '${istNow.day.toString().padLeft(2, '0')}';
  }

  // =====================================================
  // CHECK LOGIN AQ AND GET USER ROLE
  // =====================================================

  Future<String?> getUserRole(String uid) {
    return _roleFutures.putIfAbsent(uid, () async {
      final userRef = FirebaseFirestore.instance
          .collection('users')
          .doc(uid);

      return FirebaseFirestore.instance.runTransaction<String?>(
        (transaction) async {
          final document = await transaction.get(userRef);

          if (!document.exists) {
            return null;
          }

          final userData = document.data()!;
          final String role =
              userData['role']?.toString() ?? 'user';

          final String today = getTodayIST();

          // ---------------------------------------------
          // LOGIN AQ: +2 ONCE PER IST CALENDAR DAY
          // ---------------------------------------------

          final String? lastAQLoginDate =
              userData['lastAQLoginDate']?.toString();

          final int currentAQ =
              (userData['AQ'] as num?)?.toInt() ?? 0;

          final bool shouldAwardAQ =
              lastAQLoginDate != today;

          if (shouldAwardAQ) {
            final int newAQ = currentAQ + 2;

            transaction.update(userRef, {
              'AQ': newAQ,
              'lastAQLoginDate': today,
            });

            debugPrint('========== LOGIN AQ ==========');
            debugPrint('User ID: $uid');
            debugPrint('Previous AQ: $currentAQ');
            debugPrint('Login reward: +2');
            debugPrint('New AQ: $newAQ');
            debugPrint('Date: $today');
            debugPrint('==============================');
          } else if (userData['AQ'] == null) {
            // Safety: ensure the AQ field exists.
            transaction.update(userRef, {
              'AQ': currentAQ,
            });
          }

          return role;
        },
      );
    });
  }

  // =====================================================
  // BUILD AUTHENTICATION GATE
  // =====================================================

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<User?>(
      stream: FirebaseAuth.instance.authStateChanges(),

      builder: (context, authSnapshot) {
        // Waiting for Firebase authentication.
        if (authSnapshot.connectionState ==
            ConnectionState.waiting) {
          return const LoadingScreen();
        }

        // No authenticated user.
        final User? user = authSnapshot.data;

        if (user == null) {
          return const LoginScreen();
        }

        // Authenticated user:
        // Update AQ and retrieve their Firestore role.
        return FutureBuilder<String?>(
          future: getUserRole(user.uid),

          builder: (context, roleSnapshot) {
            if (roleSnapshot.connectionState ==
                ConnectionState.waiting) {
              return const LoadingScreen();
            }

            if (roleSnapshot.hasError) {
              debugPrint(
                'AUTH GATE ERROR: ${roleSnapshot.error}',
              );

              return ErrorScreen(
                onRetry: () {
                  setState(() {
                    _roleFutures.remove(user.uid);
                  });
                },
              );
            }

            final String? role = roleSnapshot.data;

            // Invalid or missing user profile.
            if (role == null) {
              FirebaseAuth.instance.signOut();
              return const LoadingScreen();
            }

            // Open the correct dashboard.
            if (role == 'admin') {
              return const AdminDashboard();
            }

            return const Dashboard();
          },
        );
      },
    );
  }
}

// =====================================================
// LOADING SCREEN
// =====================================================

class LoadingScreen extends StatelessWidget {
  const LoadingScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return const Scaffold(
      body: Center(
        child: CircularProgressIndicator(),
      ),
    );
  }
}

// =====================================================
// ERROR SCREEN
// =====================================================

class ErrorScreen extends StatelessWidget {
  final VoidCallback onRetry;

  const ErrorScreen({
    super.key,
    required this.onRetry,
  });

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text(
              'Unable to load your account.',
              style: TextStyle(fontSize: 16),
            ),
            const SizedBox(height: 16),
            FilledButton(
              onPressed: onRetry,
              child: const Text('Try Again'),
            ),
          ],
        ),
      ),
    );
  }
}
