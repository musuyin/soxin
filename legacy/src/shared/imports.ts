import { z } from 'zod'
import type { Domain, RecordData } from './records.ts'
import type { ProfileLabel } from './profile-fields.ts'

export const maxImportBytes = 32 * 1024 * 1024
export const maxImportFiles = 2000
export const importFilesSchema = z.strictObject({
  files: z.array(z.strictObject({
    name: z.string().trim().min(1).max(512),
    text: z.string().min(1).max(maxImportBytes),
  })).min(1).max(maxImportFiles),
})
export type ImportFile = z.infer<typeof importFilesSchema>['files'][number]

export type ImportStatus = 'queued' | 'extracting' | 'review' | 'failed' | 'saved'
export type ImportJob = {
  id: string
  createdAt: string
  files: number
  chunks: number
  processed: number
  failed: number
  drafts: number
  status: ImportStatus
  errors: string[]
  warnings: string[]
}
export type ImportSource = {
  file: string
  conversation: string
  message: string
  timestamp: string | null
}
export type ImportDraft = {
  id: string
  domain: Domain
  data: RecordData
  source: ImportSource
  profileField?: ProfileLabel
  profileTag?: ProfileLabel
  outcome?: 'applied' | 'duplicate' | 'conflict'
}
