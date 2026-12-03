
import 'package:cloud_functions/cloud_functions.dart';

/// Handles AQ rewards for contest participants based on their final rank.
///
/// Reward calculation is handled securely by the Firebase Cloud Function:
///
/// Rank 1  = 100 AQ
/// Rank 2  = 50 AQ
/// Rank 3  = 33 AQ
/// Rank 4  = 25 AQ
/// Rank 5  = 20 AQ
///
/// Formula: AQ Reward = floor(100 / Rank)
///
/// The Cloud Function must:
/// - Read the generated rank documents.
/// - Add the reward to each user's existing AQ balance.
/// - Prevent duplicate rewards if called more than once.
/// - Never overwrite the user's existing AQ balance.
class ContestAQAwardService {
  ContestAQAwardService({
    FirebaseFunctions? functions,
  }) : _functions = functions ?? FirebaseFunctions.instance;

  final FirebaseFunctions _functions;

  /// Starts AQ reward processing for the specified contest.
  Future<void> awardContestAQ(String contestId) async {
    final String id = contestId.trim();

    if (id.isEmpty) {
      throw ArgumentError('Contest ID cannot be empty.');
    }

    try {
      final HttpsCallable callable =
          _functions.httpsCallable('awardContestAQ');

      await callable.call<void>({
        'contestId': id,
      });
    } on FirebaseFunctionsException catch (e) {
      throw Exception(
        'Contest AQ processing failed: ${e.message ?? e.code}',
      );
    } catch (e) {
      throw Exception(
        'Unable to process contest AQ rewards: $e',
      );
    }
  }
}
