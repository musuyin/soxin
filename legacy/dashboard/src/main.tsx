import { SyncPage } from './sync.tsx'
import { lazy, StrictMode, Suspense, useEffect, useRef, useState } from 'react'
import type { MouseEvent } from 'react'
import { createRoot } from 'react-dom/client'
import { Archive, ArrowDownLeft, ArrowRight, ArrowUpRight, BookOpen, ChevronLeft, ChevronRight, Ellipsis, Moon, Pencil, Plus, Sun, Trash2 } from 'lucide-react'
import { MotionConfig, motion } from 'motion/react'
import { domains, moneyDecimal } from '../../src/shared/records.ts'
import type { AnyEntry, Domain } from '../../src/shared/records.ts'
import { ApiError, request } from './api.ts'
import { DeleteDialog, Editor } from './editor.tsx'
import { ProfileLabelsDialog } from './profile-fields.tsx'
import { profileFieldLabel } from '../../src/shared/profile-fields.ts'
import type { ProfileLabel, ProfileLabelKind } from '../../src/shared/profile-fields.ts'
import { auditDate, entryDescription, entryTitle, sections } from './presentation.ts'
import './style.css'

type Page = 'chat' | 'overview' | 'imports' | 'prompts' | 'sync' | Domain
type Kind = 'income' | 'expense'
type Overview = { counts: Record<Domain, number>, recent: AnyEntry[], timezone: string, discord: string }
type Dialog = { kind: 'add', financeKind?: Kind } | { kind: 'edit' | 'delete', entry: AnyEntry }
const pageSize = 20
const mobilePages = [...domains, 'imports', 'prompts', 'sync'] as const
const desktopPages = ['chat', 'overview', ...mobilePages] as const
const currencies = Intl.supportedValuesOf('currency')
const PromptsPage = lazy(() => import('./prompts.tsx'))
const ChatPage = lazy(() => import('./chat.tsx').then(module => ({ default: module.ChatPage })))
const ImportsPage = lazy(() => import('./imports.tsx').then(module => ({ default: module.ImportsPage })))

function currentPage(): Page {
  const hash = location.hash.slice(1) as Page
  return hash === 'sync' || hash === 'chat' || hash === 'imports' || hash === 'prompts' || domains.includes(hash as Domain) ? hash : 'overview'
}

function useResource<T>(path: string | undefined, version: number) {
  const [result, setResult] = useState<{ path: string, data?: T, error?: string }>()
  useEffect(() => {
    if (!path) return
    let active = true
    void request<T>(path).then(
      data => { if (active) setResult({ path, data }) },
      reason => { if (active) setResult({ path, error: reason instanceof Error ? reason.message : 'Unable to load records.' }) },
    )
    return () => { active = false }
  }, [path, version])
  return path && result?.path === path ? result : undefined
}

function EntryList({ entries, selected, choose, timezone }: {
  entries: AnyEntry[], selected?: string, choose: (entry: AnyEntry) => void, timezone?: string,
}) {
  return <ul className="record-list">{entries.map(entry => {
    const Icon = sections[entry.domain].icon
    return <li key={entry.id}>
      <button className="record-row" aria-pressed={timezone ? undefined : selected === entry.id} onClick={() => choose(entry)}>
        <span className="row-icon"><Icon size={18} aria-hidden="true" /></span>
        <span className="row-copy"><strong>{entryTitle(entry)}</strong><span>{entryDescription(entry)}</span></span>
        {timezone && <time dateTime={entry.updatedAt}>{auditDate(entry.updatedAt, timezone)}</time>}
        <ChevronRight size={17} className="row-arrow" aria-hidden="true" />
      </button>
    </li>
  })}</ul>
}

function Empty({ title, children }: { title: string, children?: React.ReactNode }) {
  return <div className="empty">
    <span className="empty-icon"><BookOpen size={23} aria-hidden="true" /></span>
    <strong>{title}</strong>
    {children}
  </div>
}

