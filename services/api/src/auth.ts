import type { Client, Row } from '@libsql/client/web';
import {
  generateAuthenticationOptions, generateRegistrationOptions,
  verifyAuthenticationResponse, verifyRegistrationResponse,
} from '@simplewebauthn/server';
import type { AuthenticationResponseJSON, RegistrationResponseJSON } from '@simplewebauthn/server';
import {
  all, base64url, body, fail, first, fromBase64, hash, json, missing,
  now, object, opaque, random, statement, string,
} from './common.ts';
import type { Body, Env } from './common.ts';
import {
  createAccountPassword, hasPasskey, username, verifyAccountPassword,
} from './account-password.ts';

export type Session = { account: string; hash: string };
const sessionDuration = 30 * 86400;
const challengeDuration = 300;
const proofDuration = 180;
const scopes = ['password', 'add-passkey', 'remove-passkey', 'invite', 'recovery'];

export async function authenticate(request: Request, db: Client): Promise<Session> {
  const match = request.headers.get('Authorization')?.match(/^Bearer ([A-Za-z0-9_-]{43})$/);
  if (!match) return fail(401, 'session_required');
  const tokenHash = await hash(match[1]);
  const row = await first(db,
    'SELECT account_id FROM sessions WHERE hash=? AND expires_at>?', [tokenHash, now()]);
  if (!row) return fail(401, 'session_required');
  return {account: String(row.account_id), hash: tokenHash};
}

async function throttle(db: Client, key: string, limit: number, seconds = 300) {
  const window = Math.floor(now() / seconds) * seconds;
  const row = await first(db, `INSERT INTO rate_limits(key, window, count) VALUES (?, ?, 1)
    ON CONFLICT(key, window) DO UPDATE SET count=count+1 WHERE count < ? RETURNING count`,
  [key, window, limit]);
  if (!row) fail(429, 'rate_limited');
}

async function challenge(db: Client, operation: string, value: string,
    {account = null, invite = null, session = null}: {
      account?: string | null; invite?: string | null; session?: string | null;
    } = {}) {
  const requestId = random();
  await db.execute(statement(`INSERT INTO challenges(id, operation, challenge, account_id, invite_hash, session_hash, expires_at)
      VALUES (?, ?, ?, ?, ?, ?, ?)`,
  [requestId, operation, value, account, invite, session, now() + challengeDuration]));
  return requestId;
}

async function takeChallenge(db: Client, data: Body, operation: string, session?: Session) {
  const row = await first(db, `DELETE FROM challenges
    WHERE id=? AND operation=? AND expires_at>? AND session_hash IS ? RETURNING *`,
  [opaque(data.requestId, 43, 43), operation, now(), session?.hash ?? null]);
  if (!row || (session && row.account_id !== session.account)) {
    return fail(400, 'challenge_invalid');
  }
  return row;
}

function allowedOrigins(env: Env): string[] {
  const origins: unknown = JSON.parse(env.ALLOWED_ORIGINS);
  if (!env.RP_ID || !Array.isArray(origins) || !origins.length ||
      origins.some((origin) => typeof origin !== 'string' ||
        (origin !== `https://${env.RP_ID}` && !/^android:apk-key-hash:[A-Za-z0-9_-]{43}$/.test(origin)))) {
    return fail(503, 'passkey_configuration');
  }
  return origins;
}

async function registerOptions(db: Client, env: Env, account: string) {
  allowedOrigins(env);
  const credentials = await all(db, 'SELECT id FROM credentials WHERE account_id=? LIMIT 21', [account]);
  if (credentials.length >= 20) return fail(409, 'passkey_limit');
  return generateRegistrationOptions({
    rpID: env.RP_ID, rpName: 'Kagaz', userID: fromBase64(account),
    userName: `Kagaz ${account.slice(0, 8)}`, userDisplayName: 'Kagaz Vault',
    timeout: 120_000, attestationType: 'none',
    authenticatorSelection: {residentKey: 'required', requireResidentKey: true, userVerification: 'required'},
    excludeCredentials: credentials.map((credential) => ({id: String(credential.id)})),
    supportedAlgorithmIDs: [-7, -257],
  });
}

