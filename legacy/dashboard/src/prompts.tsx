import { useEffect, useState } from 'react'
import { maxPromptLength, promptIds } from '../../src/shared/prompts.ts'
import type { PromptDocument, PromptId } from '../../src/shared/prompts.ts'
import { ApiError, request } from './api.ts'

function PromptEditor({ id, active }: { id: PromptId, active: boolean }) {
  const path = 'prompts/' + id
  const [saved, setSaved] = useState<PromptDocument>()
  const [draft, setDraft] = useState('')
  const [loadError, setLoadError] = useState('')
  const [saveError, setSaveError] = useState('')
  const [conflict, setConflict] = useState(false)
  const [saving, setSaving] = useState(false)
  const [notice, setNotice] = useState('')
  const dirty = saved !== undefined && draft !== saved.content

  useEffect(() => {
    if (!active || saved || loadError) return
    let current = true
    void request<PromptDocument>(path).then(document => {
      if (!current) return
      setSaved(document)
      setDraft(document.content)
    }, error => {
      if (current) setLoadError(error instanceof Error ? error.message : 'Unable to load the prompt.')
    })
    return () => { current = false }
  }, [active, path, saved, loadError])

  useEffect(() => {
    if (!dirty) return
    const guard = (event: BeforeUnloadEvent) => event.preventDefault()
    window.addEventListener('beforeunload', guard)
    return () => window.removeEventListener('beforeunload', guard)
  }, [dirty])

  function reload() {
    if (dirty && !window.confirm('Discard this draft and reload the saved prompt?')) return
    setSaved(undefined)
    setLoadError('')
    setSaveError('')
    setConflict(false)
    setNotice('')
  }

  async function save() {
    if (!saved || !dirty || !draft.trim() || conflict || saving) return
    setSaving(true)
    setSaveError('')
    setNotice('')
    try {
      const document = await request<PromptDocument>(path, {
        method: 'PUT', data: { revision: saved.revision, content: draft },
      })
      setSaved(document)
      setDraft(document.content)
      setNotice('Prompt saved. The next model call that uses it will read the change.')
    } catch (error) {
      setConflict(error instanceof ApiError && error.status === 409)
      setSaveError(error instanceof Error ? error.message : 'Unable to save the prompt.')
    } finally {
      setSaving(false)
    }
  }

  if (!active) return null
  if (loadError) return <div className="prompt-editor">
    <p className="notice danger" role="alert">{loadError}</p>
    <button type="button" className="button" onClick={reload}>Retry</button>
  </div>
  if (!saved) return <p className="loading" role="status">Loading prompt…</p>
  return <div className="prompt-editor">
    <label htmlFor="prompt-markdown">Markdown</label>
    <textarea id="prompt-markdown" value={draft} maxLength={maxPromptLength} spellCheck={false} readOnly={saving}
      aria-describedby={id === 'memory' ? 'prompt-memory-hint' : undefined}
      onChange={event => { setDraft(event.target.value); setNotice(''); if (!conflict) setSaveError('') }} />
    {id === 'memory' && <p id="prompt-memory-hint" className="muted">Keep the Chat, Retrieval, Extraction, and History import headings.</p>}
    {saveError && <p className="notice danger" role="alert">{saveError}</p>}
    {notice && <p className="notice" role="status">{notice}</p>}
    <div className="prompt-footer">
      <span className="muted" role="status">{dirty ? 'Unsaved changes' : 'All changes saved'}</span>
      <div className="action-group">
        <button className="button" type="button" disabled={saving} onClick={reload}>Reload saved version</button>
        <button className="button primary" type="button" disabled={!dirty || !draft.trim() || conflict || saving}
          onClick={() => void save()}>{saving ? 'Saving…' : 'Save'}</button>
      </div>
    </div>
  </div>
}

export default function PromptsPage({ active }: { active: boolean }) {
  const [selected, setSelected] = useState<PromptId>('identity')
  return <section className="panel" hidden={!active} aria-label="Prompt editor">
    <div className="panel-header prompt-toolbar">
      <label htmlFor="prompt-file">Prompt file</label>
      <select id="prompt-file" value={selected} onChange={event => setSelected(event.target.value as PromptId)}>
        {promptIds.map(id => <option key={id} value={id}>{id}.md</option>)}
      </select>
    </div>
    {promptIds.map(id => <PromptEditor key={id} id={id} active={active && selected === id} />)}
  </section>
}
