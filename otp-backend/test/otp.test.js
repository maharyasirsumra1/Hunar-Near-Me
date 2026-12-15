'use strict';

const { test } = require('node:test');
const assert = require('node:assert/strict');
const crypto = require('node:crypto');

const {
  createServer,
  hashOtp,
  createBrevoSender,
  buildOtpEmail,
} = require('../local-server');

/** Start a server on an ephemeral port with a fake clock + captured sender. */
async function startTestServer(overrides = {}) {
  let nowMs = 1_700_000_000_000;
  const sent = [];
  const codes = overrides.codes || null;
  let codeIndex = 0;

  const server = createServer({
    env: overrides.env ?? {},
    now: () => nowMs,
    sender:
      overrides.sender === undefined
        ? async ({ to, code }) => {
            sent.push({ to, code });
          }
        : overrides.sender,
    generateCode: codes
      ? () => codes[codeIndex++ % codes.length]
      : undefined,
    logger: { info() {}, error() {} },
  });

  await new Promise((resolve) => server.listen(0, '127.0.0.1', resolve));
  const base = `http://127.0.0.1:${server.address().port}`;

  return {
    server,
    base,
    sent,
    advance(ms) {
      nowMs += ms;
    },
    async post(path, body, headers = {}) {
      const res = await fetch(base + path, {
        method: 'POST',
        headers: { 'Content-Type': 'application/json', ...headers },
        body: JSON.stringify(body),
      });
      return { status: res.status, headers: res.headers, json: await res.json() };
    },
    async get(path) {
      const res = await fetch(base + path);
      return { status: res.status, headers: res.headers, json: await res.json() };
    },
    close() {
      return new Promise((resolve) => server.close(resolve));
    },
  };
}

test('health reports configured:false and send returns 503 when env is missing', async () => {
  const ctx = await startTestServer({ sender: null, env: {} });
  try {
    const health = await ctx.get('/health');
    assert.equal(health.status, 200);
    assert.equal(health.json.ok, true);
    assert.equal(health.json.configured, false);

    const send = await ctx.post('/send-email-otp', { email: 'user@gmail.com' });
    assert.equal(send.status, 503);
    assert.equal(send.json.ok, false);
    assert.equal(send.json.error, 'not_configured');
  } finally {
    await ctx.close();
  }
});

test('health reports configured:true when a sender is available', async () => {
  const ctx = await startTestServer();
  try {
    const health = await ctx.get('/health');
    assert.equal(health.status, 200);
    assert.equal(health.json.configured, true);
  } finally {
    await ctx.close();
  }
});

test('send stores only the SHA-256 hash (salted with email), never the plaintext', async () => {
  const ctx = await startTestServer({ codes: ['123456'] });
  try {
    const send = await ctx.post('/send-email-otp', { email: '  User@Gmail.com ' });
    assert.equal(send.status, 200);
    assert.equal(send.json.ok, true);
    assert.equal(send.json.expiresInSeconds, 300);
    assert.equal(send.json.resendAfterSeconds, 60);
    // The code must never appear in the API response.
    assert.ok(!JSON.stringify(send.json).includes('123456'));

    assert.equal(ctx.sent.length, 1);
    assert.equal(ctx.sent[0].to, 'user@gmail.com'); // normalised
    assert.equal(ctx.sent[0].code, '123456');

    const entry = ctx.server.otpStore.getEntry('user@gmail.com');
    assert.ok(entry, 'entry stored');
    const expected = crypto
      .createHash('sha256')
      .update('user@gmail.com:123456', 'utf8')
      .digest('hex');
    assert.equal(entry.hash, expected);
    assert.equal(entry.hash, hashOtp('user@gmail.com', '123456'));
    assert.ok(!JSON.stringify(entry).includes('123456'), 'no plaintext in store');
  } finally {
    await ctx.close();
  }
});

