import { randomUUID } from 'node:crypto'
import type { DatabaseSync } from 'node:sqlite'
import { defaultProfileFields, defaultProfileTags, profileAliasKey, profileFieldSchema } from '../shared/profile-fields.ts'
import { fieldKey } from '../shared/records.ts'
import type { ProfileLabel, ProfileLabelKind } from '../shared/profile-fields.ts'

const directories = {
  field: { catalog: 'profile_fields', aliases: 'profile_field_aliases', defaults: defaultProfileFields },
  tag: { catalog: 'profile_tags', aliases: 'profile_tag_aliases', defaults: defaultProfileTags },
} as const
type LabelRow = { id: string, en: string, zh: string }
type ProfileRow = { id: string, field_key: string, field: string, archived: number }
export class ProfileFieldConflict extends Error {}

export function profileLabelId(db: DatabaseSync, kind: ProfileLabelKind, value: string) {
  const { aliases } = directories[kind]
  return db.prepare('SELECT label_id FROM ' + aliases + ' WHERE alias_key = ?').get(profileAliasKey(value))?.label_id as string | undefined
}

export function profileLabels(db: DatabaseSync, kind: ProfileLabelKind) {
  const { catalog, aliases: aliasTable } = directories[kind]
  const rows = db.prepare('SELECT id, en, zh FROM ' + catalog + ' ORDER BY en COLLATE NOCASE').all() as LabelRow[]
  const synonyms = db.prepare('SELECT label_id, label FROM ' + aliasTable + ' ORDER BY label COLLATE NOCASE').all()
  const aliases = new Map<string, string[]>()
  for (const row of synonyms) {
    const id = String(row.label_id)
    const values = aliases.get(id) ?? []
    values.push(String(row.label))
    aliases.set(id, values)
  }
  const registered: ProfileLabel[] = rows.map(({ id, en, zh }) => {
    const identity = new Set([id, en, zh, en + ' / ' + zh, zh + ' / ' + en].map(profileAliasKey))
    return { id, en, zh, aliases: (aliases.get(id) ?? []).filter(name => !identity.has(profileAliasKey(name))) }
  })
  const expression = `json_extract(data, '$.${kind}')`
  const assigned = new Set(registered.map(row => row.id))
  const unlisted = new Map<string, ProfileLabel>()
  const column = kind === 'field' ? 'field_key' : expression
  const rowsWithLabel = db.prepare(`SELECT ${column} AS key, min(${expression}) AS label
    FROM profile GROUP BY ${column} ORDER BY label COLLATE NOCASE`).all()
  for (const row of rowsWithLabel) {
    const id = fieldKey(String(row.key))
    if (!assigned.has(id) && !unlisted.has(id)) unlisted.set(id, { id, en: null, zh: null, aliases: [String(row.label)] })
  }
  return registered.concat([...unlisted.values()])
}

function aliasIndex(db: DatabaseSync, kind: ProfileLabelKind) {
  return new Map(db.prepare('SELECT alias_key, label_id FROM ' + directories[kind].aliases).all()
    .map(row => [String(row.alias_key), String(row.label_id)]))
}

function rekeyProfileFields(db: DatabaseSync, preferRegistered: boolean) {
  const rows = db.prepare(`SELECT id, field_key, json_extract(data, '$.field') AS field, archived
    FROM profile ORDER BY updated_at DESC, created_at DESC, id`).all() as ProfileRow[]
  const aliases = aliasIndex(db, 'field')
  const groups = new Map<string, ProfileRow[]>()
  for (const row of rows) {
    const id = aliases.get(profileAliasKey(row.field))
    if (!id) continue
    const same = groups.get(id) ?? []
    same.push(row)
    groups.set(id, same)
  }

  const archive = db.prepare(`UPDATE profile SET revision = revision + 1,
    data = json_set(data, '$.archived', json('true')) WHERE id = ?`)
  const rekey = db.prepare(`UPDATE profile SET field_key = ?, data = json_set(data, '$.field', ?),
    revision = revision + 1 WHERE id = ?`)
  for (const [id, group] of groups) {
    const current = group.filter(row => !row.archived)
    const registered = preferRegistered ? current.find(row => row.field_key === id && row.field === id) : undefined
    const winner = registered ?? current[0]
    // Free the unique current slot before moving any current row to its new key.
    for (const row of current) {
      if (row !== winner) archive.run(row.id)
    }
    for (const row of group) {
      if (row.field_key !== id || row.field !== id) rekey.run(id, id, row.id)
    }
  }
}

function rekeyProfileTags(db: DatabaseSync) {
  const aliases = aliasIndex(db, 'tag')
  const current = db.prepare("SELECT id, json_extract(data, '$.tag') AS tag FROM profile").all()
  const update = db.prepare("UPDATE profile SET revision = revision + 1, data = json_set(data, '$.tag', ?) WHERE id = ?")
  for (const row of current) {
    const label = String(row.tag)
    const id = aliases.get(profileAliasKey(label))
    if (id && label !== id) update.run(id, row.id)
  }
}

function writeLabel(db: DatabaseSync, kind: ProfileLabelKind, label: { id: string, en: string, zh: string, aliases: string[] }) {
  const { catalog, aliases: aliasTable } = directories[kind]
  const { id, en, zh, aliases } = label
  const candidates = [id, en, zh, en + ' / ' + zh, zh + ' / ' + en, ...aliases]
  for (const name of candidates) {
    const owner = profileLabelId(db, kind, name)
    if (owner && owner !== id) throw new ProfileFieldConflict('This label or alias already belongs to a profile ' + kind + '. Choose it in the directory.')
  }

  db.prepare(`INSERT INTO ${catalog} VALUES (?, ?, ?)
    ON CONFLICT(id) DO UPDATE SET en = excluded.en, zh = excluded.zh`).run(id, en, zh)
  const add = db.prepare('INSERT OR IGNORE INTO ' + aliasTable + ' VALUES (?, ?, ?)')
  for (const name of candidates) add.run(profileAliasKey(name), id, name)
}

export function initializeProfileFields(db: DatabaseSync) {
  for (const kind of ['field', 'tag'] as const) {
    const { catalog, aliases, defaults } = directories[kind]
    db.exec(`
      CREATE TABLE ${catalog} (id TEXT PRIMARY KEY, en TEXT NOT NULL, zh TEXT NOT NULL) STRICT;
      CREATE TABLE ${aliases} (
        alias_key TEXT PRIMARY KEY, label_id TEXT NOT NULL REFERENCES ${catalog}(id), label TEXT NOT NULL
      ) STRICT;
    `)
    for (const label of defaults) writeLabel(db, kind, { ...label, en: label.en!, zh: label.zh! })
  }
  rekeyProfileFields(db, false)
  rekeyProfileTags(db)
}

export function saveProfileLabel(db: DatabaseSync, kind: ProfileLabelKind, input: unknown, existingId?: string) {
  const data = profileFieldSchema.parse(input)
  if (existingId && !db.prepare('SELECT id FROM ' + directories[kind].catalog + ' WHERE id = ?').get(existingId)) {
    throw new ProfileFieldConflict('Choose a registered profile ' + kind + ' to edit.')
  }
  const id = existingId ?? 'custom-' + randomUUID()
  writeLabel(db, kind, { ...data, id })
  if (kind === 'field') rekeyProfileFields(db, true)
  else rekeyProfileTags(db)
  return profileLabels(db, kind).find(label => label.id === id)!
}
