CREATE TABLE accounts (
  id TEXT PRIMARY KEY,
  created_at INTEGER NOT NULL
);
CREATE TABLE invites (
  hash TEXT PRIMARY KEY,
  expires_at INTEGER NOT NULL,
  used_by TEXT REFERENCES accounts(id)
);
CREATE TABLE credentials (
  id TEXT PRIMARY KEY,
  account_id TEXT NOT NULL REFERENCES accounts(id),
  public_key BLOB NOT NULL,
  counter INTEGER NOT NULL,
  created_at INTEGER NOT NULL
);
CREATE INDEX credentials_account ON credentials(account_id, created_at);
CREATE TABLE sessions (
  hash TEXT PRIMARY KEY,
  account_id TEXT NOT NULL REFERENCES accounts(id),
  expires_at INTEGER NOT NULL
);
CREATE INDEX sessions_expiry ON sessions(expires_at);
CREATE TABLE challenges (
  id TEXT PRIMARY KEY,
  operation TEXT NOT NULL,
  challenge TEXT NOT NULL,
  account_id TEXT,
  invite_hash TEXT,
  session_hash TEXT,
  expires_at INTEGER NOT NULL
);
CREATE INDEX challenges_expiry ON challenges(expires_at);
CREATE TABLE proofs (
  hash TEXT PRIMARY KEY,
  session_hash TEXT NOT NULL REFERENCES sessions(hash) ON DELETE CASCADE,
  scope TEXT NOT NULL,
  expires_at INTEGER NOT NULL
);
CREATE TABLE rate_limits (
  key TEXT NOT NULL,
  window INTEGER NOT NULL,
  count INTEGER NOT NULL,
  PRIMARY KEY(key, window)
);
CREATE TABLE envelopes (
  account_id TEXT PRIMARY KEY REFERENCES accounts(id),
  password TEXT NOT NULL,
  recovery TEXT NOT NULL,
  revision INTEGER NOT NULL CHECK(revision > 0)
);
CREATE TABLE documents (
  account_id TEXT NOT NULL REFERENCES envelopes(account_id),
  id TEXT NOT NULL,
  wrapped_key TEXT NOT NULL,
  details TEXT NOT NULL,
  revision INTEGER NOT NULL CHECK(revision > 0),
  deleted INTEGER NOT NULL DEFAULT 0 CHECK(deleted IN (0, 1)),
  PRIMARY KEY(account_id, id)
);
CREATE TABLE attachments (
  account_id TEXT NOT NULL,
  document_id TEXT NOT NULL,
  id TEXT NOT NULL,
  idempotency TEXT NOT NULL,
  object_key TEXT NOT NULL UNIQUE,
  bytes INTEGER NOT NULL CHECK(bytes > 0),
  expires_at INTEGER NOT NULL,
  state TEXT NOT NULL CHECK(state IN ('reserved', 'committed', 'deleted')),
  revision INTEGER NOT NULL DEFAULT 1 CHECK(revision > 0),
  metadata TEXT NOT NULL,
  wrapped_key TEXT NOT NULL,
  PRIMARY KEY(account_id, document_id, id),
  UNIQUE(account_id, document_id, idempotency),
  FOREIGN KEY(account_id, document_id) REFERENCES documents(account_id, id)
);
CREATE INDEX attachments_expiry ON attachments(state, expires_at);
CREATE TABLE storage_jobs (
  object_key TEXT PRIMARY KEY REFERENCES attachments(object_key),
  run_after INTEGER NOT NULL
);
CREATE INDEX storage_jobs_due ON storage_jobs(run_after);
CREATE TABLE maintenance_state (
  name TEXT PRIMARY KEY,
  value TEXT NOT NULL
);
