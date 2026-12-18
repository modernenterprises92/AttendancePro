import assert from 'node:assert/strict'
import test from 'node:test'
import {
  formatAttendanceDuration,
  getNetWorkedMinutes,
} from '../src/lib/attendanceTimeline.js'

test('completed attendance uses payroll-authoritative net working minutes', () => {
  assert.equal(getNetWorkedMinutes({ working_minutes: 415 }, []), 415)
})

test('in-progress attendance subtracts completed and open breaks', () => {
  const record = { check_in_at: '2026-12-18T08:00:00.000Z' }
  const breaks = [
    { started_at: '2026-12-18T10:00:00.000Z', ended_at: '2026-12-18T10:15:00.000Z' },
    { started_at: '2026-12-18T12:00:00.000Z', ended_at: null },
  ]

  assert.equal(getNetWorkedMinutes(record, breaks, Date.parse('2026-12-18T13:00:00.000Z')), 225)
})

test('overlapping legacy breaks are counted once and duration formatting is stable', () => {
  const record = { check_in_at: '2026-12-18T08:00:00.000Z' }
  const breaks = [
    { started_at: '2026-12-18T10:00:00.000Z', ended_at: '2026-12-18T10:30:00.000Z' },
    { started_at: '2026-12-18T10:15:00.000Z', ended_at: '2026-12-18T10:45:00.000Z' },
  ]

  assert.equal(getNetWorkedMinutes(record, breaks, Date.parse('2026-12-18T12:00:00.000Z')), 195)
  assert.equal(formatAttendanceDuration(125), '2h 5m')
  assert.equal(formatAttendanceDuration(null), '—')
})