async function verifiedRegistration(env: Env, data: Body, row: Row) {
  const response = object(data.credential) as unknown as RegistrationResponseJSON;
  const origin = allowedOrigins(env);
  try {
    const result = await verifyRegistrationResponse({
      response, expectedChallenge: String(row.challenge), expectedRPID: env.RP_ID,
      expectedOrigin: origin, requireUserVerification: true,
    });
    if (result.verified && result.registrationInfo) return result.registrationInfo.credential;
  } catch {
    return fail(400, 'passkey_verification_failed');
  }
  return fail(400, 'passkey_verification_failed');
}

async function authOptions(db: Client, env: Env, operation: string, session?: Session) {
  allowedOrigins(env);
  const options = await generateAuthenticationOptions({
    rpID: env.RP_ID, timeout: 120_000, userVerification: 'required',
  });
  const requestId = await challenge(db, operation, options.challenge, {
    account: session?.account, session: session?.hash,
  });
  return json({requestId, options});
}

async function verifyAssertion(db: Client, env: Env, data: Body, row: Row, session?: Session) {
  const response = object(data.credential) as unknown as AuthenticationResponseJSON;
  const credentialId = opaque(response.id, 1, 1400);
  const credential = await first(db, 'SELECT * FROM credentials WHERE id=?', [credentialId]);
  if (!credential || (session && session.account !== credential.account_id)) {
    return fail(400, 'passkey_verification_failed');
  }
  const account = String(credential.account_id);
  const assertion = object(response.response);
  if (typeof assertion.userHandle !== 'string' ||
      base64url(fromBase64(assertion.userHandle)) !== account ||
      response.rawId !== credentialId) {
    return fail(400, 'passkey_verification_failed');
  }
  const origin = allowedOrigins(env);
  let updated: number;
  try {
    const result = await verifyAuthenticationResponse({
      response, expectedChallenge: String(row.challenge), expectedRPID: env.RP_ID,
      expectedOrigin: origin, requireUserVerification: true,
      credential: {
        id: credentialId, publicKey: new Uint8Array(credential.public_key as ArrayBuffer),
        counter: Number(credential.counter),
      },
    });
    if (!result.verified) return fail(400, 'passkey_verification_failed');
    updated = result.authenticationInfo.newCounter;
  } catch {
    return fail(400, 'passkey_verification_failed');
  }
  // Servers that see synchronised passkeys can receive a zero signature counter.
  const current = await first(db, `UPDATE credentials SET counter=? WHERE id=? AND counter=?
    RETURNING account_id`, [updated, credentialId, Number(credential.counter)]);
  if (!current) return fail(400, 'passkey_verification_failed');
  return { account, credentialId };
}

export async function consumeProof(db: Client, data: Body, session: Session, scope: string) {
  const proofHash = await hash(opaque(data.proof, 43, 43));
  const valid = await first(db, `DELETE FROM proofs WHERE hash=? AND scope=?
    AND session_hash=? AND expires_at>?
    AND (method='passkey' OR NOT EXISTS (SELECT 1 FROM credentials WHERE account_id=?))
    RETURNING hash`, [proofHash, scope, session.hash, now(), session.account]);
  if (!valid) fail(403, 'fresh_passkey_required');
}

async function issueProof(db: Client, session: Session, scope: string, method: 'passkey' | 'password') {
  const proof = random();
  await db.execute(statement(
    'INSERT INTO proofs(hash,session_hash,scope,expires_at,method) VALUES (?,?,?,?,?)',
    [await hash(proof), session.hash, scope, now() + proofDuration, method],
  ));
  return json({proof});
}

