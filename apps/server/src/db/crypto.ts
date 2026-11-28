import { createHash, randomBytes, scryptSync, timingSafeEqual } from 'node:crypto';

// scrypt parameters are fixed by the baseline: random 16B salt,
// N=16384/r=8/p=1, stored as `scrypt$salt$hash` (hex), compared with
// timingSafeEqual.
const SCRYPT_N = 16384;
const SCRYPT_R = 8;
const SCRYPT_P = 1;
const SALT_BYTES = 16;
const KEY_LENGTH = 64;
// N=16384/r=8 needs ~16 MiB; give headroom over Node's 32 MiB default.
const SCRYPT_MAXMEM = 64 * 1024 * 1024;
const SCRYPT_OPTIONS = {
  N: SCRYPT_N,
  r: SCRYPT_R,
  p: SCRYPT_P,
  maxmem: SCRYPT_MAXMEM,
} as const;

export function hashPassword(password: string): string {
  const salt = randomBytes(SALT_BYTES);
  const derived = scryptSync(password, salt, KEY_LENGTH, SCRYPT_OPTIONS);
  return `scrypt$${salt.toString('hex')}$${derived.toString('hex')}`;
}

export function verifyPassword(password: string, stored: string): boolean {
  const parts = stored.split('$');
  if (parts.length !== 3 || parts[0] !== 'scrypt') return false;

  const salt = Buffer.from(parts[1], 'hex');
  const expected = Buffer.from(parts[2], 'hex');
  if (salt.length !== SALT_BYTES || expected.length !== KEY_LENGTH) return false;

  let actual: Buffer;
  try {
    actual = scryptSync(password, salt, expected.length, SCRYPT_OPTIONS);
  } catch {
    return false;
  }
  return expected.length === actual.length && timingSafeEqual(expected, actual);
}

// A fixed placeholder salt used ONLY to spend one equivalent scrypt pass when
// the account does not exist, flattening the timing difference between
// "unknown username" and "wrong password" (AC-6). Never used for real auth.
const DUMMY_SALT = Buffer.alloc(SALT_BYTES, 0x00);

export function consumePasswordTiming(password: string): void {
  scryptSync(password, DUMMY_SALT, KEY_LENGTH, SCRYPT_OPTIONS);
}

// --- Long-lived tokens ----------------------------------------------------
// randomBytes(32), no expiry, no refresh, no rotation. The server persists
// ONLY the SHA-256 fingerprint; the plaintext token is returned to the client
// once and never stored, logged, or placed in a URL/query.
export function generateToken(): string {
  return randomBytes(32).toString('hex');
}

export function tokenFingerprint(token: string): string {
  return createHash('sha256').update(token, 'utf8').digest('hex');
}
