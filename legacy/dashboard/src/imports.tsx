import { useEffect, useRef, useState } from 'react'
import { FileText, FolderOpen, Upload } from 'lucide-react'
import { maxImportBytes, maxImportFiles } from '../../src/shared/imports.ts'
import type { ImportDraft, ImportFile, ImportJob } from '../../src/shared/imports.ts'
import { moneyDecimal } from '../../src/shared/records.ts'
import { profileFieldLabel } from '../../src/shared/profile-fields.ts'
import type { RecordData } from '../../src/shared/records.ts'
import { request } from './api.ts'
import { auditDate, sections } from './presentation.ts'

type ImportDetail = { job: ImportJob, drafts: ImportDraft[] }
const reviewSize = 24
const statusName = {
  queued: 'Queued', extracting: 'Extracting', review: 'Ready for review',
  failed: 'Extraction failed', saved: 'Saved',
}
const outcomeName = { applied: 'Saved', duplicate: 'Already recorded', conflict: 'Existing record kept' }

async function decodeFile(file: File) {
  if (file.size > maxImportBytes) return
  const bytes = new Uint8Array(await file.arrayBuffer())
  const encoding = bytes[0] === 0xff && bytes[1] === 0xfe ? 'utf-16le'
    : bytes[0] === 0xfe && bytes[1] === 0xff ? 'utf-16be' : 'utf-8'
  try {
    const text = new TextDecoder(encoding, { fatal: true }).decode(bytes)
    if (text.trim() && !/[\u0000-\u0008\u000B\u000C\u000E-\u001F]/.test(text) && !/^%PDF-/.test(text)) return text
  } catch {
    // Folder selections can include binary files.
  }
}

function draftSummary(draft: ImportDraft): { title: string, detail: string } {
  switch (draft.domain) {
    case 'profile': {
      const data = draft.data as RecordData<'profile'>
      const tag = draft.profileTag ? profileFieldLabel(draft.profileTag) : data.tag
      return { title: draft.profileField ? profileFieldLabel(draft.profileField) : data.field, detail: tag + '\n' + data.description }
    }
    case 'diet': {
      const data = draft.data as RecordData<'diet'>
      return {
        title: data.mealDate + ' · ' + data.mealType,
        detail: data.description + (data.calories === null ? '' : ' · ' + data.calories + ' kcal'),
      }
    }
    case 'finance': {
      const data = draft.data as RecordData<'finance'>
      return {
        title: [data.month, data.kind === 'expense' ? 'Expenses' : 'Income', data.currency + ' ' + moneyDecimal(data.amountMinor, data.currency)].join(' · '),
        detail: data.details.map(item => item.label + (item.amountMinor === null ? '' : ' ' + moneyDecimal(item.amountMinor, data.currency))).join(', '),
      }
    }
    case 'workout': {
      const data = draft.data as RecordData<'workout'>
      return { title: data.workoutDate + ' · ' + data.part, detail: data.description }
    }
    case 'activity': {
      const data = draft.data as RecordData<'activity'>
      return {
        title: [data.eventDate, data.approximateTime, data.event].filter(Boolean).join(' · '),
        detail: [data.withWho, data.location, data.note].filter(Boolean).join(' · '),
      }
    }
  }
}

function message(reason: unknown) {
  return reason instanceof Error ? reason.message : 'The request could not be completed.'
}

