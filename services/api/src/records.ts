import type { Client, Row } from '@libsql/client/web';
import { consumeProof } from './auth.ts';
import type { Session } from './auth.ts';
import { all, body, cipher, fail, first, hash, json, missing, now, number, opaque, page,
  paged, passwordEnvelope, random, statement } from './common.ts';
import type { Env } from './common.ts';

export const maxRevision = 2_147_483_647;
export const maxCiphertext = 25 * 1024 * 1024 + 28 + 401 * 21;
export const reservationSeconds = 3600;
export const cleanupDelay = 600;
export const binaryHeaders = { 'Content-Type': 'application/octet-stream', 'Cache-Control': 'no-store', 'X-Content-Type-Options': 'nosniff' };

function envelope(row: Row) {
  return { password: JSON.parse(String(row.password)), recovery: String(row.recovery), revision: Number(row.revision) };
}

export async function vaultRoute(request: Request, db: Client, session: Session, action?: string) {
  if (request.method === 'GET' && !action) {
    const row = await first(db, 'SELECT * FROM envelopes WHERE account_id=?', [session.account]);
    return json({account: session.account, initialized: !!row, ...(row ? envelope(row) : {})});
  }
  if (request.method === 'POST' && action === 'initialize') {
    const data = await body(request);
    const password = passwordEnvelope(data.password, 1);
    const recovery = cipher(data.recovery, 96);
    await db.execute(statement(`INSERT INTO envelopes(account_id,password,recovery,revision) VALUES (?,?,?,1)
      ON CONFLICT(account_id) DO NOTHING`, [session.account, password, recovery]));
    const row = (await first(db, 'SELECT * FROM envelopes WHERE account_id=?', [session.account]))!;
    if (row.password !== password || row.recovery !== recovery) return fail(409, 'already_initialized');
    return json(envelope(row));
  }
  if (request.method === 'PUT' && action === 'recovery') {
    const data = await body(request);
    const expected = cipher(data.expectedRecovery, 96);
    const replacement = cipher(data.recovery, 96);
    await consumeProof(db, data, session, 'recovery');
    const row = await first(db, `UPDATE envelopes SET recovery=?
      WHERE account_id=? AND recovery=? RETURNING *`, [replacement, session.account, expected]);
    if (row) return json(envelope(row));
    const latest = await first(db, 'SELECT * FROM envelopes WHERE account_id=?', [session.account]);
    if (!latest) return missing();
    if (latest.recovery === replacement) return json(envelope(latest));
    return fail(409, 'revision_conflict');
  }
  if (request.method === 'PUT' && action === 'password') {
    const data = await body(request);
    const expected = number(data.expectedRevision, 1, maxRevision - 1);
    const password = passwordEnvelope(data.password, expected + 1);
    await consumeProof(db, data, session, 'password');
    const row = await first(db, `UPDATE envelopes SET password=?, revision=revision+1
      WHERE account_id=? AND revision=? RETURNING *`, [password, session.account, expected]);
    if (!row) return fail(409, 'revision_conflict');
    return json(envelope(row));
  }
  return missing();
}

const recordColumns = 'id, wrapped_key AS wrappedKey, details, revision';
const activeDocument = 'account_id=? AND id=? AND deleted=0';

async function document(db: Client, account: string, id: string) {
  return await first(db, `SELECT ${recordColumns} FROM documents WHERE ${activeDocument}`, [account, id]) ?? missing();
}

