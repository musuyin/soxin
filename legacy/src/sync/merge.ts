import { collections, emptySnapshot, validateSnapshot } from './snapshot.ts'
import type { Collection, Row, Snapshot } from './snapshot.ts'

export type Conflict = {
  collection: Collection
  id: string
  base: Row | null
  local: Row | null
  remote: Row | null
}
export type Decisions = Record<string, 'local' | 'remote' | 'archive-local' | 'archive-remote'>
const equal = (a: unknown, b: unknown) => JSON.stringify(a) === JSON.stringify(b)
export function merge(
  base: Partial<Snapshot>,
  local: Snapshot,
  remote: Snapshot,
  selected: Collection[],
  choices: Decisions = {},
) {
  const records = emptySnapshot(),
    conflicts: Conflict[] = [],
    changes: Conflict[] = []
  for (const name of collections) {
    if (!selected.includes(name)) {
      records[name] = local[name]
      continue
    }
    const [before, ours, theirs] = [base[name] ?? [], local[name], remote[name]].map(
      (rows) => new Map(rows.map((r) => [r.id, r])),
    )
    for (const id of new Set([...before.keys(), ...ours.keys(), ...theirs.keys()])) {
      const b = before.get(id) ?? null,
        l = ours.get(id) ?? null,
        r = theirs.get(id) ?? null
      const diff = { collection: name, id, base: b, local: l, remote: r }
      if (!equal(l, r)) changes.push(diff)
      const decision = choices[name + '/' + id]
      let result: Row | null
      if (decision) {
        result = decision.endsWith('local') ? l : r
        if (decision.startsWith('archive-')) {
          if (!result || name !== 'profile') throw Error('Only profile facts can be archived')
          result = {
            ...result,
            archived: true,
            revision: Number(result.revision) + 1,
            updatedAt: new Date().toISOString(),
          }
        }
      } else if (equal(l, r) || equal(r, b)) result = l
      else if (equal(l, b)) result = r
      else {
        conflicts.push(diff)
        result = l
      }
      if (result) records[name].push(result)
    }
  }
  let constraint = ''
  try {
    validateSnapshot(records)
  } catch (error) {
    constraint = (error as Error).message
  }
  return { records, conflicts, changes, constraint }
}
