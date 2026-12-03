import { domains, parseRecord } from '../shared/records.ts'
import { errorSummary } from '../shared/log.ts'
import type { Log } from '../shared/log.ts'
import type { AnyEntry } from '../shared/records.ts'
import type { Repository as RecordStore } from '../storage/csv-store.ts'
import type { Batch, ServiceState, TurnReply, WriteReport } from '../storage/service-state.ts'
import { calendarFor, resolveDay, proposalValue } from './proposals.ts'
import { extractionSchema, retrievalSchema, RunnerFailure } from './protocol.ts'
import type { Calendar, ChatRunner, MemoryRunner, TurnInput } from './protocol.ts'

function retrieve(store: RecordStore, raw: unknown, calendar: Calendar) {
  const records: AnyEntry[] = []
  const seen = new Set<string>()
  let size = 0
  for (const query of retrievalSchema.parse(raw).queries) {
    const hits = store.list(query.domain, {
      text: query.text ?? undefined, field: query.field ?? undefined,
      from: resolveDay(query.from, calendar), to: resolveDay(query.to, calendar),
      month: query.month ?? undefined, currency: query.currency ?? undefined, kind: query.kind ?? undefined,
      history: query.historical ? 'archived' : 'current', limit: query.limit,
    }) as AnyEntry[]
    for (const hit of hits) {
      const length = JSON.stringify(hit).length
      if (seen.has(hit.id) || size + length > 18_000) continue
      records.push(hit)
      seen.add(hit.id)
      size += length
      if (records.length >= 16) return records
    }
  }
  return records
}

export class TurnHandler {
  private readonly store: RecordStore
  private readonly state: ServiceState
  private readonly memory: MemoryRunner
  private readonly chat: ChatRunner
  private readonly timezone: string
  private readonly log: Log

  constructor(
    store: RecordStore, state: ServiceState, memory: MemoryRunner, chat: ChatRunner, timezone: string, log: Log,
  ) {
    this.store = store
    this.state = state
    this.memory = memory
    this.chat = chat
    this.timezone = timezone
    this.log = log
  }

  recoverPending() {
    for (const { sourceId, batch, conflicts } of this.state.pending()) {
      this.commit(sourceId, batch, conflicts)
      this.log('Memory batch recovered message=' + sourceId + ' proposals=' + batch.length)
    }
  }

  private commit(sourceId: string, batch: Batch, conflicts: number): WriteReport {
    for (const domain of domains) {
      const changes = batch.filter(change => change.mutation.domain === domain)
      if (changes.length) {
        conflicts += this.store.apply(domain, sourceId, changes).filter(outcome => outcome === 'conflict').length
      }
    }
    const report = { conflicts, extractionFailed: false }
    this.state.finishBatch(sourceId, report)
    return report
  }

