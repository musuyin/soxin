import { join } from 'node:path'
import type { DatabaseSync } from 'node:sqlite'
import type { ImportDraft, ImportJob } from '../shared/imports.ts'
import type { ImportMessage } from '../memory/import-input.ts'
import { openDatabase, transaction } from './sqlite.ts'

type Chunk = { index: number, messages: ImportMessage[] }

export class ImportStore {
  private readonly db: DatabaseSync

  constructor(directory: string) {
    this.db = openDatabase(join(directory, 'imports.sqlite'), [`
      CREATE TABLE jobs (
        id TEXT PRIMARY KEY, created_at TEXT NOT NULL, file_count INTEGER NOT NULL, warnings TEXT NOT NULL,
        selection TEXT, saved INTEGER NOT NULL DEFAULT 0
      ) STRICT;
      CREATE TABLE chunks (
        job_id TEXT NOT NULL REFERENCES jobs(id) ON DELETE CASCADE, ordinal INTEGER NOT NULL, payload TEXT,
        status TEXT NOT NULL DEFAULT 'queued', error TEXT, skipped INTEGER NOT NULL DEFAULT 0,
        PRIMARY KEY(job_id, ordinal)
      ) STRICT;
      CREATE TABLE drafts (
        job_id TEXT NOT NULL REFERENCES jobs(id) ON DELETE CASCADE, id TEXT NOT NULL,
        draft TEXT NOT NULL, outcome TEXT, source_time TEXT,
        PRIMARY KEY(job_id, id)
      ) STRICT;
    `])
  }

  close() { this.db.close() }

  create(id: string, fileCount: number, chunks: ImportMessage[][], warnings: string[]) {
    transaction(this.db, () => {
      const job = this.db.prepare('INSERT OR IGNORE INTO jobs (id, created_at, file_count, warnings) VALUES (?, ?, ?, ?)')
        .run(id, new Date().toISOString(), fileCount, JSON.stringify(warnings))
      if (!job.changes) return
      const add = this.db.prepare('INSERT INTO chunks (job_id, ordinal, payload) VALUES (?, ?, ?)')
      for (const [index, chunk] of chunks.entries()) add.run(id, index, JSON.stringify(chunk))
    })
  }

  ids() {
    return this.db.prepare('SELECT id FROM jobs ORDER BY created_at DESC LIMIT 30').all().map(row => String(row.id))
  }

  job(id: string, active: boolean): ImportJob | undefined {
    const row = this.db.prepare('SELECT * FROM jobs WHERE id = ?').get(id)
    if (!row) return
    const chunks = this.db.prepare('SELECT status, error, skipped FROM chunks WHERE job_id = ? ORDER BY ordinal').all(id)
    const processed = chunks.filter(chunk => chunk.status === 'done').length
    const failed = chunks.filter(chunk => chunk.status === 'failed').length
    const waiting = chunks.length - processed - failed
    const errors = [...new Set(chunks.flatMap(chunk => chunk.error ? [String(chunk.error)] : []))]
    const warnings = JSON.parse(String(row.warnings)) as string[]
    const skipped = chunks.reduce((sum, chunk) => sum + Number(chunk.skipped), 0)
    if (skipped) warnings.push(skipped + ' proposal(s) lacked valid evidence or conflicted with import rules.')
    return {
      id, createdAt: String(row.created_at), files: Number(row.file_count), chunks: chunks.length,
      processed, failed, errors, warnings,
      drafts: Number(this.db.prepare('SELECT count(*) AS total FROM drafts WHERE job_id = ?').get(id)?.total),
      status: row.saved ? 'saved' : waiting ? active ? 'extracting' : 'queued' : processed ? 'review' : 'failed',
    }
  }

  drafts(id: string): ImportDraft[] {
    return this.db.prepare('SELECT draft, outcome FROM drafts WHERE job_id = ? ORDER BY source_time DESC, id')
      .all(id).map(row => ({ ...JSON.parse(String(row.draft)) as ImportDraft, outcome: row.outcome as ImportDraft['outcome'] ?? undefined }))
  }

  nextJob() {
    return this.db.prepare(`SELECT jobs.id FROM jobs WHERE saved = 0 AND selection IS NULL
      AND EXISTS (SELECT 1 FROM chunks WHERE job_id = jobs.id AND status = 'queued')
      ORDER BY created_at, id LIMIT 1`).get()?.id as string | undefined
  }

  chunks(id: string, limit: number): Chunk[] {
    return this.db.prepare("SELECT ordinal, payload FROM chunks WHERE job_id = ? AND status = 'queued' ORDER BY ordinal LIMIT ?")
      .all(id, limit).map(row => ({ index: Number(row.ordinal), messages: JSON.parse(String(row.payload)) }))
  }

  complete(id: string, index: number, drafts: ImportDraft[], skipped: number) {
    transaction(this.db, () => {
      const add = this.db.prepare('INSERT OR IGNORE INTO drafts (job_id, id, draft, source_time) VALUES (?, ?, ?, ?)')
      for (const draft of drafts) add.run(id, draft.id, JSON.stringify(draft), draft.source.timestamp)
      this.db.prepare("UPDATE chunks SET status = 'done', payload = NULL, error = NULL, skipped = ? WHERE job_id = ? AND ordinal = ?")
        .run(skipped, id, index)
    })
  }

  fail(id: string, index: number, error: string) {
    this.db.prepare("UPDATE chunks SET status = 'failed', error = ? WHERE job_id = ? AND ordinal = ?").run(error, id, index)
  }

  retry(id: string) {
    this.db.prepare(`UPDATE chunks SET status = 'queued', error = NULL
      WHERE job_id = ? AND status = 'failed' AND payload IS NOT NULL`).run(id)
  }

  saveSelection(id: string, ids: string[]) {
    this.db.prepare('UPDATE jobs SET selection = ? WHERE id = ? AND selection IS NULL').run(JSON.stringify(ids), id)
  }

  pendingSaves() {
    return this.db.prepare('SELECT id, selection FROM jobs WHERE saved = 0 AND selection IS NOT NULL')
      .all().map(row => ({ id: String(row.id), ids: new Set<string>(JSON.parse(String(row.selection))) }))
  }

  outcome(id: string, draft: string, outcome: NonNullable<ImportDraft['outcome']>) {
    this.db.prepare('UPDATE drafts SET outcome = ? WHERE job_id = ? AND id = ?').run(outcome, id, draft)
  }

  finish(id: string) {
    transaction(this.db, () => {
      this.db.prepare('UPDATE jobs SET saved = 1, selection = NULL WHERE id = ?').run(id)
      this.db.prepare('UPDATE chunks SET payload = NULL WHERE job_id = ?').run(id)
    })
  }
}
