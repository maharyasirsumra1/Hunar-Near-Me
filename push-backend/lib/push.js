'use strict';

// Hunar Near Me push sender (FCM). The Firebase service-account key
// lives ONLY in the FIREBASE_SERVICE_ACCOUNT_JSON environment
// variable on Vercel — never in this repo, never in the app.

const ALLOWED_TYPES = new Set([
  'new_request',
  'new_offer',
  'offer_accepted',
  'offer_rejected',
  'offer_countered',
  'booking_update',
  'new_message',
  'announcement',
  'worker_approved',
  'worker_rejected',
  'fee_update',
  'support_reply',
  'review',
  'general',
]);

const MAX_USER_IDS = 500;
const MAX_TOKENS = 500; // FCM multicast hard cap.

function parseServiceAccount(raw) {
  if (!raw || typeof raw !== 'string' || !raw.trim()) return null;
  try {
    const parsed = JSON.parse(raw);
    if (!parsed.project_id || !parsed.client_email || !parsed.private_key) {
      return null;
    }
    // Vercel env values often carry the PEM newlines escaped.
    parsed.private_key = String(parsed.private_key).replace(/\\n/g, '\n');
    return parsed;
  } catch (_) {
    return null;
  }
}

function isConfigured(env) {
  return parseServiceAccount(env.FIREBASE_SERVICE_ACCOUNT_JSON) !== null;
}

let cachedAdmin = null;
function getAdmin(env) {
  if (cachedAdmin) return cachedAdmin;
  const serviceAccount = parseServiceAccount(env.FIREBASE_SERVICE_ACCOUNT_JSON);
  if (!serviceAccount) return null;
  // Required lazily so unit tests can inject a fake admin instead.
  const admin = require('firebase-admin');
  if (!admin.apps.length) {
    admin.initializeApp({
      credential: admin.credential.cert(serviceAccount),
    });
  }
  cachedAdmin = admin;
  return admin;
}

function cleanString(value, max) {
  return typeof value === 'string' ? value.trim().slice(0, max) : '';
}

/// Validate + normalise the request body. Returns {error} or payload.
function validatePayload(body, senderId) {
  if (!body || typeof body !== 'object') return { error: 'invalid_body' };
  const type = cleanString(body.type, 40) || 'general';
  if (!ALLOWED_TYPES.has(type)) return { error: 'invalid_type' };
  const title = cleanString(body.title, 120);
  const text = cleanString(body.body, 500);
  if (!title || !text) return { error: 'missing_title_or_body' };
  const rawIds = Array.isArray(body.userIds)
    ? body.userIds
    : body.userId
      ? [body.userId]
      : [];
  const userIds = [
    ...new Set(
      rawIds
        .filter((id) => typeof id === 'string')
        .map((id) => id.trim())
        .filter((id) => id && id !== senderId),
    ),
  ].slice(0, MAX_USER_IDS);
  if (!userIds.length) return { error: 'no_recipients' };
  const data = { type, title, body: text };
  for (const key of ['requestId', 'bookingId', 'chatId', 'announcementId']) {
    const value = cleanString(body[key], 200);
    if (value) data[key] = value;
  }
  return { userIds, type, title, body: text, data, senderId };
}

/// Collect FCM tokens for the target users from Firestore
/// (`users/{uid}.fcmTokens` array + legacy `fcmToken` string).
async function collectTokens(admin, userIds) {
  const db = admin.firestore();
  const refs = userIds.map((uid) => db.collection('users').doc(uid));
  const snaps = await db.getAll(...refs);
  const tokenOwners = new Map(); // token -> uid
  snaps.forEach((snap, i) => {
    if (!snap.exists) return;
    const data = snap.data() || {};
    const tokens = [];
    if (Array.isArray(data.fcmTokens)) tokens.push(...data.fcmTokens);
    if (typeof data.fcmToken === 'string') tokens.push(data.fcmToken);
    for (const token of tokens) {
      if (typeof token === 'string' && token.length > 20) {
        if (!tokenOwners.has(token)) tokenOwners.set(token, userIds[i]);
      }
    }
  });
  return tokenOwners;
}