  async handle(input: TurnInput): Promise<TurnReply> {
    const key = ' channel=' + input.channelId + ' message=' + input.sourceId
    const known = this.state.turn(input.sourceId)
    if (known.reply) {
      this.log('Cached reply reused' + key)
      return known.reply
    }

    const calendar = calendarFor(input.timestamp, this.timezone)
    const revisions = known.report || known.batch ? undefined : this.store.revisionSnapshot()
    const extraction = revisions ? this.measure('Memory extraction', key, () => this.memory.extract(input, calendar))
      .catch(() => undefined) : undefined
    const read = known.read ?? await this.measure('Memory retrieval', key, async () =>
      retrieve(this.store, await this.memory.retrieve(input, calendar), calendar),
    ).then(records => ({ records, failed: false }), () => ({ records: [], failed: true }))
    if (known.read) this.log('Cached memory lookup reused' + key + ' records=' + read.records.length)
    if (!known.read) {
      try { this.state.saveRead(input.sourceId, read) }
      catch (error) {
        await extraction
        throw error
      }
    }

    const session = this.state.active(input.channelId)
    const chat = this.measure('Chat generation', key + ' resumed=' + Boolean(session) + ' records=' + read.records.length,
      () => this.chat.reply(input, read.records, session))
    const writes = async () => {
      if (known.report) return known.report
      if (known.batch) return this.commit(input.sourceId, known.batch.batch, known.batch.conflicts)
      const result = await extraction
      if (read.failed) {
        const report = { conflicts: 0, extractionFailed: false }
        this.state.finishBatch(input.sourceId, report)
        return report
      }
      let conflicts = 0
      let batch: Batch
      let recordContext: string | undefined
      try {
        batch = extractionSchema.parse(result).proposals.flatMap((proposal, index) => {
          recordContext = 'validation=record proposal_index=' + index + ' domain=' + proposal.domain
          const mutation = proposalValue(this.store, proposal, calendar)
          if (!mutation) return []
          if (mutation === 'conflict' || (mutation.target && revisions?.[mutation.domain].get(mutation.target.id) !== mutation.target.revision)) {
            conflicts++
            return []
          }
          return [{ index, mutation: { ...mutation, data: parseRecord(mutation.domain, mutation.data) } }]
        })
      } catch (error) {
        if (result !== undefined) {
          this.log('Memory proposals rejected' + key + ' ' + (recordContext ?? 'validation=proposal') + ' ' + errorSummary(error), 'error')
        }
        const report = { conflicts: 0, extractionFailed: true }
        this.state.finishBatch(input.sourceId, report)
        return report
      }
      this.state.saveBatch(input.sourceId, batch, conflicts)
      const report = this.commit(input.sourceId, batch, conflicts)
      this.log('Memory writes completed' + key + ' proposals=' + batch.length + ' conflicts=' + report.conflicts,
        report.conflicts ? 'warn' : 'info')
      return report
    }

    const writing = writes().catch(error => {
      this.log('Memory write failed' + key + ' ' + errorSummary(error), 'error')
      throw error
    })
    const [answer, report] = await Promise.allSettled([chat, writing])
    if (report.status === 'rejected') throw report.reason
    if (answer.status === 'rejected') throw answer.reason

    const warning = [
      read.failed && 'Memory lookup failed. This reply uses the conversation and message only. This message made no new memory changes.',
      report.value.extractionFailed && 'Memory extraction failed. This message made no new memory changes.',
      report.value.conflicts > 0 && (report.value.conflicts + ' memory change(s) skipped because the target was missing, ambiguous, or changed. Check the dashboard.'),
    ].filter(Boolean).join('\n')
    const reply = warning ? { text: answer.value.text, warning } : { text: answer.value.text }
    this.state.saveReply(input.sourceId, reply, input.channelId, answer.value.sessionId)
    this.log('Turn ready for delivery' + key + ' warning=' + Boolean(warning))
    return reply
  }

  private async measure<T>(stage: string, key: string, operation: () => Promise<T>) {
    const start = Date.now()
    this.log(stage + ' started' + key)
    try {
      const result = await operation()
      this.log(stage + ' completed' + key + ' elapsed_ms=' + (Date.now() - start))
      return result
    } catch (error) {
      const reason = error instanceof RunnerFailure ? ' ' + error.message : ''
      this.log(stage + ' failed' + key + ' elapsed_ms=' + (Date.now() - start) + ' ' + errorSummary(error) + reason, 'error')
      throw error
    }
  }
}

export class ChannelQueue {
  private readonly tails = new Map<string, Promise<unknown>>()

  run<T>(channel: string, work: () => Promise<T>) {
    const result = (this.tails.get(channel) ?? Promise.resolve()).then(work)
    const tail = result.catch(() => {})
    this.tails.set(channel, tail)
    void tail.then(() => {
      if (this.tails.get(channel) === tail) this.tails.delete(channel)
    })
    return result
  }

  async drain() { await Promise.all(this.tails.values()) }
}
