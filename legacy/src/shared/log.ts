import { z } from 'zod'

export type LogLevel = 'info' | 'warn' | 'error'
export type Log = (event: string, level?: LogLevel) => void

export const serviceLog: Log = (event, level = 'info') => {
  const line = '[SoXin] ' + new Date().toISOString() + ' ' + level.toUpperCase() + ' ' + event
  if (level === 'error') console.error(line)
  else if (level === 'warn') console.warn(line)
  else console.log(line)
}

function safeToken(value: unknown) {
  if (typeof value === 'number' && Number.isFinite(value)) return String(value)
  if (typeof value === 'string' && /^[a-zA-Z0-9_.-]{1,64}$/.test(value)) return value
}

export function errorSummary(error: unknown) {
  const details = error && typeof error === 'object'
    ? error as { name?: unknown, code?: unknown, status?: unknown, cause?: { code?: unknown } }
    : undefined
  const fields = {
    error: safeToken(details?.name) ?? 'UnknownError',
    code: safeToken(details?.code),
    status: safeToken(details?.status),
    cause: safeToken(details?.cause?.code),
    issues: error instanceof z.ZodError ? error.issues.slice(0, 5).map(issue => {
      // For strict objects, paths identify schema fields. Messages and key lists may contain input.
      const path = issue.path.map(part => safeToken(part) ?? '?').join('.') || '$'
      return path + ':' + issue.code
    }).join(',') : undefined,
  }
  return Object.entries(fields).filter(([, value]) => value !== undefined)
    .map(([key, value]) => key + '=' + value).join(' ')
}
