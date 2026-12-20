import { randomUUID, createHash } from 'node:crypto';
import { DatabaseSync } from 'node:sqlite';

export function openLedger(path) {
  const db = new DatabaseSync(path);
  db.exec(`CREATE TABLE IF NOT EXISTS appointments (
    id TEXT PRIMARY KEY, owner TEXT NOT NULL, quote TEXT NOT NULL, receipt TEXT
  );
  CREATE UNIQUE INDEX IF NOT EXISTS one_pending_appointment
  ON appointments(owner) WHERE receipt IS NULL;`);
  // Existing ledgers predate explicit provider routing. NULL belongs to
  // the original single-provider configuration.
  if (!db.prepare('PRAGMA table_info(appointments)').all().some(column => column.name === 'provider')) {
    db.exec('ALTER TABLE appointments ADD COLUMN provider TEXT');
  }
  db.exec('CREATE TABLE IF NOT EXISTS appointment_meta (name TEXT PRIMARY KEY, value TEXT NOT NULL)');
  db.prepare('INSERT OR IGNORE INTO appointment_meta VALUES (?, ?)').run('recovery-id', randomUUID());
  const recoveryId = db.prepare('SELECT value FROM appointment_meta WHERE name = ?').get('recovery-id').value;
  return {
    recoveryScope(owner) {
      return createHash('sha256').update(JSON.stringify([recoveryId, owner])).digest('hex');
    },
    begin(op) {
      return db.prepare(
        'INSERT OR IGNORE INTO appointments (id, owner, quote, receipt, provider) VALUES (?, ?, ?, NULL, ?)'
      ).run(op.id, op.owner, JSON.stringify(op.quote), op.provider ?? null).changes === 1;
    },
    confirm(id, receipt) {
      db.prepare('UPDATE appointments SET receipt = ? WHERE id = ? AND receipt IS NULL')
        .run(JSON.stringify(receipt), id);
    },
    latest(owner) {
      const row = db.prepare('SELECT * FROM appointments WHERE owner = ? ORDER BY rowid DESC LIMIT 1')
        .get(owner);
      return row && {...row, quote: JSON.parse(row.quote), receipt: JSON.parse(row.receipt)};
    },
    get(owner, id) {
      const row = db.prepare('SELECT * FROM appointments WHERE owner = ? AND id = ?').get(owner, id);
      return row && {...row, quote: JSON.parse(row.quote), receipt: JSON.parse(row.receipt)};
    },
    close() { db.close(); }
  };
}
