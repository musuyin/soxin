import { useEffect, useLayoutEffect, useRef, useState } from 'react'
import type { FormEvent } from 'react'
import { ArrowDown, ArrowUp, Camera, History, Plus, RotateCcw, X } from 'lucide-react'
import { chatImageTypes, maxChatImageBytes, maxChatImages, maxChatText } from '../../src/shared/chat.ts'
import type { ChatHistory, ChatImage, ChatImageType, ChatTurn, Conversation } from '../../src/shared/chat.ts'
import { ApiError, request } from './api.ts'

const conversationsPath = 'chat/conversations'
type Attachment = ChatImage & { name: string }
type View = ChatHistory & { conversation: string }

function message(error: unknown) {
  if (error instanceof ApiError && Object.keys(error.issues).length) return Object.values(error.issues)[0]
  return error instanceof Error ? error.message : 'Could not complete this action.'
}

function readPhoto(file: File): Promise<Attachment> {
  return new Promise((resolve, reject) => {
    const reader = new FileReader()
    reader.onload = () => {
      const url = String(reader.result)
      resolve({ name: file.name, type: file.type as ChatImageType, data: url.slice(url.indexOf(',') + 1) })
    }
    reader.onerror = () => reject(new Error('Could not open the selected photo.'))
    reader.readAsDataURL(file)
  })
}

function mergeLatest(previous: View | undefined, conversation: string, next: ChatHistory): View {
  const overlap = previous?.conversation === conversation
    ? previous.turns.findIndex(turn => turn.id === next.turns[0]?.id) : -1
  if (previous && overlap > 0) {
    return { conversation, turns: [...previous.turns.slice(0, overlap), ...next.turns], before: previous.before }
  }
  return { conversation, ...next }
}

function ChatMessage({ turn, showRetry, retry }: { turn: ChatTurn, showRetry: boolean, retry: () => void }) {
  return <li className="chat-turn">
    <div className="chat-message chat-user">
      <p className="chat-speaker">You</p>
      {turn.text && <p className="chat-text">{turn.text}</p>}
      {!!turn.imageCount && <p className="chat-photo-note"><Camera size={15} aria-hidden="true" />{turn.imageCount === 1 ? '1 photo' : turn.imageCount + ' photos'}</p>}
    </div>
    {turn.status === 'complete' && <div className="chat-message chat-reply">
      <p className="chat-speaker">SoXin</p>
      <p className="chat-text">{turn.reply}</p>
      {turn.warning && <p className="notice chat-warning" role="status">{turn.warning}</p>}
    </div>}
    {turn.status === 'offline' && <p className="chat-progress" role="status">Queued for reconnect</p>}
    {turn.status === 'pending' && <p className="chat-progress" role="status"><span aria-hidden="true" />SoXin is replying…</p>}
    {turn.status === 'failed' && <div className="chat-message chat-reply">
      <p className="notice danger" role="alert">{turn.error}</p>
      {showRetry && <button className="button" type="button" onClick={retry}><RotateCcw size={16} aria-hidden="true" /> Retry</button>}
    </div>}
  </li>
}

