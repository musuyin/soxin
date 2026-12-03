import { spawn } from 'node:child_process'
import { isAbsolute, join } from 'node:path'
import { mkdirSync } from 'node:fs'
import { z } from 'zod'
import { collections, decode, emptySnapshot, encode, validateSnapshot } from './snapshot.ts'
import type { Collection, Snapshot } from './snapshot.ts'

export const connectionSchema = z.strictObject({
  remote: z
    .string()
    .min(1)
    .max(2048)
    .refine(
      (s) =>
        !/[\x00-\x1f]/.test(s) &&
        (isAbsolute(s) || /^(https|ssh):\/\//.test(s) || /^[\w.-]+@[\w.-]+:[\w./-]+$/.test(s)) &&
        !/^https:\/\/[^/]*@/.test(s),
      'Use an HTTPS or SSH repository URL, or an absolute local path.',
    ),
  branch: z.string().regex(/^[a-zA-Z0-9][\w./-]*$/),
  selected: z
    .array(z.enum(collections))
    .min(1)
    .refine((a) => new Set(a).size === a.length)
    .refine((a) => {
      const n = ['profile', 'fields', 'tags'].filter((s) => a.includes(s as Collection)).length
      return n === 0 || n === 3
    }, 'Select profile, fields and tags together.'),
})
export type Connection = z.infer<typeof connectionSchema>
class GitError extends Error {
  exitCode: number | null
  constructor(code: number | null, detail: string) {
    super(
      /authenticat|credential|permission denied|terminal prompts disabled/i.test(detail)
        ? 'Git authentication required'
        : /could not resolve|network is unreachable|failed to connect|timed out/i.test(detail)
          ? 'Offline or remote unreachable'
          : /non-fast-forward|fetch first|stale info|cannot lock ref/i.test(detail)
            ? 'Remote changed. Refresh the preview.'
            : 'Git operation failed. Check connectivity, repository and branch.',
    )
    this.exitCode = code
  }
}
export class GitMemory {
  private directory: string
  constructor(root: string) {
    this.directory = join(root, 'memory.git')
    mkdirSync(this.directory, { recursive: true, mode: 0o700 })
  }
  run(args: string[], input = ''): Promise<string> {
    return new Promise((resolve, reject) => {
      const child = spawn(
        'git',
        [
          '-c',
          'protocol.allow=never',
          '-c',
          'protocol.file.allow=always',
          '-c',
          'protocol.https.allow=always',
          '-c',
          'protocol.ssh.allow=always',
          ...args,
        ],
        {
          cwd: this.directory,
          windowsHide: true,
          timeout: 120000,
          env: { ...process.env, GIT_TERMINAL_PROMPT: '0', GIT_DIR: this.directory },
        },
      )
      const out: Buffer[] = [],
        err: Buffer[] = []
      let size = 0
      child.stdout.on('data', (b: Buffer) => {
        size += b.length
        if (size > 64 * 1024 * 1024) child.kill()
        else out.push(b)
      })
      child.stderr.on('data', (b: Buffer) => err.push(b))
      child.on('error', reject)
      child.stdin.on('error', () => {})
      child.on('close', (code) => {
        if (code !== 0) reject(new GitError(code, Buffer.concat(err).toString()))
        else {
          try {
            resolve(new TextDecoder('utf-8', { fatal: true }).decode(Buffer.concat(out)))
          } catch (e) {
            reject(e)
          }
        }
      })
      child.stdin.end(input)
    })
  }
  async fetch(c: Connection) {
    await this.run(['init', '--bare', '--quiet'])
    await this.run(['check-ref-format', 'refs/heads/' + c.branch])
    const ref = 'refs/heads/' + c.branch
    const listed = await this.run(['ls-remote', '--heads', '--', c.remote, ref])
    if (!listed.trim()) return ''
    await this.run(['fetch', '--no-tags', '--', c.remote, ref])
    return (await this.run(['rev-parse', 'FETCH_HEAD^{commit}'])).trim()
  }
  async read(tip: string) {
    const records = emptySnapshot()
    if (!tip) return { records, available: [] as Collection[] }
    const files = (await this.run(['ls-tree', '-z', tip])).split('\0').filter(Boolean)
    const blobs = new Map<string, string>()
    for (const file of files) {
      const m = /^100644 blob ([a-f0-9]{40,64})\t([^\t\n]+)$/.exec(file)
      if (!m) throw Error('Unexpected Git tree entry')
      blobs.set(m[2], m[1])
    }
    const manifestId = blobs.get('manifest.json')
    if (!manifestId) throw Error('Missing memory manifest')
    const manifest = z
      .strictObject({ version: z.literal(1), collections: z.array(z.enum(collections)) })
      .parse(JSON.parse(await this.run(['cat-file', 'blob', manifestId])))
    if (
      new Set(manifest.collections).size !== manifest.collections.length ||
      blobs.size !== manifest.collections.length + 1
    )
      throw Error('Unexpected memory files')
    for (const name of manifest.collections) {
      const blob = blobs.get(name + '.csv')
      if (!blob) throw Error('Missing ' + name + '.csv')
      records[name] = decode(name, await this.run(['cat-file', 'blob', blob]))
    }
    const profileGroup = manifest.collections.filter((n) => ['profile', 'fields', 'tags'].includes(n)).length
    if (profileGroup !== 0 && profileGroup !== 3) throw Error('Incomplete profile collection')
    validateSnapshot(records)
    return { records, available: manifest.collections }
  }
  async commit(tip: string, records: Snapshot, available: Collection[], selected: Collection[]) {
    const files = new Map([
      [
        'manifest.json',
        JSON.stringify({ version: 1, collections: collections.filter((n) => available.includes(n)) }) + '\n',
      ],
    ])
    for (const n of available) files.set(n + '.csv', encode(n, records[n]))
    const entries = []
    for (const [name, body] of files) {
      const preserve = tip && name.endsWith('.csv') && !selected.includes(name.slice(0, -4) as Collection)
      const id = (
        await (preserve
          ? this.run(['rev-parse', tip + ':' + name])
          : this.run(['hash-object', '-w', '--stdin'], body))
      ).trim()
      entries.push('100644 blob ' + id + '\t' + name)
    }
    const tree = (await this.run(['mktree'], entries.join('\n') + '\n')).trim()
    if (tip && (await this.run(['rev-parse', tip + '^{tree}'])).trim() === tree) return tip
    return (
      await this.run([
        '-c',
        'user.name=SoXin',
        '-c',
        'user.email=soxin@localhost',
        'commit-tree',
        tree,
        ...(tip ? ['-p', tip] : []),
        '-m',
        'Synchronize memory collections',
      ])
    ).trim()
  }
  async published(commit: string, tip: string) {
    if (!tip) return false
    try {
      await this.run(['merge-base', '--is-ancestor', commit, tip])
      return true
    } catch (e) {
      if (e instanceof GitError && e.exitCode === 1) return false
      throw e
    }
  }
}
