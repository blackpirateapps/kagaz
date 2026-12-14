import assert from 'node:assert/strict';
import { spawn, execFileSync } from 'node:child_process';
import { createHash, generateKeyPairSync, randomBytes, sign } from 'node:crypto';
import { mkdtemp, rm } from 'node:fs/promises';
import net from 'node:net';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { setTimeout as delay } from 'node:timers/promises';
import test from 'node:test';
import { createClient } from '@libsql/client';
import { encodeCBOR } from '@levischuck/tiny-cbor';
import { Miniflare, convertV4MiniflareOptions } from 'miniflare';
import { handle } from '../src/index.ts';
import { reconcile } from '../src/records.ts';

const rpId = 'vault.test';
const origin = `https://${rpId}`;
const androidOrigin = `android:apk-key-hash:${randomBytes(32).toString('base64url')}`;
const digest = (bytes: Buffer | string) => createHash('sha256').update(bytes).digest();
const opaque = (bytes = 32) => randomBytes(bytes).toString('base64url');
const envelope = (revision: number) => ({version: 1, revision, salt: opaque(16), ops: 2, mem: 67108864, wrapped: opaque(72)});

class VirtualPasskey {
  readonly id = randomBytes(32);
  readonly keys = generateKeyPairSync('ec', {namedCurve: 'prime256v1'});
  handle = '';

  clientData(type: string, challenge: string, clientOrigin: string) {
    return Buffer.from(JSON.stringify({type, challenge, origin: clientOrigin, crossOrigin: false}));
  }

  registration(options, clientOrigin = androidOrigin) {
    this.handle = options.user.id;
    const {x, y} = this.keys.publicKey.export({format: 'jwk'});
    const cose = encodeCBOR(new Map([
      [1, 2], [3, -7], [-1, 1], [-2, Buffer.from(x!, 'base64url')], [-3, Buffer.from(y!, 'base64url')],
    ]));
    const authData = Buffer.concat([
      digest(rpId), Buffer.from([0x45, 0, 0, 0, 0]),
      Buffer.alloc(16), Buffer.from([0, this.id.length]), this.id, cose,
    ]);
    const attestation = encodeCBOR(new Map([['fmt', 'none'], ['attStmt', new Map()], ['authData', authData]]));
    return this.response({
      clientDataJSON: this.clientData('webauthn.create', options.challenge, clientOrigin).toString('base64url'),
      attestationObject: Buffer.from(attestation).toString('base64url'), transports: ['internal'],
    });
  }

  assertion(options, {clientOrigin = androidOrigin, userHandle = this.handle} = {}) {
    const data = this.clientData('webauthn.get', options.challenge, clientOrigin);
    const authenticator = Buffer.concat([digest(rpId), Buffer.from([0x05, 0, 0, 0, 0])]);
    return this.response({
      clientDataJSON: data.toString('base64url'), authenticatorData: authenticator.toString('base64url'),
      signature: sign('sha256', Buffer.concat([authenticator, digest(data)]), this.keys.privateKey).toString('base64url'),
      userHandle,
    });
  }

  response(response) {
    const id = this.id.toString('base64url');
    return {id, rawId: id, type: 'public-key', response, clientExtensionResults: {}};
  }
}

async function freePort() {
  const server = net.createServer();
  await new Promise<void>((resolve, reject) => server.once('error', reject).listen(0, '127.0.0.1', resolve));
  const {port} = server.address() as net.AddressInfo;
  await new Promise<void>((resolve, reject) => server.close((error) => error ? reject(error) : resolve()));
  return port;
}

