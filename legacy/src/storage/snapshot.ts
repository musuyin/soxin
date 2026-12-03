import type { DatabaseSync } from 'node:sqlite'
import { domains, fieldKey } from '../shared/records.ts'
import type { Domain } from '../shared/records.ts'
import { profileAliasKey } from '../shared/profile-fields.ts'
import { profileLabelId } from './profile-fields.ts'
import { emptySnapshot, validateSnapshot } from '../sync/snapshot.ts'
import type { Collection, Marker, Snapshot } from '../sync/snapshot.ts'
import { transaction } from './sqlite.ts'

export type LocalSnapshot = { records: Snapshot; markers: Marker[] }
type Databases = Map<Domain, DatabaseSync>
const recordTables = (domain: Domain) =>
  domain === 'finance' ? (['income', 'expense'] as const) : [domain as Exclude<Domain, 'finance'>]

export function exportRecords(dbs: Databases): LocalSnapshot {
  const records = emptySnapshot(),
    markers: Marker[] = []
  for (const domain of domains) {
    const db = dbs.get(domain)!
    for (const table of recordTables(domain)) {
      records[table] = db
        .prepare('SELECT * FROM ' + table + ' ORDER BY id')
        .all()
        .map((row) => {
          const data = JSON.parse(String(row.data))
          delete data.kind
          return {
            id: String(row.id),
            createdAt: row.created_at,
            updatedAt: row.updated_at,
            revision: row.revision,
            ...data,
          }
        })
    }
    for (const marker of db.prepare('SELECT * FROM applied ORDER BY source_id,proposal_index').all()) {
      markers.push({ domain, ...marker } as Marker)
    }
  }
  const db = dbs.get('profile')!
  for (const kind of ['field', 'tag'] as const) {
    const coll = kind === 'field' ? 'fields' : 'tags'
    const aliases = db.prepare(
      'SELECT label FROM profile_' + kind + '_aliases WHERE label_id=? ORDER BY label',
    )
    records[coll] = db
      .prepare('SELECT * FROM profile_' + coll + ' ORDER BY id')
      .all()
      .map((row) => ({
        id: String(row.id),
        en: row.en,
        zh: row.zh,
        aliases: aliases.all(row.id).map((alias) => String(alias.label)),
      }))
  }
  return { records, markers }
}

// Restore only into an unpublished projection or fresh migration target.
export function restoreRecords(dbs: Databases, snapshot: LocalSnapshot) {
  validateSnapshot(snapshot.records)
  for (const domain of domains) {
    const db = dbs.get(domain)!
    transaction(db, () => {
      if (domain === 'profile') {
        for (const kind of ['field', 'tag'] as const) {
          const coll = kind === 'field' ? 'fields' : 'tags'
          db.exec('DELETE FROM profile_' + kind + '_aliases; DELETE FROM profile_' + coll)
          const add = db.prepare('INSERT INTO profile_' + coll + ' VALUES (?,?,?)')
          const alias = db.prepare('INSERT INTO profile_' + kind + '_aliases VALUES (?,?,?)')
          for (const row of snapshot.records[coll]) {
            add.run(row.id, String(row.en), String(row.zh))
            for (const name of row.aliases as string[]) alias.run(profileAliasKey(name), row.id, name)
            for (const name of [row.id, row.en, row.zh, row.en + ' / ' + row.zh, row.zh + ' / ' + row.en]) {
              if (profileLabelId(db, kind, String(name)) !== row.id)
                throw Error('Incomplete profile directory')
            }
          }
        }
      }
      for (const table of recordTables(domain)) {
        db.exec('DELETE FROM ' + table)
        const columns = domain === 'profile' ? ',field_key' : ''
        const sql =
          'INSERT INTO ' +
          table +
          ' (id,created_at,updated_at,revision,data' +
          columns +
          ') VALUES (?,?,?,?,?' +
          (columns ? ',?' : '') +
          ')'
        const insert = db.prepare(sql)
        for (const row of snapshot.records[table as Collection]) {
          const { id, createdAt, updatedAt, revision, ...data } = row
          const key =
            domain === 'profile'
              ? [profileLabelId(db, 'field', String(data.field)) ?? fieldKey(String(data.field))]
              : []
          insert.run(
            id,
            String(createdAt),
            String(updatedAt),
            Number(revision),
            JSON.stringify(domain === 'finance' ? { kind: table, ...data } : data),
            ...key,
          )
        }
      }
      db.exec('DELETE FROM applied')
      const insert = db.prepare('INSERT INTO applied VALUES (?,?,?)')
      for (const marker of snapshot.markers.filter((row) => row.domain === domain))
        insert.run(marker.source_id, marker.proposal_index, marker.outcome)
    })
  }
}