async function registerPasswordAccount(db: Client, data: Body) {
  const invite = await hash(opaque(data.invite, 43, 43));
  const name = username(data.username);
  await throttle(db, `invite:${invite}`, 12);
  const availableInvite = () => first(db,
    'SELECT hash FROM invites WHERE hash=? AND used_by IS NULL AND expires_at>?', [invite, now()]);
  if (!await availableInvite()) return fail(403, 'invite_invalid');
  const {version, salt, verifier} = await createAccountPassword(data.password);
  const account = random(24);
  const token = random();
  const time = now();
  const results = await db.batch([
    statement(`INSERT INTO accounts(id, created_at) SELECT ?, ?
      WHERE EXISTS (SELECT 1 FROM invites WHERE hash=? AND used_by IS NULL AND expires_at>?)
        AND NOT EXISTS (SELECT 1 FROM account_passwords WHERE username=?)`,
    [account, time, invite, time, name]),
    statement(`UPDATE invites SET used_by=? WHERE hash=? AND used_by IS NULL AND expires_at>?
      AND EXISTS (SELECT 1 FROM accounts WHERE id=?)`, [account, invite, time, account]),
    statement(`INSERT INTO account_passwords(account_id,username,version,salt,verifier)
      SELECT used_by,?,?,?,? FROM invites WHERE hash=? AND used_by=?`,
    [name, version, salt, verifier, invite, account]),
    statement(`INSERT INTO sessions(hash, account_id, expires_at)
      SELECT ?,used_by,? FROM invites WHERE hash=? AND used_by=?`,
    [await hash(token), time + sessionDuration, invite, account]),
  ], 'write');
  if (!results[0].rowsAffected) {
    if (!await availableInvite()) return fail(403, 'invite_invalid');
    return fail(409, 'username_unavailable');
  }
  return json({account, token}, 201);
}

async function signInPassword(db: Client, data: Body) {
  const name = username(data.username);
  await throttle(db, `password:${await hash(name)}`, 12);
  const row = await first(db, 'SELECT * FROM account_passwords WHERE username=?', [name]);
  if (!await verifyAccountPassword(data.password, row) || !row) {
    return fail(401, 'account_credentials_invalid');
  }
  const account = String(row.account_id);
  const token = random();
  await db.execute(statement('INSERT INTO sessions(hash,account_id,expires_at) VALUES (?,?,?)',
    [await hash(token), account, now() + sessionDuration]));
  return json({account, token});
}

