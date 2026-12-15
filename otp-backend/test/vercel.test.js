'use strict';

const test = require('node:test');
const assert = require('node:assert/strict');

const { createHandlers } = require('../lib/vercel-handlers');
const { createOtpToken, verifyOtpToken } = require('../lib/otp-token');

const SECRET = 'test-signing-secret-with-at-least-32-characters';
const ENV = {
  BREVO_API_KEY: 'test-key-not-real',
  BREVO_SENDER_EMAIL: 'sender@gmail.com',
  BREVO_SENDER_NAME: 'Hunar Near Me',
  OTP_SIGNING_SECRET: SECRET,
};

function mockRes() {
  return {
    statusCode: null,
    headers: {},
    body: null,
    setHeader(name, value) {
      this.headers[name.toLowerCase()] = value;
    },
    status(code) {
      this.statusCode = code;
      return this;
    },
    json(payload) {
      this.body = payload;
      return this;
    },
    end() {
      return this;
    },
  };
}

function req(method, body, headers = {}) {
  return {
    method,
    body,
    headers,
    socket: { remoteAddress: '203.0.113.10' },
  };
}

function setup(overrides = {}) {
  const sent = [];
  let currentTime = overrides.now ?? 1_700_000_000_000;
  const handlers = createHandlers({
    env: overrides.env || ENV,
    sender:
      overrides.sender ||
      (async (message) => {
        sent.push(message);
      }),
    fetchImpl: overrides.fetchImpl,
    now: () => currentTime,
    generateCode: overrides.generateCode || (() => '123456'),
    logger: { error() {} },
  });
  return {
    handlers,
    sent,
    advance(ms) {
      currentTime += ms;
    },
  };
}

test('health reports configured only with Brevo env and a long signing secret', async () => {
  const good = setup();
  let res = mockRes();
  await good.handlers.health(req('GET'), res);
  assert.equal(res.statusCode, 200);
  assert.equal(res.body.configured, true);

  const missingSecret = setup({ env: { ...ENV, OTP_SIGNING_SECRET: 'short' } });
  res = mockRes();
  await missingSecret.handlers.health(req('GET'), res);
  assert.equal(res.body.configured, false);
});

test('send emails the code and returns a signed token without exposing the code', async () => {
  const { handlers, sent } = setup();
  const res = mockRes();
  await handlers.sendEmailOtp(req('POST', { email: ' User@Gmail.com ' }), res);

  assert.equal(res.statusCode, 200);
  assert.equal(res.body.ok, true);
  assert.equal(res.body.expiresInSeconds, 300);
  assert.equal(typeof res.body.token, 'string');
  assert.equal(JSON.stringify(res.body).includes('123456'), false);
  assert.deepEqual(sent, [{ to: 'user@gmail.com', code: '123456' }]);

  const payload = JSON.parse(
    Buffer.from(res.body.token.split('.')[0], 'base64url').toString('utf8')
  );
  assert.equal(payload.email, 'user@gmail.com');
  assert.equal(payload.exp - payload.iat, 300_000);
  assert.equal(JSON.stringify(payload).includes('123456'), false);
});

test('verify accepts token plus correct code and rejects a wrong code', async () => {
  const { handlers } = setup();
  const sendRes = mockRes();
  await handlers.sendEmailOtp(req('POST', { email: 'a@gmail.com' }), sendRes);

  let res = mockRes();
  await handlers.verifyEmailOtp(
    req('POST', { email: 'a@gmail.com', code: '000000', token: sendRes.body.token }),
    res
  );
  assert.equal(res.statusCode, 401);
  assert.equal(res.body.error, 'invalid_code');

  res = mockRes();
  await handlers.verifyEmailOtp(
    req('POST', { email: 'a@gmail.com', code: '123456', token: sendRes.body.token }),
    res
  );
  assert.equal(res.statusCode, 200);
  assert.deepEqual(res.body, { ok: true, verified: true, email: 'a@gmail.com' });
});

