import { formatMinor } from './formatCurrency'
import { getApprovedLeaveForDate } from './leaveManagement'

const pageSize = 1000
const reportMetricKeys = [
  'working_days',
  'present',
  'on_duty',
  'late_marks',
  'late_minutes',
  'half_days',
  'approved_leaves',
  'absent',
  'admin_regularized',
  'overtime_minutes',
  'paid_leave_days',
  'unpaid_leave_days',
  'unpaid_absence_days',
  'gross_salary_minor',
  'advance_taken_minor',
  'advance_deducted_minor',
  'net_payable_minor',
  'closing_advance_balance_minor',
]
const queryConcurrency = 4
const dailyMetricKeys = [
  'working_days',
  'present',
  'on_duty',
  'late_marks',
  'late_minutes',
  'half_days',
  'approved_leaves',
  'absent',
  'admin_regularized',
  'overtime_minutes',
  'paid_leave_days',
  'unpaid_leave_days',
  'unpaid_absence_days',
]

function assertQuery(table, error) {
  if (error) throw new Error(`${table}: ${error.message}`)
}

export async function loadAllReportRows(buildQuery, table) {
  const rows = []
  let offset = 0

  while (true) {
    const { data, error } = await buildQuery().range(offset, offset + pageSize - 1)
    assertQuery(table, error)
    const page = data ?? []
    rows.push(...page)
    if (page.length < pageSize) return rows
    offset += pageSize
  }
}

async function loadEmployeeScopedRows(employeeIds, buildQuery, table) {
  const batches = []
  for (let index = 0; index < employeeIds.length; index += 200) {
    batches.push(employeeIds.slice(index, index + 200))
  }
  const rows = []
  for (let index = 0; index < batches.length; index += queryConcurrency) {
    const results = await Promise.all(batches.slice(index, index + queryConcurrency).map((ids) => (
      loadAllReportRows(() => buildQuery(ids), table)
    )))
    rows.push(...results.flat())
  }
  return rows
}

async function loadOnDutyRows(supabase, companyId, attendanceRecordIds) {
  const batches = []
  for (let index = 0; index < attendanceRecordIds.length; index += 200) {
    batches.push(attendanceRecordIds.slice(index, index + 200))
  }

  const rows = []
  for (let index = 0; index < batches.length; index += queryConcurrency) {
    const results = await Promise.all(batches.slice(index, index + queryConcurrency).map((recordIds) => (
      loadAllReportRows(
        () => supabase
          .from('on_duty_attendance')
          .select('id,employee_id,attendance_record_id,approval_status,visit_note')
          .eq('company_id', companyId)
          .in('attendance_record_id', recordIds)
          .order('created_at'),
        'on-duty attendance',
      )
    )))
    rows.push(...results.flat())
  }
  return rows
}

async function loadPayrollRows(supabase, companyId, employeeIds, periods) {
  if (!periods.length || !employeeIds.length) return { records: [], applications: [] }

  const records = []
  for (let periodIndex = 0; periodIndex < periods.length; periodIndex += 200) {
    const periodIds = periods.slice(periodIndex, periodIndex + 200).map((period) => period.id)
    records.push(...await loadEmployeeScopedRows(employeeIds, (ids) => (
      supabase
        .from('payroll_records')
        .select('id,employee_id,payroll_period_id,gross_amount_minor,net_amount_minor,calculation_snapshot')
        .eq('company_id', companyId)
        .in('payroll_period_id', periodIds)
        .in('employee_id', ids)
        .order('id')
    ), 'payroll records'))
  }

  const applications = []
  for (let index = 0; index < records.length; index += 200) {
    const recordIds = records.slice(index, index + 200).map((record) => record.id)
    applications.push(...await loadAllReportRows(
      () => supabase
        .from('salary_advance_applications')
        .select('id,employee_id,payroll_record_id,amount_minor')
        .eq('company_id', companyId)
        .in('payroll_record_id', recordIds)
        .order('id'),
      'payroll advance applications',
    ))
  }
  return { records, applications }
}