export async function documentsRoute(request: Request, url: URL, db: Client, account: string, id?: string) {
  if (!id && request.method === 'GET') {
    const {limit, after} = page(url);
    const rows = await all(db, `SELECT ${recordColumns} FROM documents
      WHERE account_id=? AND deleted=0 AND id>? ORDER BY id LIMIT ?`, [account, after, limit + 1]);
    return json(paged(rows.map((row) => ({ ...row, id: String(row.id) })), limit));
  }
  if (!id && request.method === 'POST') {
    const data = await body(request);
    const id = opaque(data.id);
    const wrapped = cipher(data.wrappedKey, 96);
    const details = cipher(data.details);
    const ready = await first(db, 'SELECT account_id FROM envelopes WHERE account_id=?', [account]);
    if (!ready) return fail(409, 'vault_not_initialized');
    await db.execute(statement(`INSERT INTO documents(account_id,id,wrapped_key,details,revision) VALUES (?,?,?,?,1)
      ON CONFLICT(account_id,id) DO NOTHING`, [account, id, wrapped, details]));
    const row = await document(db, account, id);
    if (row.revision !== 1 || row.wrappedKey !== wrapped || row.details !== details) return fail(409, 'revision_conflict');
    return json(row, 201);
  }
  if (!id) return missing();
  opaque(id);
  if (request.method === 'GET') return json(await document(db, account, id));
  if (request.method === 'PATCH') {
    const data = await body(request);
    const revision = number(data.expectedRevision, 1, maxRevision - 1);
    const details = cipher(data.details);
    const row = await first(db, `UPDATE documents SET details=?,revision=revision+1
      WHERE ${activeDocument} AND revision=? RETURNING ${recordColumns}`, [details, account, id, revision]);
    if (row) return json(row);
    const latest = await document(db, account, id);
    if (latest.revision === revision + 1 && latest.details === details) return json(latest);
    return fail(409, 'revision_conflict');
  }
  if (request.method === 'DELETE') {
    const data = await body(request);
    const revision = number(data.expectedRevision, 1, maxRevision);
    const time = now();
    const results = await db.batch([
      statement(`UPDATE documents SET deleted=1, details='', wrapped_key=''
        WHERE ${activeDocument} AND revision=?`, [account, id, revision]),
      statement(`UPDATE attachments SET state='deleted',metadata='',wrapped_key=''
        WHERE account_id=? AND document_id=? AND state!='deleted'
        AND EXISTS (SELECT 1 FROM documents WHERE account_id=? AND id=? AND deleted=1)`,
      [account, id, account, id]),
      statement(`INSERT INTO storage_jobs(object_key, run_after) SELECT object_key, ?
        FROM attachments WHERE account_id=? AND document_id=? AND state='deleted'
        ON CONFLICT(object_key) DO NOTHING`, [time + cleanupDelay, account, id]),
    ], 'write');
    if (!results[0].rowsAffected) {
      const row = await first(db, 'SELECT deleted, revision FROM documents WHERE account_id=? AND id=?', [account, id]);
      if (!row) return missing();
      if (row.deleted !== 1 || row.revision !== revision) return fail(409, 'revision_conflict');
    }
    return json({deleted: true});
  }
  return missing();
}

const attachmentFields = 'id, metadata, wrapped_key AS wrappedKey, revision, state, bytes, import_key_id';
const belongs = 'a.account_id=? AND a.document_id=? AND a.id=? AND d.deleted=0';
const joined = `FROM attachments a JOIN documents d ON d.account_id=a.account_id AND d.id=a.document_id`;

async function attachment(db: Client, account: string, doc: string, id: string) {
  return await first(db, `SELECT a.* ${joined}
    WHERE ${belongs} AND a.state!='deleted'`, [account, doc, id]) ?? missing();
}

function attachmentResult(row: Row) {
  return {
    id: String(row.id), state: String(row.state), bytes: Number(row.bytes),
    metadata: String(row.metadata), wrappedKey: String(row.wrapped_key ?? row.wrappedKey),
    revision: Number(row.revision),
    ...(row.import_key_id ? {importKeyId: String(row.import_key_id)} : {}),
  };
}

export function quota(raw: string, fallback: number): number {
  const value = Number(raw);
  return Number.isSafeInteger(value) && value > 0 ? value : fallback;
}

