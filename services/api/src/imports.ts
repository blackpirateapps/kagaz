import type { Client, Row } from '@libsql/client/web';
import { authenticate } from './auth.ts';
import type { Session } from './auth.ts';
import {
  all, body, cipher, fail, first, hash, json, missing, now, number, object,
  opaque, random, statement,
} from './common.ts';
import type { Env } from './common.ts';
import { binaryHeaders, cleanupDelay, maxCiphertext, maxRevision, quota, reservationSeconds, upload } from './records.ts';

const activeCredential = `SELECT device.* FROM import_devices device
  JOIN sessions session ON session.hash=device.session_hash
  JOIN import_keys key ON key.account_id=device.account_id AND key.id=device.key_id
  WHERE device.token_hash=? AND device.expires_at>? AND session.expires_at>? AND key.active=1`;

const available = "account_id=? AND id=? AND state='committed'";
const backgroundPrefix = 'Import ';

function inboxRow(row: Row) {
  return {
    id: String(row.id), keyId: String(row.key_id), metadata: String(row.metadata),
    sealedKey: String(row.sealed_key), bytes: Number(row.bytes), revision: Number(row.revision),
    finalizedAt: Number(row.finalized_at), version: 1,
  };
}

async function uploadRoute(request: Request, db: Client, env: Env, idValue?: string, action?: string) {
  const credential = request.headers.get('Authorization')?.match(/^Import ([A-Za-z0-9_-]{43})$/);
  if (!credential) return fail(401, 'import_auth_required');
  const tokenHash = await hash(credential[1]);
  const auth = await first(db, activeCredential, [tokenHash, now(), now()]);
  if (!auth) return fail(401, 'import_auth_required');
  const guest = [String(auth.account_id), String(auth.id)];
  if (!idValue && request.method === 'POST') {
    const data = await body(request);
    const id = opaque(data.id);
    const key = opaque(data.keyId);
    if (auth.key_id !== key) return fail(401, 'import_auth_required');
    const bytes = number(data.bytes, 50, maxCiphertext);
    const metadata = cipher(data.metadata, 4000);
    const sealed = opaque(data.sealedKey, 150, 150);
    const args = [...guest, id, key, `objects/${random()}`, bytes, metadata, sealed, now() + reservationSeconds];
    await db.execute(statement(`INSERT INTO imports(account_id,device_id,id,key_id,object_key,bytes,metadata,sealed_key,expires_at,state)
      SELECT ?,?,?,?,?,?,?,?,?,'reserved'
      WHERE EXISTS (${activeCredential})
      AND (SELECT COALESCE(SUM(bytes),0) FROM live_objects WHERE account_id=?) + ? <= ?
      AND (SELECT COALESCE(SUM(bytes),0) FROM live_objects) + ? <= ?
      ON CONFLICT(account_id,id) DO UPDATE SET key_id=excluded.key_id,object_key=excluded.object_key,
        bytes=excluded.bytes,metadata=excluded.metadata,sealed_key=excluded.sealed_key,
        expires_at=excluded.expires_at,state='reserved'
      WHERE imports.device_id=excluded.device_id AND imports.state='expired'`, [
      ...args, tokenHash, now(), now(), guest[0], bytes,
      quota(env.ACCOUNT_QUOTA_BYTES, 1073741824), bytes, quota(env.DEPLOYMENT_QUOTA_BYTES, 10737418240),
    ]));
    const row = await first(db, 'SELECT * FROM imports WHERE account_id=? AND device_id=? AND id=?', [...guest, id]);
    if (!row || row.state === 'expired') return fail(409, 'quota_exceeded');
    if (row.state === 'reserved' && Number(row.expires_at) <= now()) return fail(410, 'reservation_expired');
    if (['committed', 'organized', 'deleted'].includes(String(row.state))) return json({state: 'committed'});
    if (row.metadata !== metadata || row.sealed_key !== sealed || row.bytes !== bytes || row.key_id !== key) {
      return fail(409, 'reservation_conflict');
    }
    return json({state: 'reserved'}, 201);
  }
  if (!idValue) return missing();
  const id = opaque(idValue);
  const row = await first(db, 'SELECT * FROM imports WHERE account_id=? AND device_id=? AND id=?', [...guest, id]);
  if (!row) return missing();
  const done = ['committed', 'organized', 'deleted'].includes(String(row.state));
  if (row.state === 'expired' || (!done && Number(row.expires_at) <= now())) {
    return fail(410, 'reservation_expired');
  }
  if (!action && request.method === 'GET') {
    return json({state: done ? 'committed' : 'reserved', uploaded: done ||
      (await env.ATTACHMENTS.head(String(row.object_key)))?.size === row.bytes});
  }
  if (action === 'upload' && request.method === 'PUT' && !done) return upload(request, env, row);
  if (action === 'commit' && request.method === 'POST') {
    if (done) return json({state: 'committed'});
    const stored = await env.ATTACHMENTS.head(String(row.object_key));
    if (!stored) return fail(409, 'object_missing');
    if (stored.size !== row.bytes) return fail(409, 'object_size_mismatch');
    const result = await db.execute(statement(`UPDATE imports SET state='committed',finalized_at=?
      WHERE account_id=? AND device_id=? AND id=? AND object_key=? AND state='reserved' AND expires_at>?
      AND EXISTS (${activeCredential})`, [now(), ...guest, id, String(row.object_key), now(), tokenHash, now(), now()]));
    if (result.rowsAffected) return json({state: 'committed'});
    if (!await first(db, activeCredential, [tokenHash, now(), now()])) return fail(401, 'import_auth_required');
    const latest = await first(db, 'SELECT state FROM imports WHERE account_id=? AND device_id=? AND id=?', [...guest, id]);
    if (latest && ['committed', 'organized', 'deleted'].includes(String(latest.state))) return json({state: 'committed'});
    return fail(410, 'reservation_expired');
  }
  return missing();
}