function RecordsPanel({ domain, kind, month, currency, archived, version, selected, choose, add }: {
  domain: Domain, kind?: Kind, month: string, currency: string, archived?: boolean, version: number, selected?: string,
  choose: (entry: AnyEntry) => void, add: () => void,
}) {
  const [offset, setOffset] = useState(0)
  const params = new URLSearchParams({ limit: String(pageSize + 1), offset: String(offset) })
  if (kind) params.set('kind', kind)
  if (kind && month) params.set('month', month)
  if (kind && currency) params.set('currency', currency)
  if (archived) params.set('history', 'all')
  const records = useResource<AnyEntry[]>('records/' + domain + '?' + params, version)
  const Icon = kind === 'income' ? ArrowDownLeft : ArrowUpRight
  const entries = records?.data?.slice(0, pageSize)
  return <section className="panel list-panel">
    <div className="panel-header">
      <h2>{kind && <Icon size={18} className="accent-text" aria-hidden="true" />}{kind ? kind === 'income' ? 'Income' : 'Expenses' : 'Entries'}</h2>
      {kind && <button className="icon-button" aria-label={kind === 'income' ? 'Add income' : 'Add expense'} onClick={add}><Plus size={18} /></button>}
    </div>
    {!records && <p className="loading" role="status">Loading entries…</p>}
    {records?.error && <p className="notice danger inset" role="alert">{records.error}</p>}
    {entries && (entries.length
      ? <EntryList entries={entries} selected={selected} choose={choose} />
      : <Empty title={offset || month || currency ? 'No matching entries' : 'No entries yet'}>
        {!offset && <button className="button" onClick={add}><Plus size={16} /> Add {kind ? kind === 'income' ? 'income' : 'expense' : sections[domain].singular}</button>}
      </Empty>)}
    {entries && (!!offset || (records?.data?.length ?? 0) > pageSize) && <div className="pagination">
      <button className="icon-button" onClick={() => setOffset(offset - pageSize)} disabled={!offset} aria-label="Previous page"><ChevronLeft size={18} /></button>
      <span>Page {offset / pageSize + 1}</span>
      <button className="icon-button" onClick={() => setOffset(offset + pageSize)} disabled={(records?.data?.length ?? 0) <= pageSize} aria-label="Next page"><ChevronRight size={18} /></button>
    </div>}
  </section>
}

type DetailRow = [string, string | number | null]
function detailRows(entry: AnyEntry): DetailRow[] {
  switch (entry.domain) {
    case 'profile': return [['Field', entryTitle(entry)], ['Tag', entry.profileTag ? profileFieldLabel(entry.profileTag) : entry.data.tag],
      ['Status', entry.data.archived ? 'Archived' : 'Current'], ['Description', entry.data.description]]
    case 'diet': return [['Meal date', entry.data.mealDate], ['Estimated calories', entry.data.calories === null ? null : entry.data.calories + ' kcal'], ['Description', entry.data.description]]
    case 'finance': return [['Month', entry.data.month], ['Currency', entry.data.currency], ['Type', entry.data.kind === 'income' ? 'Income' : 'Expenses']]
    case 'workout': return [['Workout date', entry.data.workoutDate], ['Body area', entry.data.part], ['Exercises and sets', entry.data.description]]
    case 'activity': return [['Event date', entry.data.eventDate], ['Approximate time', entry.data.approximateTime], ['Companions', entry.data.withWho], ['Location', entry.data.location], ['Personal note', entry.data.note]]
  }
}