/// Remove tokens FCM says are dead so they are never retried.
async function pruneDeadTokens(admin, deadByUid) {
  const db = admin.firestore();
  const { FieldValue } = admin.firestore;
  await Promise.all(
    [...deadByUid.entries()].map(async ([uid, tokens]) => {
      try {
        await db
          .collection('users')
          .doc(uid)
          .update({ fcmTokens: FieldValue.arrayRemove(...tokens) });
      } catch (_) {
        // Best effort cleanup only.
      }
    }),
  );
}

/// Send one push to every device of the target users.
/// `admin` is injectable for tests.
async function expandAdmins(admin, userIds, senderId) {
  if (!userIds.includes('__admins__')) return userIds;
  const out = userIds.filter((id) => id !== '__admins__');
  try {
    let pageToken;
    do {
      const page = await admin.auth().listUsers(1000, pageToken);
      for (const u of page.users) {
        if (u.customClaims && u.customClaims.adminRole && u.uid !== senderId) {
          out.push(u.uid);
        }
      }
      pageToken = page.pageToken;
    } while (pageToken);
  } catch (_) {}
  return [...new Set(out)];
}

async function sendPush(admin, payload) {
  payload = {
    ...payload,
    userIds: await expandAdmins(admin, payload.userIds, payload.senderId),
  };
  const tokenOwners = await collectTokens(admin, payload.userIds);
  const tokens = [...tokenOwners.keys()].slice(0, MAX_TOKENS);
  if (!tokens.length) {
    return { sent: 0, failed: 0, recipients: payload.userIds.length, noTokens: true };
  }
  const message = {
    tokens,
    notification: { title: payload.title, body: payload.body },
    data: payload.data,
    android: {
      priority: 'high',
      // No channelId: the app never created a 'hunar_notifications'
      // channel, and Android silently drops tray notifications
      // addressed to a nonexistent channel.
      notification: { sound: 'default' },
    },
    apns: {
      payload: { aps: { sound: 'default', badge: 1 } },
    },
  };
  const result = await admin.messaging().sendEachForMulticast(message);
  const deadByUid = new Map();
  result.responses.forEach((response, i) => {
    if (response.success) return;
    const code = response.error && response.error.code;
    if (
      code === 'messaging/registration-token-not-registered' ||
      code === 'messaging/invalid-registration-token' ||
      code === 'messaging/invalid-argument'
    ) {
      const uid = tokenOwners.get(tokens[i]);
      if (uid) {
        if (!deadByUid.has(uid)) deadByUid.set(uid, []);
        deadByUid.get(uid).push(tokens[i]);
      }
    }
  });
  if (deadByUid.size) await pruneDeadTokens(admin, deadByUid);
  return {
    sent: result.successCount,
    failed: result.failureCount,
    recipients: payload.userIds.length,
    prunedTokens: [...deadByUid.values()].reduce((n, t) => n + t.length, 0),
  };
}

// Best-effort per-instance rate limit (serverless instances are
// short-lived, so this only blunts bursts from one caller).
const recentCalls = new Map();
function rateLimited(uid, now = Date.now()) {
  const windowMs = 60 * 1000;
  const max = 60;
  const calls = (recentCalls.get(uid) || []).filter((t) => now - t < windowMs);
  if (calls.length >= max) {
    recentCalls.set(uid, calls);
    return true;
  }
  calls.push(now);
  recentCalls.set(uid, calls);
  return false;
}

module.exports = {
  ALLOWED_TYPES,
  parseServiceAccount,
  isConfigured,
  getAdmin,
  validatePayload,
  collectTokens,
  sendPush,
  expandAdmins,
  rateLimited,
};
