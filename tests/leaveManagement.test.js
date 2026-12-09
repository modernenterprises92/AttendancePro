import assert from 'node:assert/strict'
import test from 'node:test'
import {
  getApprovedLeaveForDate,
  getAvailableLeaveBalance,
  getLeaveEntitlementToDate,
} from '../src/lib/leaveManagement.js'

test('annual allowance is available as configured when there is no monthly accrual', () => {
  assert.equal(getLeaveEntitlementToDate(
    { annual_allowance: 12, accrual_per_month: 0 },
    '2026-03-15',
    2026,
  ), 12)
})

test('monthly accrual is limited to the annual cap and remaining balance includes recorded usage', () => {
  const type = { code: 'EL', is_paid: true, annual_allowance: 6, accrual_per_month: 1 }
  assert.equal(getLeaveEntitlementToDate(type, '2026-08-15', 2026), 6)
  assert.equal(getAvailableLeaveBalance(
    type,
    { opening_balance: 1, accrued: 0.5, used: 2 },
    '2026-08-15',
    2026,
  ), 5.5)
})

test('unpaid leave types do not expose a paid entitlement balance', () => {
  assert.equal(getAvailableLeaveBalance(
    { code: 'LWP', is_paid: false, annual_allowance: 20 },
    null,
    '2026-08-15',
    2026,
  ), null)
})

test('half-day allocation preserves the paid and unpaid split', () => {
  assert.deepEqual(getApprovedLeaveForDate([{
    status: 'APPROVED',
    start_date: '2026-05-10',
    end_date: '2026-05-10',
    is_half_day: true,
    paid_days: 0.5,
    unpaid_days: 0,
    leave_types: { code: 'SL' },
  }], '2026-05-10'), {
    days: 0.5,
    paidDays: 0.5,
    unpaidDays: 0,
    typeCode: 'SL',
  })

  assert.deepEqual(getApprovedLeaveForDate([{
    status: 'APPROVED',
    start_date: '2026-05-10',
    end_date: '2026-05-10',
    is_half_day: true,
    paid_days: 0,
    unpaid_days: 0.5,
    leave_types: { code: 'LWP' },
  }], '2026-05-10'), {
    days: 0.5,
    paidDays: 0,
    unpaidDays: 0.5,
    typeCode: 'LWP',
  })
})

test('paid entitlement spillover is allocated as unpaid leave on later request days', () => {
  const request = {
    status: 'APPROVED',
    start_date: '2026-05-10',
    end_date: '2026-05-12',
    is_half_day: false,
    paid_days: 1,
    unpaid_days: 2,
    leave_types: { code: 'CL' },
  }
  assert.deepEqual(getApprovedLeaveForDate([request], '2026-05-10'), {
    days: 1,
    paidDays: 1,
    unpaidDays: 0,
    typeCode: 'CL',
  })
  assert.deepEqual(getApprovedLeaveForDate([request], '2026-05-11'), {
    days: 1,
    paidDays: 0,
    unpaidDays: 1,
    typeCode: 'CL',
  })
})

test('legacy overlapping approved requests never allocate more than one day', () => {
  const requests = ['CL', 'LWP'].map((code) => ({
    status: 'APPROVED',
    start_date: '2026-05-10',
    end_date: '2026-05-10',
    is_half_day: false,
    paid_days: code === 'CL' ? 1 : 0,
    unpaid_days: code === 'CL' ? 0 : 1,
    leave_types: { code },
  }))
  assert.deepEqual(getApprovedLeaveForDate(requests, '2026-05-10'), {
    days: 1,
    paidDays: 1,
    unpaidDays: 0,
    typeCode: 'CL',
  })
})
