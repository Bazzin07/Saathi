import { DatabaseSync } from 'node:sqlite';

export function openLedger(path) {
  const db = new DatabaseSync(path);
  db.exec(`CREATE TABLE IF NOT EXISTS appointments (
    id TEXT PRIMARY KEY, owner TEXT NOT NULL, quote TEXT NOT NULL, receipt TEXT
  );
  CREATE UNIQUE INDEX IF NOT EXISTS one_pending_appointment
  ON appointments(owner) WHERE receipt IS NULL;`);
  return {
    begin(op) {
      return db.prepare('INSERT OR IGNORE INTO appointments VALUES (?, ?, ?, NULL)')
        .run(op.id, op.owner, JSON.stringify(op.quote)).changes === 1;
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
    close() { db.close(); }
  };
}