async function loadPayrollAdvanceBalances(supabase, companyId, periods) {
  const rows = []
  for (let index = 0; index < periods.length; index += queryConcurrency) {
    const results = await Promise.all(periods.slice(index, index + queryConcurrency).map(async (period) => {
      const periodRows = await loadAllReportRows(
        () => supabase.rpc('get_payroll_advance_balances', {
          p_company_id: companyId,
          p_payroll_period_id: period.id,
        }),
        'payroll period advance balances',
      )
      return periodRows.map((row) => ({ ...row, payroll_period_id: period.id }))
    }))
    rows.push(...results.flat())
  }
  return rows
}

export async function loadCompanyReportData({
  supabase,
  companyId,
  employeeIds,
  startDate,
  endDate,
  payrollEndDate = endDate,
  balanceDates,
}) {
  const [
    attendance,
    approvedLeaves,
    holidays,
    shifts,
    shiftAssignments,
    periods,
    advances,
  ] = await Promise.all([
    loadEmployeeScopedRows(employeeIds, (ids) => (
      supabase
        .from('attendance_records')
        .select('id,employee_id,attendance_date,status,late_minutes,working_minutes,overtime_minutes,source,site_name,sync_status')
        .eq('company_id', companyId)
        .in('employee_id', ids)
        .gte('attendance_date', startDate)
        .lte('attendance_date', endDate)
        .order('attendance_date')
        .order('employee_id')
    ), 'attendance records'),
    loadEmployeeScopedRows(employeeIds, (ids) => (
      supabase
        .from('leave_requests')
        .select('id,employee_id,start_date,end_date,status,is_half_day,requested_days,paid_days,unpaid_days,leave_types(code)')
        .eq('company_id', companyId)
        .in('employee_id', ids)
        .eq('status', 'APPROVED')
        .lte('start_date', endDate)
        .gte('end_date', startDate)
        .order('start_date')
    ), 'approved leave requests'),
    loadAllReportRows(
      () => supabase
        .from('company_holidays')
        .select('holiday_date,is_optional')
        .eq('company_id', companyId)
        .eq('is_optional', false)
        .gte('holiday_date', startDate)
        .lte('holiday_date', endDate)
        .order('holiday_date'),
      'company holidays',
    ),
    loadAllReportRows(
      () => supabase
        .from('shifts')
        .select('id,name,weekly_off_days,is_active')
        .eq('company_id', companyId)
        .order('id'),
      'company shifts',
    ),
    loadEmployeeScopedRows(employeeIds, (ids) => (
      supabase
        .from('employee_shifts')
        .select('id,employee_id,shift_id,effective_from,effective_to')
        .eq('company_id', companyId)
        .in('employee_id', ids)
        .lte('effective_from', endDate)
        .or(`effective_to.is.null,effective_to.gte.${startDate}`)
        .order('effective_from', { ascending: false })
    ), 'employee shift assignments'),
    loadAllReportRows(
      () => supabase
        .from('payroll_periods')
        .select('id,period_start,period_end,status,is_archived')
        .eq('company_id', companyId)
        .gte('period_end', startDate)
        .lte('period_end', payrollEndDate)
        .lte('period_start', endDate)
        .order('period_end'),
      'payroll periods',
    ),
    loadEmployeeScopedRows(employeeIds, (ids) => (
      supabase
        .from('salary_advances')
        .select('id,employee_id,amount_minor,paid_on')
        .eq('company_id', companyId)
        .in('employee_id', ids)
        .gte('paid_on', startDate)
        .lte('paid_on', payrollEndDate)
        .order('paid_on')
    ), 'salary advances'),
  ])

  const [onDuty, payroll, payrollAdvanceBalances] = await Promise.all([
    loadOnDutyRows(supabase, companyId, attendance.map((record) => record.id)),
    loadPayrollRows(supabase, companyId, employeeIds, periods),
    loadPayrollAdvanceBalances(supabase, companyId, periods),
  ])

  let advanceBalances = []
  if (employeeIds.length && balanceDates.length) {
    for (let index = 0; index < employeeIds.length; index += 80) {
      const { data, error } = await supabase.rpc('get_salary_advance_balances_as_of_dates', {
        p_company_id: companyId,
        p_employee_ids: employeeIds.slice(index, index + 80),
        p_as_of_dates: balanceDates,
      })
      assertQuery('salary advance closing balances', error)
      advanceBalances.push(...(data ?? []))
    }
  }

  return {
    attendance,
    onDuty,
    approvedLeaves,
    holidays,
    shifts,
    shiftAssignments,
    periods,
    payrollRecords: payroll.records,
    advanceApplications: payroll.applications,
    advances,
    advanceBalances,
    payrollAdvanceBalances,
  }
}