test('deployed Worker bundle uses passkeys, enforces isolation, and preserves ciphertext through retries', {timeout: 90000}, async (t) => {
  const dir = await mkdtemp(join(tmpdir(), 'kagaz-worker-'));
  const port = await freePort();
  const databaseUrl = `http://127.0.0.1:${port}`;
  const sqld = spawn(process.env.KAGAZ_SQLD || 'sqld', [
    '--db-path', join(dir, 'db'), '--http-listen-addr', `127.0.0.1:${port}`,
  ], {stdio: 'ignore'});
  const processError = new Promise<never>((_, reject) => sqld.once('error', reject));
  t.after(async () => {
    if (sqld.pid && sqld.exitCode === null) {
      sqld.kill();
      await Promise.race([new Promise((resolve) => sqld.once('exit', resolve)), delay(1000)]);
    }
    await rm(dir, { recursive: true, force: true });
  });
  await Promise.race([processError, (async () => {
    for (let attempt = 0; attempt < 100; attempt++) {
      try {
        if ((await fetch(`${databaseUrl}/health`)).ok) return;
      } catch { /* Allow the local database process to boot. */ }
      await delay(40);
    }
    throw new Error('Local sqld did not become ready.');
  })()]);
  const environment = {...process.env, TURSO_URL: databaseUrl};
  execFileSync(process.execPath, ['scripts/operator.mjs', 'migrate'], {env: environment});
  execFileSync(process.execPath, ['scripts/operator.mjs', 'migrate'], {env: environment});
  const db = createClient({url: databaseUrl});
  const bindings = {
    TURSO_URL: databaseUrl, RP_ID: rpId, ALLOWED_ORIGINS: JSON.stringify([origin, androidOrigin]),
    ACCOUNT_QUOTA_BYTES: '400', DEPLOYMENT_QUOTA_BYTES: '800',
  };
  const mf = new Miniflare(convertV4MiniflareOptions({
    modules: true, scriptPath: '.wrangler/build/index.js',
    compatibilityDate: '2026-12-01', compatibilityFlags: ['nodejs_compat'], bindings, r2Buckets: {ATTACHMENTS: 'kagaz-test'},
  }));
  t.after(async () => { db.close(); await mf.dispose(); });

  function request(path: string, method: string, token?: string, payload?: object | Buffer) {
    const headers = new Headers();
    if (token) headers.set('Authorization', token.startsWith('Import ') ? token : `Bearer ${token}`);
    if (Buffer.isBuffer(payload)) {
      headers.set('Content-Type', 'application/octet-stream');
      headers.set('Content-Length', String(payload.length));
    } else if (payload) headers.set('Content-Type', 'application/json');
    return new Request(origin + path, {
      method, headers,
      body: Buffer.isBuffer(payload) ? payload : payload ? JSON.stringify(payload) : undefined,
    });
  }
  function dispatch(path: string, method: string, token?: string, payload?: object | Buffer) {
    const req = request(path, method, token, payload);
    return mf.dispatchFetch(req.url, {
      method, headers: Object.fromEntries(req.headers),
      body: Buffer.isBuffer(payload) ? payload : payload ? JSON.stringify(payload) : undefined,
    });
  }
  async function call(path: string, method = 'GET', token?: string, payload?: object | Buffer, status = 200) {
    const response = await dispatch(path, method, token, payload);
    const value = await response.json();
    assert.equal(response.status, status, `${method} ${path} ${JSON.stringify(value)}`);
    assert.equal(response.headers.get('Cache-Control'), 'no-store');
    return value;
  }
  const invite = () => execFileSync(process.execPath, ['scripts/operator.mjs', 'invite', '15'], {env: environment, encoding: 'utf8'}).trim();
  const signup = async (inviteCode: string, passkey: VirtualPasskey) => {
    const begin = await call('/v1/auth/register/start', 'POST', undefined, {invite: inviteCode});
    const result = await call('/v1/auth/register/finish', 'POST', undefined, {
      requestId: begin.requestId, credential: passkey.registration(begin.options),
    }, 201);
    return {...result, passkey};
  };
  const proof = async (owner, scope: string) => {
    const begin = await call('/v1/auth/reauth/start', 'POST', owner.token, {scope});
    const result = await call('/v1/auth/reauth/finish', 'POST', owner.token, {
      scope, requestId: begin.requestId, credential: owner.passkey.assertion(begin.options),
    });
    return result.proof;
  };

  const aliceInvite = invite();
  await call('/v1/auth/register/start', 'POST', undefined, {invite: aliceInvite}); // Cancelled by user.
  const alice = await signup(aliceInvite, new VirtualPasskey());
  const page = await dispatch('/invite', 'GET');
  assert.equal(page.status, 200);
  assert.equal(page.headers.get('Referrer-Policy'), 'no-referrer');
  assert.match(await page.text(), /Open Kagaz to sign up/);
  await call('/v1/auth/invites', 'POST', undefined, {}, 401);
  const inviteProof = await proof(alice, 'invite');
  const shared = await call('/v1/auth/invites', 'POST', alice.token, {proof: inviteProof}, 201);
  assert.match(shared.code, /^[A-Za-z0-9_-]{43}$/);
  const storedInvite = await db.execute({
    sql: 'SELECT expires_at FROM invites WHERE hash=?',
    args: [digest(shared.code).toString('base64url')],
  });
  assert.equal(storedInvite.rows[0].expires_at, shared.expiresAt);
  await call('/v1/auth/invites', 'POST', alice.token, {proof: inviteProof}, 403);
  const bob = await signup(shared.code, new VirtualPasskey());
  await call('/v1/auth/register/start', 'POST', undefined, {invite: shared.code}, 403);
  assert.notEqual(alice.account, bob.account);
  await call('/v1/auth/register/start', 'POST', undefined, {invite: aliceInvite}, 403);
  const expired = invite();
  await db.execute({sql: 'UPDATE invites SET expires_at=0 WHERE hash=?', args: [digest(expired).toString('base64url')]});
  await call('/v1/auth/register/start', 'POST', undefined, {invite: expired}, 403);

  const options = await call('/v1/auth/signin/start', 'POST', undefined, {});
  const finish = {requestId: options.requestId, credential: alice.passkey.assertion(options.options)};
  const cleanSession = await call('/v1/auth/signin/finish', 'POST', undefined, finish);
  assert.equal(cleanSession.account, alice.account);
  const replay = await call('/v1/auth/signin/finish', 'POST', undefined, finish, 400);
  assert.equal(replay.error.code, 'challenge_invalid');
  for (const args of [{clientOrigin: 'https://incorrect.test'}, {userHandle: bob.account}]) {
    const start = await call('/v1/auth/signin/start', 'POST', undefined, {});
    const bad = await call('/v1/auth/signin/finish', 'POST', undefined, {
      requestId: start.requestId, credential: alice.passkey.assertion(start.options, args),
    }, 400);
    assert.equal(bad.error.code, 'passkey_verification_failed');
  }

  const initial = {password: envelope(1), recovery: opaque(72)};
  await call('/v1/vault/initialize', 'POST', alice.token, initial);
  await call('/v1/vault/initialize', 'POST', alice.token, initial);
  assert.equal((await call('/v1/vault/initialize', 'POST', alice.token, {
    password: envelope(1), recovery: opaque(72),
  }, 409)).error.code, 'already_initialized');
  await call('/v1/vault/initialize', 'POST', bob.token, {password: envelope(1), recovery: opaque(72)});
  assert.notEqual((await call('/v1/vault', 'GET', bob.token)).password.wrapped, initial.password.wrapped);
  await call('/v1/vault', 'GET', undefined, undefined, 401);

  const passwordInvite = invite();
  const password = 'A separate synthetic account password';
  const passwordAccount = await call('/v1/auth/password/register', 'POST', undefined, {
    invite: passwordInvite, username: 'Sample.User', password,
  }, 201);
  assert.notEqual(passwordAccount.account, alice.account);
  assert.equal((await call('/v1/vault', 'GET', passwordAccount.token)).initialized, false);
  const passwordSession = await call('/v1/auth/password/signin', 'POST', undefined, {
    username: 'sample.user', password,
  });
  assert.equal(passwordSession.account, passwordAccount.account);
  for (const credentials of [
    {username: 'sample.user', password: 'another synthetic password'},
    {username: 'unrecognized-user', password},
  ]) {
    const result = await call('/v1/auth/password/signin', 'POST', undefined, credentials, 401);
    assert.equal(result.error.code, 'account_credentials_invalid');
  }
  await call('/v1/auth/password/register', 'POST', undefined, {
    invite: passwordInvite, username: 'new-user', password,
  }, 403);
  const duplicateInvite = invite();
  await call('/v1/auth/password/register', 'POST', undefined, {
    invite: duplicateInvite, username: 'SAMPLE.USER', password,
  }, 409);
  await call('/v1/auth/password/register', 'POST', undefined, {
    invite: duplicateInvite, username: 'other-user', password,
  }, 201);
  const reauth = await call('/v1/auth/reauth/start', 'POST', passwordAccount.token, {scope: 'add-passkey'});
  assert.equal(reauth.method, 'password');
  const passwordProof = await call('/v1/auth/reauth/password', 'POST', passwordAccount.token, {scope: 'add-passkey', password});
  const firstPasskey = new VirtualPasskey();
  const addPasswordAccount = await call('/v1/auth/credentials/add/start', 'POST', passwordAccount.token, passwordProof);
  await call('/v1/auth/credentials/add/finish', 'POST', passwordAccount.token, {
    requestId: addPasswordAccount.requestId, credential: firstPasskey.registration(addPasswordAccount.options),
  }, 201);
  await call('/v1/auth/reauth/password', 'POST', passwordAccount.token, {scope: 'password', password}, 403);
  const nowPasskey = await call('/v1/auth/reauth/start', 'POST', passwordAccount.token, {scope: 'password'});
  assert.ok(nowPasskey.options);
  const verifier = (await db.execute({sql: 'SELECT verifier FROM account_passwords WHERE username=?', args: ['sample.user']})).rows[0];
  assert.equal(String(verifier.verifier).length, 43);
  assert.notEqual(verifier.verifier, password);

  const id = opaque(16);
  const doc = `/v1/documents/${id}`;
  const original = {id, wrappedKey: opaque(72), details: opaque(100)};
  await call('/v1/documents', 'POST', alice.token, original, 201);
  await call('/v1/documents', 'POST', alice.token, original, 201);
  assert.deepEqual((await call('/v1/documents', 'GET', bob.token)).items, []);
  await call(doc, 'GET', bob.token, undefined, 404);
  const changed = {details: opaque(100), expectedRevision: 1};
  await call(doc, 'PATCH', alice.token, changed);
  await call(doc, 'PATCH', alice.token, changed);
  const stale = await call(doc, 'PATCH', alice.token, {details: opaque(100), expectedRevision: 1}, 409);
  assert.equal(stale.error.code, 'revision_conflict');

  const attachments = `${doc}/attachments`;
  const selection = () => ({id: opaque(16), idempotency: opaque(16), bytes: 100, metadata: opaque(100), wrappedKey: opaque(72)});
  const files = Array.from({length: 4}, selection);
  for (const file of files) {
    const path = `${attachments}/${file.id}`;
    await call(attachments, 'POST', alice.token, file, 201);
    await call(attachments, 'POST', alice.token, file, 201);
    await call(attachments, 'POST', bob.token, file, 404);
    const before = await call(path, 'GET', alice.token);
    assert.equal(before.uploaded, false);
    await call(`${path}/commit`, 'POST', alice.token, {}, 409);
    await call(`${path}/upload`, 'PUT', alice.token, Buffer.alloc(80), 400);
    const ciphertext = randomBytes(100);
    await call(`${path}/upload`, 'PUT', alice.token, ciphertext);
    await call(`${path}/upload`, 'PUT', alice.token, randomBytes(100));
    assert.equal((await call(path, 'GET', alice.token)).uploaded, true);
    await call(`${path}/commit`, 'POST', alice.token, {});
    await call(`${path}/commit`, 'POST', alice.token, {});
    await call(`${path}/upload`, 'PUT', alice.token, randomBytes(100), 409);
    const download = await dispatch(`${path}/download`, 'GET', alice.token);
    assert.equal(download.headers.get('Content-Type'), 'application/octet-stream');
    assert.deepEqual(Buffer.from(await download.arrayBuffer()), ciphertext);
    await call(`${path}/download`, 'GET', bob.token, undefined, 404);
    await call(`${path}/download`, 'GET', undefined, undefined, 401);
  }
  assert.equal((await call(attachments, 'GET', alice.token)).items.length, 4);
  await call(attachments, 'POST', alice.token, selection(), 409);

  const firstAttachment = `${attachments}/${files[0].id}`;
  await call(firstAttachment, 'PATCH', alice.token, {expectedRevision: 1, metadata: opaque(110)});
  const bucket = await mf.getR2Bucket('ATTACHMENTS');
  const snapshot = async () => ({
    docs: (await db.execute('SELECT * FROM documents')).rows,
    attachments: (await db.execute('SELECT * FROM attachments')).rows,
    objects: await Promise.all((await bucket.list()).objects.map(async ({key}) => [
      key, digest(Buffer.from(await (await bucket.get(key))!.arrayBuffer())).toString('hex'),
    ])),
  });
  const oldSnapshot = await snapshot();
  const changeProof = await proof(alice, 'password');
  const concurrentProof = await proof(alice, 'password');
  const next = envelope(2);
  const failOnR2 = new Proxy({}, {get() { assert.fail('Password change accessed R2'); }});
  const update = await handle(request('/v1/vault/password', 'PUT', alice.token, {
    expectedRevision: 1, password: next, proof: changeProof,
  }), {...bindings, ATTACHMENTS: failOnR2} as never, db);
  assert.equal(update.status, 200);
  assert.equal((await call('/v1/vault', 'GET', cleanSession.token)).password.wrapped, next.wrapped);
  await call('/v1/vault/password', 'PUT', alice.token, {
    expectedRevision: 1, password: envelope(2), proof: concurrentProof,
  }, 409);
  assert.deepEqual(await snapshot(), oldSnapshot);
  assert.equal((await call('/v1/vault', 'GET', alice.token)).recovery, initial.recovery);

  const recovery = opaque(72);
  const rotation = {expectedRecovery: initial.recovery, recovery};
  const rotationProof = await proof(alice, 'recovery');
  await call('/v1/vault/recovery', 'PUT', bob.token, {...rotation, proof: rotationProof}, 403);
  const recovered = await call('/v1/vault/recovery', 'PUT', alice.token, {...rotation, proof: rotationProof});
  assert.deepEqual(recovered, {password: next, recovery, revision: 2});
  await call('/v1/vault/recovery', 'PUT', alice.token, {
    ...rotation, recovery: opaque(72), proof: await proof(alice, 'recovery'),
  }, 409);
  assert.equal((await call('/v1/vault', 'GET', cleanSession.token)).recovery, recovery);
  assert.deepEqual(await snapshot(), oldSnapshot);

  const last = await proof(bob, 'remove-passkey');
  const no = await call('/v1/auth/credentials/remove', 'POST', bob.token, {proof: last, id: bob.passkey.id.toString('base64url')}, 409);
  assert.equal(no.error.code, 'last_passkey');
  const backup = new VirtualPasskey();
  const add = await call('/v1/auth/credentials/add/start', 'POST', bob.token, {proof: await proof(bob, 'add-passkey')});
  await call('/v1/auth/credentials/add/finish', 'POST', bob.token, {requestId: add.requestId, credential: backup.registration(add.options)}, 201);
  assert.equal((await call('/v1/auth/credentials', 'GET', bob.token)).items.length, 2);
  await call('/v1/auth/credentials/remove', 'POST', bob.token, {proof: await proof(bob, 'remove-passkey'), id: backup.id.toString('base64url')});

  const row = (await db.execute({sql: 'SELECT object_key FROM attachments WHERE id=?', args: [files[0].id]})).rows[0];
  await call(firstAttachment, 'DELETE', alice.token);
  await call(firstAttachment, 'DELETE', alice.token);
  await call(`${firstAttachment}/commit`, 'POST', alice.token, {}, 404);
  const syntheticNow = Math.floor(Date.now() / 1000) + 7200;
  const objectKey = String(row.object_key);
  await reconcile(db, bucket as never, syntheticNow);
  assert.equal(await bucket.head(objectKey), null);
  assert.equal((await bucket.list()).objects.length, 3);
  await bucket.put(objectKey, randomBytes(100)); // Delayed write after the DELETE job ran.
  await reconcile(db, bucket as never, syntheticNow);
  assert.equal(await bucket.head(objectKey), null);
  assert.equal((await bucket.list()).objects.length, 3);

  const abandoned = selection();
  await call(attachments, 'POST', alice.token, abandoned, 201);
  const pendingPath = `${attachments}/${abandoned.id}`;
  await call(`${pendingPath}/upload`, 'PUT', alice.token, randomBytes(100));
  await reconcile(db, bucket as never, syntheticNow);
  await reconcile(db, bucket as never, syntheticNow + 601);
  await call(`${pendingPath}/commit`, 'POST', alice.token, {}, 404);
  assert.equal((await bucket.list()).objects.length, 3);

  await call(doc, 'DELETE', alice.token, {expectedRevision: 2});
  await call(doc, 'GET', alice.token, undefined, 404);
  await call('/v1/auth/signout', 'POST', cleanSession.token, {});
  await call('/v1/vault', 'GET', cleanSession.token, undefined, 401);
  await t.test('attachment transfers check revisions and promote staged ciphertext atomically', async () => {
    const sourceId = opaque(16);
    const source = `/v1/documents/${sourceId}/attachments`;
    await call('/v1/documents', 'POST', alice.token,
      {id: sourceId, wrappedKey: opaque(72), details: opaque(100)}, 201);
    const upload = async (commit: boolean) => {
      const file = selection();
      const bytes = randomBytes(file.bytes);
      const route = `${source}/${file.id}`;
      await call(source, 'POST', alice.token, file, 201);
      await call(`${route}/upload`, 'PUT', alice.token, bytes);
      if (commit) await call(`${route}/commit`, 'POST', alice.token, {});
      return {file, route, bytes};
    };
    const original = await upload(true);
    const copied = await upload(false);
    const copy = {
      idempotency: copied.file.idempotency,
      sourceId: original.file.id,
      sourceRevision: 1,
      sourceDocumentRevision: 1,
      documentId: sourceId,
      expectedRevision: 1,
      details: opaque(100),
    };
    await call(`${copied.route}/transfer`, 'POST', alice.token, copy);
    assert.equal((await call(source, 'GET', alice.token)).items.length, 2);

    const staged = await upload(false);
    const destinationId = opaque(16);
    const destination = `/v1/documents/${destinationId}`;
    const move = {
      ...copy,
      idempotency: staged.file.idempotency,
      sourceDocumentRevision: 2,
      documentId: destinationId,
      expectedRevision: 0,
      details: opaque(100),
      wrappedKey: opaque(72),
      sourceDetails: opaque(100),
    };
    await call(`${staged.route}/transfer`, 'POST', alice.token,
      {...move, sourceRevision: 2}, 409);
    await call(destination, 'GET', alice.token, undefined, 404);
    assert.equal((await call(source, 'GET', alice.token)).items.length, 2);
    await call(`${staged.route}/transfer`, 'POST', alice.token, move);
    await call(`${staged.route}/transfer`, 'POST', alice.token, move);
    await call(`${staged.route}/transfer`, 'POST', alice.token,
      {...move, details: opaque(100)}, 409);
    await call(`${original.route}/download`, 'GET', alice.token, undefined, 404);
    const downloadPath = `${destination}/attachments/${staged.file.id}/download`;
    const download = await dispatch(downloadPath, 'GET', alice.token);
    assert.deepEqual(Buffer.from(await download.arrayBuffer()), staged.bytes);
    await call(downloadPath, 'GET', bob.token, undefined, 404);
    assert.equal((await call(source, 'GET', alice.token)).items.length, 1);
    await call(`/v1/documents/${sourceId}`, 'DELETE', alice.token, {expectedRevision: 3});
    await call(destination, 'DELETE', alice.token, {expectedRevision: 1});
  });
  await t.test('scoped imports finalize once and organize atomically without rewriting R2', async () => {
    const inbox = '/v1/imports';
    const uploads = `${inbox}/uploads`;
    const key = {id: opaque(16), envelope: opaque(104), previous: null};
    await call(`${inbox}/keys`, 'POST', alice.token, key, 201);
    assert.deepEqual((await call(`${inbox}/keys`, 'GET', alice.token)).key,
      {id: key.id, envelope: key.envelope, version: 1});
    assert.equal((await call(`${inbox}/keys/${key.id}`, 'GET', bob.token)).key, null);
    const device = opaque(16);
    const enroll = async (id = device, keyId = key.id, session = alice.token) =>
      'Import ' + (await call(`${inbox}/devices`, 'POST', session, {id, keyId}, 201)).token;
    const background = await enroll();
    const otherDevice = await enroll(opaque(16));
    const selection = () => ({id: opaque(16), keyId: key.id, bytes: 60, metadata: opaque(120), sealedKey: opaque(112)});
    const item = selection();
    const other = selection();
    const file = Buffer.alloc(60, 8);
    const route = (input) => `${uploads}/${input.id}`;
    const prepare = async (input, authorization = background) => {
      await call(uploads, 'POST', authorization, input, 201);
      await call(`${route(input)}/upload`, 'PUT', authorization, file);
      await call(`${route(input)}/commit`, 'POST', authorization, {});
    };
    for (const path of ['/v1/vault', '/v1/documents', inbox, `${inbox}/devices`, `${inbox}/keys`]) {
      await call(path, 'GET', background, undefined, 401);
    }
    await call(uploads, 'POST', alice.token, item, 404);
    await call(uploads, 'POST', background, item, 201);
    await call(uploads, 'POST', background, item, 201);
    await call(uploads, 'POST', background, {...item, metadata: opaque(120)}, 409);
    await call(route(item), 'GET', otherDevice, undefined, 404);
    assert.equal((await call(inbox, 'GET', alice.token)).count, 0);
    await call(`${route(item)}/commit`, 'POST', background, {}, 409);
    await call(`${route(item)}/upload`, 'PUT', background, Buffer.alloc(59), 400);
    await call(`${route(item)}/upload`, 'PUT', background, file);
    await call(`${route(item)}/upload`, 'PUT', background, Buffer.alloc(60));
    assert.equal((await call(route(item), 'GET', background)).uploaded, true);
    await call(`${route(item)}/commit`, 'POST', background, {});
    await call(`${route(item)}/commit`, 'POST', background, {});
    await prepare(other);
    assert.equal((await call(inbox, 'GET', bob.token)).count, 0);
    const first = await call(`${inbox}?limit=1`, 'GET', alice.token);
    assert.equal(first.count, 2);
    assert.equal((await call(`${inbox}?limit=1&after=${first.next}`, 'GET', alice.token)).items.length, 1);
    await call(`${inbox}/${item.id}/download`, 'GET', bob.token, undefined, 404);
    await call(`${inbox}/${item.id}`, 'PATCH', alice.token, {expectedRevision: 1, metadata: opaque(120)});
    const attachment = (input, revision = 1) => ({id: input.id, revision, metadata: opaque(120), wrappedKey: opaque(72)});
    const target = {id: opaque(16), documentId: opaque(16), expectedRevision: 0, wrappedKey: opaque(72),
      details: opaque(120), items: [attachment(item, 2), attachment(other)]};
    const bad = {...target, items: [attachment(item, 2), attachment(selection())]};
    await call(`${inbox}/organize`, 'POST', alice.token, bad, 409);
    await call(`/v1/documents/${target.documentId}`, 'GET', alice.token, undefined, 404);
    assert.equal((await call(inbox, 'GET', alice.token)).count, 2);
    await call(`${inbox}/organize`, 'POST', bob.token, target, 409);
    const sourceObject = String((await db.execute({
      sql: 'SELECT object_key FROM imports WHERE id=?', args: [item.id],
    })).rows[0].object_key);
    await bucket.delete(sourceObject);
    assert.equal((await call(`${inbox}/organize`, 'POST', alice.token, target, 409)).error.code, 'object_missing');
    assert.equal((await call(inbox, 'GET', alice.token)).count, 2);
    await bucket.put(sourceObject, file);
    await call(`${inbox}/organize`, 'POST', alice.token, target);
    await call(`${inbox}/organize`, 'POST', alice.token, target);
    await call(`${inbox}/organize`, 'POST', alice.token, {...target, details: opaque(120)}, 409);
    assert.equal((await call(inbox, 'GET', alice.token)).count, 0);
    assert.equal((await call(route(item), 'GET', background)).state, 'committed');
    const destination = `/v1/documents/${target.documentId}/attachments`;
    assert.equal((await call(destination, 'GET', alice.token)).items[0].importKeyId, key.id);
    await reconcile(db, bucket as never, syntheticNow + 700);
    const retained = await dispatch(`${destination}/${item.id}/download`, 'GET', alice.token);
    assert.deepEqual(Buffer.from(await retained.arrayBuffer()), file);

    const later = selection();
    await prepare(later);
    const append = {...target, id: opaque(16), expectedRevision: 1, items: [attachment(later)]};
    await call(`${inbox}/organize`, 'POST', alice.token, {...append, expectedRevision: 2}, 409);
    const competing = await Promise.all([
      dispatch(`${inbox}/organize`, 'POST', alice.token, append),
      dispatch(`${inbox}/organize`, 'POST', alice.token, {...append, id: opaque(16)}),
    ]);
    assert.deepEqual(competing.map(response => response.status).sort(), [200, 409]);
    assert.equal((await call(destination, 'GET', alice.token)).items.length, 3);
    const deleted = selection();
    await prepare(deleted);
    const deletedObject = (await db.execute({sql: 'SELECT object_key FROM imports WHERE id=?', args: [deleted.id]})).rows[0].object_key;
    await call(`${inbox}/${deleted.id}`, 'DELETE', alice.token, {expectedRevision: 1});
    await call(`${inbox}/${deleted.id}`, 'DELETE', alice.token, {expectedRevision: 1});
    await reconcile(db, bucket as never, syntheticNow + 800);
    assert.equal(await bucket.head(String(deletedObject)), null);
    assert.equal((await call(route(deleted), 'GET', background)).state, 'committed');
    await call(`${inbox}/devices/${device}`, 'DELETE', bob.token, undefined, 404);
    await call(`${inbox}/devices/${device}`, 'DELETE', alice.token);
    await call(route(item), 'GET', background, undefined, 401);

    const replacement = await enroll();
    const interrupted = selection();
    await call(uploads, 'POST', replacement, interrupted, 201);
    await call(`${route(interrupted)}/upload`, 'PUT', replacement, file);
    const rotation = {id: opaque(16), envelope: opaque(104), previous: key.id};
    await call(`${inbox}/keys`, 'POST', alice.token, rotation, 201);
    await call(route(interrupted), 'GET', replacement, undefined, 401);
    const fresh = await enroll(device, rotation.id);
    await prepare({...interrupted, keyId: rotation.id}, fresh);
    assert.equal((await call(`${inbox}/keys/${key.id}`, 'GET', alice.token)).key.id, key.id);
    await db.execute({sql: 'UPDATE import_devices SET expires_at=0 WHERE id=?', args: [device]});
    await call(route(interrupted), 'GET', fresh, undefined, 401);
    const signedOut = await enroll(device, rotation.id);
    await call('/v1/auth/signout', 'POST', alice.token, {});
    await call(route(interrupted), 'GET', signedOut, undefined, 401);
  });

});
