import assert from 'node:assert/strict'
import { mkdtempSync, rmSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { DatabaseSync } from 'node:sqlite'
import { test } from 'node:test'
import { RecordConflict, RecordStore } from '../src/storage/records.ts'
import { ProfileFieldConflict } from '../src/storage/profile-fields.ts'

test('bilingual fields resolve to one current value and bilingual tags can be shared', () => {
  const directory = mkdtempSync(join(tmpdir(), 'soxin-profile-labels-'))
  const store = new RecordStore(directory)
  try {
    const record = store.create('profile', { field: '姓名', tag: '个人身份', description: 'Example One', archived: false })
    const same = store.create('profile', { field: 'ＮＡＭＥ', tag: 'Identity', description: 'Example One', archived: false })
    assert.equal(same.id, record.id)
    assert.equal(same.data.field, 'name')
    assert.equal(same.data.tag, 'identity')
    assert.equal(same.profileField?.zh, '姓名')
    assert.equal(same.profileTag?.en, 'Identity')

    const changed = store.update('profile', record.id, record.revision, { ...record.data, field: 'Full Name', description: 'Example Two' })
    assert.notEqual(changed.id, record.id)
    assert.equal(store.list('profile', { field: '姓名' })[0].id, changed.id)
    assert.equal(store.list('profile', { text: '个人身份' })[0].id, changed.id)
    assert.equal(store.list('profile', { field: 'name', history: 'archived' })[0].data.description, 'Example One')
    assert.throws(() => store.update('profile', record.id, record.revision, record.data), RecordConflict)

    const other = store.create('profile', { field: '首选称呼', tag: '身份', description: 'Sample Nickname', archived: false })
    assert.equal(other.data.tag, changed.data.tag)
    assert.equal(store.count('profile'), 2)
  } finally {
    store.close()
    rmSync(directory, { recursive: true, force: true })
  }
})

test('attaches legacy labels atomically and rejects cross-field aliases', () => {
  const directory = mkdtempSync(join(tmpdir(), 'soxin-profile-alias-'))
  const store = new RecordStore(directory)
  try {
    const legacy = store.create('profile', { field: 'Old tea preference', tag: 'Old beverage tag', description: 'Jasmine', archived: false })
    const current = store.create('profile', { field: 'Favorite tea', tag: '偏好', description: 'Oolong', archived: false })
    store.saveProfileLabel('field', { en: 'Favorite tea', zh: '喜欢的茶', aliases: ['Old tea preference'] }, 'favorite-tea')
    const tag = store.saveProfileLabel('tag', { en: 'Beverages', zh: '饮品', aliases: ['Old beverage tag'] })
    assert.equal(store.list('profile', { field: 'Old tea preference' })[0].id, current.id)
    assert.equal(store.get('profile', legacy.id)?.data.archived, true)
    assert.equal(store.get('profile', legacy.id)?.profileTag?.id, tag.id)
    assert.equal(store.get('profile', current.id)?.data.tag, 'preferences')

    assert.throws(() => store.saveProfileLabel('field', {
      en: 'Sample field', zh: '示例字段', aliases: ['Another alias', '姓名'],
    }), ProfileFieldConflict)
    assert.equal(store.profileField('Another alias'), undefined)
    assert.equal(store.profileField('姓名')?.id, 'name')
  } finally {
    store.close()
    rmSync(directory, { recursive: true, force: true })
  }
})

test('upgrades the previous database and retains all values when legacy aliases collide', () => {
  const directory = mkdtempSync(join(tmpdir(), 'soxin-profile-migration-'))
  const old = new DatabaseSync(join(directory, 'profile.sqlite'))
  old.exec(`
    CREATE TABLE profile (id TEXT PRIMARY KEY, created_at TEXT NOT NULL, updated_at TEXT NOT NULL,
      revision INTEGER NOT NULL, data TEXT NOT NULL, field_key TEXT NOT NULL,
      archived INTEGER GENERATED ALWAYS AS (json_extract(data, '$.archived')) STORED) STRICT;
    CREATE UNIQUE INDEX profile_current ON profile(field_key) WHERE archived=0;
    PRAGMA user_version=1;
  `)
  const insert = old.prepare('INSERT INTO profile (id, created_at, updated_at, revision, data, field_key) VALUES (?, ?, ?, 1, ?, ?)')
  for (const [id, time, field, tag, description] of [
    ['one', '2026-01-01T00:00:00.000Z', 'Name', 'Identity', 'Example Original'],
    ['two', '2026-01-02T00:00:00.000Z', '姓名', '身份', 'Example Updated'],
    ['three', '2026-01-03T00:00:00.000Z', 'One-off label', 'One-off tag', 'Example Unmapped'],
  ]) {
    insert.run(id, time, time, JSON.stringify({ field, tag, description, archived: false }), field.toLowerCase())
  }
  old.close()

  const store = new RecordStore(directory)
  try {
    const entries = store.list('profile', { field: '姓名', history: 'all' })
    assert.equal(entries.length, 2)
    assert.equal(entries.find(entry => !entry.data.archived)?.id, 'two')
    assert.equal(entries.find(entry => entry.data.archived)?.data.description, 'Example Original')
    assert.ok(entries.every(entry => entry.data.field === 'name' && entry.data.tag === 'identity'))
    assert.equal(store.count('profile'), 2)
    assert.equal(store.get('profile', 'three')?.data.description, 'Example Unmapped')
    assert.equal(store.get('profile', 'three')?.profileTag?.en, null)
  } finally {
    store.close()
    rmSync(directory, { recursive: true, force: true })
  }
})
