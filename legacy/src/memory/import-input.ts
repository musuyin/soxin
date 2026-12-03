import { createHash } from 'node:crypto'
import type { ImportFile, ImportSource } from '../shared/imports.ts'
import { dateSchema } from '../shared/records.ts'

export type Speaker = 'user' | 'assistant' | 'unknown'
export type ImportMessage = {
  source: ImportSource
  conversationKey: string
  fingerprint: string
  role: Speaker
  text: string
}

const users = ['user', 'human', 'owner', 'me', '用户', '我']
const assistants = ['assistant', 'ai', 'model', 'bot', 'chatgpt', 'claude', 'gemini', 'deepseek', 'grok', 'copilot', '助手']
const hiddenRoles = ['system', 'developer', 'tool', 'function']
const chunkLimit = 52_000
const messageLimit = 15_000

export function hashImport(value: string) {
  return createHash('sha256').update(value).digest('hex')
}

function asObject(value: unknown): Record<string, unknown> | undefined {
  return typeof value === 'object' && value !== null && !Array.isArray(value)
    ? value as Record<string, unknown> : undefined
}

function label(value: unknown) {
  return typeof value === 'string' ? value.trim().toLowerCase() : ''
}

function speaker(value: unknown): Speaker | undefined {
  const role = label(value)
  if (users.includes(role)) return 'user'
  if (assistants.includes(role)) return 'assistant'
  if (!hiddenRoles.includes(role)) return 'unknown'
}

function messageText(value: unknown): string {
  if (typeof value === 'string') return value
  if (Array.isArray(value)) return value.map(messageText).filter(Boolean).join('\n')
  const content = asObject(value)
  if (typeof content?.text === 'string') return content.text
  if (Array.isArray(content?.parts)) return messageText(content.parts)
  return ''
}

export function importTimestamp(value: unknown, timezone: string) {
  if (typeof value === 'number' && Number.isFinite(value)) {
    const date = new Date(Math.abs(value) < 100_000_000_000 ? value * 1000 : value)
    return Number.isFinite(date.valueOf()) ? date.toISOString() : null
  }
  if (typeof value !== 'string') return null
  const text = value.trim()
  if (/Z$|(?:GMT|UTC)\b|[+-]\d{2}:?\d{2}$/i.test(text) && /\d/.test(text)) {
    const instant = new Date(text)
    return Number.isFinite(instant.valueOf()) ? instant.toISOString() : null
  }
  const match = /^(\d{4})[\/.-](\d{1,2})[\/.-](\d{1,2})(?:[T,\s]+(\d{1,2}):(\d{2})(?::(\d{2})(?:\.\d{1,3})?)?\s*(AM|PM)?)?$/i.exec(text)
  if (!match) return null
  const [, year, month, day, hour, minute, second, period] = match
  const date = [year, month.padStart(2, '0'), day.padStart(2, '0')].join('-')
  if (!dateSchema.safeParse(date).success) return null
  const hours = period ? Number(hour) % 12 + (period.toUpperCase() === 'PM' ? 12 : 0) : Number(hour ?? 0)
  if (hours > 23 || Number(minute ?? 0) > 59 || Number(second ?? 0) > 59) return null
  const wall = Date.parse(date + 'T' + [hours, Number(minute ?? 0), Number(second ?? 0)].map(n => String(n).padStart(2, '0')).join(':') + 'Z')
  const fmt = new Intl.DateTimeFormat('en', { timeZone: timezone, timeZoneName: 'longOffset' })
  let instant = wall
  for (let i = 0; i < 2; i++) {
    const zone = fmt.formatToParts(instant).find(part => part.type === 'timeZoneName')?.value
    const offset = /^GMT([+-])(\d{2}):(\d{2})$/.exec(zone ?? '')
    const minutes = offset ? (offset[1] === '+' ? 1 : -1) * (Number(offset[2]) * 60 + Number(offset[3])) : 0
    instant = wall - minutes * 60_000
  }
  return new Date(instant).toISOString()
}

function makeMessage(file: string, conversation: string, conversationKey: string, id: string, role: Speaker, text: string, timestamp: string | null): ImportMessage {
  return {
    source: { file, conversation, message: id, timestamp }, conversationKey, role, text,
    fingerprint: hashImport(JSON.stringify([role, timestamp, text.trim()])),
  }
}

function chatGPTNodes(conversation: Record<string, unknown>) {
  const mapping = asObject(conversation.mapping)
  if (!mapping) return undefined
  const active: unknown[] = []
  const seen = new Set<string>()
  let cursor = conversation.current_node
  while (typeof cursor === 'string' && !seen.has(cursor)) {
    const node = asObject(mapping[cursor])
    if (!node) break
    active.push(node.message)
    seen.add(cursor)
    cursor = node.parent
  }
  return active.length ? active.reverse() : Object.values(mapping).map(value => asObject(value)?.message)
}

