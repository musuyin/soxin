import assert from 'node:assert/strict'
import { execFileSync } from 'node:child_process'
import { once } from 'node:events'
import { mkdtempSync, rmSync, writeFileSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { test } from 'node:test'
import { dashboardServer } from '../src/service/dashboard.ts'
import { CsvStore } from '../src/storage/csv-store.ts'
import { syncJob } from '../src/sync/job.ts'
import { GitMemory } from '../src/sync/git.ts'

test('Dashboard resolves competing current facts and preserves unselected remote collections', async () => {
  const root = mkdtempSync(join(tmpdir(), 'soxin-review-'))
  const remote = join(root, 'remote.git')
  execFileSync('git', ['init', '--bare', '--quiet', remote])
  const dirs = ['phone', 'desktop'].map(name => join(root, name))
  const [phone, desktop] = dirs.map(dir => {
    const store = new CsvStore(dir)
    writeFileSync(join(dir, 'csv-enabled'), '1')
    return store
  })
  const group = ['fields', 'tags', 'profile']
  const connection = { remote, branch: 'main', selected: group }
  const server = dashboardServer({ store: desktop, dataDirectory: dirs[1], directory: root, timezone: 'UTC',
    discordStatus: () => 'disabled', log: () => {} })
  try {
    const fact = { field: 'Fixture', tag: 'general', description: 'Before', archived: false }
    phone.create('profile', fact)
    const current = phone.create('profile', { ...fact, description: 'Phone' })
    const other = desktop.create('profile', { ...fact, description: 'Desktop' })
    phone.create('finance', {kind:'income',month:'2026-01',amountMinor:1250,details:[]})
    const all = {...connection, selected:[...group,'income']}
    const preview = await syncJob(dirs[0], { action:'preview',connection:all })
    await syncJob(dirs[0], {action:'apply',connection:all,token:preview.token})
    const git = (...args:string[]) => execFileSync('git',['--git-dir',remote,...args],{encoding:'utf8'}).trim()
    const incomeBlob = git('rev-parse','main:income.csv')
    writeFileSync(join(root,'index.html'),'<title>Fixture</title>')
    server.listen(0,'127.0.0.1')
    await once(server,'listening')
    const addr=server.address()
    assert(addr && typeof addr!=='string')
    const origin='http://127.0.0.1:'+addr.port
    const cookie=(await fetch(origin)).headers.get('set-cookie')!.split(';')[0]
    const post=async(data:unknown, requestOrigin=origin) => fetch(origin+'/api/sync',{method:'POST',
      headers:{origin:requestOrigin,cookie,'content-type':'application/json'},body:JSON.stringify(data)})
    assert.equal((await post({action:'status'},'https://outside.invalid')).status,403)
    const conflict=await (await post({action:'preview',connection})).json()
    assert.equal(conflict.status,'Conflicts')
    assert(conflict.history.remote.some((r:{archived:boolean})=>r.archived))
    const choices={['profile/'+other.id]:'archive-local'}
    desktop.create('diet',{mealDate:'2026-03-01',mealType:'Lunch',description:'Fixture',calories:null})
    assert.equal((await post({action:'apply',connection,token:conflict.token,choices})).status,409)
    const fresh=await (await post({action:'preview',connection})).json()
    assert.equal((await (await post({action:'apply',connection,token:fresh.token,choices})).json()).status,'Synchronized')
    await syncJob(dirs[0],{action:'background'})
    assert.equal(phone.list('profile',{field:'Fixture'})[0].id,current.id)
    assert.equal(phone.get('profile',other.id)?.data.archived,true)
    assert.equal(desktop.list('profile',{field:'Fixture',history:'all'}).length,3)
    assert.equal(desktop.count('finance'),0)
    assert.equal(git('rev-parse','main:income.csv'),incomeBlob)
  } finally {
    if(server.listening) await new Promise<void>(resolve=>server.close(()=>resolve()))
    phone.close();desktop.close();rmSync(root,{recursive:true,force:true})
  }
})

test('Git job replans a push rejected by a concurrent publication', async () => {
  const root=mkdtempSync(join(tmpdir(),'soxin-push-race-'))
  const remote=join(root,'remote.git')
  execFileSync('git',['init','--bare','--quiet',remote])
  const dirs=['a','b'].map(name=>join(root,name))
  const stores=dirs.map(dir=>{
    const s=new CsvStore(dir);writeFileSync(join(dir,'csv-enabled'),'1');return s
  })
  const connection={remote,branch:'main',selected:['diet']}
  const run=GitMemory.prototype.run
  try {
    for(const dir of dirs){
      const preview=await syncJob(dir,{action:'preview',connection})
      await syncJob(dir,{action:'apply',connection,token:preview.token})
    }
    for(const [index,s] of stores.entries()) s.create('diet',{mealDate:'2026-01-01',mealType:'Lunch',description:'Device '+index,calories:null})
    let raced=false
    GitMemory.prototype.run=async function(args,input){
      if(args[0]==='push' && !raced){
        raced=true
        assert.equal((await syncJob(dirs[1],{action:'background'})).status,'Synchronized')
      }
      return run.call(this,args,input)
    }
    assert.equal((await syncJob(dirs[0],{action:'background'})).status,'Synchronized')
    assert(raced)
    assert.equal(stores[0].count('diet'),2)
  } finally {
    GitMemory.prototype.run=run
    for(const s of stores)s.close()
    rmSync(root,{recursive:true,force:true})
  }
})

test('background sync surfaces a Git authentication failure without changing records', async () => {
  const dir = mkdtempSync(join(tmpdir(), 'soxin-auth-'))
  const store = new CsvStore(dir)
  writeFileSync(join(dir, 'csv-enabled'), '1')
  const previous = process.env.GIT_SSH_COMMAND
  try {
    process.env.GIT_SSH_COMMAND = "sh -c 'echo Permission denied >&2; exit 1' --"
    const connection = {remote: 'owner@localhost:fixture', branch: 'main', selected: ['diet']}
    const generation = store.versioned().generation
    await assert.rejects(syncJob(dir, {action: 'preview', connection}), /authentication required/)
    const state = await syncJob(dir, {action: 'status'})
    assert.equal(state.status, 'Git authentication required')
    assert.equal(store.versioned().generation, generation)
  } finally {
    if (previous === undefined) delete process.env.GIT_SSH_COMMAND
    else process.env.GIT_SSH_COMMAND = previous
    store.close()
    rmSync(dir, {recursive:true, force:true})
  }
})
