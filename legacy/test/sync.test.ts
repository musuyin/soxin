import assert from 'node:assert/strict'
import { test } from 'node:test'
import { execFileSync, spawnSync } from 'node:child_process'
import { mkdtempSync, rmSync, writeFileSync } from 'node:fs'
import { join } from 'node:path'
import { tmpdir } from 'node:os'
import { CsvStore, sameSnapshot } from '../src/storage/csv-store.ts'
import { RecordStore } from '../src/storage/records.ts'
import { syncJob } from '../src/sync/job.ts'
import { decode, encode } from '../src/sync/snapshot.ts'

test('CSV migration preserves history, aliases, finance, nullable strings and applied markers', (t) => {
  const root = mkdtempSync(join(tmpdir(), 'soxin-csv-'))
  t.after(() => rmSync(root, { recursive: true, force: true }))
  const sqlite = new RecordStore(root)
  sqlite.create('profile', { field: 'Unmapped', tag: 'Test', description: 'Before', archived: false })
  sqlite.create('profile', { field: 'Unmapped', tag: 'Test', description: 'After', archived: false })
  sqlite.create('workout', { workoutDate: '2026-01-05', part: 'arms', description: 'Curl' })
  sqlite.create('finance', {
    kind: 'expense',
    month: '2026-01',
    amountMinor: 1250,
    details: [{ label: 'Fixture', amountMinor: null }],
  })
  const data = {
    event: 'Walk',
    note: 'A, "quote"\nand newline',
    eventDate: null,
    approximateTime: '',
    withWho: '',
    location: null,
  }
  sqlite.apply('activity', 'message', [{ index: 0, mutation: { domain: 'activity', data } }])
  const snapshot = sqlite.snapshot()
  sqlite.close()
  const csv = new CsvStore(root, snapshot)
  csv.close()
  const reopened = new CsvStore(root)
  try {
    assert(sameSnapshot(snapshot, reopened.versioned().snapshot))
    reopened.apply('activity', 'message', [{ index: 0, mutation: { domain: 'activity', data } }])
    assert.equal(reopened.count('activity'), 1)
    assert.deepEqual(reopened.list('activity')[0].data, data)
    const serialized = encode('activity', snapshot.records.activity)
    assert.equal(encode('activity', decode('activity', serialized)), serialized)
    assert.throws(() => decode('activity', serialized.replace('revision', 'version')))
  } finally {
    reopened.close()
  }
})

test('two devices preview, converge, resolve edit/delete, and avoid empty commits', async (t) => {
  const root = mkdtempSync(join(tmpdir(), 'soxin-git-'))
  const remote = join(root, 'shared.git')
  execFileSync('git', ['init', '--bare', '--quiet', remote])
  const a = join(root, 'a'),
    b = join(root, 'b')
  const first = new CsvStore(a),
    second = new CsvStore(b)
  t.after(() => {
    first.close()
    second.close()
    rmSync(root, { recursive: true, force: true })
  })
  for (const dir of [a, b]) writeFileSync(join(dir, 'csv-enabled'), '1')
  const data = { mealDate: '2026-01-05', mealType: 'Dinner', description: 'Rice', calories: null }
  const meal = first.create('diet', data)
  const connection = { remote, branch: 'main', selected: ['diet'] }
  async function apply(dir: string, choices = {}) {
    const preview = await syncJob(dir, { connection, action: 'preview' })
    return syncJob(dir, { connection, action: 'apply', token: preview.token, choices })
  }
  const initial = await apply(a)
  assert.equal((await apply(b)).commit, initial.commit)
  assert.deepEqual(second.get('diet', meal.id), meal)
  first.update('diet', meal.id, 1, { ...data, calories: 120 })
  second.delete('diet', meal.id, 1)
  await apply(a)
  assert.equal((await apply(b)).status, 'Conflicts')
  const resolved = await apply(b, { ['diet/' + meal.id]: 'local' })
  assert.equal((await apply(a)).commit, resolved.commit)
  assert.equal(first.count('diet'), 0)
  assert.equal((await syncJob(b, { action: 'background' })).commit, resolved.commit)
})
test('journal recovers a published commit and reconciles a newer device edit', async (t) => {
  const root = mkdtempSync(join(tmpdir(), 'soxin-journal-'))
  const dir = join(root, 'device'),
    remote = join(root, 'shared.git')
  execFileSync('git', ['init', '--bare', '--quiet', remote])
  const store = new CsvStore(dir)
  writeFileSync(join(dir, 'csv-enabled'), '1')
  t.after(() => {
    store.close()
    rmSync(root, { recursive: true, force: true })
  })
  const connection = { remote, branch: 'main', selected: ['diet'] }
  const preview = await syncJob(dir, { action: 'preview', connection })
  await syncJob(dir, { action: 'apply', connection, token: preview.token })
  const row = store.create('diet', {
    mealDate: '2026-01-01',
    mealType: 'Lunch',
    description: 'First',
    calories: null,
  })
  const killed = spawnSync(process.execPath, ['test/fixtures/interrupted-write.ts', 'push', dir])
  assert.equal(killed.status, 43, killed.stderr.toString())
  store.update('diet', row.id, 1, { ...row.data, description: 'Second' })
  await syncJob(dir, { action: 'background' })
  const text = execFileSync('git', ['--git-dir', remote, 'show', 'main:diet.csv'], { encoding: 'utf8' })
  assert.equal(decode('diet', text)[0].description, 'Second')
  assert.equal(
    execFileSync('git', ['--git-dir', remote, 'rev-list', '--count', 'main'], { encoding: 'utf8' }).trim(),
    '3',
  )
})
