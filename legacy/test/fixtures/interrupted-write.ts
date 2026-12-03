import fs from 'node:fs'
import { syncBuiltinESMExports } from 'node:module'
import { basename } from 'node:path'
import { RecordConflict } from '../../src/storage/records.ts'
import { CsvStore } from '../../src/storage/csv-store.ts'
import { GitMemory } from '../../src/sync/git.ts'
import { syncJob } from '../../src/sync/job.ts'

const [operation, directory, id] = process.argv.slice(2)
if (operation === 'push') {
  const run = GitMemory.prototype.run
  GitMemory.prototype.run = async function (args, input) {
    const output = await run.call(this, args, input)
    if (args[0] === 'push') process.exit(43)
    return output
  }
  await syncJob(directory, { action: 'background' })
} else {
  const store = new CsvStore(directory)
  if (operation === 'no-hardlinks') {
    fs.linkSync = () => {
      throw Object.assign(Error('Hard links are unavailable'), { code: 'EACCES' })
    }
    syncBuiltinESMExports()
  }
  if (operation === 'interrupt') {
    const write = fs.writeFileSync
    fs.writeFileSync = (file, data, options) => {
      write(file, data, options)
      if (basename(String(file)) === 'profile.csv') process.exit(42)
    }
    syncBuiltinESMExports()
  }
  try {
    store.update('profile', id, 1, {
      field: 'Fixture',
      tag: 'general',
      description: 'Child revision',
      archived: false,
    })
  } catch (err) {
    if (!(err instanceof RecordConflict)) throw err
    process.exitCode = 3
  } finally {
    store.close()
  }
}