test('verify succeeds once and consumes the code', async () => {
  const ctx = await startTestServer({ codes: ['654321'] });
  try {
    await ctx.post('/send-email-otp', { email: 'a@gmail.com' });

    const ok = await ctx.post('/verify-email-otp', { email: 'a@gmail.com', code: '654321' });
    assert.equal(ok.status, 200);
    assert.equal(ok.json.ok, true);
    assert.equal(ok.json.verified, true);

    const replay = await ctx.post('/verify-email-otp', {
      email: 'a@gmail.com',
      code: '654321',
    });
    assert.equal(replay.status, 400);
    assert.equal(replay.json.error, 'no_active_code');
  } finally {
    await ctx.close();
  }
});

test('wrong code is rejected with attemptsRemaining, correct code still works', async () => {
  const ctx = await startTestServer({ codes: ['111111'] });
  try {
    await ctx.post('/send-email-otp', { email: 'b@gmail.com' });

    const wrong = await ctx.post('/verify-email-otp', { email: 'b@gmail.com', code: '999999' });
    assert.equal(wrong.status, 401);
    assert.equal(wrong.json.error, 'invalid_code');
    assert.equal(wrong.json.attemptsRemaining, 4);

    const ok = await ctx.post('/verify-email-otp', { email: 'b@gmail.com', code: '111111' });
    assert.equal(ok.status, 200);
    assert.equal(ok.json.verified, true);
  } finally {
    await ctx.close();
  }
});

test('code expires after 5 minutes', async () => {
  const ctx = await startTestServer({ codes: ['222222'] });
  try {
    await ctx.post('/send-email-otp', { email: 'c@gmail.com' });
    ctx.advance(5 * 60 * 1000 + 1000);

    const res = await ctx.post('/verify-email-otp', { email: 'c@gmail.com', code: '222222' });
    assert.equal(res.status, 410);
    assert.equal(res.json.error, 'code_expired');
  } finally {
    await ctx.close();
  }
});

test('5 wrong attempts lock the code, even for the correct code', async () => {
  const ctx = await startTestServer({ codes: ['333333'] });
  try {
    await ctx.post('/send-email-otp', { email: 'd@gmail.com' });

    for (let i = 1; i <= 4; i++) {
      const wrong = await ctx.post('/verify-email-otp', {
        email: 'd@gmail.com',
        code: '000000',
      });
      assert.equal(wrong.status, 401, `attempt ${i}`);
      assert.equal(wrong.json.attemptsRemaining, 5 - i);
    }
    const fifth = await ctx.post('/verify-email-otp', {
      email: 'd@gmail.com',
      code: '000000',
    });
    assert.equal(fifth.status, 429);
    assert.equal(fifth.json.error, 'too_many_attempts');
    assert.equal(fifth.json.attemptsRemaining, 0);

    const correct = await ctx.post('/verify-email-otp', {
      email: 'd@gmail.com',
      code: '333333',
    });
    assert.equal(correct.status, 429);
    assert.equal(correct.json.error, 'too_many_attempts');
  } finally {
    await ctx.close();
  }
});

test('resend cooldown: 60s per email, then a new code replaces the old one', async () => {
  const ctx = await startTestServer({ codes: ['444444', '555555'] });
  try {
    const first = await ctx.post('/send-email-otp', { email: 'e@gmail.com' });
    assert.equal(first.status, 200);

    const tooSoon = await ctx.post('/send-email-otp', { email: 'e@gmail.com' });
    assert.equal(tooSoon.status, 429);
    assert.equal(tooSoon.json.error, 'resend_cooldown');
    assert.ok(tooSoon.json.retryAfterSeconds > 0);
    assert.ok(tooSoon.json.retryAfterSeconds <= 60);
    assert.equal(ctx.sent.length, 1, 'no second email during cooldown');

    ctx.advance(61 * 1000);
    const second = await ctx.post('/send-email-otp', { email: 'e@gmail.com' });
    assert.equal(second.status, 200);
    assert.equal(ctx.sent.length, 2);
    assert.equal(ctx.sent[1].code, '555555');

    const oldCode = await ctx.post('/verify-email-otp', {
      email: 'e@gmail.com',
      code: '444444',
    });
    assert.equal(oldCode.status, 401);

    const newCode = await ctx.post('/verify-email-otp', {
      email: 'e@gmail.com',
      code: '555555',
    });
    assert.equal(newCode.status, 200);
  } finally {
    await ctx.close();
  }
});

