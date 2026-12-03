import { loadConfig } from './config.ts'
import { syncJob } from '../sync/job.ts'

try {
  const result = await syncJob(loadConfig().dataDirectory, { action: 'background' })
  console.log(result.status)
  if (!['Synchronized', 'Unconfigured', 'In progress'].includes(result.status)) process.exitCode = 2
} catch (error) {
  console.error(error instanceof Error ? error.message : 'Sync failed')
  process.exitCode = error instanceof Error && error.message.includes('authentication') ? 2 : 1
}
