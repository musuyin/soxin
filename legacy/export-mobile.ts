import { createHash } from 'node:crypto'
import { existsSync, readFileSync, writeFileSync } from 'node:fs'
import { basename, join, resolve } from 'node:path'
import { DatabaseSync } from 'node:sqlite'
import { pathToFileURL } from 'node:url'
import { localDay } from './src/shared/records.ts'
import { decode, emptySnapshot } from './src/sync/snapshot.ts'
import type { Collection, Row, Snapshot } from './src/sync/snapshot.ts'

const tables = {
  profile: 'profile', diet: 'diet', income: 'finance', expense: 'finance',
  workout: 'workout', activity: 'activity',
} as const
const collectionNames = Object.keys(tables) as (keyof typeof tables)[]
const slots: Record<string, string> = {
  breakfast: 'breakfast', 早餐: 'breakfast', 早饭: 'breakfast',
  lunch: 'lunch', 午餐: 'lunch', 午饭: 'lunch',
  dinner: 'dinner', supper: 'dinner', 晚餐: 'dinner', 晚饭: 'dinner',
  'late night': 'late_night', 'late night meal': 'late_night', 夜宵: 'late_night', 宵夜: 'late_night',
  snack: 'snack', snacks: 'snack', 加餐: 'snack', 零食: 'snack',
}
type CsvRow = [string, string, string, Record<string, unknown>]

function readRows(database: string, query: string) {
  if (!existsSync(database)) return []
  const db = new DatabaseSync(database, { readOnly: true })
  try {
    return db.prepare(query).all()
  } finally {
    db.close()
  }
}

function sourceSnapshot(directory: string, snapshotDirectory?: string): Snapshot {
  if (!snapshotDirectory && existsSync(join(directory, 'csv-enabled'))) {
    const [active] = readRows(join(directory, 'csv-state.sqlite'), 'SELECT generation FROM active')
    if (!active || typeof active.generation !== 'string' || basename(active.generation) !== active.generation ||
        !/^[0-9a-f-]{36}$/i.test(active.generation)) {
      throw new Error('The active CSV generation is missing or invalid')
    }
    snapshotDirectory = join(directory, 'generations', active.generation)
  }
  const snapshot = emptySnapshot()
  for (const collection of collectionNames) {
    if (snapshotDirectory) {
      const file = join(snapshotDirectory, collection + '.csv')
      if (existsSync(file)) snapshot[collection] = decode(collection, readFileSync(file, 'utf8'))
    } else {
      const database = join(directory, tables[collection] + '.sqlite')
      snapshot[collection] = readRows(database, 'SELECT id, created_at, updated_at, revision, data FROM ' + collection)
        .map(row => ({
          ...JSON.parse(String(row.data)), id: String(row.id),
          createdAt: row.created_at, updatedAt: row.updated_at, revision: row.revision,
        }))
    }
  }
  return snapshot
}

function record(row: Row, kind: string, day: string, fields: Record<string, unknown>, id = row.id): CsvRow {
  return ['record', id, day, { kind, fields, revision: row.revision, created: row.createdAt, updated: row.updatedAt }]
}

function financeRows(row: Row, collection: 'income' | 'expense', warnings: Record<string, number>): CsvRow[] {
  const { month, currency, amountMinor, details } = row as Row &
    { month: string, currency: string, amountMinor: number, details: { label: string, amountMinor: number | null }[] }
  const day = month + '-01'
  const breakdown = details.filter(detail => detail.amountMinor != null)
  const known = breakdown.reduce((sum, detail) => sum + detail.amountMinor!, 0)
  const unknown = details.filter(detail => detail.amountMinor == null)
  if (known > amountMinor) {
    warnings.overallocatedMonths++
    return [record(row, 'finance', day, {
      direction: collection, currency, minor: amountMinor, category: '未分类',
      note: 'Historical monthly total. Itemized breakdown exceeds total.',
      legacy_details: details,
    })]
  }
  const remainder = amountMinor - known
  const items = breakdown.map(item => ({
    direction: collection, currency, minor: item.amountMinor, category: item.label,
    note: 'Historical monthly breakdown.',
  }))
  if (remainder || items.length === 0 || unknown.length) {
    items.push({ direction: collection, currency, minor: remainder, category: '未分类',
      note: 'Historical monthly remainder.' })
  }
  return items.map((item, index) => record(row, 'finance', day, {
    ...item,
    ...(index === 0 ? { legacy_details: details } : {}),
  }, index === 0 ? row.id : 'legacy-finance-' + createHash('sha256').update(row.id + ':' + index).digest('hex')))
}

