import { createHash, randomUUID } from 'node:crypto'
import { readFileSync, renameSync, rmSync, writeFileSync } from 'node:fs'
import { readFile } from 'node:fs/promises'
import { join } from 'node:path'
import { fileURLToPath } from 'node:url'
import type { PromptDocument, PromptId } from '../shared/prompts.ts'

function document(source: string): PromptDocument {
  return {
    content: source.replace(/\r\n?/g, '\n'),
    revision: createHash('sha256').update(source).digest('hex'),
  }
}

export class PromptFiles {
  private readonly directory: string

  constructor(directory = process.env.SOXIN_PROMPT_DIR ?? fileURLToPath(new URL('../../prompts/', import.meta.url))) {
    this.directory = directory
  }

  read(id: PromptId) { return readFile(this.path(id), 'utf8') }

  get(id: PromptId) { return document(readFileSync(this.path(id), 'utf8')) }

  save(id: PromptId, revision: string, content: string) {
    const path = this.path(id)
    const source = readFileSync(path, 'utf8')
    const current = document(source)
    if (current.revision !== revision) return
    const normalized = content.replace(/\r\n?/g, '\n')
    if (current.content === normalized) return current

    const updated = source.includes('\r\n') ? normalized.replace(/\n/g, '\r\n') : normalized
    const temporary = join(this.directory, '.soxin-prompt-' + randomUUID() + '.tmp')
    try {
      writeFileSync(temporary, updated, { encoding: 'utf8', flag: 'wx', mode: 0o600 })
      if (this.get(id).revision !== revision) return
      renameSync(temporary, path)
      return document(updated)
    } finally {
      rmSync(temporary, { force: true })
    }
  }

  private path(id: PromptId) { return join(this.directory, id + '.md') }
}
