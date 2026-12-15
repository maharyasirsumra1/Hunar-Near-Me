'use strict';

const test = require('node:test');
const assert = require('node:assert/strict');

const {
  parseServiceAccount,
  isConfigured,
  validatePayload,
  collectTokens,
  sendPush,
  rateLimited,
} = require('../lib/push');

const fakeAccount = JSON.stringify({
  project_id: 'hunar-near-me',
  client_email: 'firebase-adminsdk@example.iam.gserviceaccount.com',
  private_key: '-----BEGIN PRIVATE KEY-----\\nABC\\n-----END PRIVATE KEY-----\\n',
});

test('service account parses and unescapes the private key', () => {
  const parsed = parseServiceAccount(fakeAccount);
  assert.equal(parsed.project_id, 'hunar-near-me');
  assert.ok(parsed.private_key.includes('\nABC\n'));
  assert.equal(parseServiceAccount(''), null);
  assert.equal(parseServiceAccount('not json'), null);
  assert.equal(parseServiceAccount('{"project_id":"x"}'), null);
  assert.equal(isConfigured({ FIREBASE_SERVICE_ACCOUNT_JSON: fakeAccount }), true);
  assert.equal(isConfigured({}), false);
});

test('payload validation: types, recipients, self filtered', () => {
  const ok = validatePayload(
    {
      userIds: ['worker1', 'worker1', 'me', ''],
      type: 'new_request',
      title: 'New booking request',
      body: 'Fix my tap',
      requestId: 'r1',
    },
    'me',
  );
  assert.deepEqual(ok.userIds, ['worker1']);
  assert.equal(ok.data.requestId, 'r1');
  assert.equal(
    validatePayload({ userIds: ['a'], type: 'spam', title: 't', body: 'b' }, 'me').error,
    'invalid_type',
  );
  assert.equal(
    validatePayload({ userIds: ['me'], type: 'new_message', title: 't', body: 'b' }, 'me').error,
    'no_recipients',
  );
  assert.equal(
    validatePayload({ userIds: ['a'], type: 'new_message', title: '', body: 'b' }, 'me').error,
    'missing_title_or_body',
  );
});

function fakeAdmin({ users, responses }) {
  const updates = [];
  const sent = [];
  const admin = {
    firestore: Object.assign(
      () => ({
        collection: () => ({
          doc: (uid) => ({
            uid,
            update: async (fields) => updates.push({ uid, fields }),
          }),
        }),
        getAll: async (...refs) =>
          refs.map((ref) => ({
            exists: Object.prototype.hasOwnProperty.call(users, ref.uid),
            data: () => users[ref.uid],
          })),
      }),
      {
        FieldValue: {
          arrayRemove: (...tokens) => ({ __arrayRemove: tokens }),
        },
      },
    ),
    messaging: () => ({
      sendEachForMulticast: async (message) => {
        sent.push(message);
        return {
          successCount: responses.filter((r) => r.success).length,
          failureCount: responses.filter((r) => !r.success).length,
          responses,
        };
      },
    }),
  };
  return { admin, updates, sent };
}

const longToken = (n) => `token-${n}-${'x'.repeat(30)}`;

test('collectTokens merges fcmTokens + fcmToken and dedupes', async () => {
  const { admin } = fakeAdmin({
    users: {
      w1: { fcmTokens: [longToken(1), longToken(2)], fcmToken: longToken(1) },
      w2: { fcmToken: longToken(3) },
      w3: {},
    },
    responses: [],
  });
  const owners = await collectTokens(admin, ['w1', 'w2', 'w3', 'missing']);
  assert.equal(owners.size, 3);
  assert.equal(owners.get(longToken(3)), 'w2');
});

test('sendPush sends multicast and prunes dead tokens', async () => {
  const { admin, updates, sent } = fakeAdmin({
    users: {
      w1: { fcmTokens: [longToken(1)] },
      w2: { fcmTokens: [longToken(2)] },
    },
    responses: [
      { success: true },
      {
        success: false,
        error: { code: 'messaging/registration-token-not-registered' },
      },
    ],
  });
  const payload = validatePayload(
    {
      userIds: ['w1', 'w2'],
      type: 'new_request',
      title: 'New booking request',
      body: 'Fix my tap',
      requestId: 'r9',
    },
    'customer1',
  );
  const result = await sendPush(admin, payload);
  assert.equal(result.sent, 1);
  assert.equal(result.failed, 1);
  assert.equal(result.prunedTokens, 1);
  assert.equal(sent[0].notification.title, 'New booking request');
  assert.equal(sent[0].data.requestId, 'r9');
  assert.equal(sent[0].android.priority, 'high');
  assert.deepEqual(updates, [
    { uid: 'w2', fields: { fcmTokens: { __arrayRemove: [longToken(2)] } } },
  ]);
});

test('sendPush with no tokens is a clean no-op', async () => {
  const { admin, sent } = fakeAdmin({ users: { w1: {} }, responses: [] });
  const payload = validatePayload(
    { userIds: ['w1'], type: 'new_message', title: 'Hi', body: 'Hello' },
    'me',
  );
  const result = await sendPush(admin, payload);
  assert.equal(result.sent, 0);
  assert.equal(result.noTokens, true);
  assert.equal(sent.length, 0);
});

test('rate limit blunts bursts per caller', () => {
  const uid = `burst-${Date.now()}`;
  for (let i = 0; i < 60; i++) assert.equal(rateLimited(uid), false);
  assert.equal(rateLimited(uid), true);
});
