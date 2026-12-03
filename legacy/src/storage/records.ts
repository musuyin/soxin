import { exportRecords, restoreRecords } from './snapshot.ts'
import type { LocalSnapshot } from './snapshot.ts'
import { randomUUID } from 'node:crypto'
import { mkdirSync } from 'node:fs'
import { join } from 'node:path'
import type { DatabaseSync, SQLInputValue } from 'node:sqlite'
import { domains, fieldKey, parseRecord, querySchema } from '../shared/records.ts'
import type { AnyEntry, Domain, Entry, RecordData, RecordQuery } from '../shared/records.ts'
import { openDatabase, transaction } from './sqlite.ts'
import { initializeProfileFields, profileLabelId, profileLabels, ProfileFieldConflict, saveProfileLabel } from './profile-fields.ts'
import type { ProfileLabel, ProfileLabelKind } from '../shared/profile-fields.ts'
import { profileAliasKey } from '../shared/profile-fields.ts'

const tables = {
  profile: ['profile'], diet: ['diet'], finance: ['income', 'expense'], workout: ['workout'], activity: ['activity'],
} as const

const eventDates = {
  profile: null, diet: 'mealDate', finance: 'month', workout: 'workoutDate', activity: 'eventDate',
} as const

function recordsMigration(domain: Domain) {
  const date = eventDates[domain]
  return tables[domain].map(table => `
    CREATE TABLE ${table} (
      id TEXT PRIMARY KEY, created_at TEXT NOT NULL, updated_at TEXT NOT NULL,
      revision INTEGER NOT NULL CHECK(revision > 0), data TEXT NOT NULL CHECK(json_valid(data))
      ${domain === 'profile' ? ", field_key TEXT NOT NULL, archived INTEGER GENERATED ALWAYS AS (json_extract(data, '$.archived')) STORED NOT NULL" : ''}
      ${domain === 'finance' ? ", month TEXT GENERATED ALWAYS AS (json_extract(data, '$.month')) STORED NOT NULL, currency TEXT GENERATED ALWAYS AS (json_extract(data, '$.currency')) STORED NOT NULL, UNIQUE(month, currency)" : ''}
    ) STRICT;
    CREATE INDEX ${table}_updated ON ${table}(updated_at DESC, id);
    ${date ? `CREATE INDEX ${table}_date ON ${table}(json_extract(data, '$.${date}'));` : ''}
    ${domain === 'profile' ? 'CREATE UNIQUE INDEX profile_current ON profile(field_key) WHERE archived = 0;' : ''}
  `).join('\n') + `
    CREATE TABLE applied (
      source_id TEXT NOT NULL, proposal_index INTEGER NOT NULL, outcome TEXT NOT NULL,
      PRIMARY KEY(source_id, proposal_index)
    ) STRICT;
  `
}

export class RecordConflict extends Error {}
export class RecordMissing extends Error {}

type Row = { id: string, created_at: string, updated_at: string, revision: number, data: string, field_key?: string }
type Target = { id: string, revision: number }
export type Mutation = { domain: Domain, data: unknown, target?: Target }
export type Outcome = 'applied' | 'conflict' | 'duplicate'

type ProfileLabels = { fields: Map<string, ProfileLabel>, tags: Map<string, ProfileLabel> }
function entry<D extends Domain>(domain: D, row: Row, labels?: ProfileLabels): Entry<D> {
  const data = JSON.parse(row.data)
  const profileField = row.field_key === undefined ? undefined : labels?.fields.get(row.field_key)
  const profileTag = labels?.tags.get(fieldKey(data.tag))
  return {
    domain, id: row.id, createdAt: row.created_at, updatedAt: row.updated_at,
    revision: row.revision, data,
    ...(profileField ? { profileField } : {}),
    ...(profileTag ? { profileTag } : {}),
  }
}