async function reserve(request: Request, db: Client, env: Env, account: string, doc: string) {
  await document(db, account, doc);
  const data = await body(request);
  const id = opaque(data.id);
  const token = opaque(data.idempotency);
  const bytes = number(data.bytes, 50, maxCiphertext);
  const metadata = cipher(data.metadata, 4000);
  const key = cipher(data.wrappedKey, 96);
  const args = [account, doc, id, token, `objects/${random()}`, bytes, now() + reservationSeconds, metadata, key];
  await db.execute(statement(`INSERT INTO attachments
    (account_id,document_id,id,idempotency,object_key,bytes,expires_at,metadata,wrapped_key,state)
    SELECT ?,?,?,?,?,?,?,?,?,'reserved' WHERE
    EXISTS (SELECT 1 FROM documents WHERE ${activeDocument}) AND
    (SELECT COALESCE(SUM(bytes),0) FROM live_objects WHERE account_id=?) + ? <= ? AND
    (SELECT COALESCE(SUM(bytes),0) FROM live_objects) + ? <= ?
    ON CONFLICT DO NOTHING`, [
    ...args, account, doc, account, bytes, quota(env.ACCOUNT_QUOTA_BYTES, 1073741824),
    bytes, quota(env.DEPLOYMENT_QUOTA_BYTES, 10737418240),
  ]));
  const row = await first(db, `SELECT a.* ${joined}
    WHERE a.account_id=? AND a.document_id=? AND a.idempotency=? AND d.deleted=0`, [account, doc, token]);
  if (!row) {
    await document(db, account, doc);
    if (await first(db, 'SELECT id FROM attachments WHERE account_id=? AND document_id=? AND id=?', [account, doc, id])) {
      return fail(409, 'reservation_conflict');
    }
    return fail(409, 'quota_exceeded');
  }
  if (row.id !== id || row.bytes !== bytes || row.wrapped_key !== key ||
      (row.state === 'reserved' && row.metadata !== metadata)) return fail(409, 'reservation_conflict');
  if (row.state === 'deleted' || (row.state === 'reserved' && Number(row.expires_at) <= now())) {
    return fail(410, 'reservation_expired');
  }
  return json(attachmentResult(row), 201);
}

export async function upload(request: Request, env: Env, row: Row) {
  const bytes = Number(row.bytes);
  const key = String(row.object_key);
  if (row.state !== 'reserved') return fail(409, 'attachment_committed');
  if (Number(row.expires_at) <= now()) return fail(410, 'reservation_expired');
  const supplied = request.headers.get('Content-Length');
  if (!request.body || supplied === null || !/^\d+$/.test(supplied) ||
      Number(supplied) !== bytes || request.headers.get('Content-Type') !== 'application/octet-stream') {
    return fail(400, 'invalid_length');
  }
  const existing = await env.ATTACHMENTS.head(key);
  if (existing) {
    await request.body.cancel().catch(() => {});
    if (existing.size === bytes) return json({uploaded: true});
    return fail(409, 'object_size_mismatch');
  }
  const fixed = new FixedLengthStream(bytes);
  let result: R2Object | null;
  try {
    [result] = await Promise.all([
      env.ATTACHMENTS.put(key, fixed.readable, {
        onlyIf: {etagDoesNotMatch: '*'},
        httpMetadata: { contentType: 'application/octet-stream' },
      }),
      request.body.pipeTo(fixed.writable),
    ]);
  } catch {
    return fail(503, 'upload_interrupted');
  }
  if (!result && (await env.ATTACHMENTS.head(key))?.size !== bytes) {
    return fail(409, 'object_size_mismatch');
  }
  return json({uploaded: true});
}

