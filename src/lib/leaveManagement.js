function getMonthsAccrued(asOfDate, leaveYear) {
  const date = asOfDate instanceof Date ? asOfDate : new Date(`${asOfDate}T00:00:00Z`)
  const currentYear = date.getUTCFullYear()
  if (currentYear < leaveYear) return 0
  if (currentYear > leaveYear) return 12
  return date.getUTCMonth() + 1
}

export function getLeaveEntitlementToDate(leaveType, asOfDate = new Date(), leaveYear) {
  const annualAllowance = Math.max(Number(leaveType?.annual_allowance || 0), 0)
  const monthlyAccrual = Math.max(Number(leaveType?.accrual_per_month || 0), 0)
  if (monthlyAccrual === 0) return annualAllowance

  const year = Number(leaveYear ?? String(asOfDate instanceof Date ? asOfDate.toISOString() : asOfDate).slice(0, 4))
  const annualCap = annualAllowance > 0 ? annualAllowance : monthlyAccrual * 12
  return Math.min(annualCap, monthlyAccrual * getMonthsAccrued(asOfDate, year))
}

export function getAvailableLeaveBalance(leaveType, balance, asOfDate = new Date(), leaveYear) {
  if (!leaveType || !leaveType.is_paid || leaveType.code === 'LWP') return null
  const opening = Number(balance?.opening_balance || 0)
  const accrued = Number(balance?.accrued || 0)
  const used = Number(balance?.used || 0)
  return Math.max(
    opening + accrued + getLeaveEntitlementToDate(leaveType, asOfDate, leaveYear) - used,
    0,
  )
}

function daysBetween(startDate, endDate) {
  const start = new Date(`${startDate}T00:00:00Z`)
  const end = new Date(`${endDate}T00:00:00Z`)
  return Math.round((end - start) / 86_400_000)
}

export function getApprovedLeaveForDate(requests, date) {
  const matchingRequests = (requests ?? []).filter((item) => (
    item.status === 'APPROVED'
    && item.start_date <= date
    && item.end_date >= date
  )).sort((left, right) => left.start_date.localeCompare(right.start_date))
  if (!matchingRequests.length) return { days: 0, paidDays: 0, unpaidDays: 0, typeCode: '' }

  let paidDays = 0
  let unpaidDays = 0
  let remainingDays = 1
  for (const request of matchingRequests) {
    if (remainingDays <= 0) break
    const offset = daysBetween(request.start_date, date)
    const requestedForDate = request.is_half_day ? 0.5 : 1
    const requestPaidDays = Math.min(
      requestedForDate,
      Math.max(Number(request.paid_days || 0) - offset, 0),
    )
    const requestUnpaidDays = Math.min(
      Math.max(requestedForDate - requestPaidDays, 0),
      Math.max(
        Number(request.unpaid_days || 0) - Math.max(offset - Number(request.paid_days || 0), 0),
        0,
      ),
    )
    const allocatedPaidDays = Math.min(requestPaidDays, remainingDays)
    paidDays += allocatedPaidDays
    remainingDays -= allocatedPaidDays
    const allocatedUnpaidDays = Math.min(requestUnpaidDays, remainingDays)
    unpaidDays += allocatedUnpaidDays
    remainingDays -= allocatedUnpaidDays
  }

  return {
    days: paidDays + unpaidDays,
    paidDays,
    unpaidDays,
    typeCode: matchingRequests[0].leave_types?.code || '',
  }
}
