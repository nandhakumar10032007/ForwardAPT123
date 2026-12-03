
const { initializeApp, cert } = require('firebase-admin/app');
const { getFirestore } = require('firebase-admin/firestore');

const serviceAccount = require('./serviceAccountKey.json');

// Initialize Firebase Admin
const app = initializeApp({
  credential: cert(serviceAccount),
});

const db = getFirestore(app);

async function migrateAQRank() {
  console.log('Starting AQ_Rank migration...\n');

  try {
    const usersSnapshot = await db.collection('users').get();

    console.log(`Found ${usersSnapshot.size} users.\n`);

    let created = 0;
    let skipped = 0;

    const batchLimit = 450;
    let batch = db.batch();
    let batchCount = 0;

    for (const userDoc of usersSnapshot.docs) {
      const data = userDoc.data();

      const rankRef = db.collection('AQ_Rank').doc(userDoc.id);

      const existing = await rankRef.get();

      if (existing.exists) {
        skipped++;
        continue;
      }

      batch.set(rankRef, {
        Username: (data.userName || 'Student').toString().trim(),
        AQ: Number(data.AQ) || 0,
        LastSubmissionAt: data.lastSubmissionAt || null,
      });

      created++;
      batchCount++;

      if (batchCount >= batchLimit) {
        await batch.commit();
        console.log(`Saved ${created} records...`);

        batch = db.batch();
        batchCount = 0;
      }
    }

    if (batchCount > 0) {
      await batch.commit();
    }

    console.log('\n========== MIGRATION COMPLETE ==========');
    console.log(`Created: ${created}`);
    console.log(`Already existed: ${skipped}`);
    console.log('========================================');

  } catch (error) {
    console.error('Migration failed:', error);
  }
}

migrateAQRank();