async function keysRoute(request: Request, db: Client, account: string, value?: string) {
  const id = value ? opaque(value) : undefined;
  if (request.method === 'GET') {
    const key = id
      ? await first(db, 'SELECT * FROM import_keys WHERE account_id=? AND id=?', [account, id])
      : await first(db, 'SELECT * FROM import_keys WHERE account_id=? AND active=1', [account]);
    return json({key: key ? {id: key.id, envelope: key.envelope, version: key.version} : null});
  }
  if (request.method !== 'POST' || id) return missing();
  const data = await body(request);
  const next = opaque(data.id);
  const envelope = cipher(data.envelope, 400);
  const previous = data.previous === null ? null : opaque(data.previous);
  const tx = await db.transaction('write');
  try {
    const current = (await tx.execute(statement('SELECT * FROM import_keys WHERE account_id=? AND active=1', [account]))).rows[0];
    if (current?.id === next && current.envelope === envelope) {
      await tx.commit();
      return json({key: {id: next, envelope, version: 1}});
    }
    if ((current?.id ?? null) !== previous) return fail(409, 'revision_conflict');
    if (previous) {
      await tx.execute(statement('UPDATE import_keys SET active=0 WHERE account_id=? AND id=?', [account, previous]));
      await tx.execute(statement(`INSERT INTO import_storage_jobs SELECT object_key,? FROM imports
        WHERE account_id=? AND key_id=? AND state='reserved' ON CONFLICT DO NOTHING`,
      [now() + cleanupDelay, account, previous]));
      await tx.execute(statement(`UPDATE imports SET state='expired',metadata='',sealed_key='',object_key=NULL
        WHERE account_id=? AND key_id=? AND state='reserved'`, [account, previous]));
    }
    await tx.execute(statement('INSERT INTO import_keys VALUES (?,?,?,1,1)', [account, next, envelope]));
    await tx.commit();
    return json({key: {id: next, envelope, version: 1}}, 201);
  } finally {
    tx.close();
  }
}

