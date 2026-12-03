export const maxChatText = 40_000
export const maxChatImages = 4
export const maxChatImageBytes = 10 * 1024 * 1024
export const chatImageTypes = ['image/jpeg', 'image/png', 'image/webp'] as const
export type ChatImageType = typeof chatImageTypes[number]
export type ChatImage = { type: ChatImageType, data: string }

export type Conversation = { id: string, title: string, updatedAt: string }
export type ChatTurn = {
  id: string
  timestamp: string
  text: string
  imageCount: number
  status: 'offline' | 'pending' | 'complete' | 'failed'
  reply?: string
  warning?: string
  error?: string
}
export type ChatHistory = { turns: ChatTurn[], before?: string }