export async function authRoute(
  request: Request, db: Client, env: Env, route: string, session?: Session,
): Promise<Response> {
  const method = request.method;
  if (route === 'credentials' && method === 'GET' && session) {
    const items = await all(db,
      'SELECT id, created_at AS createdAt FROM credentials WHERE account_id=? ORDER BY created_at, id', [session.account]);
    return json({items});
  }
  if (method !== 'POST') return missing();
  const ip = request.headers.get('CF-Connecting-IP') ?? 'local';
  await throttle(db, `auth:${await hash(ip)}`, 70);
  if (session) await throttle(db, `account:${session.account}`, 50);

  const input = await body(request);
  if (route === 'password/register') return registerPasswordAccount(db, input);
  if (route === 'password/signin') return signInPassword(db, input);
  if (route === 'register/start') {
    const invite = await hash(opaque(input.invite, 43, 43));
    await throttle(db, `invite:${invite}`, 12);
    const valid = await first(db, 'SELECT hash FROM invites WHERE hash=? AND used_by IS NULL AND expires_at>?',
      [invite, now()]);
    if (!valid) return fail(403, 'invite_invalid');
    const account = random(24);
    const options = await registerOptions(db, env, account);
    const requestId = await challenge(db, 'register', options.challenge, { account, invite });
    return json({requestId, options});
  }
  if (route === 'register/finish') {
    const pending = await takeChallenge(db, input, 'register');
    const credential = await verifiedRegistration(env, input, pending);
    const account = String(pending.account_id);
    const invite = String(pending.invite_hash);
    const token = random();
    const time = now();
    const results = await db.batch([
      statement(`INSERT INTO accounts(id, created_at) SELECT ?, ?
        WHERE EXISTS (SELECT 1 FROM invites WHERE hash=? AND used_by IS NULL AND expires_at>?)`,
      [account, time, invite, time]),
      statement(`UPDATE invites SET used_by=? WHERE hash=? AND used_by IS NULL AND expires_at>?
        AND EXISTS (SELECT 1 FROM accounts WHERE id=?)`, [account, invite, time, account]),
      statement(`INSERT INTO credentials(id, account_id, public_key, counter, created_at)
        SELECT ?, used_by, ?, ?, ? FROM invites WHERE hash=? AND used_by=?`,
      [credential.id, credential.publicKey, credential.counter, time, invite, account]),
      statement(`INSERT INTO sessions(hash, account_id, expires_at)
        SELECT ?, used_by, ? FROM invites WHERE hash=? AND used_by=?`,
      [await hash(token), time + sessionDuration, invite, account]),
    ], 'write');
    if (!results[0].rowsAffected) return fail(403, 'invite_invalid');
    return json({account, token}, 201);
  }
  if (route === 'signin/start') return authOptions(db, env, 'signin');
  if (route === 'signin/finish') {
    const pending = await takeChallenge(db, input, 'signin');
    const {account, credentialId} = await verifyAssertion(db, env, input, pending);
    const token = random();
    const result = await db.execute(statement(`INSERT INTO sessions(hash, account_id, expires_at)
      SELECT ?, account_id, ? FROM credentials WHERE id=? AND account_id=?`, [
      await hash(token), now() + sessionDuration, credentialId, account,
    ]));
    if (!result.rowsAffected) return fail(400, 'passkey_verification_failed');
    return json({account, token});
  }

  if (!session) return missing();
  if (route === 'signout') {
    await db.batch([
      statement('DELETE FROM proofs WHERE session_hash=?', [session.hash]),
      statement('DELETE FROM challenges WHERE session_hash=?', [session.hash]),
      statement('DELETE FROM sessions WHERE hash=?', [session.hash]),
    ], 'write');
    return json({signedOut: true});
  }
  if (route === 'reauth/start' || route === 'reauth/finish' || route === 'reauth/password') {
    const scope = string(input.scope, 1, 32);
    if (!scopes.includes(scope)) return fail(400, 'invalid_body');
    const operation = `reauth:${scope}`;
    if (route === 'reauth/password') {
      if (await hasPasskey(db, session.account)) return fail(403, 'fresh_passkey_required');
      await throttle(db, `password-reauth:${session.account}`, 12);
      const row = await first(db, 'SELECT * FROM account_passwords WHERE account_id=?', [session.account]);
      if (!await verifyAccountPassword(input.password, row)) return fail(401, 'account_credentials_invalid');
      return issueProof(db, session, scope, 'password');
    }
    if (route === 'reauth/start') {
      if (!await hasPasskey(db, session.account) &&
          await first(db, 'SELECT account_id FROM account_passwords WHERE account_id=?', [session.account])) {
        return json({method: 'password'});
      }
      return authOptions(db, env, operation, session);
    }
    const pending = await takeChallenge(db, input, operation, session);
    await verifyAssertion(db, env, input, pending, session);
    return issueProof(db, session, scope, 'passkey');
  }
  if (route === 'invites') {
    await consumeProof(db, input, session, 'invite');
    await throttle(db, `issue-invite:${session.account}`, 5, 86400);
    const code = random();
    const expiresAt = now() + 86400;
    await db.execute(statement('INSERT INTO invites(hash,expires_at) VALUES (?,?)',
      [await hash(code), expiresAt]));
    return json({code, expiresAt}, 201);
  }
  if (route === 'credentials/add/start') {
    await consumeProof(db, input, session, 'add-passkey');
    const options = await registerOptions(db, env, session.account);
    const requestId = await challenge(db, 'add-passkey', options.challenge,
      {account: session.account, session: session.hash});
    return json({requestId, options});
  }
  if (route === 'credentials/add/finish') {
    const pending = await takeChallenge(db, input, 'add-passkey', session);
    const credential = await verifiedRegistration(env, input, pending);
    const result = await db.execute(statement(`INSERT INTO credentials(id,account_id,public_key,counter,created_at)
      SELECT ?,?,?,?,? WHERE (SELECT COUNT(*) FROM credentials WHERE account_id=?) < 20
      ON CONFLICT(id) DO NOTHING`, [
      credential.id, session.account, credential.publicKey, credential.counter, now(), session.account,
    ]));
    if (!result.rowsAffected) return fail(409, 'passkey_limit_or_duplicate');
    return json({id: credential.id}, 201);
  }
  if (route === 'credentials/remove') {
    await consumeProof(db, input, session, 'remove-passkey');
    const id = opaque(input.id, 1, 1400);
    const row = await first(db, `DELETE FROM credentials WHERE id=? AND account_id=?
      AND (SELECT COUNT(*) FROM credentials WHERE account_id=?) > 1 RETURNING id`,
    [id, session.account, session.account]);
    if (!row) {
      if (!await first(db, 'SELECT id FROM credentials WHERE id=? AND account_id=?', [id, session.account])) return missing();
      return fail(409, 'last_passkey');
    }
    return json({removed: true});
  }
  return missing();
}
