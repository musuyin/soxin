import { writeFileSync } from 'node:fs'
import { join } from 'node:path'
import { RecordStore } from '../src/storage/records.ts'
import { CsvStore } from '../src/storage/csv-store.ts'

export function fixtureStore(directory: string) {
  if (process.env.SOXIN_TEST_STORE !== 'csv') return new RecordStore(directory)
  const store = new CsvStore(directory)
  writeFileSync(join(directory, 'csv-enabled'), '1')
  return store
}
