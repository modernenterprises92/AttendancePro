import assert from 'node:assert/strict'
import test from 'node:test'
import {
  formatAttendanceDuration,
  getNetWorkedMinutes,
  loadAttendanceTimeline,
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

test('timeline includes site visits not linked to a payroll attendance record', async () => {
  const siteVisit = {
    id: 'visit-1',
    attendance_record_id: null,
    employee_id: 'employee-1',
    attendance_date: '2026-12-18',
  }
  const filters = []
  const query = {
    select() { return this },
    eq(column, value) { filters.push([column, value]); return this },
    in(column, value) { filters.push([column, value]); return this },
    gte(column, value) { filters.push([column, value]); return this },
    lte(column, value) { filters.push([column, value]); return this },
    order() { return this },
    range() { return Promise.resolve({ data: [siteVisit], error: null }) },
  }
  const supabase = { from: () => query }

  const timeline = await loadAttendanceTimeline(supabase, 'company-1', [], {
    employeeIds: ['employee-1'],
    startDate: '2026-12-18',
    endDate: '2026-12-18',
  })

  assert.deepEqual(timeline.siteVisits, [siteVisit])
  assert.ok(filters.some(([column, value]) => column === 'employee_id' && value.includes('employee-1')))
  assert.ok(filters.some(([column, value]) => column === 'attendance_date' && value === '2026-12-18'))
})