function clauses(domain: Domain, input: RecordQuery) {
  const query = querySchema.parse(input)
  const conditions: string[] = []
  const args: SQLInputValue[] = []
  const date = eventDates[domain]
  if (domain === 'profile') {
    if (query.history !== 'all') conditions.push(query.history === 'archived' ? 'archived = 1' : 'archived = 0')
    if (query.field) {
      conditions.push('field_key = ?')
      args.push(fieldKey(query.field))
    }
  }
  if (date && (query.from || query.to)) {
    const expression = `json_extract(data, '$.${date}')`
    if (query.from) {
      conditions.push(expression + ' >= ?')
      args.push(domain === 'finance' ? query.from.slice(0, 7) : query.from)
    }
    if (query.to) {
      conditions.push(expression + ' <= ?')
      args.push(domain === 'finance' ? query.to.slice(0, 7) : query.to)
    }
  }
  if (domain === 'finance') {
    for (const key of ['month', 'currency'] as const) {
      if (query[key]) {
        conditions.push(key + ' = ?')
        args.push(query[key])
      }
    }
  }
  if (query.text) {
    const searchable = {
      profile: ['field', 'tag', 'description'], diet: ['mealType', 'description'],
      finance: ['details'], workout: ['part', 'description'],
      activity: ['event', 'withWho', 'location', 'note', 'approximateTime'],
    }[domain]
    const terms = searchable.map(key => `instr(lower(json_extract(data, '$.${key}')), lower(?)) > 0`)
    args.push(...searchable.map(() => query.text!))
    if (domain === 'profile') {
      terms.push('EXISTS (SELECT 1 FROM profile_field_aliases WHERE label_id = profile.field_key AND instr(alias_key, ?) > 0)')
      terms.push("EXISTS (SELECT 1 FROM profile_tag_aliases WHERE label_id = json_extract(profile.data, '$.tag') AND instr(alias_key, ?) > 0)")
      args.push(profileAliasKey(query.text), profileAliasKey(query.text))
    }
    conditions.push('(' + terms.join(' OR ') + ')')
  }
  return { query, args, where: conditions.length ? ' WHERE ' + conditions.join(' AND ') : '' }
}

export class RecordStore {
  private readonly databases = new Map<Domain, DatabaseSync>()

  constructor(directory: string) {
    if (directory !== ':memory:') mkdirSync(directory, { recursive: true, mode: 0o700 })
    try {
      for (const domain of domains) {
        const migrations = [recordsMigration(domain)]
        this.databases.set(domain, openDatabase(directory === ':memory:' ? directory : join(directory, domain + '.sqlite'),
          domain === 'profile' ? [...migrations, initializeProfileFields] : migrations))
      }
    } catch (error) {
      this.close()
      throw error
    }
  }

  snapshot() { return exportRecords(this.databases) }

  restore(snapshot: LocalSnapshot) { restoreRecords(this.databases, snapshot) }

  close() {
    for (const db of this.databases.values()) db.close()
    this.databases.clear()
  }

  profileLabels(kind: ProfileLabelKind) { return profileLabels(this.databases.get('profile')!, kind) }

  profileField(value: string) {
    const id = this.profileKey(value)
    return this.profileLabels('field').find(field => field.id === id)
  }

  profileTag(value: string) {
    const id = profileLabelId(this.databases.get('profile')!, 'tag', value) ?? fieldKey(value)
    return this.profileLabels('tag').find(tag => tag.id === id)
  }

  saveProfileLabel(kind: ProfileLabelKind, input: unknown, id?: string) {
    const db = this.databases.get('profile')!
    return transaction(db, () => saveProfileLabel(db, kind, input, id))
  }

  private profileKey(value: string) {
    return profileLabelId(this.databases.get('profile')!, 'field', value) ?? fieldKey(value)
  }

  private profileLabelsById(domain: Domain) {
    if (domain === 'profile') {
      return {
        fields: new Map(this.profileLabels('field').map(field => [field.id, field])),
        tags: new Map(this.profileLabels('tag').map(tag => [tag.id, tag])),
      }
    }
  }