test('per-email rate limit: max 5 sends per hour', async () => {
  const ctx = await startTestServer({ codes: ['100000'] });
  try {
    for (let i = 0; i < 5; i++) {
      const res = await ctx.post('/send-email-otp', { email: 'f@gmail.com' });
      assert.equal(res.status, 200, `send ${i + 1}`);
      ctx.advance(61 * 1000); // step past the cooldown, stay inside the hour
    }
    const sixth = await ctx.post('/send-email-otp', { email: 'f@gmail.com' });
    assert.equal(sixth.status, 429);
    assert.equal(sixth.json.error, 'rate_limited_email');
    assert.ok(sixth.json.retryAfterSeconds > 0);

    // A different email from the same IP is unaffected by this limit.
    const other = await ctx.post('/send-email-otp', { email: 'other@gmail.com' });
    assert.equal(other.status, 200);
  } finally {
    await ctx.close();
  }
});

test('per-IP rate limit: max 20 sends per hour across emails', async () => {
  const ctx = await startTestServer({ codes: ['100000'] });
  try {
    const headers = { 'X-Forwarded-For': '203.0.113.7' };
    for (let i = 0; i < 20; i++) {
      const res = await ctx.post(
        '/send-email-otp',
        { email: `user${i}@gmail.com` },
        headers
      );
      assert.equal(res.status, 200, `send ${i + 1}`);
    }
    const twentyFirst = await ctx.post(
      '/send-email-otp',
      { email: 'user20@gmail.com' },
      headers
    );
    assert.equal(twentyFirst.status, 429);
    assert.equal(twentyFirst.json.error, 'rate_limited_ip');

    // A different IP is unaffected.
    const otherIp = await ctx.post(
      '/send-email-otp',
      { email: 'user20@gmail.com' },
      { 'X-Forwarded-For': '203.0.113.8' }
    );
    assert.equal(otherIp.status, 200);
  } finally {
    await ctx.close();
  }
});

test('invalid email and invalid code format are rejected', async () => {
  const ctx = await startTestServer();
  try {
    for (const email of ['', 'not-an-email', 'a@b', 'a b@gmail.com', 42, undefined]) {
      const res = await ctx.post('/send-email-otp', { email });
      assert.equal(res.status, 400, JSON.stringify(email));
      assert.equal(res.json.error, 'invalid_email');
    }
    assert.equal(ctx.sent.length, 0);

    const badVerifyEmail = await ctx.post('/verify-email-otp', {
      email: 'nope',
      code: '123456',
    });
    assert.equal(badVerifyEmail.status, 400);
    assert.equal(badVerifyEmail.json.error, 'invalid_email');

    for (const code of ['', '12345', '1234567', 'abcdef', 123456]) {
      const res = await ctx.post('/verify-email-otp', { email: 'g@gmail.com', code });
      assert.equal(res.status, 400, JSON.stringify(code));
      assert.equal(res.json.error, 'invalid_code_format');
    }
  } finally {
    await ctx.close();
  }
});

test('email provider failure returns 502 and leaves no verifiable code', async () => {
  const ctx = await startTestServer({
    codes: ['777777'],
    sender: async () => {
      const err = new Error('provider down');
      err.code = 'email_provider_unreachable';
      throw err;
    },
  });
  try {
    const send = await ctx.post('/send-email-otp', { email: 'h@gmail.com' });
    assert.equal(send.status, 502);
    assert.equal(send.json.error, 'email_send_failed');
    assert.ok(!JSON.stringify(send.json).includes('777777'));

    const verify = await ctx.post('/verify-email-otp', {
      email: 'h@gmail.com',
      code: '777777',
    });
    assert.equal(verify.status, 400);
    assert.equal(verify.json.error, 'no_active_code');
  } finally {
    await ctx.close();
  }
});