export function buildMobileCsv(directory: string, snapshotDirectory?: string, timezone = 'Asia/Shanghai') {
  const snapshot = sourceSnapshot(directory, snapshotDirectory)
  const rows: CsvRow[] = []
  const warnings = { unknownMealSlots: 0, overallocatedMonths: 0, discardedPhotos: 0 }
  const counts: Partial<Record<Collection | 'conversation' | 'turn' | 'photo', number>> = {}
  for (const collection of collectionNames) {
    counts[collection] = snapshot[collection].length
    for (const row of snapshot[collection]) {
      const captured = localDay(String(row.createdAt), timezone)
      switch (collection) {
        case 'profile':
          rows.push(record(row, 'profile', captured,
            { field: row.field, tag: row.tag, note: row.description, archived: row.archived }))
          break
        case 'diet': {
          const legacy = String(row.mealType)
          const slot = slots[legacy.trim().toLowerCase().replace(/[_-]/g, ' ')]
          if (!slot) warnings.unknownMealSlots++
          rows.push(record(row, 'meal', String(row.mealDate), { slot: slot ?? 'snack',
            note: row.description, kcal: row.calories, estimated: row.calories != null,
            ...(!slot ? { legacy_slot: legacy } : {}) }))
          break
        }
        case 'income':
        case 'expense':
          rows.push(...financeRows(row, collection, warnings))
          break
        case 'workout':
          rows.push(record(row, 'workout', String(row.workoutDate), { title: row.part, note: row.description }))
          break
        case 'activity':
          rows.push(record(row, 'activity', String(row.eventDate ?? captured),
            { title: row.event, note: row.note ?? '', approximate_time: row.approximateTime,
              with_whom: row.withWho, location: row.location, date_unknown: row.eventDate == null }))
          break
      }
    }
  }
  const chat = join(directory, 'dashboard-chat.sqlite')
  for (const row of readRows(chat, 'SELECT * FROM conversations ORDER BY updated_at, id')) {
    rows.push(['conversation', String(row.id), String(row.updated_at), { title: row.title }])
    counts.conversation = (counts.conversation ?? 0) + 1
  }
  for (const row of readRows(chat, 'SELECT * FROM messages ORDER BY position')) {
    rows.push(['turn', String(row.id), String(row.timestamp), { conversation: row.conversation,
      input: row.text, reply: row.reply, legacy_photo_count: Number(row.image_count) }])
    counts.turn = (counts.turn ?? 0) + 1
    const images: { type: string, data: string }[] = row.images ? JSON.parse(String(row.images)) : []
    const photo = images.find(image =>
      ['image/jpeg', 'image/png', 'image/webp'].includes(image.type) &&
      Buffer.byteLength(image.data, 'base64') > 0 && Buffer.byteLength(image.data, 'base64') <= 5 * 1024 * 1024)
    if (photo) {
      rows.push(['photo', String(row.id), '', { mime: photo.type, bytes: photo.data }])
      counts.photo = (counts.photo ?? 0) + 1
    }
    warnings.discardedPhotos += Math.max(0, Number(row.image_count) - Number(Boolean(photo)))
  }
  const lines = ['soxin_csv_v1,id,date,data_json', ...rows.map(([type, id, date, data]) =>
    [type, id, date, JSON.stringify(data)].map(cell => '"' + cell.replaceAll('"', '""') + '"').join(','))]
  const totals = { income: {} as Record<string, number>, expense: {} as Record<string, number> }
  for (const kind of ['income', 'expense'] as const) {
    for (const row of snapshot[kind]) {
      const currency = String(row.currency)
      totals[kind][currency] = (totals[kind][currency] ?? 0) + Number(row.amountMinor)
    }
  }
  return { csv: '\uFEFF' + lines.join('\r\n'), counts, totals, warnings, exportedRows: rows.length }
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  const [source, output, snapshot, timezone] = process.argv.slice(2)
  if (!source || !output || !/\.csv$/i.test(output)) {
    process.stderr.write('Usage: node legacy/export-mobile.ts <legacy-data-directory> <new-file.csv> [csv-snapshot-directory] [timezone]\n')
    process.exitCode = 1
  } else if (!existsSync(source)) {
    process.stderr.write('The legacy data directory does not exist.\n')
    process.exitCode = 1
  } else {
    try {
      const { csv, ...report } = buildMobileCsv(resolve(source), snapshot ? resolve(snapshot) : undefined, timezone)
      if (Buffer.byteLength(csv) > 100 * 1024 * 1024) throw new Error('The export exceeds the mobile import size limit')
      writeFileSync(resolve(output), csv, { flag: 'wx', mode: 0o600 })
      process.stdout.write(JSON.stringify(report, null, 2) + '\n')
    } catch (error) {
      process.stderr.write('Export failed: ' + (error instanceof Error ? error.message : 'Unknown error') + '\n')
      process.exitCode = 1
    }
  }
}
