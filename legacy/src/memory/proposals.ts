import { fieldKey, localDay, parseMoney, parseRecord } from '../shared/records.ts'
import type { Entry, RecordData } from '../shared/records.ts'
import type { Repository as RecordStore } from '../storage/csv-store.ts'
import type { Mutation } from '../storage/records.ts'
import type { Calendar, Proposal } from './protocol.ts'

export function resolveDay(value: string | null, calendar?: Calendar) {
  if (!value) return undefined
  if (value === 'today' || value === 'yesterday' || value === 'tomorrow') return calendar?.[value]
  return value
}

export function calendarFor(timestamp: string, timezone: string): Calendar {
  return {
    today: localDay(timestamp, timezone), yesterday: localDay(timestamp, timezone, -1),
    tomorrow: localDay(timestamp, timezone, 1), timezone,
  }
}

function revisionOf(entry: Entry | undefined) {
  return entry && { id: entry.id, revision: entry.revision }
}

export function proposalValue(store: RecordStore, proposal: Proposal, calendar?: Calendar, historical = false): Mutation | 'conflict' | undefined {
  const { domain } = proposal
  if (domain === 'profile') {
    const { description } = proposal
    const matchedTag = store.profileTag(proposal.tag)
    const tag = matchedTag?.en ? matchedTag.id : matchedTag?.aliases[0] ?? 'general'
    const field = store.profileField(proposal.field)?.id
    if (!field) return 'conflict'
    const [prior] = historical ? [] : store.list(domain, { field, limit: 1 })
    if (prior && prior.data.description === description && prior.data.tag === tag) return
    return { domain, target: revisionOf(prior), data: { field, tag, description, archived: false } }
  }
  if (domain === 'finance') {
    const { kind, month, basis } = proposal
    if (basis === 'individual-payment') return
    const currency = proposal.currency ?? 'CNY'
    const [prior] = historical ? [] : store.list(domain, { kind, month, currency, limit: 1 })
    if (basis === 'monthly-breakdown' && !prior) return 'conflict'
    if (basis === 'monthly-total' && proposal.total === null) throw new Error('Missing monthly total')
    const amountMinor = basis === 'monthly-total' ? parseMoney(proposal.total!, currency) : prior!.data.amountMinor
    const details = proposal.details.map(item => ({
      label: item.label, amountMinor: item.amount === null ? null : parseMoney(item.amount, currency),
    }))
    const merged = new Map((prior?.data.details ?? []).map(item => [fieldKey(item.label), item]))
    for (const item of details) {
      const key = fieldKey(item.label)
      merged.set(key, { ...item, amountMinor: item.amountMinor ?? merged.get(key)?.amountMinor ?? null })
    }
    return { domain, target: revisionOf(prior), data: { kind, month, currency, amountMinor, details: [...merged.values()] } }
  }

  const { target } = proposal
  if (historical && target) return 'conflict'
  const targetDate = resolveDay(target?.date ?? null, calendar)
  const targetText = target?.text ?? undefined
  if (target && !targetDate && !targetText) throw new Error('A correction needs a selector')
  const matches = target ? store.list(domain, { from: targetDate, to: targetDate, text: targetText, limit: 2 }) : []
  if (target && matches.length !== 1) return 'conflict'
  const prior = matches[0]
  let data: RecordData
  switch (domain) {
    case 'diet': {
      const previous = prior?.data as RecordData<'diet'> | undefined
      data = parseRecord(domain, {
        mealDate: resolveDay(proposal.mealDate, calendar) ?? previous?.mealDate,
        mealType: proposal.mealType ?? previous?.mealType,
        description: proposal.description ?? previous?.description,
        calories: proposal.calories ?? previous?.calories ?? null,
      })
      break
    }
    case 'workout': {
      const previous = prior?.data as RecordData<'workout'> | undefined
      data = parseRecord(domain, {
        workoutDate: resolveDay(proposal.workoutDate, calendar) ?? previous?.workoutDate,
        part: proposal.part ?? previous?.part, description: proposal.description ?? previous?.description,
      })
      break
    }
    case 'activity': {
      const previous = prior?.data as RecordData<'activity'> | undefined
      data = parseRecord(domain, {
        eventDate: resolveDay(proposal.eventDate, calendar) ?? previous?.eventDate ?? null,
        approximateTime: proposal.approximateTime ?? previous?.approximateTime ?? null,
        event: proposal.event ?? previous?.event, withWho: proposal.withWho ?? previous?.withWho ?? null,
        location: proposal.location ?? previous?.location ?? null, note: proposal.note ?? previous?.note ?? null,
      })
    }
  }
  return { domain, target: revisionOf(prior), data }
}
