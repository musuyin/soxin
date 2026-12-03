import { mkdirSync, readFileSync, writeFileSync } from 'node:fs'
import { join } from 'node:path'
import { DatabaseSync } from 'node:sqlite'

export class DirectoryInUse extends Error {}

export function claim(directory: string, mode: 'App' | 'Discord' | 'Migration') {
  mkdirSync(directory, { recursive: true, mode: 0o700 })
  const db = new DatabaseSync(join(directory, 'process-lock.sqlite'))
  const label = join(directory, 'process-mode')
  try {
    db.exec('BEGIN IMMEDIATE')
  } catch (cause) {
    db.close()
    let active = 'another process'
    try {
      active = readFileSync(label, 'utf8')
    } catch {}
    throw new DirectoryInUse('Data directory is in use by ' + active, { cause })
  }
  try {
    writeFileSync(label, mode)
  } catch (cause) {
    db.close()
    throw cause
  }
  return () => db.close()
}