function messagesFromJson(raw: unknown, file: string, timezone: string): ImportMessage[] {
  const root = asObject(raw)
  const conversations = Array.isArray(raw) ? raw : Array.isArray(root?.conversations) ? root.conversations : [root]
  const normalized = conversations.map(value => asObject(value))
  const direct = normalized.every(value => value && ('role' in value || 'sender' in value))
  const groups = direct ? [{ messages: conversations }] : normalized
  return groups.flatMap((conversation, groupIndex) => {
    if (!conversation) return []
    const values = chatGPTNodes(conversation) ?? conversation.messages ?? conversation.chat_messages
    if (!Array.isArray(values)) return []
    const metadata = asObject(conversation.metadata)
    const messages = values.map(asObject)
    const newRole = (msg: Record<string, unknown> | undefined) => asObject(msg?.author)?.role ?? msg?.role ?? msg?.sender
    const roles = new Set(messages.map(newRole).map(label).filter(Boolean))
    const inferred = [...roles].filter(role => speaker(role) === 'unknown')
    const namedUser = label(metadata?.user) || label(asObject(metadata?.user)?.name)
    const hasAssistant = [...roles].some(role => speaker(role) === 'assistant')
    const owner = namedUser && roles.has(namedUser) ? namedUser :
      metadata && hasAssistant && inferred.length === 1 && messages.some(msg => typeof msg?.say === 'string') ? inferred[0] : ''
    const name = String(conversation.title ?? metadata?.title ?? conversation.name ?? ('Conversation ' + (groupIndex + 1))).slice(0, 300)
    return messages.flatMap((msg, index) => {
      if (!msg) return []
      const rawRole = newRole(msg)
      const role = owner && label(rawRole) === owner ? 'user' : speaker(rawRole)
      const text = messageText(msg.say ?? msg.content ?? msg.text).trim()
      if (!role || !text) return []
      const id = String(msg.id ?? msg.uuid ?? (index + 1)).slice(0, 160)
      const time = importTimestamp(msg.create_time ?? msg.created_at ?? msg.timestamp ?? msg.time, timezone)
      return [makeMessage(file, name, String(groupIndex), id, role, text, time)]
    })
  })
}

function messagesFromText(text: string, file: string, timezone: string) {
  const roleNames = [...users, ...assistants, ...hiddenRoles].join('|')
  const heading = new RegExp('^\\s*(?:#{1,6}\\s+)?(?:\\*\\*)?(' + roleNames + ')(?:\\*\\*)?\\s*(?:[:：](?:\\*\\*)?\\s*(.*)|$)', 'i')
  const entries: ImportMessage[] = []
  let role: Speaker | undefined = 'unknown'
  let timestamp: string | null = null
  let lines: string[] = []
  let sourceLine = 1
  const flush = () => {
    const text = lines.join('\n').trim()
    if (text && role) entries.push(makeMessage(file, file, '0', String(sourceLine), role, text, timestamp))
    lines = []
  }
  for (const [index, line] of text.split(/\r?\n/).entries()) {
    const prefix = /^\[([^\]]{8,50})\]\s*(.*)$/.exec(line)
    const date = prefix && importTimestamp(prefix[1], timezone)
    const match = heading.exec(date && prefix ? prefix[2] : line)
    if (match) {
      flush()
      role = speaker(match[1])
      timestamp = date || null
      sourceLine = index + 1
      if (match[2]) lines.push(match[2])
    } else {
      lines.push(line)
    }
  }
  flush()
  return entries
}

export function normalizeImportFile(file: ImportFile, timezone: string): ImportMessage[] {
  const text = file.text.replace(/^\uFEFF/, '')
  const beginning = text.trimStart()
  if (!beginning || /[\u0000-\u0008\u000B\u000C\u000E-\u001F]/.test(text) || /^%PDF-/.test(beginning)) return []
  if (/^[\[{]/.test(beginning)) {
    try {
      const messages = messagesFromJson(JSON.parse(text), file.name, timezone)
      if (messages.length) return messages
    } catch (error) {
      if (!(error instanceof SyntaxError)) throw error
    }
  }
  return messagesFromText(text, file.name, timezone)
}

export function importChunks(messages: ImportMessage[]) {
  const chunks: ImportMessage[][] = []
  let current: ImportMessage[] = []
  let size = 0
  const flush = () => {
    if (current.length) chunks.push(current)
    current = []
    size = 0
  }
  for (const message of messages) {
    let i = 0
    while (i < message.text.length) {
      let end = Math.min(i + messageLimit, message.text.length)
      if (/[\uD800-\uDBFF]/.test(message.text[end - 1]) && end < message.text.length) end--
      const part = { ...message, text: message.text.slice(i, end) }
      const weight = JSON.stringify(part).length
      if (size + weight > chunkLimit) flush()
      current.push(part)
      size += weight
      i = end
    }
  }
  flush()
  return chunks
}
