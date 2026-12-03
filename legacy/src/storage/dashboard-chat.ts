import { randomUUID } from 'node:crypto'
import { join } from 'node:path'
import type { DatabaseSync, SQLOutputValue } from 'node:sqlite'
import type { ChatHistory, ChatImage, ChatTurn, Conversation } from '../shared/chat.ts'
import type { TurnReply } from './service-state.ts'
import { openDatabase, transaction } from './sqlite.ts'

const historyPageSize = 30
type Row = Record<string, SQLOutputValue>

export class DashboardChatError extends Error {
  readonly status: number

  constructor(status: number, message: string) {
    super(message)
    this.status = status
  }
}

function turn(row: Row): ChatTurn {
  return {
    id: String(row.id), timestamp: String(row.timestamp), text: String(row.text), imageCount: Number(row.image_count),
    status: row.deferred===1 ? 'offline' : row.status as ChatTurn['status'], reply: row.reply ? String(row.reply) : undefined,
    warning: row.warning ? String(row.warning) : undefined, error: row.error ? String(row.error) : undefined,
  }
}

export class DashboardChatStore {
  private readonly db: DatabaseSync

  constructor(directory: string) {
    this.db = openDatabase(join(directory, 'dashboard-chat.sqlite'), [`
      CREATE TABLE conversations (
        id TEXT PRIMARY KEY, title TEXT NOT NULL, updated_at TEXT NOT NULL
      ) STRICT;
      CREATE TABLE messages (
        position INTEGER PRIMARY KEY, id TEXT NOT NULL UNIQUE, conversation TEXT NOT NULL REFERENCES conversations(id),
        timestamp TEXT NOT NULL, text TEXT NOT NULL, image_count INTEGER NOT NULL, images TEXT,
        status TEXT NOT NULL CHECK (status IN ('pending', 'complete', 'failed')), reply TEXT, warning TEXT, error TEXT
      ) STRICT;
      CREATE INDEX messages_by_conversation ON messages (conversation, position DESC);
      CREATE UNIQUE INDEX one_pending_message ON messages (conversation) WHERE status = 'pending';
    `, `
      ALTER TABLE messages ADD COLUMN deferred INTEGER NOT NULL DEFAULT 0;
      DROP INDEX one_pending_message;
      CREATE UNIQUE INDEX one_pending_message ON messages(conversation) WHERE status='pending' AND deferred<>1;
    `])
  }

  recoverInterrupted() {
    this.db.exec("UPDATE messages SET deferred=1 WHERE deferred=2 AND status='pending'")
    this.db.prepare("UPDATE messages SET status = 'failed', error = ? WHERE status = 'pending' AND deferred=0")
      .run('SoXin stopped during this turn. Retry to continue.')
  }

  close() { this.db.close() }

  list(): Conversation[] {
    return this.db.prepare('SELECT id, title, updated_at FROM conversations ORDER BY updated_at DESC, rowid DESC').all()
      .map(row => ({ id: String(row.id), title: String(row.title), updatedAt: String(row.updated_at) }))
  }

  create(): Conversation {
    const conversation = { id: randomUUID(), title: 'New chat', updatedAt: new Date().toISOString() }
    this.db.prepare('INSERT INTO conversations VALUES (?, ?, ?)').run(conversation.id, conversation.title, conversation.updatedAt)
    return conversation
  }

  history(conversation: string, before?: string): ChatHistory {
    this.requireConversation(conversation)
    const previous = before && this.db.prepare('SELECT position FROM messages WHERE id = ? AND conversation = ?')
      .get(before, conversation)
    if (before && !previous) throw new DashboardChatError(404, 'Chat message not found.')
    const rows = this.db.prepare(`
      SELECT id, timestamp, text, image_count, deferred, status, reply, warning, error
      FROM messages WHERE conversation = ? AND position < COALESCE(?, 9223372036854775807)
      ORDER BY position DESC LIMIT ?
    `).all(conversation, previous ? Number(previous.position) : null, historyPageSize + 1)
    const turns = rows.slice(0, historyPageSize).reverse().map(turn)
    return { turns, before: rows.length > historyPageSize ? turns[0].id : undefined }
  }

  accept(conversation: string, id: string, text: string, images: ChatImage[], deferred = false) {
    return transaction(this.db, () => {
      this.requireConversation(conversation)
      const previous = this.db.prepare('SELECT conversation FROM messages WHERE id = ?').get(id)
      if (previous?.conversation === conversation) return false
      if (previous) throw new DashboardChatError(409, 'This message ID is already in use.')
      if (!deferred && this.db.prepare("SELECT 1 FROM messages WHERE conversation = ? AND status = 'pending'").get(conversation)) {
        throw new DashboardChatError(409, 'Wait for the current reply before sending another message.')
      }
      const now = new Date().toISOString()
      const first = !this.db.prepare('SELECT 1 FROM messages WHERE conversation = ?').get(conversation)
      this.db.prepare("UPDATE messages SET images = NULL WHERE conversation = ? AND status = 'failed' AND images IS NOT NULL")
        .run(conversation)
      this.db.prepare(`
        INSERT INTO messages (id, conversation, timestamp, text, image_count, images, status, deferred)
        VALUES (?, ?, ?, ?, ?, ?, 'pending', ?)
      `).run(id, conversation, now, text, images.length, images.length ? JSON.stringify(images) : null,Number(deferred))
      const title = [...text.trim().split(/\r?\n/, 1)[0]].slice(0, 60).join('') || 'Photo'
      this.db.prepare('UPDATE conversations SET updated_at = ?, title = CASE WHEN ? THEN ? ELSE title END WHERE id = ?')
        .run(now, Number(first), title, conversation)
      return true
    })
  }

  waiting() {
    return this.db.prepare("SELECT id, conversation FROM messages WHERE deferred=1 AND status='pending' ORDER BY position").all()
      .map(row=>({id:String(row.id),conversation:String(row.conversation)}))
  }

  begin(id:string) {
    this.db.prepare("UPDATE messages SET deferred=2 WHERE id=? AND deferred=1").run(id)
  }

  retry(conversation: string, id: string) {
    const latest = this.db.prepare('SELECT id, status FROM messages WHERE conversation = ? ORDER BY position DESC LIMIT 1')
      .get(conversation)
    if (latest?.id !== id) throw new DashboardChatError(409, 'Only the latest turn can be retried.')
    if (latest.status !== 'failed') return false
    this.db.prepare("UPDATE messages SET status = 'pending', error = NULL WHERE id = ?").run(id)
    return true
  }

  input(id: string) {
    const row = this.db.prepare('SELECT timestamp, text, images FROM messages WHERE id = ?').get(id)!
    return { timestamp: String(row.timestamp), text: String(row.text), images: row.images ? JSON.parse(String(row.images)) as ChatImage[] : [] }
  }

  complete(id: string, reply: TurnReply) {
    this.db.prepare("UPDATE messages SET deferred=0, status = 'complete', reply = ?, warning = ?, images = NULL WHERE id = ?")
      .run(reply.text, reply.warning ?? null, id)
  }

  fail(id: string, error: string) {
    this.db.prepare("UPDATE messages SET deferred=0, status = 'failed', error = ? WHERE id = ?").run(error, id)
  }

  private requireConversation(id: string) {
    if (!this.db.prepare('SELECT 1 FROM conversations WHERE id = ?').get(id)) throw new DashboardChatError(404, 'Chat not found.')
  }
}
