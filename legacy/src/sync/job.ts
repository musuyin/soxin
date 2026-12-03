import { createHash } from 'node:crypto'
import { join } from 'node:path'
import { DatabaseSync } from 'node:sqlite'
import { z } from 'zod'
import { CsvStore, openRecordStore, repositoryLease } from '../storage/csv-store.ts'
import { GitMemory, connectionSchema } from './git.ts'
import type { Connection } from './git.ts'
import { merge } from './merge.ts'
import type { Decisions } from './merge.ts'
import { collections, decode, encode } from './snapshot.ts'
import type { Collection, Snapshot } from './snapshot.ts'

type Baseline = { connection: Connection; records: Partial<Snapshot>; commit: string; time: string }
type Journal = {
  connection: Connection
  before: Snapshot
  candidate: Snapshot
  parent: string
  commit: string
}
export const jobSchema = z.strictObject({
  action: z.enum(['status', 'preview', 'apply', 'background']),
  connection: connectionSchema.optional(),
  token: z.string().optional(),
  choices: z.record(z.string(), z.enum(['local', 'remote', 'archive-local', 'archive-remote'])).optional(),
})
const sameConnection = (a: Connection, b: Connection) => a.remote === b.remote && a.branch === b.branch
function canonical(records: Snapshot) {
  for (const n of collections) records[n] = decode(n, encode(n, records[n]))
  return records
}
async function runJob(directory: string, input: unknown) {
  const req = jobSchema.parse(input)
  const lease = repositoryLease(directory)
  const db = new DatabaseSync(join(directory, 'sync.sqlite'))
  const lock = new DatabaseSync(join(directory, 'sync-lock.sqlite'))
  const read = <T>(key: string): T | undefined => {
    const row = db.prepare('SELECT value FROM state WHERE key=?').get(key)
    return row ? JSON.parse(String(row.value)) : undefined
  }
  const save = (key: string, value: unknown) =>
    db.prepare('INSERT OR REPLACE INTO state VALUES (?,?)').run(key, JSON.stringify(value))
  let store: ReturnType<typeof openRecordStore> | undefined
  let acquired = false
  try {
    db.exec(
      'PRAGMA busy_timeout=5000; CREATE TABLE IF NOT EXISTS state(key TEXT PRIMARY KEY,value TEXT NOT NULL)',
    )
    if (req.action !== 'status') {
      try {
        lock.exec('BEGIN IMMEDIATE')
        acquired = true
      } catch {
        return { status: 'In progress' }
      }
    }
    const base = read<Baseline>('baseline'),
      journal = read<Journal>('journal')
    if (req.action === 'status')
      return {
        status: read<string>('status') ?? 'Unconfigured',
        connection: journal?.connection ?? base?.connection,
        lastSuccessful: base?.time,
        commit: base?.commit,
        attempt: read<string>('attempt'),
      }
    save('attempt', new Date().toISOString())
    save('status', 'In progress')
    const c =
      journal?.connection ?? (req.action === 'background' ? undefined : req.connection) ?? base?.connection
    if (!c) {
      save('status', 'Unconfigured')
      return { status: 'Unconfigured' }
    }
    if (journal && req.connection && JSON.stringify(req.connection) !== JSON.stringify(c))
      throw Error('Finish the interrupted sync before changing the connection')
    store = openRecordStore(directory)
    if (!(store instanceof CsvStore)) throw Error('Enable CSV with npm run memory:migrate -- csv first.')
    const git = new GitMemory(directory)
    let tip = await git.fetch(c)
    if (journal && req.action === 'background' && tip === journal.parent && tip !== journal.commit) {
      await git.run(['push', '--', c.remote, journal.commit + ':refs/heads/' + c.branch])
      tip = await git.fetch(c)
    }
    const { snapshot, generation } = store.versioned()
    const local = canonical(snapshot.records)
    const remote = await git.read(tip)
    let candidate: Snapshot, commit: string
    let before: Partial<Snapshot> = {},
      incoming = remote.records
    const recovering = !!journal && (await git.published(journal.commit, tip))
    if (recovering && journal) {
      before = journal.before
      incoming = journal.candidate
    } else if (base && sameConnection(base.connection, c)) {
      if (!(await git.published(base.commit, tip)))
        throw Error('Shared branch history changed. Restore the shared tip before syncing.')
      for (const n of c.selected) {
        if (base.records[n] && !remote.available.includes(n))
          throw Error('Previously shared collection missing')
        if (base.records[n]) before[n] = base.records[n]
      }
    }
    const token = createHash('sha256')
      .update(JSON.stringify([generation, tip, c, journal?.commit]))
      .digest('hex')
    if (req.action === 'apply' && req.token !== token)
      throw Error('Preview expired. Refresh before applying.')
    const result = merge(
      before,
      local,
      incoming,
      c.selected,
      req.action === 'apply' ? (req.choices as Decisions) : undefined,
    )
    const status = result.conflicts.length || result.constraint ? 'Conflicts' : 'Pending changes'
    if (req.action === 'preview' || status === 'Conflicts') {
      save('status', status)
      return {
        status,
        token,
        changes: result.changes,
        conflicts: result.conflicts,
        constraint: result.constraint,
        history: result.constraint
          ? { local: local.profile, remote: incoming.profile, base: before.profile ?? [] }
          : undefined,
      }
    }
    candidate = result.records
    if (recovering && journal) commit = journal.commit
    else {
      const published = { ...remote.records }
      for (const n of c.selected) published[n] = candidate[n]
      commit = await git.commit(
        tip,
        published,
        [...new Set([...remote.available, ...c.selected])],
        c.selected,
      )
      await git.run(['update-ref', 'refs/soxin/candidate', commit])
      save('journal', { connection: c, before: local, candidate, parent: tip, commit } satisfies Journal)
      if (commit !== tip) await git.run(['push', '--', c.remote, commit + ':refs/heads/' + c.branch])
    }
    if (c.selected.some((n) => encode(n, candidate[n]) !== encode(n, local[n])))
      store.install(generation, { records: candidate, markers: snapshot.markers })
    else if (store.versioned().generation !== generation)
      throw Error('Local records changed. Refresh the preview.')
    const shared = Object.fromEntries(
      c.selected.map((n) => [n, recovering && journal ? journal.candidate[n] : candidate[n]]),
    )
    const time = new Date().toISOString()
    db.exec('BEGIN IMMEDIATE')
    save('baseline', { connection: c, records: shared, commit, time } satisfies Baseline)
    db.prepare("DELETE FROM state WHERE key='journal'").run()
    save('status', 'Synchronized')
    db.exec('COMMIT')
    const followUp =
      recovering &&
      (tip !== commit || c.selected.some((n) => encode(n, candidate[n]) !== encode(n, shared[n] ?? [])))
    return { status: 'Synchronized', commit, lastSuccessful: time, followUp }
  } catch (e) {
    if (acquired && !db.isTransaction) save('status', e instanceof Error ? e.message : 'Sync failed')
    throw e
  } finally {
    store?.close()
    lock.close()
    db.close()
    lease.close()
  }
}

export async function syncJob(directory: string, input: unknown) {
  let req = jobSchema.parse(input)
  for (let attempt = 0; ; attempt++) {
    try {
      const result = await runJob(directory, req)
      if (!result.followUp || attempt >= 2) return result
      req = { action: 'background' }
    } catch (error) {
      if (
        attempt >= 2 ||
        !(error instanceof Error) ||
        !['Remote changed. Refresh the preview.', 'Local records changed. Refresh the preview.'].includes(
          error.message,
        )
      )
        throw error
      req = { action: req.action === 'background' ? 'background' : 'preview', connection: req.connection }
    }
  }
}
