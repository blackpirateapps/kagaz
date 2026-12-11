CREATE TABLE account_passwords (
  account_id TEXT PRIMARY KEY REFERENCES accounts(id),
  username TEXT NOT NULL UNIQUE,
  version INTEGER NOT NULL CHECK(version = 1),
  salt TEXT NOT NULL,
  verifier TEXT NOT NULL
);

ALTER TABLE proofs ADD COLUMN method TEXT NOT NULL DEFAULT 'passkey'
  CHECK(method IN ('passkey', 'password'));
