import assert from 'node:assert/strict'
import { spawn, execFileSync, spawnSync } from 'node:child_process'
import { once } from 'node:events'
import { mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { test } from 'node:test'
import { createServer } from 'node:net'
import { RecordStore } from '../src/storage/records.ts'
import { CsvStore, openRecordStore } from '../src/storage/csv-store.ts'

test('migration verifies a backup and reverse copy and respects active repository clients', () => {
  const root = mkdtempSync(join(tmpdir(), 'soxin-migration-'))
  try {
    const directory = join(root, 'data'),
      config = join(root, 'config.json')
    writeFileSync(
      config,
      JSON.stringify({ ...JSON.parse(readFileSync('soxin.example.json', 'utf8')), dataDirectory: directory }),
    )
    const env = { ...process.env, SOXIN_CONFIG: config }
    const migrate = (direction: string) =>
      execFileSync(process.execPath, ['src/service/migrate.ts', direction], {
        env,
        encoding: 'utf8',
        stdio: 'pipe',
      })
    const original = openRecordStore(directory)
    const row = original.create('profile', {
      field: 'Fixture',
      tag: 'Fixture',
      description: 'original',
      archived: false,
    })
    assert.throws(() => migrate('csv'))
    original.close()
    migrate('csv')
    const csv = openRecordStore(directory)
    assert(csv instanceof CsvStore)
    const edit = csv.update('profile', row.id, row.revision, { ...row.data, description: 'revised' })
    csv.close()
    const copy = migrate('sqlite-copy').trim().split(' directory at ')[1]
    const sqlite = new RecordStore(copy)
    try {
      assert.deepEqual(sqlite.get('profile', edit.id), edit)
      assert.equal(sqlite.get('profile', row.id)?.data.archived, true)
    } finally {
      sqlite.close()
    }
  } finally {
    rmSync(root, { recursive: true, force: true })
  }
})

test('App with Discord credentials owns the directory, serves chat and releases ownership on death', async () => {
  const root = mkdtempSync(join(tmpdir(), 'soxin-modes-'))
  const probe = createServer()
  probe.listen(0, '127.0.0.1')
  await once(probe, 'listening')
  const address = probe.address()
  assert(address && typeof address !== 'string')
  await new Promise<void>((resolve) => probe.close(() => resolve()))
  const config = join(root, 'config.json')
  writeFileSync(
    config,
    JSON.stringify({
      ...JSON.parse(readFileSync('soxin.example.json', 'utf8')),
      dataDirectory: root,
      dashboardPort: address.port,
      discord: { allowedUser: '123456789012345678', allowedChannels: ['123456789012345679'] },
    }),
  )
  const env = { ...process.env, SOXIN_CONFIG: config, DISCORD_BOT_TOKEN: 'synthetic-token' }
  try {
    for (let i = 0; i < 2; i++) {
      const app = spawn(process.execPath, ['src/service/main.ts'], { env, stdio: ['ignore', 'pipe', 'pipe'] })
      const closed = once(app, 'exit')
      try {
        await new Promise<void>((resolve, reject) => {
          const timer = setTimeout(() => reject(Error('App did not start')), 10000)
          app.stdout.on('data', (b) => {
            if (b.toString().includes('Dashboard listening')) {
              clearTimeout(timer)
              resolve()
            }
          })
          app.once('exit', () => {
            clearTimeout(timer)
            reject(Error('App exited'))
          })
        })
        const url: string = 'http://127.0.0.1:' + address.port
        assert.equal((await (await fetch(url + '/api/overview')).json()).discord, 'disabled')
        assert.equal((await fetch(url + '/api/chat/conversations')).status, 200)
        assert.equal((await fetch(url + '/api/sync', { method: 'POST' })).status, 403)
        const discord = spawnSync(process.execPath, ['src/service/discord.ts'], {
          env,
          encoding: 'utf8',
          timeout: 8000,
        })
        assert.equal(discord.status, 1)
        assert.match(discord.stderr, /in use by App/)
      } finally {
        app.kill()
        await closed
      }
    }
  } finally {
    rmSync(root, { recursive: true, force: true })
  }
})

test('profile replacement is atomic across killed and competing writers', async (t) => {
  const root = mkdtempSync(join(tmpdir(), 'soxin-race-'))
  const store = new CsvStore(root)
  t.after(() => {
    store.close()
    rmSync(root, { recursive: true, force: true })
  })
  const row = store.create('profile', {
    field: 'Fixture',
    tag: 'general',
    description: 'Original',
    archived: false,
  })
  async function child(operation: string) {
    const worker = spawn(process.execPath, ['test/fixtures/interrupted-write.ts', operation, root, row.id], {
      stdio: 'ignore',
    })
    const [code] = await once(worker, 'exit')
    return code
  }
  assert.equal(await child('interrupt'), 42)
  assert.deepEqual(store.get('profile', row.id), row)
  assert.deepEqual((await Promise.all([child('edit'), child('edit')])).sort(), [0, 3])
  assert.equal(store.list('profile', { history: 'all' }).length, 2)
  assert.equal(store.get('profile', row.id)?.data.archived, true)
})

test('CSV publishes a generation when the filesystem denies hard links', (t) => {
  const root = mkdtempSync(join(tmpdir(), 'soxin-no-hardlinks-'))
  const store = new CsvStore(root)
  t.after(() => {
    store.close()
    rmSync(root, { recursive: true, force: true })
  })
  const row = store.create('profile', {
    field: 'Fixture',
    tag: 'general',
    description: 'Original',
    archived: false,
  })
  execFileSync(process.execPath, ['test/fixtures/interrupted-write.ts', 'no-hardlinks', root, row.id])
  assert.equal(store.get('profile', row.id)?.data.archived, true)
  assert.equal(store.list('profile')[0].data.description, 'Child revision')
})
