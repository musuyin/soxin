import { useEffect, useState } from 'react'
import { request } from './api.ts'
import type { Conflict, Decisions } from '../../src/sync/merge.ts'
import type { Connection } from '../../src/sync/git.ts'
import type { Collection } from '../../src/sync/snapshot.ts'

type Result = {
  status: string
  connection?: Connection
  commit?: string
  lastSuccessful?: string
  attempt?: string
  token?: string
  changes?: Conflict[]
  constraint?: string
  history?: unknown
}
export function SyncPage() {
  const [connection, setConnection] = useState<Connection>({ remote: '', branch: 'main', selected: [] })
  const [result, setResult] = useState<Result>({ status: 'Loading…' })
  const [choices, setChoices] = useState<Decisions>({})
  const [busy, setBusy] = useState(false)
  const [attempt, setAttempt] = useState('')
  const [last, setLast] = useState('')
  useEffect(() => {
    let active = true
    request<Result>('sync', { method: 'POST', data: { action: 'status' } })
      .then((r) => {
        if (active) {
          setResult(r)
          setAttempt(r.attempt ?? '')
          if (r.connection) setConnection(r.connection)
          setLast([r.lastSuccessful, r.commit].filter(Boolean).join(' · '))
        }
      })
      .catch((e) => {
        if (active) setResult({ status: e.message })
      })
    return () => {
      active = false
    }
  }, [])
  function change(c: Connection) {
    setConnection(c)
    setResult({ status: 'Preview the selected collections.' })
    setChoices({})
  }
  async function run(action: 'preview' | 'apply') {
    setAttempt(new Date().toISOString())
    setBusy(true)
    try {
      const r = await request<Result>('sync', {
        method: 'POST',
        data: { action, connection, token: result.token, choices },
      })
      setResult(r)
      if (action === 'preview' || (r.token && r.token !== result.token)) setChoices({})
      if (r.commit) setLast([r.lastSuccessful, r.commit].join(' · '))
    } catch (e) {
      setResult({ status: (e as Error).message })
    } finally {
      setBusy(false)
    }
  }
  return (
    <section className="panel sync-panel">
      <fieldset disabled={busy}>
        <legend>Private memory repository</legend>
        <label>
          Repository{' '}
          <input
            value={connection.remote}
            onChange={(e) => change({ ...connection, remote: e.target.value })}
          />
        </label>
        <label>
          Branch{' '}
          <input
            value={connection.branch}
            onChange={(e) => change({ ...connection, branch: e.target.value })}
          />
        </label>
        <div>
          {(['profile', 'diet', 'income', 'expense', 'workout', 'activity'] as const).map((n) => (
            <label key={n}>
              <input
                type="checkbox"
                checked={connection.selected.includes(n)}
                onChange={(e) => {
                  const group: Collection[] = n === 'profile' ? ['profile', 'fields', 'tags'] : [n]
                  change({
                    ...connection,
                    selected: e.target.checked
                      ? [...connection.selected, ...group]
                      : connection.selected.filter((v) => !group.includes(v)),
                  })
                }}
              />
              {n === 'profile' ? 'Profile and directories' : n}
            </label>
          ))}
        </div>
        <p>Earlier commits retain deleted records. Preview the selected data before sharing it.</p>
        <button
          className="button"
          disabled={!connection.remote || !connection.selected.length}
          onClick={() => void run('preview')}
        >
          Preview
        </button>
        {result.token && (
          <button className="button primary" onClick={() => void run('apply')}>
            Apply and sync
          </button>
        )}
        <p role="status">{busy ? 'In progress' : result.status}</p>
        {attempt && <p>Last attempt · {attempt}</p>}
        {last && <p>Last successful sync · {last}</p>}
        {result.constraint && <p role="alert">{result.constraint}</p>}
        {!!result.history && (
          <details>
            <summary>Profile history</summary>
            <pre>{JSON.stringify(result.history, null, 2)}</pre>
          </details>
        )}
        {result.changes?.map((row) => {
          const key = row.collection + '/' + row.id
          return (
            <details key={key}>
              <summary>
                {row.collection} · {row.id}
              </summary>
              <pre>{JSON.stringify({ base: row.base, local: row.local, remote: row.remote }, null, 2)}</pre>
              <label>
                Resolution{' '}
                <select
                  value={choices[key] ?? ''}
                  onChange={(e) => {
                    const next = { ...choices }
                    if (e.target.value) next[key] = e.target.value as Decisions[string]
                    else delete next[key]
                    setChoices(next)
                  }}
                >
                  <option value="">Automatic merge</option>
                  <option value="local">Use local</option>
                  <option value="remote">Use remote</option>
                  {row.collection === 'profile' && (
                    <>
                      <option value="archive-local">Archive local fact</option>
                      <option value="archive-remote">Archive remote fact</option>
                    </>
                  )}
                </select>
              </label>
            </details>
          )
        })}
      </fieldset>
    </section>
  )
}