async function transferAttachment(request: Request, db: Client, env: Env,
    account: string, sourceDoc: string, stagedId: string) {
  const data = await body(request);
  const token = opaque(data.idempotency);
  const sourceId = opaque(data.sourceId);
  const sourceRevision = number(data.sourceRevision, 1, maxRevision);
  const sourceDocumentRevision = number(data.sourceDocumentRevision, 1, maxRevision);
  const destination = opaque(data.documentId);
  const revision = number(data.expectedRevision, 0, maxRevision - 1);
  const details = cipher(data.details);
  const wrapped = revision === 0 ? cipher(data.wrappedKey, 96) : null;
  const sourceDetails = data.sourceDetails === undefined ? null : cipher(data.sourceDetails);
  if (sourceId === stagedId || (destination === sourceDoc && (sourceDetails || revision === 0))) {
    return fail(400, 'invalid_body');
  }
  const receipt = await hash(JSON.stringify([
    token, sourceDoc, sourceId, sourceRevision, sourceDocumentRevision,
    destination, revision, details, wrapped, sourceDetails,
  ]));
  const staged = await first(db, `SELECT object_key, bytes FROM attachments
    WHERE account_id=? AND document_id=? AND id=? AND idempotency=? AND state='reserved'`,
  [account, sourceDoc, stagedId, token]);
  const objectReady = staged &&
    (await env.ATTACHMENTS.head(String(staged.object_key)))?.size === staged.bytes;
  const tx = await db.transaction('write');
  try {
    const completed = (await tx.execute(statement(`SELECT * FROM attachments
      WHERE account_id=? AND document_id=? AND id=? AND idempotency=? AND state='committed'`,
    [account, destination, stagedId, receipt]))).rows[0];
    if (!completed) {
      if (!objectReady) return fail(409, 'object_missing');
      const original = (await tx.execute(statement(`SELECT a.id ${joined}
        WHERE ${belongs} AND a.state='committed' AND a.revision=? AND d.revision=?`,
      [account, sourceDoc, sourceId, sourceRevision, sourceDocumentRevision]))).rows[0];
      if (!original) return fail(409, 'revision_conflict');
      const target = revision === 0
        ? await tx.execute(statement(`INSERT INTO documents(account_id,id,wrapped_key,details,revision)
          VALUES (?,?,?,?,1) ON CONFLICT DO NOTHING`, [account, destination, wrapped, details]))
        : await tx.execute(statement(`UPDATE documents SET details=?,revision=revision+1
          WHERE ${activeDocument} AND revision=?`, [details, account, destination, revision]));
      if (!target.rowsAffected) return fail(409, 'revision_conflict');
      const promoted = await tx.execute(statement(`UPDATE OR IGNORE attachments
        SET document_id=?,idempotency=?,state='committed' WHERE account_id=? AND document_id=? AND id=?
        AND idempotency=? AND state='reserved' AND expires_at>?`,
      [destination, receipt, account, sourceDoc, stagedId, token, now()]));
      if (!promoted.rowsAffected) return fail(409, 'revision_conflict');
      if (sourceDetails) {
        const source = await tx.execute(statement(`UPDATE documents SET details=?,revision=revision+1
          WHERE ${activeDocument} AND revision=? AND revision<?`,
        [sourceDetails, account, sourceDoc, sourceDocumentRevision, maxRevision]));
        if (!source.rowsAffected) return fail(409, 'revision_conflict');
        await tx.execute(statement(`UPDATE attachments SET state='deleted',metadata='',wrapped_key=''
          WHERE account_id=? AND document_id=? AND id=?`, [account, sourceDoc, sourceId]));
        await tx.execute(statement(`INSERT INTO storage_jobs(object_key,run_after)
          SELECT object_key,? FROM attachments WHERE account_id=? AND document_id=? AND id=?
          ON CONFLICT(object_key) DO NOTHING`, [now() + cleanupDelay, account, sourceDoc, sourceId]));
      }
    }
    const target = (await tx.execute(statement(`SELECT ${recordColumns} FROM documents
      WHERE ${activeDocument}`, [account, destination]))).rows[0];
    if (!target) return missing();
    const added = completed ?? (await tx.execute(statement(`SELECT * FROM attachments
      WHERE account_id=? AND document_id=? AND id=?`, [account, destination, stagedId]))).rows[0];
    const source = sourceDetails ? (await tx.execute(statement(`SELECT ${recordColumns} FROM documents
      WHERE ${activeDocument}`, [account, sourceDoc]))).rows[0] : undefined;
    await tx.commit();
    return json({document: target, attachment: attachmentResult(added), source});
  } finally {
    tx.close();
  }
}

