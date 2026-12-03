import { claim, DirectoryInUse } from './ownership.ts'
import { runtime } from './runtime.ts'
import { fileURLToPath } from 'node:url'
import { dashboardChat } from '../adapters/dashboard-chat.ts'
import { DashboardChatStore } from '../storage/dashboard-chat.ts'
import { errorSummary, serviceLog as log } from '../shared/log.ts'
import { loadConfig } from './config.ts'
import { dashboardServer } from './dashboard.ts'

async function start() {
  const config = loadConfig()
  const release = claim(config.dataDirectory,'App')
  const service = runtime(config)
  const {store,handler,queue,importer} = service
  const chatStore = new DashboardChatStore(config.dataDirectory)
  const chat = dashboardChat(chatStore, handler, queue, log)
  const server = dashboardServer({
    dataDirectory: config.dataDirectory, store, timezone: config.timezone, log, importer, chat,
    discordStatus: () => 'disabled',
    directory: fileURLToPath(new URL('../../dist/dashboard', import.meta.url)),
  })
  await new Promise<void>((resolve, reject) => {
    server.once('error', reject)
    server.listen(config.dashboardPort, '127.0.0.1', resolve)
  })
  chatStore.recoverInterrupted()
  server.on('error', error => log('Dashboard server error ' + errorSummary(error), 'error'))
  log('Dashboard listening on http://127.0.0.1:' + config.dashboardPort)
  log('Codex configured chat=' + config.codex.chat.model + ' memory=' + config.codex.memory.model
    + ' proxy=' + Boolean(process.env.CODEX_PROXY_URL?.trim() || process.env.HTTPS_PROXY || process.env.https_proxy))
  importer.start()

  let stopping = false
  const stop = async () => {
    if (stopping) return
    stopping = true
    log('Shutdown requested. Waiting for queued turns to finish.')
    chat.stop()
    const httpClosed = new Promise<void>(resolve => server.close(() => resolve()))
    await httpClosed
    await service.close()
    chatStore.close()
    release()
    log('Service stopped')
  }
  for (const signal of ['SIGINT', 'SIGTERM'] as const) {
    process.on(signal, () => void stop().catch(error => {
      log('Service shutdown failed ' + errorSummary(error), 'error')
      process.exit(1)
    }))
  }
}

await start().catch(error => {
  if ((error as NodeJS.ErrnoException).code === 'EADDRINUSE') log('Dashboard port is already in use. Check dashboardPort.', 'error')
  else if (error instanceof DirectoryInUse) log(error.message,'error')
  else log('Service startup failed. Check the configuration file, selected data directory, and SQLite files. ' + errorSummary(error), 'error')
  process.exit(1)
})
