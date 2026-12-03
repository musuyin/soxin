import assert from 'node:assert/strict'
import { mkdir, mkdtemp, readFile, rm, writeFile } from 'node:fs/promises'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { test } from 'node:test'
import { pathToFileURL } from 'node:url'
import { CodexAdapter } from '../src/adapters/codex.ts'
import type { TurnInput } from '../src/memory/protocol.ts'
import { PromptFiles } from '../src/prompts/files.ts'
import { dashboardServer } from '../src/service/dashboard.ts'
import type { PromptDocument } from '../src/shared/prompts.ts'
import { RecordStore } from '../src/storage/records.ts'

test('Dashboard saves prompts by revision and Codex reloads the saved sections by role', async t => {
  const directory = await mkdtemp(join(tmpdir(), 'soxin-prompts-'))
  const promptDirectory = join(directory, 'prompts')
  const prompts = new PromptFiles(promptDirectory)
  const cli = join(directory, 'fake-codex.mjs')
  const personalityFile = join(directory, 'personality.md')
  const originalOptions = process.env.NODE_OPTIONS
  const store = new RecordStore(join(directory, 'records'))
  const server = dashboardServer({ store, prompts, directory, timezone: 'Asia/Shanghai', discordStatus: () => 'disabled', log: () => {} })
  t.after(async () => {
    if (originalOptions === undefined) delete process.env.NODE_OPTIONS
    else process.env.NODE_OPTIONS = originalOptions
    await new Promise<void>(resolve => server.close(() => resolve()))
    store.close()
    await rm(directory, { recursive: true, force: true })
  })

  const fixtures = {
    identity: '# Identity\nYou are synthetic SoXin.\n',
    personality: '# Personality\r\nUse the greeting Meadow.\r\n',
    conversation: '# Conversation\nAllow conversations to end naturally.\n',
    technical: '# Technical collaboration\nGive precise answers.\n',
    memory: '# Memory\n\n## Chat\nUse retrieved data.\n\n## Retrieval\nFind relevant meals.\n\n## Extraction\nExtract facts.\n\n## History import\nCite each source.\n',
  }
  await mkdir(promptDirectory)
  await Promise.all(Object.entries(fixtures).map(([id, content]) => writeFile(join(promptDirectory, id + '.md'), content)))
  await writeFile(cli, `
    import { readFileSync } from 'node:fs'
    const prompt = readFileSync(0, 'utf8')
    console.log(JSON.stringify({ type: 'thread.started', thread_id: '00000000-0000-0000-0000-000000000001' }))
    console.log(JSON.stringify({ type: 'item.completed', item: { type: 'agent_message', text: JSON.stringify({ prompt }) } }))
    console.log(JSON.stringify({ type: 'turn.completed' }))
    process.exit(0)
  `)
  process.env.NODE_OPTIONS = '--import=' + pathToFileURL(cli).href
  const model = { model: 'synthetic', reasoning: 'high' as const }
  const runner = new CodexAdapter({
    executable: process.execPath, timeoutMs: 5000, chat: { ...model, personalityFile }, memory: model,
  }, directory, undefined, prompts)
  const input: TurnInput = {
    sourceId: 'test', channelId: 'test', userId: 'test', timestamp: '2026-01-02T04:00:00.000Z',
    text: 'I ate rice yesterday.', images: [],
  }
  const calendar = { today: '2026-01-02', yesterday: '2026-01-01', tomorrow: '2026-01-03', timezone: 'Asia/Shanghai' }
  await writeFile(personalityFile, 'Use the greeting Alpine.')
  const [reply, retrieval, extraction, history] = await Promise.all([
    runner.reply(input, []), runner.retrieve(input, calendar), runner.extract(input, calendar),
    runner.extractHistory([{ index: 1, conversation: 1, role: 'user', text: input.text, timestamp: input.timestamp, calendar }],
      new AbortController().signal),
  ])

  const chat = (JSON.parse(reply.text) as { prompt: string }).prompt
  assert.match(chat, /^# Identity$/m)
  assert.match(chat, /Allow conversations to end naturally/)
  assert.match(chat, /^# Technical collaboration$/m)
  assert.match(chat, /Use the greeting Meadow/)
  assert.match(chat, /Use the greeting Alpine/)
  assert.match(chat, /Current owner message \(JSON string\):\n"I ate rice yesterday\."/)
  assert.deepEqual([...chat.matchAll(/^## Memory — (.+)$/gm)].map(match => match[1]), ['Chat'])
  for (const [result, section] of [[retrieval, 'Retrieval'], [extraction, 'Extraction'], [history, 'History import']] as const) {
    const { prompt } = result as { prompt: string }
    assert.deepEqual([...prompt.matchAll(/^## Memory — (.+)$/gm)].map(match => match[1]), [section])
    assert.doesNotMatch(prompt, /Alpine|Meadow|Allow conversations to end naturally|^# Technical collaboration$/m)
  }

  await new Promise<void>(resolve => server.listen(0, '127.0.0.1', resolve))
  const address = server.address()
  assert.ok(address && typeof address !== 'string')
  const root = 'http://127.0.0.1:' + address.port + '/api/prompts/'
  const get = async (id: string) => {
    const result = await fetch(root + id)
    assert.equal(result.status, 200)
    return await result.json() as PromptDocument
  }
  const put = (id: string, document: PromptDocument) => fetch(root + id, {
    method: 'PUT', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify(document),
  })

  const personality = await get('personality')
  const path = join(promptDirectory, 'personality.md')
  assert.equal(await readFile(path, 'utf8'), fixtures.personality)
  const updated = personality.content.replace('Meadow', 'Orchard')
  const save = await put('personality', { ...personality, content: updated })
  assert.equal(save.status, 200)
  const saved = await save.json() as PromptDocument
  assert.equal(saved.content, updated)
  assert.notEqual(saved.revision, personality.revision)
  assert.equal(await readFile(path, 'utf8'), updated.replace(/\n/g, '\r\n'))
  assert.equal((await put('personality', { ...personality, content: 'A stale draft.' })).status, 409)
  assert.deepEqual(await get('personality'), saved)

  await writeFile(personalityFile, 'Use the greeting Harbor.')
  const resumed = (JSON.parse((await runner.reply(input, [], reply.sessionId)).text) as { prompt: string }).prompt
  assert.match(resumed, /Use the greeting Orchard/)
  assert.match(resumed, /Use the greeting Harbor/)
  assert.doesNotMatch(resumed, /Use the greeting Alpine|Use the greeting Meadow/)

  await writeFile(path, '# Personality\nExternal edit.\n')
  assert.equal((await put('personality', { ...saved, content: 'Draft based on the old file.' })).status, 409)
  assert.equal((await get('personality')).content, '# Personality\nExternal edit.\n')

  const memory = await get('memory')
  assert.equal((await put('memory', { ...memory, content: 'Missing the required sections.' })).status, 400)
  assert.deepEqual(await get('memory'), memory)
  assert.equal((await put('memory', { ...memory, content: memory.content.replace('Find relevant meals.', 'Find saved workouts.') })).status, 200)
  const refreshed = await runner.retrieve(input, calendar) as { prompt: string }
  assert.match(refreshed.prompt, /Find saved workouts/)
  assert.doesNotMatch(refreshed.prompt, /Find relevant meals/)
})