export function ImportsPage({ timezone, onSaved }: { timezone: string, onSaved: () => void }) {
  const filePicker = useRef<HTMLInputElement>(null)
  const folderPicker = useRef<HTMLInputElement>(null)
  const [files, setFiles] = useState<File[]>([])
  const [jobs, setJobs] = useState<ImportJob[]>([])
  const [id, setId] = useState<string>()
  const [detail, setDetail] = useState<ImportDetail>()
  const [excluded, setExcluded] = useState(new Set<string>())
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState('')
  const [notice, setNotice] = useState('')
  const [offset, setOffset] = useState(0)
  const job = jobs.find(item => item.id === id)
  const status = job?.status

  function select(id: string) {
    setId(id)
    setDetail(undefined)
    setExcluded(new Set())
    setOffset(0)
    setError('')
  }

  useEffect(() => {
    if (folderPicker.current) folderPicker.current.setAttribute('webkitdirectory', '')
    let active = true
    const refresh = async () => {
      try {
        const items = await request<ImportJob[]>('imports')
        if (active) {
          setJobs(items)
          setId(previous => previous ?? items[0]?.id)
        }
      } catch (reason) {
        if (active) setError(message(reason))
      }
    }
    void refresh()
    const timer = setInterval(() => { void refresh() }, 2500)
    return () => { active = false; clearInterval(timer) }
  }, [])

  useEffect(() => {
    if (!id || (status !== 'review' && status !== 'saved')) return
    let active = true
    void request<ImportDetail>('imports/' + id).then(
      result => { if (active) setDetail(result) },
      reason => { if (active) setError(message(reason)) },
    )
    return () => { active = false }
  }, [id, status])

  function add(input: HTMLInputElement) {
    const next = Array.from(input.files ?? [])
    if (next.length) setFiles(current => [...current, ...next])
    input.value = ''
    setError('')
    setNotice('')
  }

  async function upload() {
    setBusy(true)
    setError('')
    setNotice('')
    try {
      const items: ImportFile[] = []
      let skipped = 0
      let bytes = 0
      for (const file of files) {
        let text
        try { text = await decodeFile(file) }
        catch { skipped++; continue }
        if (!text) { skipped++; continue }
        const item = { name: file.webkitRelativePath || file.name, text }
        bytes += new TextEncoder().encode(JSON.stringify(item)).length + 1
        if (bytes + 16 > maxImportBytes || items.length >= maxImportFiles) {
          throw new Error('This selection exceeds the upload limit. Split it into smaller batches.')
        }
        items.push(item)
      }
      if (!items.length) throw new Error('The selection contains no readable UTF-8 or UTF-16 text files.')
      const result = await request<ImportJob>('imports', { method: 'POST', data: { files: items } })
      select(result.id)
      setJobs(current => [result, ...current.filter(item => item.id !== result.id)])
      setFiles([])
      if (skipped) setNotice(skipped + ' unreadable, empty, oversized or non-text file(s) skipped.')
    } catch (reason) {
      setError(message(reason))
    } finally { setBusy(false) }
  }

  const selected = detail?.drafts.filter(draft => !excluded.has(draft.id) && (draft.domain !== 'profile' || draft.profileField)) ?? []
  async function retry() {
    if (!job) return
    setBusy(true)
    setError('')
    try {
      await request('imports/' + job.id + '/retry', { method: 'POST', data: {} })
      setJobs(current => current.map(item => item.id === job.id ? { ...item, status: 'queued' } : item))
    } catch (reason) { setError(message(reason)) }
    finally { setBusy(false) }
  }

  async function save() {
    if (!job) return
    setBusy(true)
    setError('')
    try {
      const result = await request<ImportDetail>('imports/' + job.id + '/save', {
        method: 'POST', data: { ids: selected.map(draft => draft.id) },
      })
      setDetail(result)
      setOffset(0)
      setJobs(current => current.map(item => item.id === job.id ? result.job : item))
      onSaved()
    } catch (reason) { setError(message(reason)) }
    finally { setBusy(false) }
  }

  const reviewed = detail?.job.id === id ? detail?.drafts ?? [] : []
  const reviewing = status === 'review'
  const displayed = status === 'saved' ? reviewed.filter(draft => draft.outcome) : reviewed
  const waiting = status === 'queued' || status === 'extracting'

  return <div className="import-page">
    <section className="panel" aria-labelledby="import-upload-title">
      <div className="panel-header"><h2 id="import-upload-title">Upload chat history</h2></div>
      <div className="import-body">
        <p className="muted">Choose exported chats or a folder. SoXin sends readable text to your configured memory model and prepares drafts for review.</p>
        <input type="file" ref={filePicker} multiple hidden onChange={event => add(event.currentTarget)} />
        <input type="file" ref={folderPicker} multiple hidden onChange={event => add(event.currentTarget)} />
        <div className="action-group import-actions">
          <button className="button" disabled={busy} onClick={() => filePicker.current?.click()}><FileText size={17} /> Choose files</button>
          <button className="button" disabled={busy} onClick={() => folderPicker.current?.click()}><FolderOpen size={17} /> Choose folder</button>
          {files.length > 0 && <button className="button" disabled={busy} onClick={() => setFiles([])}>Clear files</button>}
        </div>
        {files.length > 0 && <p className="muted">{files.length} file(s) selected</p>}
        <button className="button primary" disabled={busy || !files.length} onClick={() => void upload()}><Upload size={17} /> {busy && files.length ? 'Uploading…' : 'Upload and extract'}</button>
      </div>
    </section>

    {notice && <p className="notice" role="status">{notice}</p>}
    {error && <p className="notice danger" role="alert">{error}</p>}

    <div className="import-grid">
      <section className="panel" aria-labelledby="import-jobs-title">
        <div className="panel-header"><h2 id="import-jobs-title">Import jobs</h2></div>
        {jobs.length ? <ul className="record-list">{jobs.map(item => <li key={item.id}>
          <button className="record-row" aria-pressed={item.id === id} disabled={busy} onClick={() => { if (id !== item.id) select(item.id) }}>
            <span className="row-icon"><FileText size={18} aria-hidden="true" /></span>
            <span className="row-copy">
              <strong>{item.files} {item.files === 1 ? 'file' : 'files'} · {statusName[item.status]}</strong>
              <span>{auditDate(item.createdAt, timezone)}</span>
            </span>
          </button>
        </li>)}</ul> : <p className="import-body muted">Uploaded chats will appear here.</p>}
      </section>
      {job && <section className="panel" aria-labelledby="import-review-title">
        <div className="panel-header"><h2 id="import-review-title">{status === 'saved' ? 'Import results' : 'Review memory drafts'}</h2></div>
        <div className="import-body">
          <p role="status">{job.processed} of {job.chunks} chunks processed · {job.drafts} drafts{job.failed ? ' · ' + job.failed + ' failed' : ''}</p>
          {status === 'saved' && detail && <p className="muted">{displayed.filter(draft => draft.outcome === 'applied').length} saved · {displayed.filter(draft => draft.outcome === 'duplicate').length} already recorded · {displayed.filter(draft => draft.outcome === 'conflict').length} existing records kept</p>}
          {waiting && <progress aria-label="Extraction progress" value={job.processed + job.failed} max={job.chunks} />}
          {job.warnings.map(warning => <p key={warning} className="muted">{warning}</p>)}
          {job.errors.map(item => <p key={item} className="notice danger">{item}</p>)}
          {job.failed > 0 && !waiting && status !== 'saved' && <button className="button" disabled={busy} onClick={() => void retry()}>Retry failed chunks</button>}
          {reviewing && !!reviewed.length && <>
            <p className="muted">Your selection will become editable memory records. Existing profile values stay current, and older values go into field history.</p>
            <div className="action-group import-actions">
              <button className="button" disabled={busy} onClick={() => setExcluded(new Set())}>Select all</button>
              <button className="button" disabled={busy} onClick={() => setExcluded(new Set(reviewed.map(draft => draft.id)))}>Clear selection</button>
              <button className="button primary" disabled={busy || !selected.length} onClick={() => void save()}>Save {selected.length} selected</button>
            </div>
          </>}
          {reviewing && !job.drafts && <p className="muted">No eligible memories were found.</p>}
        </div>
        {displayed.length > 0 && !waiting && <ul className="record-list import-drafts">{displayed.slice(offset, offset + reviewSize).map(draft => {
          const summary = draftSummary(draft)
          const Icon = sections[draft.domain].icon
          const source = draft.source
          const unmapped = draft.domain === 'profile' && !draft.profileField
          return <li key={draft.id} className="import-draft">
            {reviewing && <input type="checkbox" checked={!unmapped && !excluded.has(draft.id)} disabled={busy || unmapped} aria-label={'Include ' + summary.title}
              onChange={event => {
                const next = new Set(excluded)
                if (event.target.checked) next.delete(draft.id)
                else next.add(draft.id)
                setExcluded(next)
              }} />}
            <div>
              <span className="import-domain"><Icon size={15} aria-hidden="true" />{sections[draft.domain].label}
                {draft.outcome && ' · ' + outcomeName[draft.outcome]}</span>
              <strong>{summary.title}</strong>
              {summary.detail && <p>{summary.detail}</p>}
              {reviewing && unmapped && <small>Map this field in the Profile directory before saving.</small>}
              <small>{source.file}{source.conversation !== source.file && ' · ' + source.conversation} · Message {source.message}{source.timestamp && ' · ' + auditDate(source.timestamp, timezone)}</small>
            </div>
          </li>
        })}</ul>}
        {displayed.length > reviewSize && <div className="pagination">
          <button className="button" disabled={!offset} onClick={() => setOffset(Math.max(0, offset - reviewSize))}>Previous</button>
          <span>Page {Math.floor(offset / reviewSize) + 1} of {Math.ceil(displayed.length / reviewSize)}</span>
          <button className="button" disabled={offset + reviewSize >= displayed.length} onClick={() => setOffset(offset + reviewSize)}>Next</button>
        </div>}
      </section>}
    </div>
  </div>
}