test('tampered, mismatched-email and expired tokens are rejected', async () => {
  const ctx = setup();
  const sendRes = mockRes();
  await ctx.handlers.sendEmailOtp(req('POST', { email: 'b@gmail.com' }), sendRes);
  const token = sendRes.body.token;

  let res = mockRes();
  await ctx.handlers.verifyEmailOtp(
    req('POST', { email: 'b@gmail.com', code: '123456', token: `${token}x` }),
    res
  );
  assert.equal(res.statusCode, 400);
  assert.equal(res.body.error, 'invalid_token');

  res = mockRes();
  await ctx.handlers.verifyEmailOtp(
    req('POST', { email: 'other@gmail.com', code: '123456', token }),
    res
  );
  assert.equal(res.statusCode, 400);
  assert.equal(res.body.error, 'invalid_token');

  ctx.advance(300_001);
  res = mockRes();
  await ctx.handlers.verifyEmailOtp(
    req('POST', { email: 'b@gmail.com', code: '123456', token }),
    res
  );
  assert.equal(res.statusCode, 410);
  assert.equal(res.body.error, 'code_expired');
});

test('missing token asks for a new code; invalid input and methods are named', async () => {
  const { handlers } = setup();
  let res = mockRes();
  await handlers.verifyEmailOtp(
    req('POST', { email: 'c@gmail.com', code: '123456' }),
    res
  );
  assert.equal(res.statusCode, 400);
  assert.equal(res.body.error, 'no_active_code');

  res = mockRes();
  await handlers.sendEmailOtp(req('POST', { email: 'not-an-email' }), res);
  assert.equal(res.body.error, 'invalid_email');

  res = mockRes();
  await handlers.sendEmailOtp(req('GET'), res);
  assert.equal(res.statusCode, 405);
});

test('Brevo failure returns 502 and issues no token', async () => {
  const { handlers } = setup({
    sender: async () => {
      const err = new Error('provider down');
      err.code = 'email_provider_unreachable';
      throw err;
    },
  });
  const res = mockRes();
  await handlers.sendEmailOtp(req('POST', { email: 'd@gmail.com' }), res);
  assert.equal(res.statusCode, 502);
  assert.equal(res.body.error, 'email_send_failed');
  assert.equal(res.body.token, undefined);
});

test('warm-instance resend cooldown is enforced best-effort', async () => {
  const ctx = setup();
  let res = mockRes();
  await ctx.handlers.sendEmailOtp(req('POST', { email: 'e@gmail.com' }), res);
  assert.equal(res.statusCode, 200);

  res = mockRes();
  await ctx.handlers.sendEmailOtp(req('POST', { email: 'e@gmail.com' }), res);
  assert.equal(res.statusCode, 429);
  assert.equal(res.body.error, 'resend_cooldown');
  assert.equal(res.headers['retry-after'], '60');

  ctx.advance(60_000);
  res = mockRes();
  await ctx.handlers.sendEmailOtp(req('POST', { email: 'e@gmail.com' }), res);
  assert.equal(res.statusCode, 200);
});

test('default Brevo sender is mocked through fetch and receives the code only by email', async () => {
  const calls = [];
  const { handlers } = setup({
    sender: undefined,
    fetchImpl: async (url, init) => {
      calls.push({ url, init });
      return { ok: true, status: 201 };
    },
  });
  // setup() injects a sender unless explicitly null; rebuild with fetch mock.
  const direct = createHandlers({
    env: ENV,
    fetchImpl: async (url, init) => {
      calls.push({ url, init });
      return { ok: true, status: 201 };
    },
    generateCode: () => '654321',
    logger: { error() {} },
  });
  void handlers;
  const res = mockRes();
  await direct.sendEmailOtp(req('POST', { email: 'f@gmail.com' }), res);
  assert.equal(res.statusCode, 200);
  assert.equal(calls.length, 1);
  assert.equal(calls[0].url, 'https://api.brevo.com/v3/smtp/email');
  assert.equal(calls[0].init.headers['api-key'], 'test-key-not-real');
  const brevoBody = JSON.parse(calls[0].init.body);
  assert.equal(brevoBody.to[0].email, 'f@gmail.com');
  assert.match(brevoBody.textContent, /654321/);
  assert.equal(JSON.stringify(res.body).includes('654321'), false);
});

test('token helper uses a keyed digest and constant-time verification path', () => {
  const { token } = createOtpToken({
    secret: SECRET,
    email: 'g@gmail.com',
    code: '999888',
    now: 1000,
    nonce: 'fixed-test-nonce',
  });
  assert.equal(token.includes('999888'), false);
  assert.equal(
    verifyOtpToken({
      secret: SECRET,
      token,
      email: 'g@gmail.com',
      code: '999888',
      now: 2000,
    }).ok,
    true
  );
  assert.equal(
    verifyOtpToken({
      secret: 'another-secret-with-at-least-32-characters',
      token,
      email: 'g@gmail.com',
      code: '999888',
      now: 2000,
    }).error,
    'invalid_token'
  );
});
