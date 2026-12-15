'use strict';

const crypto = require('node:crypto');

const OTP_TTL_MS = 5 * 60 * 1000; // 5 minutes
const RESEND_COOLDOWN_MS = 60 * 1000; // 60 seconds
const MAX_ATTEMPTS = 5;
const EMAIL_RATE_LIMIT = 5; // sends per email per hour
const IP_RATE_LIMIT = 20; // sends per IP per hour
const RATE_WINDOW_MS = 60 * 60 * 1000; // 1 hour

/**
 * Hash an OTP for storage. The (normalised) email acts as the salt, so the
 * same 6-digit code for two different addresses produces different hashes.
 * Only this hash is ever stored — never the plaintext code.
 */
function hashOtp(email, code) {
  return crypto.createHash('sha256').update(`${email}:${code}`, 'utf8').digest('hex');
}

const BLOCKED_DOMAINS = new Set(['example.com','example.org','example.net','test.com','test.org','testing.com','fake.com','dummy.com','sample.com','invalid.com','mailinator.com','guerrillamail.com','10minutemail.com','tempmail.com','temp-mail.org','throwaway.email','yopmail.com','getnada.com','trashmail.com','dispostable.com','maildrop.cc','fakeinbox.com','mohmal.com','emailondeck.com','mintemail.com','mytemp.email','tempinbox.com','burnermail.io','inboxkitten.com']);
function isValidEmail(rawEmail) {
  const email = typeof rawEmail === 'string' ? rawEmail.trim().toLowerCase() : rawEmail;
  return (
    typeof email === 'string' &&
    email.length >= 3 &&
    email.length <= 254 &&
    /^[A-Za-z0-9][A-Za-z0-9._%+-]*@[A-Za-z0-9]([A-Za-z0-9-]*[A-Za-z0-9])?(\.[A-Za-z0-9]([A-Za-z0-9-]*[A-Za-z0-9])?)+$/.test(email) &&
    !email.includes('..') &&
    !BLOCKED_DOMAINS.has(email.split('@').pop()) &&
    !/\.(test|invalid|example|local)$/.test(email)
  );
}

function normaliseEmail(email) {
  return typeof email === 'string' ? email.trim().toLowerCase() : '';
}

function generateOtpCode() {
  return String(crypto.randomInt(0, 1_000_000)).padStart(6, '0');
}

/**
 * In-memory OTP store.
 *
 * NOTE: everything lives in process memory. A restart / redeploy / free-tier
 * sleep-wake cycle clears all pending codes, cooldowns and rate-limit
 * counters. That is acceptable for short-lived (5 minute) codes, but it also
 * means this service must run as a single instance — do not scale it out
 * without moving this store to a shared database/Redis.
 */
class OtpStore {
  constructor() {
    /** email -> { hash, createdAt, expiresAt, attempts } */
    this.entries = new Map();
    /** email -> timestamp (ms) of last successful send */
    this.lastSentAt = new Map();
    /** email -> number[] send-attempt timestamps inside the rate window */
    this.emailSends = new Map();
    /** ip -> number[] send-attempt timestamps inside the rate window */
    this.ipSends = new Map();
  }

  /** Drop timestamps older than the rate window; returns the pruned list. */
  _prune(map, key, now) {
    const cutoff = now - RATE_WINDOW_MS;
    const kept = (map.get(key) || []).filter((t) => t > cutoff);
    if (kept.length === 0) map.delete(key);
    else map.set(key, kept);
    return kept;
  }

  /**
   * Check cooldown + rate limits for a prospective send.
   * Returns null when the send may proceed, or
   * { error, retryAfterSeconds } when it must be rejected.
   * Does not record anything — call recordSendAttempt() once dispatching.
   */
  checkSendAllowed(email, ip, now) {
    const last = this.lastSentAt.get(email);
    if (last !== undefined && now - last < RESEND_COOLDOWN_MS) {
      return {
        error: 'resend_cooldown',
        retryAfterSeconds: Math.ceil((RESEND_COOLDOWN_MS - (now - last)) / 1000),
      };
    }

    const emailSends = this._prune(this.emailSends, email, now);
    if (emailSends.length >= EMAIL_RATE_LIMIT) {
      return {
        error: 'rate_limited_email',
        retryAfterSeconds: Math.ceil((emailSends[0] + RATE_WINDOW_MS - now) / 1000),
      };
    }

    const ipSends = this._prune(this.ipSends, ip, now);
    if (ipSends.length >= IP_RATE_LIMIT) {
      return {
        error: 'rate_limited_ip',
        retryAfterSeconds: Math.ceil((ipSends[0] + RATE_WINDOW_MS - now) / 1000),
      };
    }

    return null;
  }

  /**
   * Record a send attempt against the hourly rate limits. Recorded even if
   * the email provider then fails, so a failing provider cannot be used to
   * bypass the limits. The 60s cooldown is separate (markSent) and only
   * starts after a successful dispatch, so the user can retry a failed send.
   */
  recordSendAttempt(email, ip, now) {
    const emailSends = this._prune(this.emailSends, email, now);
    emailSends.push(now);
    this.emailSends.set(email, emailSends);

    const ipSends = this._prune(this.ipSends, ip, now);
    ipSends.push(now);
    this.ipSends.set(ip, ipSends);
  }

  markSent(email, now) {
    this.lastSentAt.set(email, now);
  }

  /** Store a freshly generated code (hash only), replacing any previous one. */
  saveCode(email, code, now) {
    const entry = {
      hash: hashOtp(email, code),
      createdAt: now,
      expiresAt: now + OTP_TTL_MS,
      attempts: 0,
    };
    this.entries.set(email, entry);
    return entry;
  }

  getEntry(email) {
    return this.entries.get(email);
  }

  deleteCode(email) {
    this.entries.delete(email);
  }
}

module.exports = {
  OTP_TTL_MS,
  RESEND_COOLDOWN_MS,
  MAX_ATTEMPTS,
  EMAIL_RATE_LIMIT,
  IP_RATE_LIMIT,
  RATE_WINDOW_MS,
  hashOtp,
  isValidEmail,
  normaliseEmail,
  generateOtpCode,
  OtpStore,
};
