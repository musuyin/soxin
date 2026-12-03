import { createHash } from 'node:crypto'
import { realpathSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { CodexAdapter } from '../adapters/codex.ts'
import { ChannelQueue, TurnHandler } from '../memory/turns.ts'
import { HistoryImporter } from '../memory/importer.ts'
import { ImportStore } from '../storage/imports.ts'
import { openRecordStore } from '../storage/csv-store.ts'
import { ServiceState } from '../storage/service-state.ts'
import { serviceLog as log } from '../shared/log.ts'
import type { loadConfig } from './config.ts'

export function runtime(config: ReturnType<typeof loadConfig>) {
  const store = openRecordStore(config.dataDirectory)
  const state = new ServiceState(config.dataDirectory)
  const importStore = new ImportStore(config.dataDirectory)
  const key = createHash('sha256').update(realpathSync(config.dataDirectory)).digest('hex').slice(0, 20)
  const adapter = new CodexAdapter(config.codex, join(tmpdir(), 'soxin-codex-' + key), () => ({
    fields: store.profileLabels('field'),
    tags: store.profileLabels('tag'),
  }))
  const handler = new TurnHandler(store, state, adapter, adapter, config.timezone, log)
  const importer = new HistoryImporter(importStore, store, adapter, config.timezone, log)
  handler.recoverPending()
  importer.recoverSaves()
  const queue = new ChannelQueue()
  return {
    store,
    state,
    handler,
    importer,
    queue,
    async close() {
      await Promise.all([queue.drain(), importer.close()])
      importStore.close()
      state.close()
      store.close()
    },
  }
}