test('CORS preflight and headers allow app calls from any origin', async () => {
  const ctx = await startTestServer();
  try {
    const preflight = await fetch(ctx.base + '/send-email-otp', {
      method: 'OPTIONS',
      headers: {
        Origin: 'https://example.app',
        'Access-Control-Request-Method': 'POST',
        'Access-Control-Request-Headers': 'Content-Type',
      },
    });
    assert.equal(preflight.status, 204);
    assert.equal(preflight.headers.get('access-control-allow-origin'), '*');
    assert.match(preflight.headers.get('access-control-allow-methods'), /POST/);

    const send = await ctx.post('/send-email-otp', { email: 'i@gmail.com' });
    assert.equal(send.headers.get('access-control-allow-origin'), '*');
  } finally {
    await ctx.close();
  }
});

test('unknown route 404s and wrong method 405s with JSON errors', async () => {
  const ctx = await startTestServer();
  try {
    const missing = await ctx.get('/nope');
    assert.equal(missing.status, 404);
    assert.equal(missing.json.error, 'not_found');

    const wrongMethod = await ctx.get('/send-email-otp');
    assert.equal(wrongMethod.status, 405);
    assert.equal(wrongMethod.json.error, 'method_not_allowed');
  } finally {
    await ctx.close();
  }
});

test('Brevo sender posts to the Brevo API with api-key header and branded email', async () => {
  const calls = [];
  const sender = createBrevoSender({
    apiKey: 'test-key-not-real',
    senderEmail: 'no-reply@gmail.com',
    senderName: 'Hunar Near Me',
    fetchImpl: async (url, init) => {
      calls.push({ url, init });
      return { ok: true, status: 201 };
    },
  });

  await sender({ to: 'user@gmail.com', code: '888888' });

  assert.equal(calls.length, 1);
  assert.equal(calls[0].url, 'https://api.brevo.com/v3/smtp/email');
  assert.equal(calls[0].init.method, 'POST');
  assert.equal(calls[0].init.headers['api-key'], 'test-key-not-real');

  const body = JSON.parse(calls[0].init.body);
  assert.deepEqual(body.sender, { name: 'Hunar Near Me', email: 'no-reply@gmail.com' });
  assert.deepEqual(body.to, [{ email: 'user@gmail.com' }]);
  assert.match(body.subject, /888888/);
  assert.match(body.htmlContent, /888888/);
  assert.match(body.htmlContent, /5 minutes/);
  assert.match(body.textContent, /888888/);
  assert.match(body.textContent, /ignore/i);
});

test('Brevo sender throws on provider rejection without leaking the key', async () => {
  const sender = createBrevoSender({
    apiKey: 'test-key-not-real',
    senderEmail: 'no-reply@gmail.com',
    senderName: 'Hunar Near Me',
    fetchImpl: async () => ({ ok: false, status: 401 }),
  });

  await assert.rejects(
    () => sender({ to: 'user@gmail.com', code: '888888' }),
    (err) => {
      assert.equal(err.code, 'email_provider_rejected');
      assert.equal(err.status, 401);
      assert.ok(!err.message.includes('test-key-not-real'));
      assert.ok(!err.message.includes('888888'));
      return true;
    }
  );
});

test('email template has big code, expiry and ignore-if-not-you copy', () => {
  const { subject, html, text } = buildOtpEmail('999999');
  assert.match(subject, /999999/);
  assert.match(html, /Hunar Near Me/);
  assert.match(html, /#15803d/); // green branding
  assert.match(html, /999999/);
  assert.match(html, /5 minutes/);
  assert.match(html, /ignore/i);
  assert.match(text, /999999/);
  assert.match(text, /5 minutes/);
});