function enumerateDates(startDate, endDate) {
  if (startDate > endDate) return []
  const dates = []
  const current = new Date(`${startDate}T00:00:00Z`)
  const end = new Date(`${endDate}T00:00:00Z`)
  while (current <= end) {
    dates.push(current.toISOString().slice(0, 10))
    current.setUTCDate(current.getUTCDate() + 1)
  }
  return dates
}

function employeeStartDate(employee, startDate) {
  return employee.joining_date && employee.joining_date > startDate
    ? employee.joining_date
    : startDate
}

function makeIndex(rows, getKey) {
  const index = new Map()
  for (const row of rows) {
    const key = getKey(row)
    const current = index.get(key)
    if (current) current.push(row)
    else index.set(key, [row])
  }
  return index
}

export function createReportIndexes(data) {
  const payrollPeriodById = new Map(data.periods.map((period) => [period.id, period]))
  const shiftById = new Map(data.shifts.map((shift) => [shift.id, shift]))
  const attendanceByEmployeeDate = new Map(
    data.attendance.map((record) => [`${record.employee_id}|${record.attendance_date}`, record]),
  )

  return {
    payrollPeriodById,
    payrollPeriods: data.periods,
    shiftById,
    attendanceByEmployeeDate,
    onDutyByRecord: new Map(data.onDuty.map((request) => [request.attendance_record_id, request])),
    leavesByEmployee: makeIndex(data.approvedLeaves, (request) => request.employee_id),
    assignmentsByEmployee: makeIndex(data.shiftAssignments, (assignment) => assignment.employee_id),
    holidays: new Set(data.holidays.map((holiday) => holiday.holiday_date)),
    advancesByEmployee: makeIndex(data.advances, (advance) => advance.employee_id),
    payrollByEmployee: makeIndex(data.payrollRecords, (record) => record.employee_id),
    applicationsByRecord: makeIndex(data.advanceApplications, (application) => application.payroll_record_id),
    advanceBalancesByPeriodEmployee: new Map(
      data.payrollAdvanceBalances.map((balance) => [
        `${balance.payroll_period_id}|${balance.employee_id}`,
        balance,
      ]),
    ),
    balancesByEmployeeDate: new Map(
      data.advanceBalances.map((balance) => [
        `${balance.employee_id}|${balance.as_of_date}`,
        Number(balance.closing_balance_minor || 0),
      ]),
    ),
  }
}

function resolveIndexes(dataOrIndexes) {
  return dataOrIndexes.attendanceByEmployeeDate
    ? dataOrIndexes
    : createReportIndexes(dataOrIndexes)
}

