import { z } from 'zod'
import { chatImageTypes, maxChatImages, maxChatImageBytes, maxChatText } from '../shared/chat.ts'
import { errorSummary } from '../shared/log.ts'
import type { Log } from '../shared/log.ts'
import { RunnerFailure } from '../memory/protocol.ts'
import type { ChannelQueue, TurnHandler } from '../memory/turns.ts'
import { DashboardChatError } from '../storage/dashboard-chat.ts'
import type { DashboardChatStore } from '../storage/dashboard-chat.ts'
import { imageExtensions, validImage, withChatImages } from './chat-images.ts'

const maxEncodedImage = 4 * Math.ceil(maxChatImageBytes / 3)
export const maxChatRequest = maxChatText * 6 + maxChatImages * maxEncodedImage + 2048
const payload = z.strictObject({
  id: z.uuid().refine(value => value === value.toLowerCase(), 'Use a lowercase message ID.'),
  offline: z.boolean().default(false),
  text: z.string().max(maxChatText),
  images: z.array(z.strictObject({
    type: z.enum(chatImageTypes), data: z.string().min(4).max(maxEncodedImage),
  })).max(maxChatImages),
})

export function dashboardChat(store: DashboardChatStore, handler: Pick<TurnHandler, 'handle'>, queue: ChannelQueue, log: Log) {
  let accepting = true

  const scheduled = new Set<string>()
  function enqueue(conversation: string, id: string) {
    if (scheduled.has(id)) return
    scheduled.add(id)
    const channelId = 'dashboard:' + conversation
    const sourceId = 'dashboard:' + id
    void queue.run(channelId, async () => {
      try {
        store.begin(id)
        const { text, timestamp, images } = store.input(id)
        const reply = await withChatImages(images.map(image => ({ type: image.type, data: Buffer.from(image.data, 'base64') })),
          paths => handler.handle({ sourceId, channelId, userId: 'dashboard-owner', timestamp, text, images: paths }))
        store.complete(id, reply)
      } catch (error) {
        log('Dashboard chat turn failed message=' + sourceId + ' ' + errorSummary(error), 'error')
        store.fail(id, error instanceof RunnerFailure
          ? error.message.replace(' Use /resume to select a session or /new to start fresh.', ' Start a new chat if this conversation cannot resume.')
            .replace(' Use /new.', ' Start a new chat.')
          : 'Could not complete this turn. Check the SoXin service and retry.')
      } finally { scheduled.delete(id) }
    }).catch(error => log('Dashboard could not save the turn status message=' + sourceId + ' ' + errorSummary(error), 'error'))
  }

  function requireAccepting() {
    if (!accepting) throw new DashboardChatError(503, 'SoXin is stopping. Try again after it restarts.')
  }

  function resume() {
    requireAccepting()
    for (const row of store.waiting()) enqueue(row.conversation,row.id)
  }

  return {
    resume,
    list: () => store.list(),
    history: (id: string, before?: string) => store.history(id, before),
    create() {
      requireAccepting()
      return store.create()
    },
    send(conversation: string, body: unknown) {
      requireAccepting()
      const { id, text, images, offline } = payload.parse(body)
      if (!text.trim() && !images.length) throw new DashboardChatError(400, 'Write a message or attach a photo.')
      for (const image of images) {
        const bytes = Buffer.from(image.data, 'base64')
        if (bytes.length > maxChatImageBytes || bytes.toString('base64') !== image.data || !validImage(bytes, imageExtensions[image.type])) {
          throw new DashboardChatError(400, 'Use a valid JPEG, PNG or WebP image of up to 10 MiB.')
        }
      }
      const deferred = offline || store.waiting().some(row=>row.conversation===conversation)
      if (store.accept(conversation,id,text,images,deferred) && !offline) {
        if (deferred) resume()
        else enqueue(conversation,id)
      }
    },
    retry(conversation: string, id: string) {
      requireAccepting()
      if (store.retry(conversation, id)) enqueue(conversation, id)
    },
    stop() { accepting = false },
  }
}
