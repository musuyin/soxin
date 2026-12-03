import assert from 'node:assert/strict'
import { mkdtempSync, rmSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { test } from 'node:test'
import { setTimeout as pause } from 'node:timers/promises'
import { importChunks, importTimestamp, normalizeImportFile } from '../src/memory/import-input.ts'
import { HistoryImporter } from '../src/memory/importer.ts'
import { RunnerFailure } from '../src/memory/protocol.ts'
import type { HistoryRunner } from '../src/memory/protocol.ts'
import { fixtureStore } from './fixture-store.ts'
import { ImportStore } from '../src/storage/imports.ts'
import { dashboardServer } from '../src/service/dashboard.ts'

const timezone = 'Asia/Shanghai'
const report = {
  name: 'test-folder/example.json',
  text: JSON.stringify({
    metadata: { title: 'Example export' },
    messages: [
      { role: 'example-owner', say: 'Yesterday I ate beans for dinner. I once liked jasmine tea.', time: '2026/1/2, 00:30:12' },
      { role: 'ChatGPT', say: 'Example assistant suggestion.', time: '2026/1/2, 00:31:12' },
    ],
  }),
}
const profile = { domain: 'profile', field: 'Tea', tag: 'Preference', description: 'Jasmine tea' }
const meal = { domain: 'diet', target: null, mealDate: 'yesterday', mealType: 'Dinner', description: 'Beans', calories: null }
const workout = { domain: 'workout', target: null, workoutDate: 'today', part: 'Arms', description: 'Three sets' }
const finance = {
  domain: 'finance', kind: 'expense', month: '2026-01', currency: 'CNY', basis: 'monthly-total', total: '12.00', details: [],
}

async function settled(importer: HistoryImporter, id: string) {
  for (let attempt = 0; attempt < 100; attempt++) {
    const result = importer.get(id)!
    if (['review', 'failed', 'saved'].includes(result.job.status)) return result
    await pause(5)
  }
  throw new Error('Import did not settle')
}

test('normalizes named JSON authors, ChatGPT branches, text headings and long messages', () => {
  const messages = normalizeImportFile(report, timezone)
  assert.deepEqual(messages.map(message => message.role), ['user', 'assistant'])
  assert.equal(messages[0].source.timestamp, '2026-01-01T16:30:12.000Z')
  assert.equal(importTimestamp('2026-01-02T01:00:00+08:00', timezone), '2026-01-01T17:00:00.000Z')
  assert.equal(importTimestamp('2026/02/30 09:00', timezone), null)

  const conversation = {
    title: 'Synthetic', current_node: 'branch2',
    mapping: {
      branch1: { message: { author: { role: 'assistant' }, content: { parts: ['Unused answer'] } } },
      root: { message: { author: { role: 'user' }, content: { parts: ['A report'] }, create_time: 1767286800 } },
      branch2: { parent: 'root', message: { author: { role: 'assistant' }, content: { parts: ['Answer'] } } },
    },
  }
  assert.deepEqual(normalizeImportFile({ name: 'conversations.json', text: JSON.stringify([conversation]) }, timezone)
    .map(message => message.text), ['A report', 'Answer'])
  const markdown = '\n[2026-01-02 00:35] **User:** Hello\n## Assistant\nReply\n'
  const turns = normalizeImportFile({ name: 'chat.md', text: markdown }, timezone)
  assert.deepEqual(turns.map(message => message.role), ['user', 'assistant'])
  assert.equal(turns[0].source.message, '2')
  assert.deepEqual(normalizeImportFile({ name: 'photo.png', text: 'PNG\u0000\u0000' }, timezone), [])
  const large = '🍲'.repeat(40_000)
  const chunks = importChunks(normalizeImportFile({ name: 'chat.txt', text: large }, timezone))
  assert.ok(chunks.length > 1)
  assert.equal(chunks.flat().map(message => message.text).join(''), large)
})

test('extracts through the dashboard API and saves only selected drafts in the shared databases', { timeout: 10000 }, async t => {
  const directory = mkdtempSync(join(tmpdir(), 'soxin-import-'))
  const records = fixtureStore(directory)
  const jobs = new ImportStore(directory)
  let calls = 0
  const runner: HistoryRunner = {
    async extractHistory(entries) {
      calls++
      assert.equal(entries[0].calendar?.yesterday, '2026-01-01')
      assert.equal(entries[1].role, 'assistant')
      return { proposals: [
        { source: 1, proposal: meal }, { source: 1, proposal: profile }, { source: 1, proposal: finance },
        { source: 1, proposal: workout }, { source: 2, proposal: { ...meal, description: 'Inferred by assistant' } },
      ] }
    },
  }
  const importer = new HistoryImporter(jobs, records, runner, timezone, () => {})
  const server = dashboardServer({ store: records, directory, timezone, log: () => {}, discordStatus: () => 'disabled', importer })
  await new Promise<void>(resolve => server.listen(0, '127.0.0.1', resolve))
  const address = server.address()
  assert.ok(address && typeof address === 'object')
  t.after(async () => {
    await new Promise<void>(resolve => server.close(() => resolve()))
    await importer.close()
    jobs.close()
    records.close()
    rmSync(directory, { recursive: true, force: true })
  })
  const base = 'http://127.0.0.1:' + address.port + '/api/imports'
  const post = (path: string, body: unknown) => fetch(base + path, {
    method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify(body),
  })

  const original = records.create('profile', { field: 'Tea', tag: 'Preference', description: 'Oolong', archived: false })
  const total = records.create('finance', { kind: 'expense', month: '2026-01', currency: 'CNY', amountMinor: 2300, details: [] })
  const response = await post('', { files: [report, { ...report, name: 'another-copy.json' }] })
  assert.equal(response.status, 202)
  const created = await response.json()
  const { job, drafts } = await settled(importer, created.id)
  assert.equal(job.files, 1)
  assert.equal(job.drafts, 4)
  assert.equal(drafts[0].source.timestamp, '2026-01-01T16:30:12.000Z')
  assert.equal(records.count('diet'), 0)
  assert.equal(records.count('profile'), 1)

  const saved = await post('/' + job.id + '/save', { ids: drafts.filter(draft => draft.domain !== 'workout').map(draft => draft.id) })
  assert.equal(saved.status, 200)
  const result = await saved.json()
  assert.equal(result.drafts.find((draft: { domain: string }) => draft.domain === 'finance').outcome, 'conflict')
  assert.deepEqual(records.list('diet')[0].data, { mealDate: '2026-01-01', mealType: 'Dinner', description: 'Beans', calories: null })
  assert.equal(records.list('profile')[0].id, original.id)
  assert.equal(records.list('profile', { history: 'archived' })[0].data.description, 'Jasmine tea')
  assert.equal(records.get('finance', total.id)?.data.amountMinor, 2300)
  assert.equal(records.count('workout'), 0)
  assert.equal((await (await post('', { files: [report] })).json()).id, job.id)
  assert.equal(calls, 1)
  assert.equal((await (await fetch(base)).json())[0].status, 'saved')
})

test('failed Luna work survives restart and only failed chunks are retried', async t => {
  const directory = mkdtempSync(join(tmpdir(), 'soxin-import-retry-'))
  const records = fixtureStore(directory)
  let jobs = new ImportStore(directory)
  let importer = new HistoryImporter(jobs, records, {
    async extractHistory() { throw new RunnerFailure('Synthetic model failure.') },
  }, timezone, () => {})
  t.after(async () => {
    await importer.close()
    jobs.close()
    records.close()
    rmSync(directory, { recursive: true, force: true })
  })
  const started = importer.upload([report])
  const { job } = await settled(importer, started.id)
  assert.deepEqual(job.errors, ['Synthetic model failure.'])
  assert.equal(job.status, 'failed')
  await importer.close()
  jobs.close()

  jobs = new ImportStore(directory)
  importer = new HistoryImporter(jobs, records, {
    async extractHistory() { return { proposals: [{ source: 1, proposal: meal }] } },
  }, timezone, () => {})
  importer.retry(job.id)
  const ready = await settled(importer, job.id)
  assert.equal(ready.job.failed, 0)
  assert.equal(ready.drafts.length, 1)

  // A service interruption between the selection and the records write can resume that selection.
  jobs.saveSelection(job.id, [ready.drafts[0].id])
  importer.recoverSaves()
  importer.recoverSaves()
  assert.equal(importer.get(job.id)?.job.status, 'saved')
  assert.equal(records.count('diet'), 1)
})