async function devicesRoute(request: Request, db: Client, session: Session, value?: string) {
  if (request.method === 'POST' && !value) {
    const data = await body(request);
    const device = opaque(data.id);
    const key = opaque(data.keyId);
    const token = random();
    const sessionRow = await first(db, 'SELECT expires_at FROM sessions WHERE hash=? AND account_id=? AND expires_at>?',
      [session.hash, session.account, now()]);
    if (!sessionRow) return fail(401, 'session_required');
    const expiresAt = Math.min(Number(sessionRow.expires_at), now() + 30 * 86400);
    const changed = await db.execute(statement(`INSERT INTO import_devices(account_id,id,session_hash,token_hash,expires_at,key_id)
      SELECT ?,?,?,?,?,? WHERE EXISTS (SELECT 1 FROM import_keys WHERE account_id=? AND id=? AND active=1)
      AND EXISTS (SELECT 1 FROM sessions WHERE hash=? AND account_id=? AND expires_at>?)
      ON CONFLICT(account_id,id) DO UPDATE SET session_hash=excluded.session_hash, token_hash=excluded.token_hash,
        expires_at=excluded.expires_at, key_id=excluded.key_id`,
    [session.account, device, session.hash, await hash(token), expiresAt, key, session.account, key, session.hash, session.account, now()]));
    if (!changed.rowsAffected) return fail(409, 'revision_conflict');
    return json({token, expiresAt}, 201);
  }
  if (request.method === 'GET' && !value) {
    const rows = await all(db, `SELECT device.id, MIN(device.expires_at,session.expires_at) AS expiresAt
      FROM import_devices device JOIN sessions session ON session.hash=device.session_hash
      WHERE device.account_id=? AND device.token_hash IS NOT NULL AND device.expires_at>? AND session.expires_at>?
      ORDER BY device.id LIMIT 100`, [session.account, now(), now()]);
    return json({items: rows});
  }
  if (request.method === 'DELETE' && value) {
    const result = await db.execute(statement('UPDATE import_devices SET token_hash=NULL,session_hash=NULL WHERE account_id=? AND id=?',
      [session.account, opaque(value)]));
    if (!result.rowsAffected) return missing();
    return json({revoked: true});
  }
  return missing();
}

async function organize(request: Request, db: Client, env: Env, account: string) {
  const data = await body(request);
  const op = opaque(data.id);
  const doc = opaque(data.documentId);
  const details = cipher(data.details);
  const revision = number(data.expectedRevision, 0, maxRevision - 1);
  const wrapped = revision === 0 ? cipher(data.wrappedKey, 96) : null;
  if (!Array.isArray(data.items) || !data.items.length || data.items.length > 25) return fail(400, 'invalid_body');
  const items = data.items.map((raw: unknown) => {
    const item = object(raw);
    return {
      id: opaque(item.id), revision: number(item.revision, 1, maxRevision),
      metadata: cipher(item.metadata, 4000), wrappedKey: cipher(item.wrappedKey, 96),
    };
  });
  if (new Set(items.map(item => item.id)).size !== items.length) return fail(400, 'invalid_body');
  const payloadHash = await hash(JSON.stringify([doc, details, revision, wrapped, items]));
  const receiptQuery = 'SELECT * FROM import_operations WHERE account_id=? AND id=?';
  const existing = await first(db, receiptQuery, [account, op]);
  if (existing) {
    if (existing.payload_hash !== payloadHash) return fail(409, 'revision_conflict');
    return json({documentId: doc});
  }
  const ids = items.map(item => item.id);
  const sources = await all(db, `SELECT id,object_key,bytes FROM imports
    WHERE account_id=? AND state='committed' AND id IN (${ids.map(() => '?').join(',')})`, [account, ...ids]);
  // Check physical objects before opening the write transaction. SQL verifies ownership
  // and revisions again when the references move. Missing rows can be a concurrent retry.
  let objectMissing = false;
  for (let start = 0; start < sources.length; start += 5) {
    const objects = await Promise.all(sources.slice(start, start + 5).map(async row =>
      (await env.ATTACHMENTS.head(String(row.object_key)))?.size === row.bytes));
    if (objects.includes(false)) objectMissing = true;
  }
  const tx = await db.transaction('write');
  try {
    const receipt = (await tx.execute(statement(receiptQuery, [account, op]))).rows[0];
    if (receipt) {
      if (receipt.payload_hash !== payloadHash) return fail(409, 'revision_conflict');
      await tx.commit();
      return json({documentId: doc});
    }
    if (objectMissing) return fail(409, 'object_missing');
    if (sources.length !== items.length) return fail(409, 'import_changed');
    const document = revision === 0
      ? await tx.execute(statement(`INSERT INTO documents(account_id,id,wrapped_key,details,revision)
        VALUES (?,?,?,?,1) ON CONFLICT DO NOTHING`, [account, doc, wrapped, details]))
      : await tx.execute(statement(`UPDATE documents SET details=?,revision=revision+1
        WHERE account_id=? AND id=? AND revision=? AND deleted=0`, [details, account, doc, revision]));
    if (!document.rowsAffected) return fail(409, 'revision_conflict');
    const time = now();
    for (const item of items) {
      const result = await tx.execute(statement(`INSERT INTO attachments(
        account_id,document_id,id,idempotency,object_key,bytes,expires_at,state,metadata,wrapped_key,import_key_id)
        SELECT account_id,?,id,id,object_key,bytes,?,'committed',?,?,key_id FROM imports
        WHERE ${available} AND revision=? ON CONFLICT DO NOTHING`,
      [doc, time, item.metadata, item.wrappedKey, account, item.id, item.revision]));
      if (!result.rowsAffected) return fail(409, 'import_changed');
      await tx.execute(statement(`UPDATE imports SET state='organized',metadata='',sealed_key='',object_key=NULL
        WHERE account_id=? AND id=?`, [account, item.id]));
    }
    await tx.execute(statement('INSERT INTO import_operations VALUES (?,?,?,?)', [account, op, doc, payloadHash]));
    await tx.commit();
    return json({documentId: doc});
  } finally {
    tx.close();
  }
}