function getSchedule(employee, date, indexes) {
  const assignment = (indexes.assignmentsByEmployee.get(employee.id) ?? [])
    .find((item) => item.effective_from <= date && (!item.effective_to || item.effective_to >= date))
  const shift = assignment ? indexes.shiftById.get(assignment.shift_id) : null
  const dayOfWeek = new Date(`${date}T00:00:00Z`).getUTCDay()
  const weeklyOffDays = shift?.weekly_off_days ?? [0, 6]
  const isWeeklyOff = weeklyOffDays.includes(dayOfWeek)
  const isHoliday = indexes.holidays.has(date)
  return {
    working: !isWeeklyOff && !isHoliday,
    isHoliday,
    isWeeklyOff,
    shiftName: shift ? shift.name : null,
  }
}

function emptyMetrics() {
  return {
    working_days: 0,
    present: 0,
    on_duty: 0,
    late_marks: 0,
    late_minutes: 0,
    half_days: 0,
    approved_leaves: 0,
    absent: 0,
    admin_regularized: 0,
    overtime_minutes: 0,
    paid_leave_days: 0,
    unpaid_leave_days: 0,
    unpaid_absence_days: 0,
    gross_salary_minor: 0,
    advance_taken_minor: 0,
    advance_deducted_minor: 0,
    net_payable_minor: 0,
    closing_advance_balance_minor: 0,
    payroll_record_count: 0,
  }
}

function attendanceMetricsForDay(employee, date, indexes) {
  const metrics = emptyMetrics()
  const isEmployedOnDate = !employee.joining_date || employee.joining_date <= date
  const schedule = isEmployedOnDate ? getSchedule(employee, date, indexes) : null
  const record = indexes.attendanceByEmployeeDate.get(`${employee.id}|${date}`)
  const onDuty = record ? indexes.onDutyByRecord.get(record.id) : null
  if (!isEmployedOnDate) {
    return {
      metrics,
      record,
      onDuty,
      approvedLeave: false,
      leave: { days: 0, paidDays: 0, unpaidDays: 0, typeCode: '' },
      schedule,
      isEmployedOnDate,
      isPendingSync: record?.sync_status === 'PENDING_SYNC' || record?.status === 'PENDING_SYNC',
    }
  }
  const leave = schedule?.working
    ? getApprovedLeaveForDate(indexes.leavesByEmployee.get(employee.id), date)
    : { days: 0, paidDays: 0, unpaidDays: 0, typeCode: '' }
  const status = record?.status?.toUpperCase() ?? ''
  const isPendingSync = status === 'PENDING_SYNC' || record?.sync_status === 'PENDING_SYNC'
  const attendanceDays = !isPendingSync
    ? status === 'HALF_DAY'
      ? 0.5
      : ['PRESENT', 'LATE', 'EARLY_DEPARTURE', 'REMOTE', 'REGULARIZED'].includes(status)
        ? 1
        : onDuty?.approval_status === 'APPROVED'
          ? 1
          : 0
    : 0

  if (schedule?.working) metrics.working_days = 1
  if (schedule?.working) {
    metrics.approved_leaves = leave.days
    metrics.paid_leave_days = leave.paidDays
    metrics.unpaid_leave_days = leave.unpaidDays
    metrics.unpaid_absence_days = Math.max(1 - attendanceDays - leave.days, 0)
    if (['ON_LEAVE', 'LEAVE'].includes(status) && leave.days === 0) {
      metrics.unpaid_leave_days = 1
      metrics.unpaid_absence_days = 0
    }
  }
  if (onDuty && !isPendingSync) metrics.on_duty = 1
  if (!isPendingSync && status === 'HALF_DAY') metrics.half_days = 1
  if (!isPendingSync && (status === 'LATE' || Number(record?.late_minutes || 0) > 0)) {
    metrics.late_marks = 1
    metrics.late_minutes = Number(record?.late_minutes || 0)
  }
  if (
    !isPendingSync
    &&
    record
    && !onDuty
    && ['PRESENT', 'LATE', 'EARLY_DEPARTURE', 'REMOTE', 'REGULARIZED'].includes(status)
  ) {
    metrics.present = 1
  }
  if (!isPendingSync && record && (record.source === 'admin_manual' || status === 'REGULARIZED')) {
    metrics.admin_regularized = 1
  }
  if (!isPendingSync) metrics.overtime_minutes = Number(record?.overtime_minutes || 0)

  if (!isPendingSync && schedule?.working && status === 'ABSENT') {
    metrics.absent = Math.max(1 - leave.days, 0)
  } else if (
    schedule?.working
    && !record
    && !onDuty
    && employee.employment_status === 'ACTIVE'
  ) {
    metrics.absent = Math.max(1 - leave.days, 0)
  }

  return {
    metrics,
    record,
    onDuty,
    approvedLeave: leave.days > 0,
    leave,
    schedule,
    isEmployedOnDate,
    isPendingSync,
  }
}

