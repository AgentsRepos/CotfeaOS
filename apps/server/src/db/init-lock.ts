import { closeSync, openSync, readFileSync, statSync, unlinkSync, writeSync } from 'node:fs';
import { join } from 'node:path';

const LOCK_FILE = 'init.lock';
// A crash between O_EXCL create and the pid write leaves an empty file.
// Ignore that file only once it is older than this, so a live setup that
// has not flushed its pid yet is not stolen.
const EMPTY_LOCK_STALE_MS = 5_000;

/** Another request currently owns the initialization lock. */
export class InitLockBusyError extends Error {
  constructor() {
    super('initialization already in progress');
    this.name = 'InitLockBusyError';
  }
}

function isPidAlive(pid: number): boolean {
  try {
    process.kill(pid, 0);
    return true;
  } catch (err) {
    // ESRCH: the holder is gone. EPERM: it exists, but we cannot signal it.
    return (err as NodeJS.ErrnoException).code !== 'ESRCH';
  }
}

/**
 * Drop a leftover `init.lock` whose owner is no longer running. A crashed
 * first-time setup must be retryable: the account file is what makes the
 * server initialized, not the lock. A live pid is a real concurrent setup
 * and stays exclusive.
 *
 * @returns true when the caller should retry O_EXCL (lock gone or never ours).
 */
function reclaimStaleLock(path: string): boolean {
  let text: string;
  try {
    text = readFileSync(path, 'utf8');
  } catch (err) {
    return (err as NodeJS.ErrnoException).code === 'ENOENT';
  }

  const pid = Number.parseInt(text.trim(), 10);
  const hasPid = Number.isInteger(pid) && pid > 0;
  if (hasPid && isPidAlive(pid)) return false;
  if (!hasPid) {
    let ageMs = 0;
    try {
      ageMs = Date.now() - statSync(path).mtimeMs;
    } catch (err) {
      return (err as NodeJS.ErrnoException).code === 'ENOENT';
    }
    if (ageMs < EMPTY_LOCK_STALE_MS) return false;
  }

  try {
    unlinkSync(path);
    return true;
  } catch (err) {
    return (err as NodeJS.ErrnoException).code === 'ENOENT';
  }
}

/**
 * Setup concurrency guard: `init.lock` created with O_EXCL ('wx'). The holder
 * re-checks `initialized` before writing, then atomically replaces the account
 * file and releases the lock in a finally block. A concurrent second request
 * (live holder) maps to 409 ALREADY_INITIALIZED (see routes/setup.ts). A
 * leftover lock from a dead holder is reclaimed so an unfinished first-time
 * setup is not reported as already initialized.
 */
export class InitLock {
  private readonly path: string;
  private fd: number | null = null;

  constructor(dataDir: string) {
    this.path = join(dataDir, LOCK_FILE);
  }

  acquire(): void {
    for (let attempt = 0; attempt < 2; attempt++) {
      let fd: number;
      try {
        // O_CREAT | O_EXCL | O_WRONLY: fails with EEXIST if already held.
        fd = openSync(this.path, 'wx');
      } catch (err) {
        if ((err as NodeJS.ErrnoException).code === 'EEXIST') {
          if (attempt === 0 && reclaimStaleLock(this.path)) continue;
          throw new InitLockBusyError();
        }
        throw err;
      }
      this.fd = fd;
      try {
        writeSync(fd, `${process.pid}\n`);
      } catch (err) {
        this.release();
        throw err;
      }
      return;
    }
    throw new InitLockBusyError();
  }

  release(): void {
    if (this.fd !== null) {
      try {
        closeSync(this.fd);
      } catch {
        // best effort
      }
      this.fd = null;
    }
    try {
      unlinkSync(this.path);
    } catch {
      // Best effort. A leftover whose pid is dead is reclaimed on the next
      // acquire, so a crashed first-time setup can still be completed.
    }
  }
}

/** Acquire -> fn (contains the write-before re-check) -> always release. */
export function withInitLock<T>(dataDir: string, fn: () => T): T {
  const lock = new InitLock(dataDir);
  lock.acquire();
  try {
    return fn();
  } finally {
    lock.release();
  }
}
