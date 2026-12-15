'use strict';

const { isConfigured, getAdmin, validatePayload, sendPush, rateLimited } =
  require('./push');

function sendJson(res, status, payload) {
  res.statusCode = status;
  res.setHeader('Content-Type', 'application/json');
  res.end(JSON.stringify(payload));
}

function setCors(res) {
  res.setHeader('Access-Control-Allow-Origin', '*');
  res.setHeader('Access-Control-Allow-Methods', 'GET, POST, OPTIONS');
  res.setHeader('Access-Control-Allow-Headers', 'Content-Type, Authorization');
}

async function readJsonBody(req) {
  if (req.body && typeof req.body === 'object') return req.body;
  if (typeof req.body === 'string' && req.body) {
    try {
      return JSON.parse(req.body);
    } catch (_) {
      return null;
    }
  }
  const chunks = [];
  for await (const chunk of req) chunks.push(chunk);
  if (!chunks.length) return null;
  try {
    return JSON.parse(Buffer.concat(chunks).toString('utf8'));
  } catch (_) {
    return null;
  }
}

function health(req, res) {
  setCors(res);
  if (req.method === 'OPTIONS') return sendJson(res, 200, { ok: true });
  return sendJson(res, 200, {
    ok: true,
    service: 'hunar-push-backend',
    configured: isConfigured(process.env),
  });
}

/// POST /send-push
/// Headers: Authorization: Bearer <Firebase ID token of the caller>
/// Body: { userIds: [...], type, title, body, requestId?, bookingId?,
///         chatId?, announcementId? }
/// The caller must be signed in; recipients' FCM tokens are read from
/// Firestore server-side, so tokens never pass through the app.
async function sendPushHandler(req, res) {
  setCors(res);
  if (req.method === 'OPTIONS') return sendJson(res, 200, { ok: true });
  if (req.method !== 'POST') {
    return sendJson(res, 405, { ok: false, error: 'method_not_allowed' });
  }
  const admin = getAdmin(process.env);
  if (!admin) {
    return sendJson(res, 503, {
      ok: false,
      error: 'not_configured',
      message: 'Push service is not set up yet.',
    });
  }
  const authHeader = req.headers.authorization || req.headers.Authorization || '';
  const idToken = authHeader.startsWith('Bearer ')
    ? authHeader.slice('Bearer '.length).trim()
    : '';
  if (!idToken) {
    return sendJson(res, 401, { ok: false, error: 'missing_id_token' });
  }
  let senderId;
  try {
    const decoded = await admin.auth().verifyIdToken(idToken);
    senderId = decoded.uid;
  } catch (_) {
    return sendJson(res, 401, { ok: false, error: 'invalid_id_token' });
  }
  if (rateLimited(senderId)) {
    return sendJson(res, 429, { ok: false, error: 'rate_limited' });
  }
  const body = await readJsonBody(req);
  const payload = validatePayload(body, senderId);
  if (payload.error) {
    return sendJson(res, 400, { ok: false, error: payload.error });
  }
  try {
    const result = await sendPush(admin, payload);
    return sendJson(res, 200, { ok: true, ...result });
  } catch (_) {
    return sendJson(res, 502, {
      ok: false,
      error: 'push_failed',
      message: 'Could not send the push notification.',
    });
  }
}

module.exports = { health, sendPushHandler };