function Details({ entry, timezone, version, choose, edit, remove }: {
  entry: AnyEntry, timezone: string, version: number, choose: (entry: AnyEntry) => void, edit: () => void, remove: () => void,
}) {
  const [showHistory, setShowHistory] = useState(false)
  const [historyOffset, setHistoryOffset] = useState(0)
  const history = useResource<AnyEntry[]>(entry.domain === 'profile' && showHistory
    ? 'records/profile?' + new URLSearchParams({ history: 'all', field: entry.data.field, offset: String(historyOffset), limit: String(pageSize + 1) }) : undefined, version)
  const rows = detailRows(entry)
  return <section className="panel detail-panel" aria-label="Entry details">
    <div className="panel-header">
      <h2>Entry details</h2>
      <div className="action-group">
        <button className="icon-button" aria-label="Edit entry" onClick={edit}><Pencil size={17} /></button>
        <button className="icon-button delete-button" aria-label="Delete entry" onClick={remove}><Trash2 size={17} /></button>
      </div>
    </div>
    <div className="detail-body">
      <h3>{entryTitle(entry)}</h3>
      <dl>{rows.map(([label, value]) => <div key={label}><dt>{label}</dt><dd>{value || '—'}</dd></div>)}</dl>
      {entry.domain === 'finance' && <section className="finance-detail">
        <h4>Breakdown</h4>
        {entry.data.details.length ? <table>
          <thead><tr><th scope="col">Item</th><th scope="col">Amount</th></tr></thead>
          <tbody>{entry.data.details.map((item, index) => <tr key={index}>
            <td>{item.label}</td>
            <td>{item.amountMinor === null ? '—' : moneyDecimal(item.amountMinor, entry.data.currency)}</td>
          </tr>)}</tbody>
        </table> : <p className="muted">No breakdown recorded.</p>}
      </section>}
      <div className="audit">
        <span>Created <time dateTime={entry.createdAt}>{auditDate(entry.createdAt, timezone)}</time></span>
        <span>Updated <time dateTime={entry.updatedAt}>{auditDate(entry.updatedAt, timezone)}</time></span>
      </div>
      {entry.domain === 'profile' && <button className="button" aria-expanded={showHistory} onClick={() => setShowHistory(!showHistory)}><Archive size={16} /> Field history</button>}
    </div>
    {showHistory && <div className="history">
      {history?.error && <p className="notice danger inset" role="alert">{history.error}</p>}
      {history?.data && <EntryList entries={history.data.slice(0, pageSize)} selected={entry.id} choose={choose} />}
      {!!history?.data && (!!historyOffset || history.data.length > pageSize) && <div className="pagination">
        <button className="icon-button" onClick={() => setHistoryOffset(historyOffset - pageSize)} disabled={!historyOffset} aria-label="Previous history page"><ChevronLeft size={18} /></button>
        <span>Page {historyOffset / pageSize + 1}</span>
        <button className="icon-button" onClick={() => setHistoryOffset(historyOffset + pageSize)} disabled={history.data.length <= pageSize} aria-label="Next history page"><ChevronRight size={18} /></button>
      </div>}
    </div>}
  </section>
}

