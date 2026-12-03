import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { mkdtemp, rm, writeFile } from 'node:fs/promises'
import type { ChatImageType } from '../shared/chat.ts'

export const imageExtensions = {
  'image/jpeg': '.jpg', 'image/png': '.png', 'image/webp': '.webp',
} satisfies Record<ChatImageType, string>

export function validImage(data: Buffer, suffix: string) {
  if (suffix === '.jpg') return data.length >= 3 && data[0] === 0xff && data[1] === 0xd8 && data[2] === 0xff
  if (suffix === '.png') return data.subarray(0, 8).equals(Buffer.from('89504e470d0a1a0a', 'hex'))
  return data.toString('ascii', 0, 4) === 'RIFF' && data.toString('ascii', 8, 12) === 'WEBP'
}

export async function withChatImages<T>(
  images: { type: ChatImageType, data: Buffer }[], work: (paths: string[]) => Promise<T>,
) {
  if (!images.length) return work([])
  const directory = await mkdtemp(join(tmpdir(), 'soxin-chat-images-'))
  try {
    const paths: string[] = []
    for (const [index, image] of images.entries()) {
      const path = join(directory, String(index) + imageExtensions[image.type])
      await writeFile(path, image.data, { mode: 0o600 })
      paths.push(path)
    }
    return await work(paths)
  } finally {
    await rm(directory, { recursive: true, force: true }).catch(() => {})
  }
}
