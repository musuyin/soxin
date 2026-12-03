import { randomUUID, createHmac, timingSafeEqual } from 'node:crypto'
import { syncJob } from '../sync/job.ts'
import { readFile } from 'node:fs/promises'
import { createServer } from 'node:http'
import type { IncomingMessage, ServerResponse } from 'node:http'
import { extname, join } from 'node:path'
import { z } from 'zod'
import { domainSchema, querySchema } from '../shared/records.ts'
import { RecordConflict, RecordMissing } from '../storage/records.ts'
import type { Repository as RecordStore } from '../storage/csv-store.ts'
import { ProfileFieldConflict } from '../storage/profile-fields.ts'
import { importFilesSchema, maxImportBytes } from '../shared/imports.ts'
import { ImportError } from '../memory/importer.ts'
import type { HistoryImporter } from '../memory/importer.ts'
import { errorSummary } from '../shared/log.ts'
import type { Log } from '../shared/log.ts'
import { maxPromptLength, memoryPromptSections, memorySection, promptIds } from '../shared/prompts.ts'
import { PromptFiles } from '../prompts/files.ts'
import { maxChatRequest } from '../adapters/dashboard-chat.ts'
import type { dashboardChat } from '../adapters/dashboard-chat.ts'
import { DashboardChatError } from '../storage/dashboard-chat.ts'

const contentTypes: Record<string, string> = {
  '.html': 'text/html; charset=utf-8',
  '.js': 'text/javascript; charset=utf-8',
  '.css': 'text/css; charset=utf-8',
  '.woff2': 'font/woff2',
  '.png': 'image/png',
  '.webmanifest': 'application/manifest+json',
}
const appAssets = new Set(['manifest.webmanifest', 'soxin-192.png', 'soxin-512.png'])

const revision = z.number().int().positive()
const edit = z.strictObject({ revision, data: z.unknown() })
const promptEdit = z.strictObject({
  revision: z.string().regex(/^[a-f0-9]{64}$/),
  content: z.string().max(maxPromptLength),
})
const chatRoute = /^\/api\/chat\/conversations(?:\/([a-f0-9-]{36})(?:\/([a-f0-9-]{36})\/retry)?)?$/

class RequestError extends Error {
  readonly status: number

  constructor(status: number, message: string) {
    super(message)
    this.status = status
  }
}

async function jsonBody(request: IncomingMessage, limit = 128_000) {
  if (request.headers['content-type']?.split(';')[0] !== 'application/json') {
    throw new RequestError(415, 'Send an application/json request')
  }
  const buffers: Buffer[] = []
  let size = 0
  for await (const chunk of request.iterator({ destroyOnReturn: false })) {
    size += chunk.length
    if (size > limit) {
      request.resume()
      throw new RequestError(413, 'Request is too large')
    }
    buffers.push(chunk)
  }
  try {
    return JSON.parse(Buffer.concat(buffers).toString('utf8')) as unknown
  } catch {
    throw new RequestError(400, 'Invalid JSON')
  }
}

function json(response: ServerResponse, status: number, value: unknown) {
  response.writeHead(status, { 'Content-Type': 'application/json; charset=utf-8', 'Cache-Control': 'no-store' })
  response.end(JSON.stringify(value))
}

