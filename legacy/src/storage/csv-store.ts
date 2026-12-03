import { randomUUID } from 'node:crypto'
import {
  linkSync,
  mkdirSync,
  readFileSync,
  writeFileSync,
  existsSync,
  rmSync,
  readdirSync,
  openSync,
  closeSync,
  fsyncSync,
} from 'node:fs'
import { join } from 'node:path'
import { DatabaseSync } from 'node:sqlite'
import { z } from 'zod'
import { collections, decode, encode, markerSchema, emptySnapshot } from '../sync/snapshot.ts'
import { openDatabase, transaction } from './sqlite.ts'
import { RecordStore } from './records.ts'
import type { LocalSnapshot } from './snapshot.ts'
import type { Domain, RecordQuery } from '../shared/records.ts'
import type { ProfileLabelKind } from '../shared/profile-fields.ts'

const utf8 = new TextDecoder('utf-8', { fatal: true })
function read(path: string) {
  return utf8.decode(readFileSync(path))
}
function flushDirectory(path: string) {
  if (process.platform === 'win32') return
  const fd = openSync(path, 'r')
  try {
    fsyncSync(fd)
  } finally {
    closeSync(fd)
  }
}
export function loadGeneration(path: string): LocalSnapshot {
  const manifest = JSON.parse(read(join(path, 'manifest.json')))
  z.strictObject({ version: z.literal(1) }).parse(manifest)
  const records = emptySnapshot()
  for (const name of collections) records[name] = decode(name, read(join(path, name + '.csv')))
  return { records, markers: markerSchema.parse(JSON.parse(read(join(path, 'applied.json')))) }
}
export function sameSnapshot(a: LocalSnapshot, b: LocalSnapshot) {
  return (
    JSON.stringify(a.markers) === JSON.stringify(b.markers) &&
    collections.every((name) => encode(name, a.records[name]) === encode(name, b.records[name]))
  )
}
export class CsvStore {
  private db: DatabaseSync
  private root: string
  private projection = new RecordStore(':memory:')
  private generation = ''
  constructor(directory: string, initial?: LocalSnapshot) {
    this.root = join(directory, 'generations')
    mkdirSync(this.root, { recursive: true, mode: 0o700 })
    this.db = openDatabase(join(directory, 'csv-state.sqlite'), [
      'CREATE TABLE active(id INTEGER PRIMARY KEY CHECK(id=1), generation TEXT NOT NULL)',
    ])
    try {
      transaction(this.db, () => {
        if (initial && this.active()) {
          this.projection.restore(initial)
          this.publish(this.projection.snapshot())
        } else if (!this.active()) {
          if (existsSync(join(directory, 'csv-enabled'))) throw Error('Active CSV generation is missing')
          if (initial) this.projection.restore(initial)
          this.publish(this.projection.snapshot())
        }
      })
    } catch (e) {
      this.close()
      throw e
    }
  }
  private active() {
    return this.db.prepare('SELECT generation FROM active').get()?.generation as string | undefined
  }
  private publish(snapshot: LocalSnapshot) {
    const id = randomUUID(),
      path = join(this.root, id)
    mkdirSync(path, { mode: 0o700 })
    const previous = this.active()
    const write = (file: string, data: string) => {
      if (previous) {
        const oldFile = join(this.root, z.uuid().parse(previous), file)
        if (read(oldFile) === data) {
          try {
            linkSync(oldFile, join(path, file))
            return
          } catch (error) {
            if (
              !['EACCES', 'EPERM', 'EOPNOTSUPP', 'ENOSYS', 'EMLINK'].includes(
                (error as NodeJS.ErrnoException).code ?? '',
              )
            )
              throw error
          }
        }
      }
      writeFileSync(join(path, file), data, { flush: true, mode: 0o600 })
    }
    for (const name of collections) write(name + '.csv', encode(name, snapshot.records[name]))
    write('manifest.json', '{"version":1}\n')
    write('applied.json', JSON.stringify(snapshot.markers))
    const restored = loadGeneration(path)
    if (!sameSnapshot(snapshot, restored)) throw Error('CSV round trip failed')
    flushDirectory(path)
    flushDirectory(this.root)
    this.db.prepare('INSERT OR REPLACE INTO active VALUES (1,?)').run(id)
    this.generation = id
  }
  private use<T>(write: boolean, fn: (s: RecordStore) => T): T {
    try {
      return transaction(this.db, () => {
        const active = z.uuid().parse(this.active())
        if (this.generation !== active) {
          this.projection.restore(loadGeneration(join(this.root, active)))
          this.generation = active
        }
        if (write) {
          // All projection loads hold this same lock. Loaded readers retain an in-memory copy.
          for (const dir of readdirSync(this.root))
            if (z.uuid().safeParse(dir).success && dir !== active)
              rmSync(join(this.root, dir), { recursive: true })
        }
        const result = fn(this.projection)
        if (write) this.publish(this.projection.snapshot())
        return result
      })
    } catch (err) {
      this.generation = ''
      throw err
    }
  }
  versioned() {
    return this.use(false, (s) => ({ generation: this.generation, snapshot: s.snapshot() }))
  }
  install(expected: string, snapshot: LocalSnapshot) {
    this.use(true, (s) => {
      if (this.generation !== expected) throw Error('Local records changed. Refresh the preview.')
      s.restore(snapshot)
    })
  }
  close() {
    this.projection.close()
    this.db.close()
  }
  profileLabels(k: ProfileLabelKind) {
    return this.use(false, (s) => s.profileLabels(k))
  }
  profileField(v: string) {
    return this.use(false, (s) => s.profileField(v))
  }
  profileTag(v: string) {
    return this.use(false, (s) => s.profileTag(v))
  }
  list<D extends Domain>(d: D, q: RecordQuery = {}) {
    return this.use(false, (s) => s.list(d, q))
  }
  get<D extends Domain>(d: D, id: string) {
    return this.use(false, (s) => s.get(d, id))
  }
  overview() {
    return this.use(false, (s) => s.overview())
  }
  revisionSnapshot() {
    return this.use(false, (s) => s.revisionSnapshot())
  }
  count(d: Domain) {
    return this.use(false, (s) => s.count(d))
  }
  create<D extends Domain>(d: D, v: unknown) {
    return this.use(true, (s) => s.create(d, v))
  }
  update<D extends Domain>(d: D, id: string, r: number, v: unknown) {
    return this.use(true, (s) => s.update(d, id, r, v))
  }
  delete(...args: Parameters<RecordStore['delete']>) {
    this.use(true, (s) => s.delete(...args))
  }
  apply(...args: Parameters<RecordStore['apply']>) {
    return this.use(true, (s) => s.apply(...args))
  }
  saveProfileLabel(...args: Parameters<RecordStore['saveProfileLabel']>) {
    return this.use(true, (s) => s.saveProfileLabel(...args))
  }
}

export type Repository = Omit<RecordStore, 'snapshot' | 'restore'>
export function repositoryLease(directory: string) {
  mkdirSync(directory, { recursive: true, mode: 0o700 })
  const lease = new DatabaseSync(join(directory, 'maintenance.sqlite'))
  try {
    lease.exec('BEGIN; SELECT count(*) FROM sqlite_master')
    return lease
  } catch (error) {
    lease.close()
    throw error
  }
}

export function openRecordStore(directory: string): Repository {
  const lease = repositoryLease(directory)
  try {
    const store = existsSync(join(directory, 'csv-enabled'))
      ? new CsvStore(directory)
      : new RecordStore(directory)
    const close = store.close.bind(store)
    store.close = () => {
      try {
        close()
      } finally {
        lease.close()
      }
    }
    return store
  } catch (error) {
    lease.close()
    throw error
  }
}
