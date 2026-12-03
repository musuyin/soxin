import type { ImportDraft, ImportFile } from '../shared/imports.ts'
import { parseRecord } from '../shared/records.ts'
import type { RecordData } from '../shared/records.ts'
import { errorSummary } from '../shared/log.ts'
import type { Log } from '../shared/log.ts'
import type { ImportStore } from '../storage/imports.ts'
import type { Repository as RecordStore } from '../storage/csv-store.ts'
import { hashImport, importChunks, normalizeImportFile } from './import-input.ts'
import type { ImportMessage } from './import-input.ts'
import { calendarFor, proposalValue } from './proposals.ts'
import { historySchema, RunnerFailure } from './protocol.ts'
import type { HistoryEntry, HistoryRunner } from './protocol.ts'

export class ImportError extends Error {}

export class HistoryImporter {
  private readonly jobs: ImportStore
  private readonly records: RecordStore
  private readonly runner: HistoryRunner
  private readonly timezone: string
  private readonly log: Log
  private readonly stop = new AbortController()
  private running: Promise<void> | undefined
  private active: string | undefined

  constructor(jobs: ImportStore, records: RecordStore, runner: HistoryRunner, timezone: string, log: Log) {
    this.jobs = jobs
    this.records = records
    this.runner = runner
    this.timezone = timezone
    this.log = log
  }

  list() { return this.jobs.ids().map(id => this.jobs.job(id, this.active === id)!) }

  get(id: string) {
    const job = this.jobs.job(id, this.active === id)
    if (!job) return
    const drafts = this.jobs.drafts(id).map(draft => {
      if (draft.domain !== 'profile') return draft
      const data = draft.data as RecordData<'profile'>
      return { ...draft, profileField: this.records.profileField(data.field), profileTag: this.records.profileTag(data.tag) }
    })
    return { job, drafts }
  }

  upload(files: ImportFile[]) {
    const unique = new Map<string, ImportFile>()
    for (const file of files) unique.set(hashImport(file.text.trim()), file)
    const id = hashImport(JSON.stringify([this.timezone, [...unique.keys()].sort()]))
    const previous = this.jobs.job(id, this.active === id)
    if (previous) return previous

    const warnings: string[] = []
    const messages: ImportMessage[] = []
    let parsed = 0
    for (const [fileId, file] of unique) {
      const entries = normalizeImportFile(file, this.timezone)
      if (entries.length) {
        for (const entry of entries) {
          messages.push({ ...entry, conversationKey: fileId + ':' + entry.conversationKey })
        }
        parsed++
      } else warnings.push('Skipped empty or non-text file: ' + file.name)
    }
    if (!messages.length) throw new ImportError('Select a file with readable chat text.')
    const duplicateFiles = files.length - unique.size
    if (duplicateFiles) warnings.push(duplicateFiles + ' duplicate file(s) skipped.')
    this.jobs.create(id, parsed, importChunks(messages), warnings)
    this.start()
    return this.jobs.job(id, this.active === id)!
  }

  retry(id: string) {
    const job = this.jobs.job(id, this.active === id)
    if (!job || job.status === 'saved' || !job.failed) throw new ImportError('There are no failed chunks to retry.')
    this.jobs.retry(id)
    this.start()
  }

  save(id: string, selection: string[]) {
    const item = this.get(id)
    if (item?.job.status === 'saved') return item
    if (item?.job.status !== 'review') throw new ImportError('Wait for extraction to finish before saving.')
    const known = new Set(item.drafts.map(draft => draft.id))
    const chosen = new Set(selection)
    if (!selection.every(draft => known.has(draft))) throw new ImportError('Refresh the draft list before saving.')
    if (item.drafts.some(draft => chosen.has(draft.id) && draft.domain === 'profile' && !draft.profileField)) {
      throw new ImportError('Map the selected Profile fields in the directory before saving.')
    }
    this.jobs.saveSelection(id, selection)
    this.recoverSaves()
    return this.get(id)!
  }

  recoverSaves() {
    for (const { id, ids } of this.jobs.pendingSaves()) {
      for (const draft of this.jobs.drafts(id)) {
        if (draft.outcome || !ids.has(draft.id)) continue
        const [outcome] = this.records.apply(draft.domain, 'history:' + id + ':' + draft.id, [
          { index: 0, mutation: { domain: draft.domain, data: draft.data } },
        ], true)
        this.jobs.outcome(id, draft.id, outcome)
      }
      this.jobs.finish(id)
    }
  }

  start() {
    if (this.running || this.stop.signal.aborted) return
    this.running = this.run().catch(error =>
      this.log('Chat history processing stopped unexpectedly. Restart SoXin to resume. ' + errorSummary(error), 'error'),
    )
      .finally(() => {
        this.running = undefined
        this.active = undefined
      })
  }

  async close() {
    this.stop.abort()
    await this.running
  }

  private async run() {
    while (!this.stop.signal.aborted) {
      const id = this.jobs.nextJob()
      if (!id) return
      this.active = id
      const current = this.jobs.chunks(id, 3)
      await Promise.all(current.map(chunk => this.extract(id, chunk.index, chunk.messages)))
    }
  }

  private async extract(id: string, ordinal: number, messages: ImportMessage[]) {
    const conversations = new Map<string, number>()
    try {
      const entries: HistoryEntry[] = messages.map((message, index) => {
        const key = message.conversationKey
        if (!conversations.has(key)) conversations.set(key, conversations.size + 1)
        const { timestamp } = message.source
        return {
          index: index + 1, conversation: conversations.get(key)!, role: message.role, timestamp,
          calendar: timestamp ? calendarFor(timestamp, this.timezone) : null, text: message.text,
        }
      })
      const result = entries.every(entry => entry.role === 'assistant') ? { proposals: [] }
        : historySchema.parse(await this.runner.extractHistory(entries, this.stop.signal))
      if (this.stop.signal.aborted) return

      const drafts: ImportDraft[] = []
      let skipped = 0
      for (const { source, proposal } of result.proposals) {
        const message = messages[source - 1]
        if (!message || message.role === 'assistant') {
          skipped++
          continue
        }
        try {
          const mutation = proposalValue(this.records, proposal, entries[source - 1].calendar ?? undefined, true)
          if (!mutation) continue
          if (mutation === 'conflict') {
            skipped++
            continue
          }
          const data = parseRecord(mutation.domain, mutation.data)
          drafts.push({
            id: hashImport(JSON.stringify([message.fingerprint, mutation.domain, data])),
            domain: mutation.domain, data, source: message.source,
          })
        } catch {
          skipped++
        }
      }
      this.jobs.complete(id, ordinal, drafts, skipped)
    } catch (error) {
      if (this.stop.signal.aborted) return
      const reason = error instanceof RunnerFailure ? error.message : 'A chunk could not be processed. Try extracting it again.'
      this.log('Chat history extraction failed job=' + id.slice(0, 12) + ' chunk=' + (ordinal + 1) + ' ' + errorSummary(error) + ' ' + reason, 'error')
      this.jobs.fail(id, ordinal, reason)
    }
  }
}