export async function attachmentsRoute(request: Request, url: URL, db: Client, env: Env,
    account: string, doc: string, id?: string, action?: string) {
  opaque(doc);
  if (!id && request.method === 'GET') {
    await document(db, account, doc);
    const {limit, after} = page(url);
    const rows = await all(db, `SELECT ${attachmentFields} FROM attachments
      WHERE account_id=? AND document_id=? AND id>? AND state='committed' ORDER BY id LIMIT ?`,
    [account, doc, after, limit + 1]);
    return json(paged(rows.map(attachmentResult), limit));
  }
  if (!id && request.method === 'POST') return reserve(request, db, env, account, doc);
  if (!id) return missing();
  opaque(id);
  if (action === 'transfer' && request.method === 'POST') {
    return transferAttachment(request, db, env, account, doc, id);
  }
  if (!action && request.method === 'DELETE') {
    await document(db, account, doc);
    const results = await db.batch([
      statement(`UPDATE attachments SET state='deleted',metadata='',wrapped_key=''
        WHERE account_id=? AND document_id=? AND id=? AND state!='deleted'`, [account, doc, id]),
      statement(`INSERT INTO storage_jobs(object_key, run_after) SELECT object_key, ?
        FROM attachments WHERE account_id=? AND document_id=? AND id=? AND state='deleted'
        ON CONFLICT(object_key) DO NOTHING`, [now() + cleanupDelay, account, doc, id]),
    ], 'write');
    if (!results[0].rowsAffected && !await first(db,
      "SELECT id FROM attachments WHERE account_id=? AND document_id=? AND id=? AND state='deleted'",
      [account, doc, id])) return missing();
    return json({deleted: true});
  }

  const row = await attachment(db, account, doc, id);
  if (action === 'upload' && request.method === 'PUT') return upload(request, env, row);
  if (!action && request.method === 'GET') {
    if (row.state === 'reserved' && Number(row.expires_at) <= now()) return fail(410, 'reservation_expired');
    const object = await env.ATTACHMENTS.head(String(row.object_key));
    return json({...attachmentResult(row), uploaded: object?.size === row.bytes});
  }
  if (action === 'commit' && request.method === 'POST') {
    if (row.state === 'committed') return json(attachmentResult(row));
    const object = await env.ATTACHMENTS.head(String(row.object_key));
    if (!object) return fail(409, 'object_missing');
    if (object.size !== row.bytes) return fail(409, 'object_size_mismatch');
    const updated = await first(db, `UPDATE attachments SET state='committed'
      WHERE account_id=? AND document_id=? AND id=? AND state='reserved' AND expires_at>?
      AND EXISTS (SELECT 1 FROM documents WHERE ${activeDocument}) RETURNING *`,
    [account, doc, id, now(), account, doc]);
    if (updated) return json(attachmentResult(updated));
    const latest = await attachment(db, account, doc, id);
    if (latest.state === 'committed') return json(attachmentResult(latest));
    return fail(410, 'reservation_expired');
  }
  if (row.state !== 'committed') return missing();
  if (action === 'download' && request.method === 'GET') {
    const object = await env.ATTACHMENTS.get(String(row.object_key));
    if (!object || object.size !== row.bytes) {
      if (object) await object.body.cancel();
      return fail(409, 'object_missing');
    }
    return new Response(object.body, {headers: {...binaryHeaders, 'Content-Length': String(object.size)}});
  }
  if (!action && request.method === 'PATCH') {
    const data = await body(request);
    const revision = number(data.expectedRevision, 1, maxRevision - 1);
    const metadata = cipher(data.metadata, 4000);
    const updated = await first(db, `UPDATE attachments SET metadata=?, revision=revision+1
      WHERE account_id=? AND document_id=? AND id=? AND revision=? AND state='committed'
      AND EXISTS (SELECT 1 FROM documents WHERE ${activeDocument}) RETURNING *`,
    [metadata, account, doc, id, revision, account, doc]);
    if (updated) return json(attachmentResult(updated));
    const latest = await attachment(db, account, doc, id);
    if (latest.revision === revision + 1 && latest.metadata === metadata) return json(attachmentResult(latest));
    return fail(409, 'revision_conflict');
  }
  return missing();
}