export function ChatPage({ active }: { active: boolean }) {
  const [conversations, setConversations] = useState<Conversation[]>()
  const [selected, setSelected] = useState('')
  const [view, setView] = useState<View>()
  const [text, setText] = useState('')
  const [images, setImages] = useState<Attachment[]>([])
  const [working, setWorking] = useState(false)
  const [readingPhotos, setReadingPhotos] = useState(false)
  const [loadingOlder, setLoadingOlder] = useState(false)
  const [version, setVersion] = useState(0)
  const [queued, setQueued] = useState<string>()
  const [error, setError] = useState('')
  const [historyError, setHistoryError] = useState('')
  const [awayFromLatest, setAwayFromLatest] = useState(false)
  const attempt = useRef<string>(undefined)
  const files = useRef<HTMLInputElement>(null)
  const feed = useRef<HTMLDivElement>(null)
  const stickToEnd = useRef(true)
  const oldHeight = useRef<number>(undefined)

  const current = view?.conversation === selected ? view : undefined
  const latest = current?.turns.at(-1)
  const pending = latest?.status === 'pending' || !!queued

  useEffect(() => {
    if (!active) return
    let alive = true
    void request<Conversation[]>(conversationsPath).then(items => {
      if (!alive) return
      setConversations(items)
      setSelected(id => id || items.find(item => item.id === localStorage.getItem('soxin-chat'))?.id || items[0]?.id || '')
    }, reason => { if (alive) setError(message(reason)) })
    return () => { alive = false }
  }, [active, version])

  useEffect(() => {
    if (!active || !selected) return
    localStorage.setItem('soxin-chat', selected)
    let alive = true
    let timer: ReturnType<typeof setTimeout>
    async function refresh() {
      try {
        const next = await request<ChatHistory>(conversationsPath + '/' + selected)
        if (!alive) return
        setView(previous => mergeLatest(previous, selected, next))
        setHistoryError('')
        if (next.turns.some(turn => turn.status === 'pending' || turn.status === 'offline')) timer = setTimeout(refresh, 1800)
        setQueued(id => next.turns.some(turn => turn.id === id) ? undefined : id)
      } catch (reason) {
        if (!alive) return
        setHistoryError(message(reason))
        timer = setTimeout(refresh, 4000)
      }
    }
    void refresh()
    return () => { alive = false; clearTimeout(timer) }
  }, [active, selected, version])

  useLayoutEffect(() => {
    const element = feed.current
    if (!element || !active) return
    if (oldHeight.current !== undefined) {
      element.scrollTop += element.scrollHeight - oldHeight.current
      oldHeight.current = undefined
    } else if (stickToEnd.current) element.scrollTop = element.scrollHeight
  }, [active, current])

  function select(id: string) {
    setSelected(id)
    setText('')
    setImages([])
    setError('')
    setHistoryError('')
    setQueued(undefined)
    attempt.current = undefined
    oldHeight.current = undefined
    stickToEnd.current = true
    setAwayFromLatest(false)
  }

  async function create() {
    const conversation = await request<Conversation>(conversationsPath, { method: 'POST', data: {} })
    setConversations(previous => [conversation, ...(previous ?? []).filter(item => item.id !== conversation.id)])
    setView({ conversation: conversation.id, turns: [] })
    return conversation.id
  }

  async function newChat() {
    setWorking(true)
    try { select(await create()) } catch (reason) { setError(message(reason)) } finally { setWorking(false) }
  }

  async function attach(chosen: File[]) {
    setError('')
    if (images.length + chosen.length > maxChatImages) {
      setError('Attach up to four photos per message.')
      return
    }
    if (chosen.some(file => !chatImageTypes.some(type => type === file.type) || file.size > maxChatImageBytes || file.size === 0)) {
      setError('Use JPEG, PNG or WebP photos of up to 10 MiB each.')
      return
    }
    setReadingPhotos(true)
    try {
      const loaded = await Promise.all(chosen.map(readPhoto))
      attempt.current = undefined
      setImages(previous => [...previous, ...loaded])
    } catch (reason) { setError(message(reason)) } finally { setReadingPhotos(false) }
  }

  async function send(event: FormEvent) {
    event.preventDefault()
    if (working || pending || readingPhotos || (!text.trim() && !images.length)) return
    setWorking(true)
    setError('')
    stickToEnd.current = true
    const id = attempt.current ?? crypto.randomUUID()
    attempt.current = id
    try {
      const conversation = selected || await create()
      if (!selected) setSelected(conversation)
      await request(conversationsPath + '/' + conversation, {
        method: 'POST', data: { id, text, offline: !navigator.onLine, images: images.map(({ type, data }) => ({ type, data })) },
      })
      setQueued(id)
      setText('')
      setImages([])
      attempt.current = undefined
    } catch (reason) {
      setError(message(reason))
    } finally {
      setVersion(value => value + 1)
      setWorking(false)
    }
  }

  async function retry(turn: ChatTurn) {
    setWorking(true)
    setError('')
    stickToEnd.current = true
    try {
      await request(conversationsPath + '/' + selected + '/' + turn.id + '/retry', { method: 'POST', data: {} })
      setQueued(turn.id)
    } catch (reason) { setError(message(reason)) } finally {
      setVersion(value => value + 1)
      setWorking(false)
    }
  }

  async function loadOlder() {
    if (!current?.before) return
    setLoadingOlder(true)
    try {
      const older = await request<ChatHistory>(conversationsPath + '/' + selected + '?before=' + encodeURIComponent(current.before))
      oldHeight.current = feed.current?.scrollHeight
      setView(previous => previous?.conversation === selected
        ? { conversation: selected, turns: [...older.turns, ...previous.turns], before: older.before } : previous)
    } catch (reason) { setError(message(reason)) } finally { setLoadingOlder(false) }
  }

  return <section className="chat-page" hidden={!active} aria-label="Chat">
    <div className="chat-toolbar">
      <label className="sr-only" htmlFor="chat-history">Conversations</label>
      <div className="chat-history-picker">
        <History size={17} aria-hidden="true" />
        <select id="chat-history" value={selected} disabled={working || readingPhotos || loadingOlder} onChange={event => select(event.target.value)}>
          {!selected && <option value="">Conversations</option>}
          {conversations?.map(item => <option key={item.id} value={item.id}>{item.title}</option>)}
        </select>
      </div>
      <button type="button" className="button chat-new" onClick={() => void newChat()} disabled={working || readingPhotos || loadingOlder}>
        <Plus size={18} aria-hidden="true" /> New chat
      </button>
    </div>
    <div className="chat-feed-frame">
    <div ref={feed} className="chat-feed" aria-label="Conversation messages" tabIndex={0} onScroll={event => {
      const { scrollHeight, scrollTop, clientHeight } = event.currentTarget
      stickToEnd.current = scrollHeight - scrollTop - clientHeight < 80
      setAwayFromLatest(!stickToEnd.current)
    }}>
      {historyError && <p className="notice danger" role="alert">{historyError}</p>}
      {selected && !current && !historyError && <p className="loading" role="status">Loading conversation…</p>}
      {current?.before && <button className="button chat-older" type="button" disabled={loadingOlder} onClick={() => void loadOlder()}>
        {loadingOlder ? 'Loading…' : 'Earlier messages'}
      </button>}
      {(!selected || current?.turns.length === 0) && <div className="chat-empty">
        <img className="chat-empty-mark" src="/soxin-192.png" alt="" width="76" height="76" />
        <p>What’s on your mind?</p>
      </div>}
      <ol className="chat-turns">{current?.turns.map(turn => <ChatMessage key={turn.id} turn={turn}
        showRetry={latest?.id === turn.id && !working && !pending} retry={() => void retry(turn)} />)}</ol>
      {queued && latest?.status !== 'pending' && <p role="status" className="chat-progress">Sending…</p>}
    </div>
    {awayFromLatest && <button type="button" className="button chat-latest" onClick={() => {
      if (feed.current) feed.current.scrollTop = feed.current.scrollHeight
    }}><ArrowDown size={16} aria-hidden="true" /> Latest</button>}
    </div>
    <form className="chat-composer" onSubmit={event => void send(event)}>
      {error && <p className="notice danger" role="alert">{error}</p>}
      {!!images.length && <ul className="chat-attachments">{images.map((image, index) => <li key={index}>
        <img src={`data:${image.type};base64,${image.data}`} alt={image.name} />
        <button className="icon-button" aria-label={'Remove ' + image.name} type="button" disabled={working} onClick={() => {
          attempt.current = undefined
          setImages(previous => previous.filter((_, position) => position !== index))
        }}><X size={17} aria-hidden="true" /></button>
      </li>)}</ul>}
      <div className="chat-actions">
        <input ref={files} type="file" multiple accept={chatImageTypes.join(',')} hidden onChange={event => {
          const chosen = Array.from(event.target.files ?? [])
          event.target.value = ''
          if (chosen.length) void attach(chosen)
        }} />
        <button className="icon-button" type="button" aria-label="Attach photos" disabled={working || readingPhotos || images.length >= maxChatImages}
          onClick={() => files.current?.click()}><Camera size={21} aria-hidden="true" /></button>
        <label className="sr-only" htmlFor="chat-text">Message</label>
        <textarea id="chat-text" rows={1} placeholder="Message SoXin" maxLength={maxChatText} value={text} disabled={working} onChange={event => {
          attempt.current = undefined
          setText(event.target.value)
        }} />
        <button className="button primary chat-send" type="submit" disabled={working || pending || readingPhotos || (!!selected && !current) || (!text.trim() && !images.length)}>
          <ArrowUp size={19} aria-hidden="true" /> <span className="chat-send-label">Send</span>
        </button>
      </div>
      {text.length >= maxChatText * .9 && <span className="chat-length muted">{text.length.toLocaleString()} / {maxChatText.toLocaleString()}</span>}
    </form>
  </section>
}