function addPayrollMetrics(metrics, employee, startDate, endDate, balanceDate, indexes) {
  const advances = indexes.advancesByEmployee.get(employee.id) ?? []
  for (const advance of advances) {
    if (advance.paid_on >= startDate && advance.paid_on <= endDate) {
      metrics.advance_taken_minor += Number(advance.amount_minor || 0)
    }
  }

  const payrollRecords = indexes.payrollByEmployee.get(employee.id) ?? []
  for (const record of payrollRecords) {
    const period = indexes.payrollPeriodById.get(record.payroll_period_id)
    if (!period || period.period_end < startDate || period.period_end > endDate) continue
    metrics.payroll_record_count += 1
    metrics.gross_salary_minor += Number(record.gross_amount_minor || 0)
    metrics.net_payable_minor += Number(record.net_amount_minor || 0)
    const applications = indexes.applicationsByRecord.get(record.id) ?? []
    metrics.advance_deducted_minor += applications.reduce(
      (total, application) => total + Number(application.amount_minor || 0),
      0,
    )
  }

  const latestPeriod = indexes.payrollPeriods
    .filter((period) => period.period_end >= startDate && period.period_end <= endDate)
    .sort((left, right) => left.period_end.localeCompare(right.period_end))
    .at(-1)
  const periodBalance = latestPeriod
    ? indexes.advanceBalancesByPeriodEmployee.get(`${latestPeriod.id}|${employee.id}`)
    : null
  metrics.closing_advance_balance_minor = periodBalance?.remaining_balance_minor == null
    ? indexes.balancesByEmployeeDate.get(`${employee.id}|${balanceDate}`) ?? 0
    : Number(periodBalance.remaining_balance_minor)
  return metrics
}

export function buildEmployeePeriodMetrics(employee, startDate, endDate, data, payrollEndDate = endDate) {
  const indexes = resolveIndexes(data)
  const metrics = emptyMetrics()
  const start = employeeStartDate(employee, startDate)
  for (const date of enumerateDates(start, endDate)) {
    const daily = attendanceMetricsForDay(employee, date, indexes)
    for (const key of dailyMetricKeys) {
      metrics[key] += daily.metrics[key]
    }
  }
  addPayrollMetrics(metrics, employee, startDate, payrollEndDate, endDate, indexes)
  return metrics
}

export function buildMonthlyEmployeeDetails(employee, startDate, endDate, data) {
  const indexes = resolveIndexes(data)
  return enumerateDates(startDate, endDate).map((date) => {
    const day = attendanceMetricsForDay(employee, date, indexes)
    const scheduleLabel = !day.isEmployedOnDate
      ? 'Not employed'
      : day.schedule.isHoliday
        ? 'Company holiday'
        : day.schedule.isWeeklyOff
          ? 'Weekly off'
          : 'Working day'
    const attendanceLabel = day.onDuty
      ? `On-Duty · ${day.onDuty.approval_status}`
      : day.record
        ? day.record.status
        : day.approvedLeave
          ? 'Approved leave'
          : day.metrics.absent
            ? 'Absent (no attendance record)'
            : 'No attendance record'

    return {
      date,
      schedule: scheduleLabel,
      status: attendanceLabel,
      late_minutes: day.metrics.late_minutes,
      working_minutes: Number(day.record?.working_minutes || 0),
      overtime_minutes: day.metrics.overtime_minutes,
      approved_leave: day.approvedLeave,
      approved_leave_days: day.leave.days,
      paid_leave_days: day.leave.paidDays,
      unpaid_leave_days: day.leave.unpaidDays,
      admin_regularized: day.metrics.admin_regularized === 1,
      source: day.record?.source || '',
      site_name: day.record?.site_name || '',
      visit_note: day.onDuty?.visit_note || '',
      pending_sync: day.isPendingSync,
      metrics: day.metrics,
    }
  })
}