export async function reconcile(db: Client, bucket: R2Bucket, time = now()) {
  await db.batch([
    statement(`INSERT INTO import_storage_jobs SELECT object_key, ? FROM imports
      WHERE state='reserved' AND expires_at<=? ON CONFLICT(object_key) DO NOTHING`,
    [time + cleanupDelay, time]),
    statement(`UPDATE imports SET state='expired',metadata='',sealed_key='',object_key=NULL
      WHERE state='reserved' AND expires_at<=?`, [time]),
    statement(`INSERT INTO storage_jobs SELECT object_key, ? FROM attachments
      WHERE state='reserved' AND expires_at<=? ON CONFLICT(object_key) DO NOTHING`,
    [time + cleanupDelay, time]),
    statement(`UPDATE attachments SET state='deleted',metadata='',wrapped_key=''
      WHERE state='reserved' AND expires_at<=?`, [time]),
    statement('DELETE FROM challenges WHERE expires_at<=?', [time]),
    statement('DELETE FROM proofs WHERE expires_at<=? OR session_hash IN (SELECT hash FROM sessions WHERE expires_at<=?)', [time, time]),
    statement('DELETE FROM sessions WHERE expires_at<=?', [time]),
    statement('DELETE FROM rate_limits WHERE window<?', [time - 86400]),
    statement('DELETE FROM invites WHERE used_by IS NULL AND expires_at<=?', [time]),
  ], 'write');
  const jobs = await all(db, `SELECT job.object_key FROM storage_jobs job
    JOIN attachments a ON a.object_key=job.object_key
    WHERE job.run_after<=? AND a.state='deleted' ORDER BY job.run_after LIMIT 100`, [time]);
  for (const job of jobs) {
    const key = String(job.object_key);
    try {
      await bucket.delete(key);
      await db.execute(statement('DELETE FROM storage_jobs WHERE object_key=?', [key]));
    } catch {
      // The durable job remains due for the next invocation.
    }
  }
  const expiredImports = await all(db, `SELECT job.object_key FROM import_storage_jobs job
    WHERE job.run_after<=? AND NOT EXISTS (SELECT 1 FROM live_objects live WHERE live.object_key=job.object_key)
    ORDER BY job.run_after LIMIT 100`, [time]);
  for (const job of expiredImports) {
    const key = String(job.object_key);
    try {
      await bucket.delete(key);
      await db.execute(statement('DELETE FROM import_storage_jobs WHERE object_key=?', [key]));
    } catch {
      // The durable job remains due for the next invocation.
    }
  }
  const state = await first(db, "SELECT value FROM maintenance_state WHERE name='objects-cursor'");
  const prefix = 'objects/';
  const listing = await bucket.list({prefix, limit: 100, cursor: state ? String(state.value) : undefined});
  if (listing.objects.length) {
    const keys = listing.objects.map((object) => object.key);
    const active = await all(db, `SELECT object_key FROM live_objects
      WHERE object_key IN (${keys.map(() => '?').join(',')})`, keys);
    const live = new Set(active.map((row) => String(row.object_key)));
    const orphans = listing.objects.filter((object) =>
      !live.has(object.key) && object.uploaded.getTime() <= (time - cleanupDelay) * 1000).map((object) => object.key);
    if (orphans.length) await bucket.delete(orphans);
  }
  if (listing.truncated) {
    await db.execute(statement(`INSERT INTO maintenance_state VALUES ('objects-cursor',?)
      ON CONFLICT(name) DO UPDATE SET value=excluded.value`, [listing.cursor]));
  } else {
    await db.execute("DELETE FROM maintenance_state WHERE name='objects-cursor'");
  }
}
