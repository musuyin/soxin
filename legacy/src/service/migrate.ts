import { cpSync, existsSync, mkdtempSync, writeFileSync, rmSync } from 'node:fs'
import { basename, dirname, join } from 'node:path'
import { DatabaseSync } from 'node:sqlite'
import { domains } from '../shared/records.ts'
import { RecordStore } from '../storage/records.ts'
import { CsvStore, sameSnapshot } from '../storage/csv-store.ts'
import { claim } from './ownership.ts'
import { loadConfig } from './config.ts'
import { ServiceState } from '../storage/service-state.ts'
import { ImportStore } from '../storage/imports.ts'

const directory = loadConfig().dataDirectory
const direction = process.argv[2]
if (!['csv', 'sqlite-copy'].includes(direction)) throw Error('Choose csv or sqlite-copy')
const release = claim(directory, 'Migration')
const maintenance = new DatabaseSync(join(directory, 'maintenance.sqlite'))
try {
  maintenance.exec('BEGIN EXCLUSIVE')
  const enabled = join(directory, 'csv-enabled')
  if (existsSync(enabled) !== (direction === 'sqlite-copy'))
    throw Error('The requested source backend is not active')
  const state = new ServiceState(directory),
    jobs = new ImportStore(directory)
  try {
    if (state.pending().length || jobs.pendingSaves().length)
      throw Error('Start and stop App mode to finish pending writes first')
  } finally {
    state.close()
    jobs.close()
  }
  const backup = mkdtempSync(join(dirname(directory), basename(directory) + '-backup-'))
  // The two lock databases carry only ephemeral coordination state.
  cpSync(directory, backup, {
    recursive: true,
    filter: (p) => !['maintenance.sqlite', 'process-lock.sqlite'].includes(basename(p)),
  })
  if (direction === 'csv') {
    const source = new RecordStore(directory),
      restored = new RecordStore(backup)
    try {
      const snapshot = source.snapshot()
      if (!sameSnapshot(snapshot, restored.snapshot())) throw Error('SQLite backup verification failed')
      const csv = new CsvStore(directory, snapshot)
      try {
        if (!sameSnapshot(snapshot, csv.versioned().snapshot)) throw Error('CSV verification failed')
      } finally {
        csv.close()
      }
      writeFileSync(enabled, '1\n', { flag: 'wx', flush: true })
    } finally {
      restored.close()
      source.close()
    }
  } else {
    const csv = new CsvStore(directory)
    try {
      const snapshot = csv.versioned().snapshot
      for (const domain of domains)
        for (const suffix of ['', '-wal', '-shm'])
          rmSync(join(backup, domain + '.sqlite' + suffix), { force: true })
      const sqlite = new RecordStore(backup)
      try {
        sqlite.restore(snapshot)
        if (!sameSnapshot(snapshot, sqlite.snapshot())) throw Error('Reverse migration verification failed')
      } finally {
        sqlite.close()
      }
      rmSync(join(backup, 'csv-enabled'))
    } finally {
      csv.close()
    }
  }
  console.log('Verified ' + (direction === 'csv' ? 'backup' : 'SQLite data directory') + ' at ' + backup)
} finally {
  maintenance.close()
  release()
}
