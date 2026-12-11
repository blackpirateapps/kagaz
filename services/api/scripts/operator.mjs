import { createClient } from '@libsql/client';
import { createHash, randomBytes } from 'node:crypto';
import { readdir, readFile } from 'node:fs/promises';

const url = process.env.TURSO_URL;
if (!url) throw new Error('Set TURSO_URL to the operator database endpoint.');
const db = createClient({url, authToken: process.env.TURSO_TOKEN || undefined});
try {
  if (process.argv[2] === 'migrate') {
    const directory = new URL('../migrations/', import.meta.url);
    await db.execute(`CREATE TABLE IF NOT EXISTS schema_migrations (
      name TEXT PRIMARY KEY, sha256 TEXT NOT NULL, applied_at INTEGER NOT NULL)`);
    for (const name of (await readdir(directory)).filter((file) => /^\d+_.+\.sql$/.test(file)).sort()) {
      const sql = await readFile(new URL(name, directory), 'utf8');
      const checksum = createHash('sha256').update(sql).digest('hex');
      const tx = await db.transaction('write');
      try {
        const existing = (await tx.execute({
          sql: 'SELECT sha256 FROM schema_migrations WHERE name=?', args: [name],
        })).rows[0];
        if (existing && existing.sha256 !== checksum) throw new Error(`Applied migration changed: ${name}`);
        if (!existing) {
          await tx.executeMultiple(sql);
          await tx.execute({
            sql: 'INSERT INTO schema_migrations VALUES (?,?,?)',
            args: [name, checksum, Math.floor(Date.now() / 1000)],
          });
          console.log(`Applied ${name}`);
        }
        await tx.commit();
      } finally {
        tx.close();
      }
    }
  } else if (process.argv[2] === 'invite') {
    const minutes = Number(process.argv[3] ?? 30);
    if (!Number.isInteger(minutes) || minutes < 1 || minutes > 1440) {
      throw new Error('Choose an invite lifetime between 1 and 1440 minutes.');
    }
    const token = randomBytes(32).toString('base64url');
    const hash = createHash('sha256').update(token).digest('base64url');
    await db.execute({
      sql: 'INSERT INTO invites(hash, expires_at) VALUES (?,?)',
      args: [hash, Math.floor(Date.now() / 1000) + minutes * 60],
    });
    process.stdout.write(`${token}\n`);
  } else {
    throw new Error('Choose migrate or invite.');
  }
} finally {
  db.close();
}
