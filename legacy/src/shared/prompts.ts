export const promptIds = ['identity', 'personality', 'conversation', 'technical', 'memory'] as const
export type PromptId = typeof promptIds[number]
export type PromptDocument = { content: string, revision: string }

export const maxPromptLength = 64_000
export const memoryPromptSections = ['Chat', 'Retrieval', 'Extraction', 'History import'] as const
export type MemoryPromptSection = typeof memoryPromptSections[number]

export function memorySection(source: string, title: MemoryPromptSection) {
  const matches = source.split(/^## /m).slice(1)
    .map(block => block.split(/\r?\n/)).filter(([heading]) => heading === title)
  if (matches.length === 1) return matches[0].slice(1).join('\n').trim()
}
