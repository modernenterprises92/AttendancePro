import assert from 'node:assert/strict'
import test from 'node:test'
import { queueOfflineAttendance } from '../src/lib/offlineAttendanceQueue.js'

test('offline check-in is rejected before an IndexedDB write', async () => {
  await assert.rejects(
    queueOfflineAttendance({
      companyId: 'company-id',
      eventType: 'CHECK_IN',
    }, 'user-id'),
    /cannot be synchronized from offline records/,
  )
})

test('offline check-out is rejected before an IndexedDB write', async () => {
  await assert.rejects(
    queueOfflineAttendance({
      companyId: 'company-id',
      eventType: 'CHECK_OUT',
    }, 'user-id'),
    /cannot be synchronized from offline records/,
  )
})

test('offline break replay remains available when IndexedDB exists', async () => {
  await assert.rejects(
    queueOfflineAttendance({
      companyId: 'company-id',
      eventType: 'BREAK_START',
    }, 'user-id'),
    /IndexedDB is unavailable/,
  )
})

test('offline QR break context is rejected', async () => {
  await assert.rejects(
    queueOfflineAttendance({
      companyId: 'company-id',
      eventType: 'BREAK_START',
      qrToken: '64-character-or-other-qr-token',
    }, 'user-id'),
    /QR attendance cannot be queued offline/,
  )
})
