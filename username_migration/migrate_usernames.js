
const { initializeApp, cert } = require("firebase-admin/app");
const { getFirestore, FieldValue } = require("firebase-admin/firestore");
const serviceAccount = require("./serviceAccountKey.json");

initializeApp({
  credential: cert(serviceAccount),
});

const db = getFirestore();

function getNameDocumentId(normalizedName) {
  return Buffer.from(normalizedName, "utf8")
    .toString("base64")
    .replace(/\+/g, "-")
    .replace(/\//g, "_");
}

async function migrateUsernames() {
  try {
    console.log("Reading existing users...");

    const usersSnapshot = await db.collection("users").get();

    const usernames = new Map();
    const duplicates = [];

    for (const userDoc of usersSnapshot.docs) {
      const data = userDoc.data();
      const originalName = data.userName;

      if (typeof originalName !== "string" || !originalName.trim()) {
        console.log(`Skipping invalid username: ${userDoc.id}`);
        continue;
      }

      const normalizedName = originalName.trim().toLowerCase();

      if (usernames.has(normalizedName)) {
        duplicates.push({
          username: normalizedName,
          firstUid: usernames.get(normalizedName).uid,
          duplicateUid: userDoc.id,
        });
        continue;
      }

      usernames.set(normalizedName, {
        uid: userDoc.id,
        name: normalizedName,
      });
    }

    if (duplicates.length > 0) {
      console.error("\nDuplicate usernames found:");
      console.table(duplicates);
      throw new Error("Resolve duplicate usernames before migration.");
    }

    console.log(`Found ${usernames.size} unique usernames.`);

    let batch = db.batch();
    let batchCount = 0;
    let totalCreated = 0;

    for (const [normalizedName, user] of usernames) {
      const documentId = getNameDocumentId(normalizedName);
      const usernameRef = db.collection("usernames").doc(documentId);

      const existingDoc = await usernameRef.get();

      if (existingDoc.exists) {
        console.log(`Already indexed: ${normalizedName}`);
        continue;
      }

      batch.create(usernameRef, {
        uid: user.uid,
        name: user.name,
        createdAt: FieldValue.serverTimestamp(),
      });

      batchCount++;
      totalCreated++;

      if (batchCount === 400) {
        await batch.commit();
        console.log(`Committed ${totalCreated} records.`);
        batch = db.batch();
        batchCount = 0;
      }
    }

    if (batchCount > 0) {
      await batch.commit();
    }

    console.log("\nMigration completed successfully!");
    console.log(`New records created: ${totalCreated}`);
    console.log("Existing users collection was not modified.");
  } catch (error) {
    console.error("\nMigration failed:", error);
    process.exitCode = 1;
  }
}

migrateUsernames();
