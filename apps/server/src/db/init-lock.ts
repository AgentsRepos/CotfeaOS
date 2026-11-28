import { closeSync, openSync, unlinkSync, writeSync } from 'node:fs';
import { join } from 'node:path';

const LOCK_FILE = 'init.lock';

/** Another request currently owns the initialization lock. */
export class InitLockBusyError extends Error {
  constructor() {
    super('initialization already in progress');
    this.name = 'InitLockBusyError';
  }
}

/**
 * Setup concurrency guard: `init.lock` created with O_EXCL ('wx'). The holder
 * re-checks `initialized` before writing, then atomically replaces the account
 * file and releases the lock in a finally block. A concurrent second request
 * maps to 409 ALREADY_INITIALIZED (see routes/setup.ts).
 */
export class InitLock {
  private readonly path: string;
  private fd: number | null = null;

  constructor(dataDir: string) {
    this.path = join(dataDir, LOCK_FILE);
  }

  acquire(): void {
    let fd: number;
    try {
      // O_CREAT | O_EXCL | O_WRONLY: fails with EEXIST if already held.
      fd = openSync(this.path, 'wx');
    } catch (err) {
      if ((err as NodeJS.ErrnoException).code === 'EEXIST') {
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
      // A leftover lock only makes later setup attempts return
      // ALREADY_INITIALIZED, which is still the correct outcome.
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
