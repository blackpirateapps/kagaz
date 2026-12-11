CREATE TABLE import_keys (
  account_id TEXT NOT NULL REFERENCES envelopes(account_id),
  id TEXT NOT NULL,
  envelope TEXT NOT NULL,
  version INTEGER NOT NULL CHECK(version = 1),
  active INTEGER NOT NULL CHECK(active IN (0, 1)),
  PRIMARY KEY(account_id, id)
);
CREATE UNIQUE INDEX import_active_key ON import_keys(account_id) WHERE active=1;

CREATE TABLE import_devices (
  account_id TEXT NOT NULL REFERENCES envelopes(account_id),
  id TEXT NOT NULL,
  session_hash TEXT REFERENCES sessions(hash) ON DELETE SET NULL,
  token_hash TEXT UNIQUE,
  expires_at INTEGER NOT NULL,
  key_id TEXT NOT NULL,
  PRIMARY KEY(account_id, id),
  FOREIGN KEY(account_id, key_id) REFERENCES import_keys(account_id, id)
);
CREATE INDEX import_devices_session ON import_devices(session_hash);

CREATE TABLE imports (
  account_id TEXT NOT NULL,
  id TEXT NOT NULL,
  device_id TEXT NOT NULL,
  key_id TEXT NOT NULL,
  object_key TEXT UNIQUE,
  bytes INTEGER NOT NULL CHECK(bytes > 0),
  metadata TEXT NOT NULL,
  sealed_key TEXT NOT NULL,
  state TEXT NOT NULL CHECK(state IN ('reserved', 'committed', 'deleted', 'expired', 'organized')),
  revision INTEGER NOT NULL DEFAULT 1,
  expires_at INTEGER NOT NULL,
  finalized_at INTEGER,
  PRIMARY KEY(account_id, id),
  FOREIGN KEY(account_id, device_id) REFERENCES import_devices(account_id, id),
  FOREIGN KEY(account_id, key_id) REFERENCES import_keys(account_id, id)
);
CREATE INDEX imports_inbox ON imports(account_id, state, finalized_at DESC, id DESC);
CREATE INDEX imports_expiry ON imports(state, expires_at);

CREATE TABLE import_storage_jobs (
  object_key TEXT PRIMARY KEY,
  run_after INTEGER NOT NULL
);
CREATE INDEX import_storage_jobs_due ON import_storage_jobs(run_after);

CREATE TABLE import_operations (
  account_id TEXT NOT NULL,
  id TEXT NOT NULL,
  document_id TEXT NOT NULL,
  payload_hash TEXT NOT NULL,
  PRIMARY KEY(account_id, id),
  FOREIGN KEY(account_id, document_id) REFERENCES documents(account_id, id)
);

ALTER TABLE attachments ADD COLUMN import_key_id TEXT;

CREATE VIEW live_objects AS
  SELECT object_key, account_id, bytes FROM attachments WHERE state IN ('reserved','committed')
  UNION ALL
  SELECT object_key, account_id, bytes FROM imports WHERE state IN ('reserved','committed');