function App() {
  const [page, setPage] = useState<Page>(currentPage)
  const [chatOpened, setChatOpened] = useState(page === 'chat')
  const [promptsOpened, setPromptsOpened] = useState(page === 'prompts')
  const [menu, setMenu] = useState(false)
  const mobileMenu = useRef<HTMLDivElement>(null)
  const mobileMenuButton = useRef<HTMLButtonElement>(null)
  const [theme, setTheme] = useState(() => localStorage.getItem('soxin-theme') || (matchMedia('(prefers-color-scheme: dark)').matches ? 'dark' : 'light'))
  const [version, setVersion] = useState(0)
  const [selection, setSelection] = useState<AnyEntry>()
  const [dialog, setDialog] = useState<Dialog>()
  const [directory, setDirectory] = useState<ProfileLabelKind>()
  const [month, setMonth] = useState('')
  const [currency, setCurrency] = useState('')
  const [archived, setArchived] = useState(false)
  const [notice, setNotice] = useState('')
  const stats = useResource<Overview>('overview', version)
  const profileFields = useResource<ProfileLabel[]>(page === 'profile' ? 'profile-fields' : undefined, version)
  const profileTags = useResource<ProfileLabel[]>(page === 'profile' ? 'profile-tags' : undefined, version)
  const timezone = stats?.data?.timezone ?? 'UTC'

  useEffect(() => {
    document.documentElement.dataset.theme = theme
    localStorage.setItem('soxin-theme', theme)
  }, [theme])
  useEffect(() => {
    if (page === 'prompts') setPromptsOpened(true)
    if (page === 'chat') setChatOpened(true)
  }, [page])
  useEffect(() => {
    const update = () => {
      setPage(currentPage())
      setSelection(undefined)
      setDialog(undefined)
      setDirectory(undefined)
      setMenu(false)
    }
    addEventListener('popstate', update)
    return () => removeEventListener('popstate', update)
  }, [])
  useEffect(() => {
    const interval = setInterval(() => setVersion(value => value + 1), 15000)
    return () => clearInterval(interval)
  }, [])
  useEffect(() => {
    if (!menu) return
    function closeOutside(event: PointerEvent) {
      if (event.target instanceof Node && !mobileMenu.current?.contains(event.target)) setMenu(false)
    }
    function closeOnEscape(event: KeyboardEvent) {
      if (event.key === 'Escape') {
        setMenu(false)
        mobileMenuButton.current?.focus()
      }
    }
    const mobile = matchMedia('(max-width: 760px)')
    const closeOnResize = () => { if (!mobile.matches) setMenu(false) }
    document.addEventListener('pointerdown', closeOutside)
    document.addEventListener('keydown', closeOnEscape)
    mobile.addEventListener('change', closeOnResize)
    return () => {
      document.removeEventListener('pointerdown', closeOutside)
      document.removeEventListener('keydown', closeOnEscape)
      mobile.removeEventListener('change', closeOnResize)
    }
  }, [menu])

  useEffect(()=>{
    function reconnect() {
      if(navigator.onLine) void request('chat/reconnect',{method:'POST',data:{}}).catch(()=>{})
    }
    reconnect()
    window.addEventListener('online',reconnect)
    return ()=>window.removeEventListener('online',reconnect)
  },[])

  function open(target: Page, entry?: AnyEntry, add = false) {
    if (page !== target) history.pushState(null, '', target === 'overview' ? '/' : '#' + target)
    setPage(target)
    setSelection(entry)
    setDialog(add ? { kind: 'add' } : undefined)
    setMenu(false)
    setNotice('')
    setVersion(value => value + 1)
  }

  async function refresh() {
    setVersion(value => value + 1)
    setDialog(undefined)
    if (!selection) return
    try {
      setSelection(await request<AnyEntry>('records/' + selection.domain + '/' + selection.id))
      setNotice('Entry refreshed.')
    } catch (error) {
      if (error instanceof ApiError && error.status === 404) setSelection(undefined)
      setNotice(error instanceof Error ? error.message : 'Unable to refresh the entry.')
    }
  }

  const add = (financeKind?: Kind) => setDialog({ kind: 'add', financeKind })
  const discord = stats?.data?.discord
  function navigationLink(key: Page, label = sections[key].label, className?: string) {
    const Icon = sections[key].icon
    function follow(event: MouseEvent<HTMLAnchorElement>) {
      if (event.ctrlKey || event.metaKey || event.altKey || event.shiftKey) return
      event.preventDefault()
      if (menu) mobileMenuButton.current?.focus({ preventScroll: true })
      open(key)
    }
    return <a key={key} className={className} href={key === 'overview' ? '/' : '#' + key}
      aria-current={page === key ? 'page' : undefined} onClick={follow}>
      <Icon size={18} aria-hidden="true" /><span>{label}</span>
    </a>
  }
  const dark = theme === 'dark'
  const toggleTheme = () => setTheme(dark ? 'light' : 'dark')
  return <MotionConfig reducedMotion="user">
    <a className="skip-link" href="#main-content" onClick={event => {
      event.preventDefault()
      document.getElementById('main-content')?.focus()
    }}>Skip to content</a>
    <div className={page === 'chat' ? 'shell chat-shell' : 'shell'}>
      <aside className="rail">
        <div className="brand">
          <img className="brand-mark" src="/soxin-192.png" alt="" width="38" height="38" />
          <strong>SoXin</strong>
        </div>
        <nav aria-label="Dashboard sections" className="navigation">
          {desktopPages.map(key => navigationLink(key))}
        </nav>
        <div className="rail-footer">
          <span className="workspace-dot" />
          <span>Local workspace</span>
        </div>
      </aside>
      <div className="workspace">
        <header className="workspace-header">
          <div className="workspace-title">
            <img className="brand-mark mobile-brand" src="/soxin-192.png" alt="" width="34" height="34" />
            <h1>{sections[page].label}</h1>
          </div>
          <div className="action-group desktop-actions">
            {discord && discord !== 'disabled' && <span className="connection"><i className={discord === 'connected' ? 'connected' : undefined} />{'Discord ' + discord}</span>}
            <button className="icon-button theme-toggle" aria-label={'Switch to ' + (dark ? 'light' : 'dark') + ' mode'} onClick={toggleTheme}>
              {dark ? <Sun size={19} /> : <Moon size={19} />}
            </button>
          </div>
          <div className="mobile-actions" ref={mobileMenu}>
            {page === 'chat' ? navigationLink('overview', 'Memory', 'mobile-shortcut') : navigationLink('chat', 'Chat', 'mobile-shortcut')}
            <button className="icon-button menu-toggle" type="button" ref={mobileMenuButton}
              aria-label="More sections" aria-controls="mobile-navigation" aria-expanded={menu}
              onClick={() => setMenu(value => !value)}><Ellipsis size={22} aria-hidden="true" /></button>
            <nav id="mobile-navigation" aria-label="More sections" className="mobile-navigation" hidden={!menu}>
              {page !== 'chat' && navigationLink('overview', 'Memory')}
              {mobilePages.map(key => navigationLink(key))}
              <button type="button" onClick={toggleTheme}>
                {dark ? <Sun size={18} aria-hidden="true" /> : <Moon size={18} aria-hidden="true" />}
                <span>{dark ? 'Light mode' : 'Dark mode'}</span>
              </button>
            </nav>
          </div>
        </header>
        <main id="main-content" tabIndex={-1}>
          {notice && <p className="notice" role="status">{notice}</p>}
          {page === 'overview' ? <>
            <section aria-labelledby="collections-title">
              <div className="section-bar overview-title"><h2 id="collections-title">Memory collections</h2><span>{stats?.data && Object.values(stats.data.counts).reduce((sum, count) => sum + count, 0) + ' entries'}</span></div>
              {stats?.error && <p className="notice danger" role="alert">{stats.error} <button className="button" onClick={() => void refresh()}>Retry</button></p>}
              <div className="collection-grid">{domains.map(domain => {
                const { icon: Icon, label } = sections[domain]
                const count = stats?.data?.counts[domain]
                return <motion.button key={domain} className="collection" whileHover={{ y: -2 }} transition={{ duration: 0.15 }}
                  onClick={() => open(domain, undefined, count === 0)}>
                  <span className="collection-heading"><span className="collection-icon"><Icon size={19} aria-hidden="true" /></span>{label}</span>
                  <span className="collection-count">{count ?? '—'}</span>
                  <span className="collection-action">{count === 0 ? 'Add first entry' : 'View entries'}<ArrowRight size={15} aria-hidden="true" /></span>
                </motion.button>
              })}</div>
            </section>
            <section className="panel recent-panel">
              <div className="panel-header"><h2>Recent entries</h2>
                {stats?.data?.recent.length ? <span className="muted">Last updated</span> : null}
              </div>
              {!stats && <p className="loading" role="status">Loading entries…</p>}
              {stats?.data && (stats.data.recent.length ? <EntryList entries={stats.data.recent} timezone={timezone} choose={entry => open(entry.domain, entry)} />
                : <Empty title="No recorded memories yet"><p>Choose a collection above to add your first entry.</p></Empty>)}
            </section>
          </> : page === 'imports' ? <Suspense fallback={<p className="loading" role="status">Loading imports…</p>}>
            <ImportsPage timezone={timezone} onSaved={() => setVersion(value => value + 1)} />
          </Suspense> : page === 'sync' ? <SyncPage/> : page === 'prompts' || page === 'chat' ? null : <>
            <div className="section-bar domain-toolbar">
              {page === 'finance' ? <div className="filters">
                <label>Month <input type="month" value={month} onChange={event => setMonth(event.target.value)} /></label>
                <label>Currency <select value={currency} onChange={event => setCurrency(event.target.value)}>
                  <option value="">All currencies</option>
                  {currencies.map(code => <option value={code} key={code}>{code}</option>)}
                </select></label>
                {(month || currency) && <button className="button" onClick={() => { setMonth(''); setCurrency('') }}>Clear filters</button>}
              </div> : <div className="filters">
                <span className="muted">{stats?.data ? stats.data.counts[page] + (page === 'profile' ? ' current entries' : ' entries') : ''}</span>
                {page === 'profile' && <label className="inline-filter"><input type="checkbox" checked={archived} onChange={event => setArchived(event.target.checked)} /> Include archived</label>}
              </div>}
              {page === 'profile' && <div className="action-group">
                <button className="button" onClick={() => setDirectory('field')}>Manage fields</button>
                <button className="button" onClick={() => setDirectory('tag')}>Manage tags</button>
              </div>}
              <button className="button primary" onClick={() => add()}><Plus size={18} /> Add {sections[page].singular}</button>
            </div>
            <div className={'record-layout' + (page === 'finance' ? ' finance-layout' : '') + (selection ? ' showing-detail' : '')}>
              {page === 'finance' ? <div className="finance-grid">{(['income', 'expense'] as const).map(kind =>
                <RecordsPanel key={kind + month + currency} domain={page} kind={kind} month={month} currency={currency}
                  version={version} selected={selection?.id} choose={setSelection} add={() => add(kind)} />)}</div>
                : <RecordsPanel key={page + archived} domain={page} month="" currency="" version={version} archived={page === 'profile' && archived}
                  selected={selection?.id} choose={setSelection} add={() => add()} />}
              {selection && <Details key={selection.domain === 'profile' ? selection.data.field : selection.id}
                entry={selection} timezone={timezone} version={version} choose={setSelection}
                edit={() => { setNotice(''); setDialog({ kind: 'edit', entry: selection }) }}
                remove={() => { setNotice(''); setDialog({ kind: 'delete', entry: selection }) }} />}
            </div>
          </>}
          {(page === 'prompts' || promptsOpened) && <Suspense fallback={page === 'prompts' ? <p className="loading" role="status">Loading editor…</p> : null}>
            <PromptsPage active={page === 'prompts'} />
          </Suspense>}
          {(page === 'chat' || chatOpened) && <Suspense fallback={page === 'chat' ? <p className="loading" role="status">Loading chat…</p> : null}>
            <ChatPage active={page === 'chat'} />
          </Suspense>}
        </main>
      </div>
    </div>
    {page === 'profile' && directory && <ProfileLabelsDialog kind={directory}
      labels={(directory === 'field' ? profileFields?.data : profileTags?.data) ?? []}
      close={() => setDirectory(undefined)} updated={() => { setSelection(undefined); setVersion(value => value + 1) }} />}
    {dialog && page !== 'sync' && page !== 'overview' && page !== 'imports' && page !== 'prompts' && page !== 'chat' && (dialog.kind === 'delete'
      ? <DeleteDialog entry={dialog.entry} close={() => setDialog(undefined)} refresh={refresh}
        deleted={() => { setDialog(undefined); setSelection(undefined); setNotice('Entry deleted.'); setVersion(value => value + 1) }} />
      : <Editor domain={page} entry={dialog.kind === 'edit' ? dialog.entry : undefined} timezone={timezone}
        profileFields={profileFields?.data}
        profileTags={profileTags?.data}
        kind={dialog.kind === 'add' ? dialog.financeKind : undefined} month={month} currency={currency}
        close={() => setDialog(undefined)} refresh={refresh}
        saved={entry => { setDialog(undefined); setSelection(entry); setNotice('Entry saved.'); setVersion(value => value + 1) }} />)}
  </MotionConfig>
}

createRoot(document.getElementById('root')!).render(<StrictMode><App /></StrictMode>)
