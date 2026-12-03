import assert from 'node:assert/strict'
import { spawn } from 'node:child_process'
import { randomUUID } from 'node:crypto'
import { once } from 'node:events'
import { existsSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { createInterface } from 'node:readline'
import { test } from 'node:test'
import { admitted, splitReply } from '../src/adapters/discord.ts'
import { dashboardChat } from '../src/adapters/dashboard-chat.ts'
import { RunnerFailure } from '../src/memory/protocol.ts'
import { ChannelQueue } from '../src/memory/turns.ts'
import { dashboardServer } from '../src/service/dashboard.ts'
import { fixtureStore } from './fixture-store.ts'
import { DashboardChatStore } from '../src/storage/dashboard-chat.ts'

test('Discord admission requires both owner and channel, and reply splitting keeps Unicode intact', () => {
  const config = { allowedUser: 'owner', allowedChannels: ['soxin'] }
  assert.ok(admitted(config, 'owner', 'soxin'))
  assert.ok(!admitted(config, 'other', 'soxin'))
  assert.ok(!admitted(config, 'owner', 'other'))
  const text = 'x'.repeat(1999) + '🍚' + 'y'.repeat(2010)
  const parts = splitReply(text)
  assert.ok(parts.every(part => part.length <= 2000))
  assert.equal(parts.join(''), text)
})

test('Dashboard chat preserves long photo turns and retries without enqueuing duplicates', { timeout: 20_000 }, async t => {
  const directory = mkdtempSync(join(tmpdir(), 'soxin-chat-'))
  const store = fixtureStore(directory)
  let transcripts = new DashboardChatStore(directory)
  const queue = new ChannelQueue()
  const text = 'A synthetic meal report.\n'.repeat(250)
  const photo = 'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+jRZkAAAAASUVORK5CYII='
  let release = () => {}
  const blocked = new Promise<void>(resolve => { release = resolve })
  const imagePaths: string[] = []
  const inputs: { sourceId: string, channelId: string, timestamp: string, text: string }[] = []
  const chat = dashboardChat(transcripts, {
    async handle(input) {
      inputs.push(input)
      assert.equal(input.images.length, 1)
      imagePaths.push(input.images[0])
      assert.equal(readFileSync(input.images[0]).toString('base64'), photo)
      if (inputs.length === 1) {
        await blocked
        throw new RunnerFailure('Synthetic failure.')
      }
      return { text: 'Synthetic answer.', warning: 'Synthetic warning.' }
    },
  }, queue, () => {})
  const server = dashboardServer({ chat, store, directory, timezone: 'UTC', discordStatus: () => 'disabled', log: () => {} })
  await new Promise<void>(resolve => server.listen(0, '127.0.0.1', resolve))
  const address = server.address()
  assert.ok(address && typeof address !== 'string')
  const url = 'http://127.0.0.1:' + address.port + '/api/chat/conversations'
  t.after(async () => {
    release()
    await queue.drain()
    await new Promise<void>(resolve => server.close(() => resolve()))
    transcripts.close()
    store.close()
    rmSync(directory, { recursive: true, force: true })
  })

  const post = (path: string, body: unknown) => fetch(url + path, {
    method: 'POST', headers: { 'content-type': 'application/json' }, body: JSON.stringify(body),
  })
  const created = await post('', {})
  assert.equal(created.status, 201)
  const { id: conversation } = await created.json()
  const path = '/' + conversation
  const id = randomUUID()
  const body = { id, text, images: [{ type: 'image/png', data: photo }] }
  const history = async () => (await (await fetch(url + path)).json()).turns
  assert.equal((await post(path, { ...body, images: [{ type: 'image/jpeg', data: photo }] })).status, 400)
  assert.equal((await post(path, body)).status, 202)
  assert.equal((await post(path, body)).status, 202)
  assert.equal((await post(path, { ...body, id: randomUUID() })).status, 409)
  assert.deepEqual((await history()).map((turn: { status: string }) => turn.status), ['pending'])
  release()
  await queue.drain()
  assert.equal((await history())[0].status, 'failed')
  assert.ok(!existsSync(imagePaths[0]))

  assert.equal((await post(path + '/' + id + '/retry', {})).status, 202)
  await queue.drain()
  assert.equal(inputs.length, 2)
  assert.equal(inputs[0].sourceId, 'dashboard:' + id)
  assert.equal(inputs[0].channelId, 'dashboard:' + conversation)
  assert.equal(inputs[0].timestamp, inputs[1].timestamp)
  assert.equal(inputs[1].text, text)
  assert.ok(imagePaths.every(image => !existsSync(image)))
  const [reply] = await history()
  assert.equal(reply.status, 'complete')
  assert.equal(reply.reply, 'Synthetic answer.')
  assert.equal(reply.warning, 'Synthetic warning.')
  assert.equal(reply.imageCount, 1)
  assert.equal(reply.text, text)
  assert.ok(!('images' in reply))
  transcripts.close()
  transcripts = new DashboardChatStore(directory)
  assert.deepEqual(JSON.parse(JSON.stringify(transcripts.history(conversation).turns)), [reply])
})

test('Dashboard HTTP and stdio MCP share data and revision checks without model runners', { timeout: 20_000 }, async t => {
  const directory = mkdtempSync(join(tmpdir(), 'soxin-transports-'))
  const config = JSON.parse(readFileSync('soxin.example.json', 'utf8'))
  config.dataDirectory = directory
  const configPath = join(directory, 'test-config.json')
  writeFileSync(configPath, JSON.stringify(config))
  const store = fixtureStore(directory)
  const server = dashboardServer({
    store, directory, timezone: config.timezone, discordStatus: () => 'disabled',
    log: () => {},
  })
  await new Promise<void>(resolve => server.listen(0, '127.0.0.1', resolve))
  const address = server.address()
  assert.ok(address && typeof address !== 'string')
  const base = 'http://127.0.0.1:' + address.port
  const child = spawn(process.execPath, ['src/adapters/mcp.ts'], { env: { ...process.env, SOXIN_CONFIG: configPath } })
  const closed = once(child, 'close')
  const lines = createInterface({ input: child.stdout })
  const responses = new Map<number, (reply: any) => void>()
  lines.on('line', line => {
    const response = JSON.parse(line)
    responses.get(response.id)?.(response)
    responses.delete(response.id)
  })
  t.after(async () => {
    lines.close()
    child.stdin.end()
    await closed
    await new Promise<void>(resolve => server.close(() => resolve()))
    store.close()
    rmSync(directory, { recursive: true, force: true })
  })

  let id = 0
  function rpc(method: string, params: unknown = {}) {
    const request = ++id
    return new Promise<any>(resolve => {
      responses.set(request, resolve)
      child.stdin.write(JSON.stringify({ jsonrpc: '2.0', id: request, method, params }) + '\n')
    })
  }
  const init = await rpc('initialize', { protocolVersion: '2025-11-25', capabilities: {}, clientInfo: { name: 'soxin-test', version: '1' } })
  assert.equal(init.result.serverInfo.name, 'soxin-records')
  child.stdin.write('{"jsonrpc":"2.0","method":"notifications/initialized"}\n')
  const listed = await rpc('tools/list')
  assert.deepEqual(listed.result.tools.map((tool: { name: string }) => tool.name).sort(),
    ['create_record', 'delete_record', 'get_record', 'list_profile_fields', 'list_records', 'update_record'])
  const call = async (name: string, args: unknown) => (await rpc('tools/call', { name, arguments: args })).result

  const raw = await fetch(base + '/api/overview')
  assert.equal((await raw.json()).discord, 'disabled')
  const meal = { mealDate: '2026-01-01', mealType: 'Dinner', description: 'Noodles', calories: null }
  const { structuredContent } = await call('create_record', { domain: 'diet', data: meal })
  const { id: entryId, revision } = structuredContent.result
  const url = base + '/api/records/diet/' + entryId
  const read = await fetch(url)
  assert.deepEqual((await read.json()).data, meal)
  const write = await fetch(url, {
    method: 'PUT', headers: { 'content-type': 'application/json' },
    body: JSON.stringify({ revision, data: { ...meal, calories: 310 } }),
  })
  assert.equal(write.status, 200)
  const stale = await call('update_record', { domain: 'diet', id: entryId, revision, data: { ...meal, calories: 900 } })
  assert.equal(stale.isError, true)
  const fresh = await call('get_record', { domain: 'diet', id: entryId })
  assert.equal(fresh.structuredContent.result.data.calories, 310)
  const found = await call('list_records', { domain: 'diet', filters: { from: '2026-01-01', to: '2026-01-01' } })
  assert.equal(found.structuredContent.result.length, 1)
  const removed = await call('delete_record', { domain: 'diet', id: entryId, revision: fresh.structuredContent.result.revision })
  assert.equal(removed.structuredContent.result.deleted, true)
  assert.equal((await fetch(url)).status, 404)
  assert.equal((await fetch(base + '/api/overview', { headers: { origin: 'http://example.invalid' } })).status, 403)
})
test('offline photos and conversation order survive a restart and repeated reconnect',async t=>{
  const directory=mkdtempSync(join(tmpdir(),'soxin-outbox-'))
  let store=new DashboardChatStore(directory)
  t.after(()=>{store.close();rmSync(directory,{recursive:true,force:true})})
  const queue=new ChannelQueue()
  const seen:string[]=[]
  const photo='iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+jRZkAAAAASUVORK5CYII='
  const adapter=()=>dashboardChat(store,{async handle(input){
    seen.push(input.sourceId)
    assert.equal(readFileSync(input.images[0]).toString('base64'),photo)
    return {text:'Received'}
  }},queue,()=>{})
  const conversation=store.create().id
  const ids=[randomUUID(),randomUUID()]
  for(const id of ids) adapter().send(conversation,{id,text:'Synthetic photo',offline:true,images:[{type:'image/png',data:photo}]})
  const original=store.history(conversation).turns
  assert.deepEqual(original.map(r=>r.status),['offline','offline'])
  store.close()
  store=new DashboardChatStore(directory)
  store.recoverInterrupted()
  const chat=adapter()
  chat.resume();chat.resume()
  await queue.drain()
  assert.deepEqual(seen,ids.map(id=>'dashboard:'+id))
  assert.deepEqual(store.history(conversation).turns.map(r=>[r.id,r.timestamp,r.status]),original.map(r=>[r.id,r.timestamp,'complete']))
})
