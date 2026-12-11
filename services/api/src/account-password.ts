import {scrypt, timingSafeEqual} from 'node:crypto';
import type { Client, Row } from '@libsql/client/web';
import { base64url, fail, first, fromBase64, random, string } from './common.ts';

const saltBytes = 16;
const verifierBytes = 32;
const dummySalt = 'AAAAAAAAAAAAAAAAAAAAAA';
const dummyVerifier = new Uint8Array(verifierBytes);
const cost = {N: 65_536, r: 8, p: 2, maxmem: 72 * 1024 * 1024};

export function username(value: unknown): string {
  const normalized = string(value, 3, 32).toLowerCase();
  if (!/^[a-z0-9][a-z0-9._-]{2,31}$/.test(normalized)) {
    return fail(400, 'username_invalid');
  }
  return normalized;
}

function accountPassword(value: unknown): Uint8Array {
  const password = string(value, 1, 1024);
  const encoded = new TextEncoder().encode(password);
  if (Array.from(password).length < 15 || encoded.length > 1024) {
    return fail(400, 'account_password_invalid');
  }
  return encoded;
}

async function derive(password: unknown, salt: string): Promise<Uint8Array> {
  const encoded = accountPassword(password);
  try {
    return await new Promise<Uint8Array>((resolve, reject) => {
      scrypt(encoded, fromBase64(salt), verifierBytes, cost, (error, derived) => {
        if (error) reject(error);
        else resolve(derived);
      });
    });
  } finally {
    encoded.fill(0);
  }
}

export async function createAccountPassword(password: unknown) {
  const salt = random(saltBytes);
  const derived = await derive(password, salt);
  try {
    return {version: 1, salt, verifier: base64url(derived)};
  } finally {
    derived.fill(0);
  }
}

export async function verifyAccountPassword(password: unknown, row?: Row): Promise<boolean> {
  if (row && row.version !== 1) return fail(503, 'service_unavailable');
  const salt = row ? String(row.salt) : dummySalt;
  const expected = row ? fromBase64(String(row.verifier)) : dummyVerifier;
  if (expected.length !== verifierBytes || fromBase64(salt).length !== saltBytes) {
    return fail(503, 'service_unavailable');
  }
  const derived = await derive(password, salt);
  try {
    const equal = timingSafeEqual(derived, expected);
    return !!row && equal;
  } finally {
    derived.fill(0);
  }
}

export async function hasPasskey(db: Client, account: string): Promise<boolean> {
  return !!await first(db, 'SELECT id FROM credentials WHERE account_id=? LIMIT 1', [account]);
}