export function dashboardServer(options: {
  dataDirectory?: string, store: RecordStore, directory: string, timezone: string, discordStatus: () => string,
  log: Log, importer?: HistoryImporter, prompts?: PromptFiles, chat?: ReturnType<typeof dashboardChat>,
}) {
  const { store, directory, timezone, discordStatus, log, importer, prompts = new PromptFiles(), chat } = options
  const session = randomUUID()
  function authenticatedDashboard(request:IncomingMessage) {
    const key = process.env.SOXIN_DEVICE_KEY
    if (!key) return true
    const header = request.headers['x-soxin-session']
    if (typeof header !== 'string') return false
    const match = /^([0-9]{13}):([0-9a-f]{64})$/.exec(header)
    if (!match || Math.abs(Date.now()-Number(match[1])) > 30000) return false
    const expected = createHmac('sha256',key).update(match[1]+':dashboard-session').digest()
    return timingSafeEqual(expected,Buffer.from(match[2],'hex'))
  }
  const server = createServer({ requestTimeout: 15000 }, async (request, response) => {
    response.setHeader('X-Content-Type-Options', 'nosniff')
    response.setHeader('Referrer-Policy', 'no-referrer')
    response.setHeader('Content-Security-Policy', "default-src 'self'; script-src 'self'; style-src 'self' 'unsafe-inline'; img-src 'self' data:; frame-ancestors 'none'; base-uri 'none'; form-action 'self'")
    try {
      const host = request.headers.host ?? ''
      const address = server.address()
      if (!address || typeof address === 'string' || (host !== '127.0.0.1:' + address.port && host !== 'localhost:' + address.port)) {
        throw new RequestError(403, 'Use the local dashboard address')
      }
      const method = request.method
      if (request.headers.origin && request.headers.origin !== 'http://' + host) {
        throw new RequestError(403, 'Origin is outside the local dashboard')
      }
      const url = new URL(request.url ?? '/', 'http://' + host)
      if (url.pathname === '/api/health' && method === 'GET') {
        const configured = options.dataDirectory && process.env.SOXIN_DEVICE_KEY ? !!(await syncJob(options.dataDirectory,{action:'status'})).connection : false
        json(response,200,{configured,service:'soxin',mode:'App',version:'0.1.0',release:process.env.SOXIN_RELEASE ?? 'source',proof:process.env.SOXIN_DEVICE_KEY ? createHmac('sha256',process.env.SOXIN_DEVICE_KEY).update((url.searchParams.get('n')??'')+':'+process.env.SOXIN_RELEASE).digest('hex') : undefined})
        return
      }
      if (url.pathname === '/api/sync' && options.dataDirectory) {
        if (method!=='POST' || request.headers.origin!=='http://'+host || !request.headers.cookie?.split('; ').includes('soxin='+session)) {
          throw new RequestError(403,'Reload the local Dashboard to start a sync session.')
        }
        const body=await jsonBody(request)
        try { json(response,200,await syncJob(options.dataDirectory,body)) }
        catch(e) { throw new RequestError(409,e instanceof Error?e.message:'Sync failed') }
        return
      }
      if (url.pathname === '/api/overview' && method === 'GET') {
        json(response, 200, { ...store.overview(), timezone, discord: discordStatus() })
        return
      }
      if (chat && url.pathname==='/api/chat/reconnect' && method==='POST') {
        await jsonBody(request)
        chat.resume()
        json(response,202,{queued:true})
        return
      }
      const conversationRoute = chat && chatRoute.exec(url.pathname)
      if (chat && conversationRoute) {
        const [, conversation, retry] = conversationRoute
        if (method === 'GET' && !retry) {
          json(response, 200, conversation ? chat.history(conversation, url.searchParams.get('before') ?? undefined) : chat.list())
          return
        }
        if (method === 'POST') {
          if (!conversation) {
            await jsonBody(request)
            json(response, 201, chat.create())
          } else {
            const body = await jsonBody(request, retry ? undefined : maxChatRequest)
            if (retry) chat.retry(conversation, retry)
            else chat.send(conversation, body)
            json(response, 202, { queued: true })
          }
          return
        }
        throw new RequestError(405, 'Method unavailable for this route')
      }
      if (url.pathname.startsWith('/api/prompts/')) {
        const id = promptIds.find(item => url.pathname === '/api/prompts/' + item)
        if (!id) throw new RequestError(404, 'Prompt not found')
        try {
          if (method === 'GET') {
            json(response, 200, prompts.get(id))
            return
          }
          if (method === 'PUT') {
            const { revision, content } = promptEdit.parse(await jsonBody(request, maxPromptLength * 6 + 256))
            if (!content.trim()) throw new RequestError(400, 'The prompt cannot be empty.')
            if (id === 'memory') {
              const missing = memoryPromptSections.filter(title => !memorySection(content, title))
              if (missing.length) {
                throw new RequestError(400, 'Include one non-empty section for each of these headings: ' + missing.map(title => '## ' + title).join(', '))
              }
            }
            const saved = prompts.save(id, revision, content)
            if (!saved) throw new RequestError(409, 'This prompt changed on disk. Your draft is still here. Reload the saved version before editing again.')
            json(response, 200, saved)
            return
          }
        } catch (error) {
          if ((error as NodeJS.ErrnoException).code === 'ENOENT') throw new RequestError(404, 'Prompt file not found')
          throw error
        }
        throw new RequestError(405, 'Method unavailable for this route')
      }
      const profileLabelRoute = /^\/api\/profile-(fields|tags)(?:\/([a-z0-9-]+))?$/.exec(url.pathname)
      if (profileLabelRoute) {
        const kind = profileLabelRoute[1] === 'fields' ? 'field' : 'tag'
        const id = profileLabelRoute[2]
        if (method === 'GET' && !id) {
          json(response, 200, store.profileLabels(kind))
          return
        }
        if ((method === 'POST' && !id) || (method === 'PUT' && id)) {
          json(response, id ? 200 : 201, store.saveProfileLabel(kind, await jsonBody(request), id))
          return
        }
        throw new RequestError(405, 'Method unavailable for this route')
      }
      if (importer && url.pathname === '/api/imports') {
        if (method === 'GET') {
          json(response, 200, importer.list())
          return
        }
        if (method === 'POST') {
          const { files } = importFilesSchema.parse(await jsonBody(request, maxImportBytes))
          json(response, 202, importer.upload(files))
          return
        }
        throw new RequestError(405, 'Method unavailable for this route')
      }
      const importRoute = /^\/api\/imports\/([a-f0-9]{64})(?:\/(save|retry))?$/.exec(url.pathname)
      if (importer && importRoute) {
        const [, id, action] = importRoute
        if (method === 'GET' && !action) {
          const result = importer.get(id)
          if (!result) throw new RequestError(404, 'Import not found')
          json(response, 200, result)
          return
        }
        if (method === 'POST' && action === 'retry') {
          await jsonBody(request)
          importer.retry(id)
          json(response, 202, { queued: true })
          return
        }
        if (method === 'POST' && action === 'save') {
          const { ids } = z.strictObject({ ids: z.array(z.string().regex(/^[a-f0-9]{64}$/)).min(1).max(10000) })
            .parse(await jsonBody(request, 750_000))
          json(response, 200, importer.save(id, ids))
          return
        }
        throw new RequestError(405, 'Method unavailable for this route')
      }
      const route = /^\/api\/records\/([a-z]+)(?:\/([a-zA-Z0-9_-]{1,256}))?$/.exec(url.pathname)
      if (route) {
        const domain = domainSchema.parse(route[1])
        const id = route[2]
        if (method === 'GET') {
          if (id) {
            const record = store.get(domain, id)
            if (!record) throw new RecordMissing('This entry no longer exists')
            json(response, 200, record)
          } else {
            const query = Object.fromEntries(url.searchParams)
            const filters = querySchema.parse({
              ...query, limit: query.limit === undefined ? undefined : Number(query.limit),
              offset: query.offset === undefined ? undefined : Number(query.offset),
            })
            json(response, 200, store.list(domain, filters))
          }
          return
        }
        if (method === 'POST' && !id) {
          json(response, 201, store.create(domain, await jsonBody(request)))
          return
        }
        if (method === 'PUT' && id) {
          const payload = edit.parse(await jsonBody(request))
          json(response, 200, store.update(domain, id, payload.revision, payload.data))
          return
        }
        if (method === 'DELETE' && id) {
          const payload = z.strictObject({ revision }).parse(await jsonBody(request))
          store.delete(domain, id, payload.revision)
          json(response, 200, { deleted: true })
          return
        }
        throw new RequestError(405, 'Method unavailable for this route')
      }
      if (method !== 'GET') throw new RequestError(405, 'Method unavailable for this route')
      const asset = url.pathname === '/' ? 'index.html'
        : /^\/assets\/[\w.-]+$/.test(url.pathname) || appAssets.has(url.pathname.slice(1)) ? url.pathname.slice(1) : undefined
      if (!asset) throw new RequestError(404, 'Page not found')
      try {
        const body = await readFile(join(directory, asset))
        if (asset === 'index.html' && authenticatedDashboard(request)) response.setHeader('Set-Cookie','soxin='+session+'; HttpOnly; SameSite=Strict; Path=/api/sync')
        response.writeHead(200, {
          'Content-Type': contentTypes[extname(asset)] ?? 'application/octet-stream',
          'Cache-Control': asset.startsWith('assets/') ? 'public, max-age=31536000, immutable' : 'no-cache',
        })
        response.end(body)
      } catch (error) {
        if ((error as NodeJS.ErrnoException).code !== 'ENOENT') throw error
        if (asset === 'index.html') throw new RequestError(503, 'Build the dashboard with npm run build')
        throw new RequestError(404, 'Asset not found')
      }
    } catch (error) {
      if (error instanceof z.ZodError) {
        json(response, 400, { error: 'Review the highlighted fields', issues: error.issues.map(issue => ({
          path: issue.path.join('.').replace(/^data\./, ''), message: issue.message,
        })) })
      } else if (error instanceof RequestError || error instanceof DashboardChatError || error instanceof RecordMissing || error instanceof RecordConflict || error instanceof ProfileFieldConflict || error instanceof ImportError) {
        const status = error instanceof RequestError || error instanceof DashboardChatError ? error.status : error instanceof RecordMissing ? 404 : error instanceof ImportError ? 400 : 409
        json(response, status, { error: error.message })
      } else {
        log('Dashboard request failed method=' + request.method + ' ' + errorSummary(error), 'error')
        json(response, 500, { error: 'The request could not be completed' })
      }
    }
  })
  return server
}
