import { loadConfig } from './config.ts'
import { claim } from './ownership.ts'
import { runtime } from './runtime.ts'
import { connectDiscord } from '../adapters/discord.ts'
import { serviceLog as log } from '../shared/log.ts'

const config = loadConfig()
const token = process.env.DISCORD_BOT_TOKEN?.trim()
if (!token || !config.discord.allowedUser || !config.discord.allowedChannels.length) {
  throw Error('Configure DISCORD_BOT_TOKEN, discord.allowedUser and discord.allowedChannels.')
}
const release = claim(config.dataDirectory, 'Discord')
const service = runtime(config)
const discord = connectDiscord(
  config.discord,
  token,
  service.queue,
  service.handler,
  service.state,
  log,
  process.env.DISCORD_PROXY_URL,
)
let stopping = false
async function stop() {
  if (stopping) return
  stopping = true
  await discord.close()
  await service.close()
  release()
  log('Service stopped')
}
process.on('SIGINT', stop)
process.on('SIGTERM', stop)