export function sumReportRows(rows) {
  const totals = emptyMetrics()
  for (const row of rows) {
    for (const key of reportMetricKeys) totals[key] += Number(row[key] || 0)
    totals.payroll_record_count += Number(row.payroll_record_count || 0)
  }
  return totals
}

export function getPayrollStatusLabel(employeeId, startDate, endDate, dataOrIndexes) {
  const indexes = resolveIndexes(dataOrIndexes)
  const employeePeriodIds = new Set(
    (indexes.payrollByEmployee.get(employeeId) ?? [])
      .map((record) => record.payroll_period_id),
  )
  const counts = new Map()
  for (const period of indexes.payrollPeriods) {
    if (
      period.period_end < startDate
      || period.period_end > endDate
      || !employeePeriodIds.has(period.id)
    ) continue

    const rawStatus = period.is_archived
      ? 'Archived'
      : period.status === 'LOCKED'
        ? 'Locked'
        : period.status === 'UNLOCKED'
          ? 'Unlocked'
          : 'Draft'
    counts.set(rawStatus, (counts.get(rawStatus) ?? 0) + 1)
  }

  if (!counts.size) return 'No Payroll Record'
  return ['Locked', 'Unlocked', 'Draft', 'Archived']
    .filter((status) => counts.has(status))
    .map((status) => counts.get(status) > 1 ? `${status} × ${counts.get(status)}` : status)
    .join(' · ')
}

export function withEmployeeLabels(
  employee,
  metrics,
  departmentsById,
  branchesById,
  payrollStatus = 'No Payroll Record',
) {
  return {
    employee_id: employee.id,
    employee_code: employee.employee_code,
    employee_name: employee.full_name,
    department_name: departmentsById.get(employee.department_id)?.name ?? '—',
    branch_name: branchesById.get(employee.branch_id)?.name ?? '—',
    employment_status: employee.employment_status,
    payroll_status: payrollStatus,
    ...metrics,
  }
}

export function formatReportMoney(amountMinor) {
  return formatMinor(Number(amountMinor || 0))
}

export function formatReportHours(minutes) {
  return `${(Number(minutes || 0) / 60).toFixed(2)} h`
}

export function getMonthBuckets(startDate, endDate) {
  if (startDate > endDate) return []
  const buckets = []
  const cursor = new Date(`${startDate.slice(0, 7)}-01T00:00:00Z`)
  while (cursor.toISOString().slice(0, 10) <= endDate) {
    const year = cursor.getUTCFullYear()
    const month = cursor.getUTCMonth() + 1
    const monthStart = `${year}-${String(month).padStart(2, '0')}-01`
    const lastDate = new Date(Date.UTC(year, month, 0)).toISOString().slice(0, 10)
    buckets.push({
      key: monthStart.slice(0, 7),
      label: new Intl.DateTimeFormat('en-IN', { month: 'long', year: 'numeric', timeZone: 'UTC' })
        .format(new Date(`${monthStart}T00:00:00Z`)),
      startDate: monthStart,
      endDate: lastDate < endDate ? lastDate : endDate,
    })
    cursor.setUTCMonth(cursor.getUTCMonth() + 1)
  }
  return buckets
}
