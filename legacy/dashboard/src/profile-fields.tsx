import { useState } from 'react'
import type { FormEvent } from 'react'
import { Plus } from 'lucide-react'
import { profileAliasKey, profileFieldLabel } from '../../src/shared/profile-fields.ts'
import type { ProfileLabel, ProfileLabelKind } from '../../src/shared/profile-fields.ts'
import { request } from './api.ts'
import { Modal } from './editor.tsx'

export function ProfileLabelsDialog({ kind, labels, close, updated }: {
  kind: ProfileLabelKind, labels: ProfileLabel[], close: () => void, updated: () => void,
}) {
  const [search, setSearch] = useState('')
  const [editing, setEditing] = useState(false)
  const [field, setField] = useState<ProfileLabel>()
  const [en, setEn] = useState('')
  const [zh, setZh] = useState('')
  const [aliases, setAliases] = useState('')
  const [error, setError] = useState('')
  const [busy, setBusy] = useState(false)
  const [notice, setNotice] = useState('')
  const matched = labels.filter(item =>
    [profileFieldLabel(item), ...item.aliases].some(label => profileAliasKey(label).includes(profileAliasKey(search))),
  )

  function edit(value?: ProfileLabel) {
    setEditing(true)
    setField(value?.en ? value : undefined)
    setEn(value?.en ?? '')
    setZh(value?.zh ?? '')
    setAliases(value && !value.en ? value.aliases[0] : '')
    setError('')
    setNotice('')
  }

  async function save(event: FormEvent) {
    event.preventDefault()
    setBusy(true)
    setError('')
    try {
      const input = { en, zh, aliases: aliases.split(/[\n,，]/).map(value => value.trim()).filter(Boolean) }
      const path = kind === 'field' ? 'profile-fields' : 'profile-tags'
      const saved = await request<ProfileLabel>(path + (field ? '/' + field.id : ''), {
        method: field ? 'PUT' : 'POST', data: input,
      })
      setField(saved)
      setAliases('')
      setNotice(kind === 'field' ? 'Field saved.' : 'Tag saved.')
      updated()
    } catch (reason) {
      setError(reason instanceof Error ? reason.message : 'Could not save the profile ' + kind + '.')
    } finally { setBusy(false) }
  }

  const plural = kind === 'field' ? 'fields' : 'tags'
  return <Modal title={'Profile ' + kind + ' directory'} close={() => { if (!busy) close() }}>
    <div className="editor field-directory">
      <p className="muted">{kind === 'field'
        ? 'Each field has one ID and two display labels. Add old field names as aliases to move their entries and history into a single field.'
        : 'Tags group related records. Add old tag names as aliases to update their tags across profile records.'}</p>
      {editing ? <form onSubmit={save}>
        <h3>{(field ? 'Edit ' : 'New bilingual ') + kind}</h3>
        <div className="form-grid">
          <label>Chinese label<input required value={zh} onChange={event => setZh(event.target.value)} maxLength={120} /></label>
          <label>English label<input required value={en} onChange={event => setEn(event.target.value)} maxLength={120} /></label>
          <label className="full">Add aliases<textarea rows={3} value={aliases} onChange={event => setAliases(event.target.value)}
            placeholder="One alias per line" /></label>
        </div>
        {!!field?.aliases.length && <p className="muted">Existing aliases · {field.aliases.join(' · ')}</p>}
        {error && <p className="notice danger" role="alert">{error}</p>}
        {notice && <p className="notice" role="status">{notice}</p>}
        <footer className="dialog-footer">
          <button className="button" type="button" disabled={busy} onClick={() => setEditing(false)}>Back to {plural}</button>
          <button className="button primary" disabled={busy}>{busy ? 'Saving…' : 'Save ' + kind}</button>
        </footer>
      </form> : <>
        <div className="section-bar">
          <input type="search" aria-label={'Filter profile ' + plural} value={search} onChange={event => setSearch(event.target.value)} placeholder={'Find a ' + kind + ' or alias'} />
          <button className="button primary" onClick={() => edit()}><Plus size={16} /> New {kind}</button>
        </div>
        {matched.length ? <ul className="record-list field-directory-list">{matched.map(item => <li key={item.id}>
          <button className="record-row" onClick={() => edit(item)}>
            <span className="row-copy">
              <strong>{profileFieldLabel(item)}</strong>
              {item.en ? item.aliases.length > 0 && <span>{item.aliases.join(' · ')}</span>
                : <span>Unmapped {kind}</span>}
            </span>
          </button>
        </li>)}</ul> : <p className="muted">No matching {plural}.</p>}
      </>}
    </div>
  </Modal>
}
