import type { Client, InArgs, Row } from '@libsql/client/web';

export interface Env {
  TURSO_URL: string;
  TURSO_TOKEN?: string;
  RP_ID: string;
  ALLOWED_ORIGINS: string;
  ANDROID_ASSET_LINKS?: string;
  IOS_ASSOCIATED_APP_IDS?: string;
  ACCOUNT_QUOTA_BYTES: string;
  DEPLOYMENT_QUOTA_BYTES: string;
  ATTACHMENTS: R2Bucket;
}

export class ApiError extends Error {
  readonly status: number;
  readonly code: string;
  constructor(status: number, code: string) {
    super(code);
    this.status = status;
    this.code = code;
  }
}

export function fail(status: number, code: string): never {
  throw new ApiError(status, code);
}

export const missing = () => fail(404, 'not_found');
export const now = () => Math.floor(Date.now() / 1000);
export const statement = (sql: string, args: InArgs = []) => ({ sql, args });

export async function first(db: Client, sql: string, args: InArgs = []): Promise<Row | undefined> {
  return (await db.execute(statement(sql, args))).rows[0];
}

export async function all(db: Client, sql: string, args: InArgs = []): Promise<Row[]> {
  return (await db.execute(statement(sql, args))).rows;
}

export function json(value: unknown, status = 200): Response {
  return Response.json(value, { status, headers: {
    'Cache-Control': 'no-store', 'X-Content-Type-Options': 'nosniff',
  } });
}

export type Body = Record<string, unknown>;
export async function body(request: Request): Promise<Body> {
  if (request.headers.get('Content-Type')?.split(';')[0] !== 'application/json' || !request.body) {
    return fail(400, 'invalid_body');
  }
  const length = 256 * 1024;
  const reader = request.body.getReader();
  const parts = new Uint8Array(length);
  let offset = 0;
  try {
    while (true) {
      const {value, done} = await reader.read();
      if (done) break;
      if (offset + value.length > length) return fail(413, 'body_too_large');
      parts.set(value, offset);
      offset += value.length;
    }
  } finally {
    await reader.cancel().catch(() => {});
    reader.releaseLock();
  }
  try {
    const parsed: unknown = JSON.parse(new TextDecoder('utf-8', {fatal: true, ignoreBOM: true}).decode(parts.subarray(0, offset)));
    if (parsed && typeof parsed === 'object' && !Array.isArray(parsed)) return parsed as Body;
  } catch {
    return fail(400, 'invalid_body');
  }
  return fail(400, 'invalid_body');
}

export function string(value: unknown, min = 1, max = 256): string {
  if (typeof value !== 'string' || value.length < min || value.length > max) {
    return fail(400, 'invalid_body');
  }
  return value;
}

export function object(value: unknown): Body {
  if (!value || typeof value !== 'object' || Array.isArray(value)) return fail(400, 'invalid_body');
  return value as Body;
}

export function number(value: unknown, min: number, max: number): number {
  if (typeof value !== 'number' || !Number.isSafeInteger(value) || value < min || value > max) {
    return fail(400, 'invalid_body');
  }
  return value;
}

export function opaque(value: unknown, min = 22, max = 128): string {
  const result = string(value, min, max);
  if (!/^[A-Za-z0-9_-]+$/.test(result)) return fail(400, 'invalid_body');
  return result;
}

export function base64url(value: Uint8Array): string {
  return btoa(Array.from(value, (byte) => String.fromCharCode(byte)).join(''))
    .replaceAll('+', '-').replaceAll('/', '_').replace(/=+$/, '');
}

export function fromBase64(value: string): Uint8Array<ArrayBuffer> {
  try {
    return Uint8Array.from(atob(value.replaceAll('-', '+').replaceAll('_', '/')), (c) => c.charCodeAt(0));
  } catch {
    return fail(400, 'invalid_body');
  }
}

export function random(bytes = 32): string {
  return base64url(crypto.getRandomValues(new Uint8Array(bytes)));
}

export async function hash(value: string): Promise<string> {
  return base64url(new Uint8Array(await crypto.subtle.digest('SHA-256', new TextEncoder().encode(value))));
}

export function cipher(value: unknown, max = 180_000): string {
  // All record and envelope ciphertext is nonce || authenticated ciphertext.
  const result = opaque(value, 54, max);
  if (result.length % 4 === 1) return fail(400, 'invalid_body');
  return result;
}

export function passwordEnvelope(value: unknown, revision: number): string {
  const data = object(value);
  return JSON.stringify({
    version: number(data.version, 1, 1),
    revision: number(data.revision, revision, revision),
    salt: opaque(data.salt, 22, 22),
    ops: number(data.ops, 2, 4),
    mem: number(data.mem, 67_108_864, 134_217_728),
    wrapped: cipher(data.wrapped, 96),
  });
}

export function page(url: URL, max = 50) {
  const limit = number(Number(url.searchParams.get('limit') ?? max), 1, max);
  const after = url.searchParams.get('after');
  return { limit, after: after === null ? '' : opaque(after) };
}

export function paged<T extends {id: string}>(items: T[], limit: number) {
  return {items: items.slice(0, limit), next: items.length > limit ? items[limit - 1].id : null};
}
