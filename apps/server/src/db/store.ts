import { closeSync, fsyncSync, mkdirSync, openSync, readFileSync, renameSync, unlinkSync, writeSync } from 'node:fs';
import { join } from 'node:path';
import { randomUUID } from 'node:crypto';

// Pure-JS atomic JSON store. No SQLite / node:sqlite / better-sqlite3.
// Every write goes to `<file>.tmp.<pid>` -> fsync -> renameSync, so a single
// file replacement is the whole "transaction".

export interface UserRecord {
  id: string;
  username: string;
  passwordHash: string;
  createdAt: string;
}

/** Never expose passwordHash in any API response. */
export type PublicUser = Pick<UserRecord, 'id' | 'username' | 'createdAt'>;

export function toPublicUser(user: UserRecord): PublicUser {
  return { id: user.id, username: user.username, createdAt: user.createdAt };
}

interface AccountsDb {
  version: 1;
  initialized: boolean;
  // Array (not a map) so more users could be added later without a migration.
  users: UserRecord[];
}

interface SessionEntry {
  userId: string;
  createdAt: string;
}

interface SessionsDb {
  version: 1;
  // Keyed by SHA-256 token fingerprint, NEVER by plaintext token.
  tokens: Record<string, SessionEntry>;
}

export interface OriginsDb {
  version: 1;
  locked: boolean;
  // Decision 21: exactly one entry, registered once, never appended to.
  origins: string[];
}

const ACCOUNTS_FILE = 'accounts.json';
const SESSIONS_FILE = 'sessions.json';
const ORIGINS_FILE = 'origins.json';

const EMPTY_ACCOUNTS: AccountsDb = { version: 1, initialized: false, users: [] };
const EMPTY_SESSIONS: SessionsDb = { version: 1, tokens: {} };
const EMPTY_ORIGINS: OriginsDb = { version: 1, locked: false, origins: [] };

function readJsonFile<T>(path: string, fallback: T): T {
  try {
    return JSON.parse(readFileSync(path, 'utf8')) as T;
  } catch (err) {
    if ((err as NodeJS.ErrnoException).code === 'ENOENT') return fallback;
    throw err;
  }
}

/** write *.tmp.<pid> -> fsync -> renameSync atomic replacement. */
function atomicWriteJson(path: string, value: unknown): void {
  const tmp = `${path}.tmp.${process.pid}`;
  const payload = `${JSON.stringify(value, null, 2)}\n`;
  // 0o600: password hashes and session fingerprints must not follow a loose umask
  // now that the files live in the starting user's home.
  const fd = openSync(tmp, 'w', 0o600);
  try {
    writeSync(fd, payload, 0, 'utf8');
    fsyncSync(fd);
  } catch (err) {
    try {
      closeSync(fd);
    } catch {
      // best effort
    }
    try {
      unlinkSync(tmp);
    } catch {
      // best effort
    }
    throw err;
  }
  closeSync(fd);
  try {
    renameSync(tmp, path);
  } catch (err) {
    try {
      unlinkSync(tmp);
    } catch {
      // best effort
    }
    throw err;
  }
}

export class Store {
  readonly dataDir: string;
  private readonly accountsPath: string;
  private readonly sessionsPath: string;
  private readonly originsPath: string;

  constructor(dataDir: string) {
    this.dataDir = dataDir;
    mkdirSync(dataDir, { recursive: true, mode: 0o700 });
    this.accountsPath = join(dataDir, ACCOUNTS_FILE);
    this.sessionsPath = join(dataDir, SESSIONS_FILE);
    this.originsPath = join(dataDir, ORIGINS_FILE);
  }

  // --- accounts ----------------------------------------------------------
  readAccounts(): AccountsDb {
    const db = readJsonFile<AccountsDb>(this.accountsPath, EMPTY_ACCOUNTS);
    if (!db || !Array.isArray(db.users)) {
      return { version: 1, initialized: false, users: [] };
    }
    return db;
  }

  isInitialized(): boolean {
    return this.readAccounts().initialized === true;
  }

  /** Called inside init.lock, after the caller's second `initialized` check. */
  createAdmin(username: string, passwordHash: string): UserRecord {
    const db = this.readAccounts();
    if (db.initialized) {
      throw new Error('account store already initialized');
    }
    const user: UserRecord = {
      id: randomUUID(),
      username,
      passwordHash,
      createdAt: new Date().toISOString(),
    };
    atomicWriteJson(this.accountsPath, {
      version: 1,
      initialized: true,
      users: [user],
    } satisfies AccountsDb);
    return user;
  }

  findUserByUsername(username: string): UserRecord | undefined {
    return this.readAccounts().users.find((u) => u.username === username);
  }

  findUserById(id: string): UserRecord | undefined {
    return this.readAccounts().users.find((u) => u.id === id);
  }

  // --- sessions (token fingerprints only) --------------------------------
  readSessions(): SessionsDb {
    const db = readJsonFile<SessionsDb>(this.sessionsPath, EMPTY_SESSIONS);
    const tokens =
      db && typeof db.tokens === 'object' && db.tokens !== null ? db.tokens : {};
    return { version: 1, tokens: { ...tokens } };
  }

  addSession(fingerprint: string, userId: string): void {
    const db = this.readSessions();
    db.tokens[fingerprint] = { userId, createdAt: new Date().toISOString() };
    atomicWriteJson(this.sessionsPath, db);
  }

  /** Logout / account deletion invalidates the token by dropping its hash. */
  removeSession(fingerprint: string): void {
    const db = this.readSessions();
    if (!(fingerprint in db.tokens)) return;
    delete db.tokens[fingerprint];
    atomicWriteJson(this.sessionsPath, db);
  }

  /** Long-lived, no expiry/refresh: a fingerprint stays valid across restarts. */
  resolveToken(fingerprint: string): UserRecord | undefined {
    const entry = this.readSessions().tokens[fingerprint];
    if (!entry) return undefined;
    return this.findUserById(entry.userId);
  }

  // --- origins (decision 21) ---------------------------------------------
  readOrigins(): OriginsDb {
    const db = readJsonFile<OriginsDb>(this.originsPath, EMPTY_ORIGINS);
    if (!db || !Array.isArray(db.origins)) {
      return { version: 1, locked: false, origins: [] };
    }
    return { version: 1, locked: db.locked === true, origins: [...db.origins] };
  }

  isOriginLocked(): boolean {
    return this.readOrigins().locked;
  }

  /**
   * Register the Origin of the FIRST successful /setup/admin request and lock
   * it as the single whitelist entry. Idempotent: once locked it is a no-op
   * (never auto-appends a second origin).
   */
  registerOrigin(origin: string | undefined): void {
    const db = this.readOrigins();
    if (db.locked) return;
    atomicWriteJson(this.originsPath, {
      version: 1,
      locked: true,
      origins: origin && origin.length > 0 ? [origin] : [],
    } satisfies OriginsDb);
  }

  /**
   * Uninitialized window (not locked): allow any Origin (preflight too).
   * After locking: a request carrying an Origin must match the single entry,
   * everything else is 403. Requests with no Origin header (curl / a reverse
   * proxy calling loopback directly) are left to the Bearer auth boundary —
   * this is what makes the Linux verification steps via curl possible.
   */
  isOriginAllowed(origin: string | undefined): boolean {
    const db = this.readOrigins();
    if (!db.locked) return true;
    if (!origin) return true;
    return db.origins.includes(origin);
  }
}
