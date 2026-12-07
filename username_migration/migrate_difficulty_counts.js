const admin = require('firebase-admin/app');
const { getFirestore } = require('firebase-admin/firestore');
const serviceAccount = require('./serviceAccountKey.json.json');

admin.initializeApp({
  credential: admin.cert(serviceAccount),
});

const db = getFirestore();

// Default mode is dry run.
// Use --apply to write changes to Firebase.
const APPLY_CHANGES = process.argv.includes('--apply');

async function migrateDifficultyCounts() {
  console.log('==========================================');
  console.log('ForwardAPT Difficulty Counts Migration');
  console.log(`Mode: ${APPLY_CHANGES ? 'APPLY' : 'DRY RUN'}`);
  console.log('==========================================');

  // Cache question difficulties to avoid repeated reads.
  const questionCache = new Map();

  let processedUsers = 0;
  let updatedUsers = 0;
  let skippedUsers = 0;
  let failedUsers = 0;

  // 1. Fetch existing users.
  console.log('\nReading existing users...');

  const usersSnapshot = await db.collection('users').get();

  console.log(`Total users: ${usersSnapshot.size}`);

  // 2. Fetch available topics.
  const topicsSnapshot = await db
    .collection('Common_questions')
    .get();

  const topics = topicsSnapshot.docs.map(doc => doc.id);

  console.log(`Total topics: ${topics.length}`);

  // 3. Process each user.
  for (const userDoc of usersSnapshot.docs) {
    processedUsers++;

    const userId = userDoc.id;
    const userData = userDoc.data();
    const username = userData.userName || 'Student';

    console.log('\n------------------------------------------');
    console.log(`User: ${username}`);
    console.log(`UID: ${userId}`);

    try {
      let easySolvedCount = 0;
      let mediumSolvedCount = 0;
      let hardSolvedCount = 0;
      let missingQuestions = 0;
      let unknownDifficulty = 0;
      let totalSolvedRecords = 0;

      // 4. Read topic-wise solved records.
      for (const topic of topics) {
        const solvedSnapshot = await userDoc.ref
          .collection('solved')
          .doc(topic)
          .collection('questions')
          .get();

        for (const solvedDoc of solvedSnapshot.docs) {
          totalSolvedRecords++;

          const questionId = solvedDoc.id;
          const cacheKey = JSON.stringify([topic, questionId]);

          let difficulty;

          // Reuse previously fetched question difficulty.
          if (questionCache.has(cacheKey)) {
            difficulty = questionCache.get(cacheKey);
          } else {
            const questionSnapshot = await db
              .collection('Common_questions')
              .doc(topic)
              .collection('questions')
              .doc(questionId)
              .get();

            if (!questionSnapshot.exists) {
              questionCache.set(cacheKey, null);
              missingQuestions++;
              continue;
            }

            const questionData = questionSnapshot.data();

            difficulty = String(
              questionData.difficulty ??
              questionData.level ??
              ''
            ).trim().toLowerCase();

            questionCache.set(cacheKey, difficulty);
          }

          if (difficulty === null) {
            missingQuestions++;
            continue;
          }

          // 5. Calculate difficulty-wise counts.
          switch (difficulty) {
            case 'easy':
              easySolvedCount++;
              break;

            case 'medium':
              mediumSolvedCount++;
              break;

            case 'hard':
              hardSolvedCount++;
              break;

            default:
              unknownDifficulty++;
              break;
          }
        }
      }

      const calculatedTotal =
        easySolvedCount +
        mediumSolvedCount +
        hardSolvedCount;

      const existingTotal =
        Number(userData.problemSolvedCount ?? 0);

      console.log(`Existing solved count : ${existingTotal}`);
      console.log(`Solved records        : ${totalSolvedRecords}`);
      console.log(`Easy solved           : ${easySolvedCount}`);
      console.log(`Medium solved         : ${mediumSolvedCount}`);
      console.log(`Hard solved           : ${hardSolvedCount}`);
      console.log(`Calculated total      : ${calculatedTotal}`);
      console.log(`Missing questions     : ${missingQuestions}`);
      console.log(`Unknown difficulty    : ${unknownDifficulty}`);

      // 6. Protect users with inconsistent records.
      if (
        missingQuestions > 0 ||
        unknownDifficulty > 0 ||
        calculatedTotal !== existingTotal
      ) {
        console.log(
          'WARNING: Inconsistent solved records. User skipped.'
        );

        skippedUsers++;
        continue;
      }

      const newFields = {
        easySolvedCount,
        mediumSolvedCount,
        hardSolvedCount,
      };

      // 7. Skip users whose counts are already correct.
      if (
        userData.easySolvedCount === easySolvedCount &&
        userData.mediumSolvedCount === mediumSolvedCount &&
        userData.hardSolvedCount === hardSolvedCount
      ) {
        console.log('Already migrated correctly.');
        skippedUsers++;
        continue;
      }

      // 8. Save only the three new fields.
      if (APPLY_CHANGES) {
        const updated = await db.runTransaction(
          async transaction => {
            const latestSnapshot = await transaction.get(
              userDoc.ref
            );

            if (!latestSnapshot.exists) {
              return false;
            }

            const latestData = latestSnapshot.data();

            const latestTotal = Number(
              latestData.problemSolvedCount ?? 0
            );

            // Avoid overwriting counts if the user solved
            // another question during migration.
            if (latestTotal !== existingTotal) {
              return false;
            }

            transaction.update(userDoc.ref, newFields);

            return true;
          }
        );

        if (!updated) {
          console.log(
            'User changed during migration. User skipped.'
          );

          skippedUsers++;
          continue;
        }

        console.log('Successfully updated Firebase.');
      } else {
        console.log('DRY RUN: Ready to update.');
      }

      updatedUsers++;
    } catch (error) {
      failedUsers++;

      console.error(
        `Failed to process ${username}:`,
        error.message
      );
    }
  }

  // 9. Migration summary.
  console.log('\n==========================================');
  console.log('MIGRATION SUMMARY');
  console.log('==========================================');
  console.log(`Processed users : ${processedUsers}`);
  console.log(
    `${APPLY_CHANGES ? 'Updated' : 'Ready to update'} : ${updatedUsers}`
  );
  console.log(`Skipped users   : ${skippedUsers}`);
  console.log(`Failed users    : ${failedUsers}`);
  console.log(`Cached questions: ${questionCache.size}`);
  console.log('==========================================');

  if (!APPLY_CHANGES) {
    console.log('\nDry run completed.');
    console.log('No Firebase documents were modified.');
    console.log('\nTo apply the migration, run:');
    console.log('node migrate_difficulty_counts.js --apply');
  } else {
    console.log('\nMigration completed.');
    console.log('Existing AQ, streak and rank were not modified.');
  }

  if (failedUsers > 0) {
    process.exitCode = 1;
  }
}

migrateDifficultyCounts().catch(error => {
  console.error('Migration failed:', error);
  process.exitCode = 1;
});