  list<D extends Domain>(domain: D, input: RecordQuery = {}) {
    const filters = domain === 'profile' && input.field ? { ...input, field: this.profileKey(input.field) } : input
    const { query, args, where } = clauses(domain, filters)
    const selected = domain === 'finance' && query.kind ? [query.kind] : tables[domain]
    const union = selected.map(table => 'SELECT * FROM ' + table + where).join(' UNION ALL ')
    const db = this.databases.get(domain)!
    const rows = db.prepare(union + ' ORDER BY updated_at DESC, id LIMIT ? OFFSET ?')
      .all(...selected.flatMap(() => args), query.limit, query.offset) as Row[]
    const labels = this.profileLabelsById(domain)
    return rows.map(row => entry(domain, row, labels))
  }

  count(domain: Domain) {
    const db = this.databases.get(domain)!
    return tables[domain].reduce((total, table) => {
      const where = domain === 'profile' ? ' WHERE archived = 0' : ''
      return total + Number(db.prepare('SELECT count(*) AS total FROM ' + table + where).get()?.total)
    }, 0)
  }

  get<D extends Domain>(domain: D, id: string) {
    const db = this.databases.get(domain)!
    for (const table of tables[domain]) {
      const row = db.prepare('SELECT * FROM ' + table + ' WHERE id = ?').get(id) as Row | undefined
      if (row) return entry(domain, row, this.profileLabelsById(domain))
    }
  }

  overview() {
    const counts = Object.fromEntries(domains.map(domain => [domain, this.count(domain)]))
    const recent = domains.flatMap(domain => this.list(domain, { limit: 8 }) as AnyEntry[])
      .sort((first, second) => second.updatedAt.localeCompare(first.updatedAt)).slice(0, 8)
    return { counts, recent }
  }

  revisionSnapshot() {
    return Object.fromEntries(domains.map(domain => {
      const db = this.databases.get(domain)!
      const rows = tables[domain].flatMap(table => db.prepare('SELECT id, revision FROM ' + table).all())
      return [domain, new Map(rows.map(row => [String(row.id), Number(row.revision)]))]
    })) as Record<Domain, Map<string, number>>
  }

  create<D extends Domain>(domain: D, input: unknown) {
    const data = parseRecord(domain, input)
    return transaction(this.databases.get(domain)!, () => this.save(domain, data))
  }

  update<D extends Domain>(domain: D, id: string, revision: number, input: unknown) {
    const data = parseRecord(domain, input)
    return transaction(this.databases.get(domain)!, () => this.save(domain, data, { id, revision }))
  }

  delete(domain: Domain, id: string, revision: number) {
    const db = this.databases.get(domain)!
    transaction(db, () => {
      const existing = this.requireRevision(domain, { id, revision })
      const table = this.table(domain, existing.data)
      db.prepare('DELETE FROM ' + table + ' WHERE id = ?').run(id)
    })
  }

  apply(domain: Domain, sourceId: string, changes: { index: number, mutation: Mutation }[], historical = false): Outcome[] {
    const db = this.databases.get(domain)!
    return transaction(db, () => changes.map(({ index, mutation }) => {
      const prior = db.prepare('SELECT outcome FROM applied WHERE source_id = ? AND proposal_index = ?').get(sourceId, index)
      if (prior) return prior.outcome as Outcome
      let outcome: Outcome = 'applied'
      try {
        const data = parseRecord(domain, mutation.data)
        if (domain === 'profile' && !this.profileField((data as RecordData<'profile'>).field)) {
          throw new ProfileFieldConflict('Choose a profile field from the directory.')
        }
        if (historical) outcome = this.saveHistorical(domain, data)
        else this.save(domain, data, mutation.target, true)
      } catch (error) {
        if (!(error instanceof RecordConflict || error instanceof RecordMissing || error instanceof ProfileFieldConflict)) throw error
        outcome = 'conflict'
      }
      db.prepare('INSERT INTO applied VALUES (?, ?, ?)').run(sourceId, index, outcome)
      return outcome
    }))
  }

