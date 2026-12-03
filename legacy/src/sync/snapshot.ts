import { isDeepStrictEqual } from 'node:util'
import { z } from 'zod'
import { parseRecord } from '../shared/records.ts'
import { profileAliasKey } from '../shared/profile-fields.ts'

const metadata = ['id', 'createdAt', 'updatedAt', 'revision']
export const headers = {
  fields: ['id', 'en', 'zh', 'aliases'],
  tags: ['id', 'en', 'zh', 'aliases'],
  profile: [...metadata, 'field', 'tag', 'description', 'archived'],
  diet: [...metadata, 'mealDate', 'mealType', 'description', 'calories'],
  income: [...metadata, 'month', 'currency', 'amountMinor', 'details'],
  expense: [...metadata, 'month', 'currency', 'amountMinor', 'details'],
  workout: [...metadata, 'workoutDate', 'part', 'description'],
  activity: [...metadata, 'eventDate', 'approximateTime', 'event', 'withWho', 'location', 'note'],
}
export type Collection = keyof typeof headers
export const collections = Object.keys(headers) as Collection[]
export type Row = Record<string, unknown> & { id: string }
export type Snapshot = Record<Collection, Row[]>
export function emptySnapshot(): Snapshot {
  return { fields: [], tags: [], profile: [], diet: [], income: [], expense: [], workout: [], activity: [] }
}
export const markerSchema = z.array(
  z.strictObject({
    domain: z.enum(['profile', 'diet', 'finance', 'workout', 'activity']),
    source_id: z.string(),
    proposal_index: z.number().int().nonnegative(),
    outcome: z.enum(['applied', 'conflict', 'duplicate']),
  }),
)
export type Marker = z.infer<typeof markerSchema>[number]
const encoded = new Set([
  'revision',
  'archived',
  'aliases',
  'calories',
  'amountMinor',
  'details',
  'eventDate',
  'approximateTime',
  'withWho',
  'location',
  'note',
])
const quote = (s: string) => (/[",\r\n]/.test(s) ? '"' + s.replaceAll('"', '""') + '"' : s)
const order = (a: Row, b: Row) => (a.id < b.id ? -1 : a.id > b.id ? 1 : 0)
export function encode(name: Collection, rows: Row[]) {
  const keys = headers[name]
  return (
    [
      keys.join(','),
      ...[...rows]
        .sort(order)
        .map((row) =>
          keys.map((key) => quote(encoded.has(key) ? JSON.stringify(row[key]) : String(row[key]))).join(','),
        ),
    ].join('\n') + '\n'
  )
}

function csvLines(input: string) {
  const lines: string[][] = []
  let line: string[] = [],
    value = '',
    quoted = false,
    closed = false
  for (let i = 0; i < input.length; i++) {
    const c = input[i]
    if (quoted) {
      if (c !== '"') value += c
      else if (input[i + 1] === '"') {
        value += '"'
        i++
      } else {
        quoted = false
        closed = true
      }
    } else if (c === ',' || c === '\n') {
      line.push(value)
      value = ''
      closed = false
      if (c === '\n') {
        lines.push(line)
        line = []
      }
    } else if (closed || c === '\r') throw Error('Invalid CSV delimiter')
    else if (c === '"') {
      if (value) throw Error('Unexpected CSV quote')
      quoted = true
    } else value += c
  }
  if (quoted || closed || line.length || value || !input.endsWith('\n')) throw Error('Incomplete CSV row')
  return lines
}

export function decode(name: Collection, input: string): Row[] {
  const [head, ...lines] = csvLines(input)
  const keys = headers[name]
  if (JSON.stringify(head) !== JSON.stringify(keys)) throw Error('Invalid header in ' + name)
  const ids = new Set<string>()
  return lines.map((line) => {
    if (line.length !== keys.length) throw Error('Invalid column count in ' + name)
    const row = Object.fromEntries(
      keys.map((key, i) => [key, encoded.has(key) ? JSON.parse(line[i]) : line[i]]),
    ) as Row
    if (!row.id || ids.has(row.id)) throw Error('Invalid or duplicate ID in ' + name)
    ids.add(row.id)
    if (name === 'fields' || name === 'tags') {
      z.strictObject({
        id: z.string().regex(/^[a-z0-9-]+$/),
        en: z.string().min(1),
        zh: z.string().min(1),
        aliases: z.array(z.string().min(1)),
      }).parse(row)
    } else {
      z.string().min(1).max(256).parse(row.id)
      z.iso.datetime().parse(row.createdAt)
      z.iso.datetime().parse(row.updatedAt)
      z.number().int().positive().parse(row.revision)
      const { id, createdAt, updatedAt, revision, ...data } = row
      const finance = name === 'income' || name === 'expense'
      const parsed = parseRecord(finance ? 'finance' : name, finance ? { kind: name, ...data } : data)
      for (const key of Object.keys(data)) {
        const val = parsed[key as keyof typeof parsed]
        if (!isDeepStrictEqual(val,data[key])) throw Error('Noncanonical value in ' + name)
        row[key]=val
      }
    }
    return row
  })
}

// Validate identities that span multiple stable row IDs.
export function validateSnapshot(snapshot: Snapshot) {
  const catalogs = new Map<string, string>()
  for (const kind of ['fields', 'tags'] as const) {
    const owners = kind === 'fields' ? catalogs : new Map<string, string>()
    for (const row of snapshot[kind]) {
      const aliases = (row.aliases as string[]).map(profileAliasKey)
      const identity = [row.id, row.en, row.zh, row.en + ' / ' + row.zh, row.zh + ' / ' + row.en]
      if (
        new Set(aliases).size !== aliases.length ||
        identity.some((v) => !aliases.includes(profileAliasKey(String(v))))
      ) {
        throw Error('Invalid alias directory in ' + kind)
      }
      for (const value of row.aliases as string[]) {
        const key = profileAliasKey(String(value))
        if (owners.has(key) && owners.get(key) !== row.id) throw Error('Competing aliases in ' + kind)
        owners.set(key, row.id)
      }
    }
  }
  const current = new Set<string>()
  for (const row of snapshot.profile.filter((row) => !row.archived)) {
    const field = String(row.field)
    const key = catalogs.get(profileAliasKey(field)) ?? field.normalize('NFKC').toLowerCase().trim()
    if (current.has(key)) throw Error('Multiple current profile values')
    current.add(key)
  }
  const financeIds = new Set<string>()
  for (const name of ['income', 'expense'] as const) {
    const months = new Set<string>()
    for (const row of snapshot[name]) {
      const key = row.month + '/' + row.currency
      if (months.has(key) || financeIds.has(row.id)) throw Error('Duplicate finance entry')
      months.add(key)
      financeIds.add(row.id)
    }
  }
}
