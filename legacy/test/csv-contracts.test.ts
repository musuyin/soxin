import { test } from 'node:test'
import { execFileSync } from 'node:child_process'

test('CSV passes the shared turn, import, Dashboard and stdio MCP contracts', () => {
  const env = { ...process.env, SOXIN_TEST_STORE: 'csv' } as NodeJS.ProcessEnv
  delete env.NODE_TEST_CONTEXT
  const report = execFileSync(
    process.execPath,
    ['--test', 'test/turns.test.ts', 'test/imports.test.ts', 'test/transport.test.ts'],
    {
      env,
      encoding: 'utf8',
    },
  )
  if (!report.includes('offline photos')) throw Error(report)
})