  private saveHistorical(domain: Domain, data: RecordData): Outcome {
    const db = this.databases.get(domain)!
    if (domain === 'profile') {
      const fact = data as RecordData<'profile'>
      const key = this.profileKey(fact.field)
      const duplicate = db.prepare("SELECT 1 FROM profile WHERE field_key = ? AND json_extract(data, '$.description') = ?")
        .get(key, fact.description)
      if (duplicate) return 'duplicate'
      const history = db.prepare('SELECT 1 FROM profile WHERE field_key = ? LIMIT 1').get(key)
      this.save('profile', { ...fact, archived: !!history }, undefined, true)
      return 'applied'
    }

    const table = this.table(domain, data)
    const duplicate = db.prepare('SELECT 1 FROM ' + table + ' WHERE data = ? LIMIT 1').get(JSON.stringify(data))
    if (duplicate) return 'duplicate'
    this.save(domain, data, undefined, true)
    return 'applied'
  }

  private requireRevision<D extends Domain>(domain: D, target: Target) {
    const previous = this.get(domain, target.id)
    if (!previous) throw new RecordMissing('This entry no longer exists')
    if (previous.revision !== target.revision) throw new RecordConflict('This entry changed. Refresh before editing again.')
    return previous
  }

  private table(domain: Domain, data: RecordData) {
    return domain === 'finance' ? (data as RecordData<'finance'>).kind : domain
  }

  private archive(db: DatabaseSync, id: string, time: string) {
    db.prepare(`UPDATE profile SET data = json_set(data, '$.archived', json('true')),
      revision = revision + 1, updated_at = ? WHERE id = ?`).run(time, id)
  }

  private save<D extends Domain>(domain: D, data: RecordData<D>, target?: Target, extracted = false): Entry<D> {
    const db = this.databases.get(domain)!
    const previous = target ? this.requireRevision(domain, target) : undefined
    const time = new Date().toISOString()
    const table = this.table(domain, data)
    let update = previous
    let profileKey: string | undefined

    if (domain === 'finance') {
      const finance = data as RecordData<'finance'>
      if (previous && this.table(domain, previous.data) !== table) throw new RecordConflict('Income and expense entries have a fixed type')
      const duplicate = db.prepare('SELECT id FROM ' + table + ' WHERE month = ? AND currency = ?').get(finance.month, finance.currency)
      if (duplicate && duplicate.id !== previous?.id) throw new RecordConflict('An entry already exists for this month and currency')
    }

    if (domain === 'profile') {
      const fact = data as RecordData<'profile'>
      const canonical = profileLabelId(db, 'field', fact.field)
      const tag = profileLabelId(db, 'tag', fact.tag) ?? fact.tag
      profileKey = canonical ?? fieldKey(fact.field)
      data = { ...fact, field: canonical ?? fact.field, tag } as RecordData<D>
      const oldFact = previous?.data as RecordData<'profile'> | undefined
      const current = db.prepare('SELECT id FROM profile WHERE field_key = ? AND archived = 0').get(profileKey)
      if (!fact.archived && current && current.id !== previous?.id) {
        if (previous || extracted) throw new RecordConflict('Another current value exists for this field. Edit that value to replace it.')
        const active = this.get('profile', String(current.id))!
        if (active.data.description === fact.description && active.data.tag === tag) return active as Entry<D>
        this.archive(db, String(current.id), time)
      }
      if (previous && oldFact && !oldFact.archived && !fact.archived &&
          (oldFact.description !== fact.description || this.profileKey(oldFact.field) !== profileKey)) {
        this.archive(db, previous.id, time)
        update = undefined
      }
    }

    const payload = JSON.stringify(data)
    const profileArgs = profileKey === undefined ? [] : [profileKey]
    if (update) {
      const field = profileKey === undefined ? '' : ', field_key = ?'
      db.prepare('UPDATE ' + table + ' SET updated_at = ?, revision = revision + 1, data = ?' + field + ' WHERE id = ?')
        .run(time, payload, ...profileArgs, update.id)
      return this.get(domain, update.id)!
    }

    const id = randomUUID()
    const extraColumn = profileKey === undefined ? '' : ', field_key'
    const extraValue = profileKey === undefined ? '' : ', ?'
    db.prepare('INSERT INTO ' + table + ' (id, created_at, updated_at, revision, data' + extraColumn + ') VALUES (?, ?, ?, 1, ?' + extraValue + ')')
      .run(id, time, time, payload, ...profileArgs)
    return this.get(domain, id)!
  }
}
