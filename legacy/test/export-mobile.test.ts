import assert from 'node:assert/strict'
import { mkdtempSync, rmSync, writeFileSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { DatabaseSync } from 'node:sqlite'
import { test } from 'node:test'
import { buildMobileCsv } from '../export-mobile.ts'
import { encode } from '../src/sync/snapshot.ts'

test('mobile export preserves SQLite finance totals, chat and private source files', () => {
  const dir = mkdtempSync(join(tmpdir(), 'soxin-mobile-'))
  const stamp = '2026-09-01T00:00:00.000Z'
  try {
    const finance = new DatabaseSync(join(dir, 'finance.sqlite'))
    for (const name of ['expense', 'income']) {
      finance.exec('CREATE TABLE ' + name + '(id TEXT, created_at TEXT, updated_at TEXT, revision INTEGER, data TEXT)')
    }
    const insert = finance.prepare('INSERT INTO expense VALUES (?, ?, ?, ?, ?)')
    insert.run('total', stamp, stamp, 1, JSON.stringify({
      month: '2026-09', currency: 'CNY', amountMinor: 1250,
      details: [{ label: 'Lunch', amountMinor: 1000 }, { label: 'Other', amountMinor: null }],
    }))
    insert.run('overallocated', stamp, stamp, 1, JSON.stringify({
      month: '2026-08', currency: 'CNY', amountMinor: 700,
      details: [{ label: 'Lunch', amountMinor: 900 }],
    }))
    finance.close()

    const chat = new DatabaseSync(join(dir, 'dashboard-chat.sqlite'))
    chat.exec('CREATE TABLE conversations(id TEXT, title TEXT, updated_at TEXT); ' +
      'CREATE TABLE messages(position INTEGER, id TEXT, conversation TEXT, timestamp TEXT, text TEXT, reply TEXT, image_count INTEGER, images TEXT)')
    chat.prepare('INSERT INTO conversations VALUES (?,?,?)').run('conversation-id', 'Synthetic', stamp)
    chat.prepare('INSERT INTO messages VALUES (1,?,?,?,?,?,?,?)').run(
      'turn-id', 'conversation-id', stamp, 'A synthetic message', 'Synthetic answer', 1, null,
    )
    chat.close()

    const result = buildMobileCsv(dir)
    assert.equal(result.exportedRows, 5)
    assert.equal(result.counts.expense, 2)
    assert.equal(result.totals.expense.CNY, 1950)
    assert.equal(result.warnings.overallocatedMonths, 1)
    assert.equal(result.warnings.discardedPhotos, 1)
    const amounts = [...result.csv.matchAll(/""minor"":(\d+)/g)].map(match => Number(match[1]))
    assert.deepEqual(amounts, [1000, 250, 700])
    assert.match(result.csv, /Synthetic answer/)
    assert.equal(buildMobileCsv(dir).csv, result.csv)
  } finally {
    rmSync(dir, { recursive: true, force: true })
  }
})

test('mobile export converts a selected CSV snapshot and reports an unmapped meal slot', () => {
  const dir = mkdtempSync(join(tmpdir(), 'soxin-snapshot-'))
  try {
    const stamp = '2026-09-01T00:00:00.000Z'
    writeFileSync(join(dir, 'diet.csv'), encode('diet', [{
      id: 'meal', createdAt: stamp, updatedAt: stamp, revision: 1,
      mealDate: '2026-08-31', mealType: 'Brunch', description: 'Synthetic meal', calories: null,
    }]))
    const result = buildMobileCsv(dir, dir)
    assert.equal(result.warnings.unknownMealSlots, 1)
    assert.equal(result.exportedRows, 1)
    assert.match(result.csv, /2026-08-31/)
    assert.match(result.csv, /legacy_slot.*Brunch/)
  } finally {
    rmSync(dir, { recursive: true, force: true })
  }
})