export async function importsRoute(request: Request, url: URL, db: Client, env: Env, parts: string[]) {
  const [id, action, uploadAction] = parts;
  if (id === 'uploads' && parts.length <= 3 && request.headers.get('Authorization')?.startsWith(backgroundPrefix)) {
    return uploadRoute(request, db, env, action, uploadAction);
  }
  const session = await authenticate(request, db);
  const account = session.account;
  if (parts.length > 2) return missing();
  if (id === 'keys') return keysRoute(request, db, account, action);
  if (id === 'devices') return devicesRoute(request, db, session, action);
  if (id === 'organize' && !action && request.method === 'POST') return organize(request, db, env, account);
  if (!id && request.method === 'GET') {
    const limit = number(Number(url.searchParams.get('limit') ?? 50), 1, 50);
    const before = url.searchParams.get('after');
    const cursor = before?.match(/^(\d{1,12})\.([\w-]{22,128})$/);
    if (before !== null && !cursor) return fail(400, 'invalid_body');
    const rows = await all(db, `SELECT * FROM imports WHERE account_id=? AND state='committed'
      ${cursor ? 'AND (finalized_at,id)<(?,?)' : ''} ORDER BY finalized_at DESC,id DESC LIMIT ?`,
    [account, ...(cursor ? [Number(cursor[1]), cursor[2]] : []), limit + 1]);
    const last = rows[limit - 1];
    return json({
      items: rows.slice(0, limit).map(inboxRow),
      next: rows.length > limit ? `${last.finalized_at}.${last.id}` : null,
      count: Number((await first(db, "SELECT COUNT(*) AS count FROM imports WHERE account_id=? AND state='committed'", [account]))?.count),
    });
  }
  if (!id || id === 'uploads') return missing();
  opaque(id);
  if (request.method === 'DELETE' && !action) {
    const revision = number((await body(request)).expectedRevision, 1, maxRevision);
    const changed = await db.batch([
      statement(`INSERT INTO import_storage_jobs SELECT object_key,? FROM imports
        WHERE ${available} AND revision=? ON CONFLICT DO NOTHING`, [now() + cleanupDelay, account, id, revision]),
      statement(`UPDATE imports SET state='deleted',metadata='',sealed_key='',object_key=NULL
        WHERE ${available} AND revision=?`, [account, id, revision]),
    ], 'write');
    if (changed[1].rowsAffected) return json({deleted: true});
    const latest = await first(db, 'SELECT state,revision FROM imports WHERE account_id=? AND id=?', [account, id]);
    if (latest?.state === 'deleted' && latest.revision === revision) return json({deleted: true});
    if (!latest) return missing();
    return fail(409, 'import_changed');
  }
  const row = await first(db, `SELECT * FROM imports WHERE ${available}`, [account, id]) ?? missing();
  if (request.method === 'GET' && !action) return json(inboxRow(row));
  if (request.method === 'GET' && action === 'download') {
    const file = await env.ATTACHMENTS.get(String(row.object_key));
    if (!file || file.size !== row.bytes) {
      if (file) await file.body.cancel();
      return fail(409, 'object_missing');
    }
    return new Response(file.body, {headers: {...binaryHeaders, 'Content-Length': String(file.size)}});
  }
  if (request.method === 'PATCH' && !action) {
    const data = await body(request);
    const metadata = cipher(data.metadata, 4000);
    const revision = number(data.expectedRevision, 1, maxRevision - 1);
    const updated = await first(db, `UPDATE imports SET metadata=?,revision=revision+1
      WHERE ${available} AND revision=? RETURNING *`, [metadata, account, id, revision]);
    if (updated) return json(inboxRow(updated));
    const latest = await first(db, `SELECT * FROM imports WHERE ${available}`, [account, id]);
    if (latest?.revision === revision + 1 && latest.metadata === metadata) return json(inboxRow(latest));
    return fail(409, 'import_changed');
  }
  return missing();
}
