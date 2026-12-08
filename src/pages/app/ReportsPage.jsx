import { useEffect, useMemo, useState } from 'react'
import { useAuth } from '../../context/useAuth'
import { supabase } from '../../lib/supabase'
import {
  buildEmployeePeriodMetrics,
  buildMonthlyEmployeeDetails,
  createReportIndexes,
  formatReportHours,
  formatReportMoney,
  getPayrollStatusLabel,
  getMonthBuckets,
  loadAllReportRows,
  loadCompanyReportData,
  sumReportRows,
  withEmployeeLabels,
} from '../../lib/attendancePayrollReport'

const moneyMetricKeys = [
  'gross_salary_minor',
  'advance_taken_minor',
  'advance_deducted_minor',
  'net_payable_minor',
  'closing_advance_balance_minor',
]

const numericColumns = [
  ['working_days', 'Working Days'],
  ['present', 'Present'],
  ['on_duty', 'On-Duty / Field'],
  ['late_marks', 'Late Marks'],
  ['late_minutes', 'Late Minutes'],
  ['half_days', 'Half-Days'],
  ['approved_leaves', 'Approved Leaves'],
  ['absent', 'Absent'],
  ['admin_regularized', 'Admin-Regularized'],
  ['overtime_minutes', 'Overtime Hours'],
  ['gross_salary_minor', 'Gross Salary (INR)'],
  ['advance_taken_minor', 'Advance Issued in Report Range (INR)'],
  ['advance_deducted_minor', 'Advance Deducted (INR)'],
  ['net_payable_minor', 'Net Payable (INR)'],
  ['closing_advance_balance_minor', 'Closing Advance Balance (INR)'],
]

const printNumericColumnLabels = {
  working_days: 'Working Days',
  present: 'Present',
  on_duty: 'On Duty',
  late_marks: 'Late Marks',
  late_minutes: 'Late Min',
  half_days: 'Half-Days',
  approved_leaves: 'Approved Leave',
  absent: 'Absent',
  admin_regularized: 'Admin Reg.',
  overtime_minutes: 'Overtime (h)',
  gross_salary_minor: 'Gross Salary',
  advance_taken_minor: 'Advance Issued',
  advance_deducted_minor: 'Advance Deducted',
  net_payable_minor: 'Net Payable',
  closing_advance_balance_minor: 'Closing Balance',
}

function getTodayInZone(timeZone) {
  const parts = new Intl.DateTimeFormat('en-CA', {
    timeZone,
    year: 'numeric',
    month: '2-digit',
    day: '2-digit',
  }).formatToParts(new Date())
  const values = Object.fromEntries(parts.map((part) => [part.type, part.value]))
  return `${values.year}-${values.month}-${values.day}`
}

function getMonthEnd(dateString) {
  const [selectedYear, selectedMonth] = dateString.split('-').map(Number)
  return new Date(Date.UTC(selectedYear, selectedMonth, 0)).toISOString().slice(0, 10)
}

function getBucketPayrollEndDate(bucket, payrollEndDate) {
  const monthEnd = getMonthEnd(bucket.startDate)
  return monthEnd < payrollEndDate ? monthEnd : payrollEndDate
}

function getPeriodRange(periodMode, month, year, yearType) {
  if (periodMode === 'MONTHLY') {
    const [monthYear, monthNumber] = month.split('-').map(Number)
    if (!monthYear || !monthNumber) return null
    return {
      startDate: `${month}-01`,
      endDate: new Date(Date.UTC(monthYear, monthNumber, 0)).toISOString().slice(0, 10),
    }
  }
  const startYear = Number(year)
  if (!startYear) return null
  const startMonth = yearType === 'FINANCIAL' ? 4 : 1
  const endYear = yearType === 'FINANCIAL' ? startYear + 1 : startYear
  const endMonth = yearType === 'FINANCIAL' ? 3 : 12
  return {
    startDate: `${startYear}-${String(startMonth).padStart(2, '0')}-01`,
    endDate: new Date(Date.UTC(endYear, endMonth, 0)).toISOString().slice(0, 10),
  }
}

function getPeriodLabel(periodMode, month, year, yearType) {
  if (periodMode === 'MONTHLY') {
    const [selectedYear, selectedMonth] = month.split('-').map(Number)
    if (!selectedYear || !selectedMonth) return 'Select a month'
    return new Intl.DateTimeFormat('en-IN', {
      month: 'long',
      year: 'numeric',
      timeZone: 'UTC',
    }).format(new Date(Date.UTC(selectedYear, selectedMonth - 1, 1)))
  }
  return yearType === 'FINANCIAL'
    ? `FY ${year}-${String(Number(year) + 1).slice(-2)} (Apr–Mar)`
    : `Calendar year ${year}`
}

function formatMetric(value, key) {
  if (moneyMetricKeys.includes(key)) return formatReportMoney(value)
  if (key === 'overtime_minutes') return formatReportHours(value)
  return Number(value || 0).toLocaleString('en-IN')
}

function toCsvCell(value) {
  const text = value == null ? '' : String(value)
  return `"${text.replaceAll('"', '""')}"`
}

function totalRowFor(reportRows, totals, periodLabel) {
  return {
    employee_name: 'TOTAL',
    employee_code: '',
    department_name: '',
    branch_name: '',
    employment_status: '',
    payroll_status: '',
    period_label: periodLabel,
    ...totals,
    _isTotal: true,
    _count: reportRows.length,
  }
}

function getReportTotals(report) {
  const totals = sumReportRows(report.rows ?? [])
  if (report.isYearlyEmployee) {
    totals.closing_advance_balance_minor = report.rows.at(-1)?.closing_advance_balance_minor ?? 0
  }
  return totals
}

function getGrossSalaryNote(row) {
  if (Number(row.gross_salary_minor || 0) > 0) return ''
  if (!Number(row.payroll_record_count || 0)) {
    return 'No Payroll Record; no locked payroll record, salary is not estimated'
  }
  return /Draft|Unlocked/.test(row.payroll_status || '')
    ? 'Draft/Unlocked payroll gross is zero; amount is provisional'
    : 'Payroll record exists; saved gross is zero'
}

function buildCsv(report, companyName, generatedAt, companyTimezone) {
  const totals = getReportTotals(report)
  const headers = [
    'Employee',
    'Employee Code',
    'Department',
    'Location',
    'Status',
    'Payroll Status',
    'Period / Date',
    'Schedule',
    'Attendance / Field Approval',
    'Worked Minutes',
    'Source',
    'Visit Note',
    'Sync',
    'Gross Salary Note',
    ...numericColumns.map(([, label]) => label),
  ]
  const lines = [
    ['Company', companyName],
    ['Report', report.title],
    ['Selected period', report.periodLabel],
    ['Scope', report.scopeLabel],
    ['Attendance data through', report.dataThroughDate],
    ['Generated', `${generatedAt} (${companyTimezone})`],
    ...(report.detailRows.length
      ? [['Payroll columns', 'Period totals; blank on individual daily detail rows']]
      : []),
    [],
    [
      ...headers,
    ],
  ]
  const rows = report.detailRows.length
    ? report.detailRows.map((row) => ({
        ...report.selectedEmployee,
        period_label: row.date,
        schedule: row.schedule,
        attendance_status: row.status,
        working_minutes: row.working_minutes,
        source: row.source,
        visit_note: row.visit_note,
        sync_status: row.pending_sync ? 'Pending' : 'Synced',
        ...row.metrics,
        payroll_record_count: report.selectedEmployee?.payroll_record_count ?? 0,
      }))
    : report.rows
  for (const row of rows) {
    lines.push([
      row.employee_name,
      row.employee_code,
      row.department_name || '—',
      row.branch_name || '—',
      row.employment_status,
      row.payroll_status || 'No Payroll Record',
      row.period_label || report.periodLabel,
      row.schedule || '',
      row.attendance_status || '',
      row.working_minutes ?? '',
      row.source || '',
      row.visit_note || '',
      row.sync_status || '',
      report.detailRows.length ? '' : getGrossSalaryNote(row),
      ...numericColumns.map(([key]) => key === 'overtime_minutes'
        ? (Number(row[key] || 0) / 60).toFixed(2)
        : moneyMetricKeys.includes(key) && report.detailRows.length
          ? ''
          : moneyMetricKeys.includes(key)
          ? formatReportMoney(Number(row[key] || 0))
          : row[key] ?? 0),
    ])
  }
  const total = totalRowFor(rows, totals, report.periodLabel)
  lines.push([
    'TOTAL',
    '',
    '',
    '',
    '',
    '',
    total.period_label,
    '',
    '',
    '',
    '',
    '',
    '',
    '',
    ...numericColumns.map(([key]) => key === 'overtime_minutes'
      ? (Number(total[key] || 0) / 60).toFixed(2)
      : moneyMetricKeys.includes(key)
        ? formatReportMoney(Number(total[key] || 0))
        : total[key] ?? 0),
  ])
  return `\uFEFF${lines.map((line) => line.map(toCsvCell).join(',')).join('\r\n')}`
}

export default function ReportsPage() {
  const { activeMembership, profile } = useAuth()
  const companyId = activeMembership?.company_id
  const currentYear = new Date().getFullYear()
  const [companyName, setCompanyName] = useState('')
  const [companyTimezone, setCompanyTimezone] = useState('Asia/Kolkata')
  const [employees, setEmployees] = useState([])
  const [departments, setDepartments] = useState([])
  const [branches, setBranches] = useState([])
  const [periodMode, setPeriodMode] = useState('MONTHLY')
  const [month, setMonth] = useState(() => {
    const today = new Date()
    return `${today.getFullYear()}-${String(today.getMonth() + 1).padStart(2, '0')}`
  })
  const [year, setYear] = useState(String(currentYear))
  const [yearType, setYearType] = useState('CALENDAR')
  const [scope, setScope] = useState('ALL')
  const [departmentId, setDepartmentId] = useState('ALL')
  const [branchId, setBranchId] = useState('ALL')
  const [employeeStatus, setEmployeeStatus] = useState('ACTIVE')
  const [employeeSearch, setEmployeeSearch] = useState('')
  const [employeeId, setEmployeeId] = useState('')
  const [optionsLoading, setOptionsLoading] = useState(true)
  const [reportLoading, setReportLoading] = useState(false)
  const [error, setError] = useState('')
  const [report, setReport] = useState(null)
  const [generatedAt, setGeneratedAt] = useState('')

  useEffect(() => {
    let active = true
    async function loadOptions() {
      setOptionsLoading(true)
      setError('')
      if (!companyId) {
        setEmployees([])
        setDepartments([])
        setBranches([])
        setOptionsLoading(false)
        return
      }
      try {
        const [companyResult, settingsResult, employeeRows, departmentRows, branchRows] = await Promise.all([
          supabase.from('companies').select('name,timezone').eq('id', companyId).maybeSingle(),
          supabase.from('company_settings').select('timezone').eq('company_id', companyId).maybeSingle(),
          loadAllReportRows(
            () => supabase
              .from('employees')
              .select('id,employee_code,full_name,department_id,branch_id,employment_status,joining_date')
              .eq('company_id', companyId)
              .order('full_name'),
            'employees',
          ),
          loadAllReportRows(
            () => supabase
              .from('departments')
              .select('id,name')
              .eq('company_id', companyId)
              .order('name'),
            'departments',
          ),
          loadAllReportRows(
            () => supabase
              .from('company_branches')
              .select('id,name')
              .eq('company_id', companyId)
              .order('name'),
            'locations',
          ),
        ])
        if (companyResult.error) throw new Error(`Company: ${companyResult.error.message}`)
        if (settingsResult.error) throw new Error(`Company timezone: ${settingsResult.error.message}`)
        if (!active) return
        setCompanyName(companyResult.data?.name || 'Company')
        setCompanyTimezone(settingsResult.data?.timezone || companyResult.data?.timezone || 'Asia/Kolkata')
        setEmployees(employeeRows)
        setDepartments(departmentRows)
        setBranches(branchRows)
      } catch (loadError) {
        if (active) setError(loadError instanceof Error ? loadError.message : 'Could not load report filters.')
      } finally {
        if (active) setOptionsLoading(false)
      }
    }
    void loadOptions()
    return () => {
      active = false
    }
  }, [companyId])

  const filteredEmployees = useMemo(() => employees.filter((employee) => (
    (employeeStatus === 'ALL' || employee.employment_status === 'ACTIVE')
    && (departmentId === 'ALL' || employee.department_id === departmentId)
    && (branchId === 'ALL' || employee.branch_id === branchId)
  )), [employees, employeeStatus, departmentId, branchId])

  const searchableEmployees = useMemo(() => {
    const query = employeeSearch.trim().toLowerCase()
    if (!query) return filteredEmployees
    return filteredEmployees.filter((employee) => (
      `${employee.full_name} ${employee.employee_code}`.toLowerCase().includes(query)
    ))
  }, [filteredEmployees, employeeSearch])

  const selectedEmployee = filteredEmployees.find((employee) => employee.id === employeeId)
  const periodLabel = getPeriodLabel(periodMode, month, year, yearType)
  const reportConfigurationKey = JSON.stringify([
    companyId,
    periodMode,
    month,
    year,
    yearType,
    scope,
    scope === 'EMPLOYEE' ? employeeId : '',
    departmentId,
    branchId,
    employeeStatus,
  ])

  async function generateReport(event) {
    event.preventDefault()
    setError('')
    setReport(null)
    const bounds = getPeriodRange(periodMode, month, year, yearType)
    if (!companyId || !bounds) {
      setError('Company or selected report period is invalid.')
      return
    }
    if (scope === 'EMPLOYEE' && !selectedEmployee) {
      setError('Employee-wise report ke liye current filters se ek employee select karein.')
      return
    }

    const dataThroughDate = [bounds.endDate, getTodayInZone(companyTimezone)]
      .sort()[0]
    if (dataThroughDate < bounds.startDate) {
      setError('Selected period future mein hai; report ke liye available dates nahi hain.')
      return
    }
    const payrollEndDate = [bounds.endDate, getMonthEnd(dataThroughDate)]
      .sort()[0]

    const reportEmployees = scope === 'EMPLOYEE'
      ? [selectedEmployee]
      : filteredEmployees
    if (!reportEmployees.length) {
      setError('Selected filters ke andar koi employee nahi mila.')
      return
    }

    const buckets = getMonthBuckets(bounds.startDate, dataThroughDate)
    const balanceDates = buckets.map((bucket) => bucket.endDate)
    if (periodMode === 'MONTHLY') balanceDates.splice(0, balanceDates.length, dataThroughDate)

    setReportLoading(true)
    try {
      const data = await loadCompanyReportData({
        supabase,
        companyId,
        employeeIds: reportEmployees.map((employee) => employee.id),
        startDate: bounds.startDate,
        endDate: dataThroughDate,
        payrollEndDate,
        balanceDates,
      })
      const indexes = createReportIndexes(data)
      const departmentsById = new Map(departments.map((department) => [department.id, department]))
      const branchesById = new Map(branches.map((branch) => [branch.id, branch]))
      let rows
      let detailRows = []
      let totals
      let overallMetrics

      if (scope === 'EMPLOYEE' && periodMode === 'MONTHLY') {
        overallMetrics = buildEmployeePeriodMetrics(
          selectedEmployee,
          bounds.startDate,
          dataThroughDate,
          indexes,
          payrollEndDate,
        )
        rows = [withEmployeeLabels(
          selectedEmployee,
          overallMetrics,
          departmentsById,
          branchesById,
          getPayrollStatusLabel(selectedEmployee.id, bounds.startDate, payrollEndDate, indexes),
        )]
        detailRows = buildMonthlyEmployeeDetails(selectedEmployee, bounds.startDate, dataThroughDate, indexes)
        totals = overallMetrics
      } else if (scope === 'EMPLOYEE' && periodMode === 'YEARLY') {
        rows = buckets.map((bucket) => {
          const bucketPayrollEndDate = getBucketPayrollEndDate(bucket, payrollEndDate)
          const bucketMetrics = buildEmployeePeriodMetrics(
            selectedEmployee,
            bucket.startDate,
            bucket.endDate,
            indexes,
            bucketPayrollEndDate,
          )
          return {
            ...withEmployeeLabels(
              selectedEmployee,
              bucketMetrics,
              departmentsById,
              branchesById,
              getPayrollStatusLabel(selectedEmployee.id, bucket.startDate, bucketPayrollEndDate, indexes),
            ),
            period_label: bucket.label,
          }
        })
        overallMetrics = buildEmployeePeriodMetrics(
          selectedEmployee,
          bounds.startDate,
          dataThroughDate,
          indexes,
          payrollEndDate,
        )
        totals = { ...overallMetrics }
        totals.closing_advance_balance_minor = rows.at(-1)?.closing_advance_balance_minor ?? 0
      } else {
        rows = reportEmployees.map((employee) => withEmployeeLabels(
          employee,
          buildEmployeePeriodMetrics(
            employee,
            bounds.startDate,
            dataThroughDate,
            indexes,
            payrollEndDate,
          ),
          departmentsById,
          branchesById,
          getPayrollStatusLabel(employee.id, bounds.startDate, payrollEndDate, indexes),
        ))
        totals = sumReportRows(rows)
        overallMetrics = totals
      }

      const title = `${periodMode === 'MONTHLY' ? 'Monthly' : 'Yearly'} Attendance & Payroll Report`
      setGeneratedAt(new Intl.DateTimeFormat('en-IN', {
        dateStyle: 'medium',
        timeStyle: 'short',
        timeZone: companyTimezone,
      }).format(new Date()))
      setReport({
        configurationKey: reportConfigurationKey,
        title,
        periodLabel,
        dataThroughDate,
        scopeLabel: scope === 'ALL' ? 'All Employees' : `Employee-Wise · ${selectedEmployee.full_name}`,
        scope,
        rows,
        detailRows,
        totals,
        overallMetrics,
        selectedEmployee: scope === 'EMPLOYEE'
          ? withEmployeeLabels(
            selectedEmployee,
            overallMetrics,
            departmentsById,
            branchesById,
            getPayrollStatusLabel(selectedEmployee.id, bounds.startDate, payrollEndDate, indexes),
          )
          : null,
        departmentsById,
        branchesById,
        employeeCount: reportEmployees.length,
        isYearlyEmployee: scope === 'EMPLOYEE' && periodMode === 'YEARLY',
      })
    } catch (reportError) {
      setError(reportError instanceof Error ? reportError.message : 'Could not generate the report.')
    } finally {
      setReportLoading(false)
    }
  }

  function exportCsv() {
    if (!report || report.configurationKey !== reportConfigurationKey) return
    const content = buildCsv(report, companyName, generatedAt, companyTimezone)
    const blob = new Blob([content], { type: 'text/csv;charset=utf-8' })
    const url = URL.createObjectURL(blob)
    const link = document.createElement('a')
    link.href = url
    link.download = `attendance-payroll-${report.periodLabel.toLowerCase().replace(/[^a-z0-9]+/g, '-')}.csv`
    link.click()
    window.setTimeout(() => URL.revokeObjectURL(url), 1000)
  }

  function renderMetricCells(row) {
    return numericColumns.map(([key]) => (
      <td key={key} className="whitespace-nowrap px-3 py-2 text-right tabular-nums-data">
        {formatMetric(row[key], key)}
        {key === 'gross_salary_minor' && !Number(row[key] || 0) && (
          <span className="block whitespace-normal text-left text-[10px] font-normal text-slate-400">
            {getGrossSalaryNote(row)}
          </span>
        )}
      </td>
    ))
  }

  const reportSummaryRows = report?.isYearlyEmployee ? report.rows : report?.rows ?? []
  const printTotals = report ? getReportTotals(report) : null

  return (
    <main className="print-report min-h-[100dvh] px-4 py-6 text-slate-100 sm:px-6 lg:px-8">
      <div className="mx-auto max-w-[1600px]">
        <div className="print-hidden mb-6">
          <p className="text-sm font-semibold uppercase tracking-widest text-cyan-400">Reports</p>
          <h1 className="mt-2 text-3xl font-bold">Attendance & Payroll Reports</h1>
          <p className="mt-2 text-sm text-slate-400">Monthly ya yearly company summary banayein, ya employee ka detailed report export karein.</p>
        </div>

        {error && <div role="alert" className="mb-5 rounded-lg border border-red-800 bg-red-950/40 p-3 text-sm text-red-200">{error}</div>}

        <form onSubmit={generateReport} className="print-hidden mb-6 rounded-xl border border-slate-800 bg-slate-900 p-4 sm:p-5">
          <div className="grid gap-3 sm:grid-cols-2 lg:grid-cols-4">
            <label className="text-sm">Period
              <select value={periodMode} onChange={(event) => setPeriodMode(event.target.value)} className="mt-1 block min-h-11 w-full rounded-lg border border-slate-700 bg-slate-950 px-3">
                <option value="MONTHLY">Monthly</option>
                <option value="YEARLY">Yearly</option>
              </select>
            </label>
            {periodMode === 'MONTHLY' ? (
              <label className="text-sm">Month + Year
                <input type="month" required value={month} onChange={(event) => setMonth(event.target.value)} className="mt-1 block min-h-11 w-full rounded-lg border border-slate-700 bg-slate-950 px-3" />
              </label>
            ) : (
              <>
                <label className="text-sm">Year
                  <select value={year} onChange={(event) => setYear(event.target.value)} className="mt-1 block min-h-11 w-full rounded-lg border border-slate-700 bg-slate-950 px-3">
                    {Array.from({ length: 16 }, (_, index) => currentYear - index).map((value) => (
                      <option key={value} value={value}>{value}</option>
                    ))}
                  </select>
                </label>
                <label className="text-sm">Year basis
                  <select value={yearType} onChange={(event) => setYearType(event.target.value)} className="mt-1 block min-h-11 w-full rounded-lg border border-slate-700 bg-slate-950 px-3">
                    <option value="CALENDAR">Calendar year (Jan–Dec)</option>
                    <option value="FINANCIAL">Financial year (Apr–Mar)</option>
                  </select>
                </label>
              </>
            )}
            <label className="text-sm">Scope
              <select value={scope} onChange={(event) => setScope(event.target.value)} className="mt-1 block min-h-11 w-full rounded-lg border border-slate-700 bg-slate-950 px-3">
                <option value="ALL">All Employees</option>
                <option value="EMPLOYEE">Employee-Wise</option>
              </select>
            </label>
            <label className="text-sm">Department
              <select value={departmentId} onChange={(event) => setDepartmentId(event.target.value)} className="mt-1 block min-h-11 w-full rounded-lg border border-slate-700 bg-slate-950 px-3">
                <option value="ALL">All departments</option>
                {departments.map((department) => <option key={department.id} value={department.id}>{department.name}</option>)}
              </select>
            </label>
            <label className="text-sm">Location
              <select value={branchId} onChange={(event) => setBranchId(event.target.value)} className="mt-1 block min-h-11 w-full rounded-lg border border-slate-700 bg-slate-950 px-3">
                <option value="ALL">All locations</option>
                {branches.map((branch) => <option key={branch.id} value={branch.id}>{branch.name}</option>)}
              </select>
            </label>
            <label className="text-sm">Employee status
              <select value={employeeStatus} onChange={(event) => setEmployeeStatus(event.target.value)} className="mt-1 block min-h-11 w-full rounded-lg border border-slate-700 bg-slate-950 px-3">
                <option value="ACTIVE">Active</option>
                <option value="ALL">All (including inactive)</option>
              </select>
            </label>
            {scope === 'EMPLOYEE' && (
              <div className="text-sm">
                <label htmlFor="report-employee-search">Search employee</label>
                <input
                  id="report-employee-search"
                  value={employeeSearch}
                  onChange={(event) => setEmployeeSearch(event.target.value)}
                  placeholder="Name or employee code"
                  className="mt-1 block min-h-11 w-full rounded-lg border border-slate-700 bg-slate-950 px-3"
                />
                <label htmlFor="report-employee-select" className="sr-only">Choose employee</label>
                <select
                  id="report-employee-select"
                  value={employeeId}
                  onChange={(event) => setEmployeeId(event.target.value)}
                  className="mt-2 block min-h-11 w-full rounded-lg border border-slate-700 bg-slate-950 px-3"
                >
                  <option value="">Select an employee</option>
                  {searchableEmployees.map((employee) => (
                    <option key={employee.id} value={employee.id}>
                      {employee.full_name} · {employee.employee_code}
                    </option>
                  ))}
                </select>
              </div>
            )}
          </div>
          <div className="mt-4 flex flex-wrap items-center justify-between gap-3">
            <p className="text-xs text-slate-400">
              Working days assigned shifts, weekly offs aur non-optional holidays par based hain. Payroll amounts Draft/Unlocked/Locked/Archived records se aate hain; Draft/Unlocked amounts provisional hain.
            </p>
            <button type="submit" disabled={optionsLoading || reportLoading} className="min-h-11 rounded-lg bg-cyan-500 px-5 py-2.5 font-semibold text-slate-950 disabled:opacity-50">
              {reportLoading ? 'Generating...' : 'Generate report'}
            </button>
          </div>
        </form>

        {optionsLoading && <p role="status" className="text-sm text-slate-400">Loading company report filters...</p>}
        {reportLoading && <p role="status" className="print-hidden text-sm text-slate-400">Attendance, payroll aur advance data load ho raha hai...</p>}

        {report && report.configurationKey === reportConfigurationKey && (
          <section className="report-paper rounded-xl border border-slate-800 bg-slate-900 p-4 sm:p-6">
            <header className="report-header border-b border-slate-700 pb-4">
              <p className="text-sm font-semibold uppercase tracking-wide text-cyan-400">{companyName}</p>
              <h2 className="mt-1 text-2xl font-bold">{report.title}</h2>
              <p className="mt-1 text-sm text-slate-300">
                Scope: {periodMode === 'MONTHLY' ? 'Monthly' : 'Yearly'} · {report.scopeLabel}
              </p>
              <p className="mt-1 text-sm text-slate-300">Selected period: {report.periodLabel}</p>
              <p className="mt-1 text-xs text-slate-400">
                Attendance data through: {report.dataThroughDate} · Generated: {generatedAt} ({companyTimezone})
              </p>
            </header>

            <div className="report-summary-grid mt-4 grid grid-cols-2 gap-2 sm:grid-cols-3 lg:grid-cols-5">
              {[
                ['Working Days', printTotals.working_days],
                ['Present', printTotals.present],
                ['On-Duty / Field', printTotals.on_duty],
                ['Late Marks', printTotals.late_marks],
                ['Half-Days', printTotals.half_days],
                ['Approved Leaves', printTotals.approved_leaves],
                ['Absent', printTotals.absent],
                ['Admin-Regularized', printTotals.admin_regularized],
                ['Overtime', formatReportHours(printTotals.overtime_minutes)],
                ['Gross Salary', formatReportMoney(printTotals.gross_salary_minor)],
                ['Advance Issued in Report Range', formatReportMoney(printTotals.advance_taken_minor)],
                ['Advance Deducted', formatReportMoney(printTotals.advance_deducted_minor)],
                ['Net Payable', formatReportMoney(printTotals.net_payable_minor)],
                ['Closing Advance Balance', formatReportMoney(printTotals.closing_advance_balance_minor)],
              ].map(([label, value]) => (
                <article key={label} className="rounded-lg border border-slate-800 bg-slate-950/60 p-3">
                  <p className="text-xs text-slate-400">{label}</p>
                  <p className="mt-1 font-semibold tabular-nums-data">{value}</p>
                </article>
              ))}
            </div>

            {report.scope === 'EMPLOYEE' && !report.isYearlyEmployee && (
              <div className="mt-4 rounded-lg border border-cyan-900/70 bg-slate-950/60 p-3 text-sm">
                Payroll record status: <strong>{report.selectedEmployee?.payroll_status || 'No Payroll Record'}</strong>
                <span className="ml-2 text-xs text-slate-400">
                  Draft/Unlocked figures calculated hain, final payslip status nahi; Locked/Archived finalized hain.
                </span>
                {!Number(report.selectedEmployee?.gross_salary_minor || 0) && (
                  <p className="mt-1 text-xs text-slate-400">{getGrossSalaryNote(report.selectedEmployee)}</p>
                )}
              </div>
            )}

            {employeeStatus === 'ALL' && (
              <p className="mt-3 text-xs text-amber-300">
                Inactive employees ke liye exit date schema mein nahi hai; missing attendance se unka Absent infer nahi kiya gaya. Active employees ke scheduled working days par missing record Absent count hota hai.
              </p>
            )}
            {report.scope === 'ALL' || report.isYearlyEmployee ? (
              <div className="report-table-scroll mt-5 overflow-x-auto">
                <table className="min-w-[1580px] w-full border-collapse text-left text-xs">
                  <thead>
                    <tr className="bg-slate-950 text-slate-300">
                      <th className="whitespace-nowrap px-3 py-2">Employee</th>
                      <th className="whitespace-nowrap px-3 py-2">Code</th>
                      <th className="whitespace-nowrap px-3 py-2">Department</th>
                      <th className="whitespace-nowrap px-3 py-2">Location</th>
                      <th className="whitespace-nowrap px-3 py-2">Emp. Status</th>
                      <th className="whitespace-nowrap px-3 py-2">Payroll Status</th>
                      {report.isYearlyEmployee && <th className="whitespace-nowrap px-3 py-2">Month</th>}
                      {numericColumns.map(([key, label]) => (
                        <th key={label} title={label} className="whitespace-nowrap px-3 py-2 text-right">
                          {printNumericColumnLabels[key] || label}
                        </th>
                      ))}
                    </tr>
                  </thead>
                  <tbody>
                    {reportSummaryRows.map((row) => (
                      <tr key={`${row.employee_id}-${row.period_label || ''}`} className="border-t border-slate-800">
                        <td className="whitespace-nowrap px-3 py-2">{row.employee_name}</td>
                        <td className="whitespace-nowrap px-3 py-2">{row.employee_code}</td>
                        <td className="whitespace-nowrap px-3 py-2">{row.department_name}</td>
                        <td className="whitespace-nowrap px-3 py-2">{row.branch_name}</td>
                        <td className="whitespace-nowrap px-3 py-2">{row.employment_status}</td>
                        <td className="whitespace-nowrap px-3 py-2 font-medium">{row.payroll_status || 'No Payroll Record'}</td>
                        {report.isYearlyEmployee && <td className="whitespace-nowrap px-3 py-2">{row.period_label}</td>}
                        {renderMetricCells(row)}
                      </tr>
                    ))}
                  </tbody>
                  <tfoot>
                    <tr className="border-t-2 border-cyan-800 bg-slate-950 font-semibold">
                      <td className="px-3 py-2" colSpan={report.isYearlyEmployee ? 7 : 6}>TOTAL</td>
                      {numericColumns.map(([key]) => (
                        <td key={key} className="whitespace-nowrap px-3 py-2 text-right">
                          {formatMetric(
                            printTotals[key],
                            key,
                          )}
                        </td>
                      ))}
                    </tr>
                  </tfoot>
                </table>
              </div>
            ) : (
              <div className="report-table-scroll mt-5 overflow-x-auto">
                <table className="report-daily-table min-w-[1050px] w-full border-collapse text-left text-xs">
                  <thead>
                    <tr className="bg-slate-950 text-slate-300">
                      {['Date', 'Schedule', 'Attendance / Field approval', 'Late min', 'Worked min', 'Overtime h', 'Approved leave', 'Admin-Regularized', 'Source', 'Visit note', 'Sync'].map((label) => (
                        <th key={label} className="whitespace-nowrap px-3 py-2">{label}</th>
                      ))}
                    </tr>
                  </thead>
                  <tbody>
                    {report.detailRows.map((row) => (
                      <tr key={row.date} className="border-t border-slate-800">
                        <td className="whitespace-nowrap px-3 py-2">{row.date}</td>
                        <td className="whitespace-nowrap px-3 py-2">{row.schedule}</td>
                        <td className="whitespace-nowrap px-3 py-2">
                          <span
                            aria-label={row.status}
                            title={row.status}
                          >
                            {row.status === 'Absent (no attendance record)' ? 'Absent' : row.status}
                          </span>
                        </td>
                        <td className="px-3 py-2">{row.late_minutes}</td>
                        <td className="px-3 py-2">{row.working_minutes || '—'}</td>
                        <td className="px-3 py-2">{(row.overtime_minutes / 60).toFixed(2)}</td>
                        <td className="px-3 py-2">{row.approved_leave ? 'Yes' : '—'}</td>
                        <td className="px-3 py-2">{row.admin_regularized ? 'Yes' : '—'}</td>
                        <td className="px-3 py-2">{row.source || '—'}</td>
                        <td className="max-w-64 px-3 py-2" title={row.visit_note || undefined}>{row.visit_note || '—'}</td>
                        <td className="px-3 py-2">{row.pending_sync ? 'Pending' : 'Synced'}</td>
                      </tr>
                    ))}
                  </tbody>
                </table>
              </div>
            )}

            <section className="report-legend mt-6 rounded-lg border border-slate-700 p-4" aria-labelledby="report-rules-title">
              <h3 id="report-rules-title" className="font-semibold">Report Rules &amp; Legend</h3>
              <ul className="mt-2 list-disc space-y-1 pl-5 text-xs text-slate-300">
                <li>Working Days: effective assigned-shift days, excluding weekly offs and non-optional company holidays; without a shift, Monday–Friday is used.</li>
                <li>Absent: explicit ABSENT entries, plus missing records on scheduled working days for Active employees without approved leave. Inactive employees’ missing days are not inferred.</li>
                <li>Admin-Regularized: attendance rows marked by the admin-manual source or REGULARIZED status.</li>
                <li>Payroll Status: per employee, matching payroll records are labeled Draft, Unlocked, Locked, Archived, or No Payroll Record. Draft/Unlocked amounts and advance deductions are calculated but provisional; Locked/Archived are finalized.</li>
                <li>Gross Salary ₹0.00: no payroll record exists or the saved gross is zero; salary is not estimated from a salary rate.</li>
                <li>Advance Issued in Report Range sums advances paid in the selected calendar/date range; Advance Deducted sums payroll applications in matching payroll periods. Closing Advance Balance uses the latest matching payroll period's remaining balance (same RPC as Payroll); when no payroll period exists, it uses the ledger balance through the attendance data-through date. Draft/Unlocked allocations are provisional and update after recalculation or deletion.</li>
              </ul>
            </section>

            <footer className="report-signoff mt-10 grid gap-8 sm:grid-cols-2">
              <div>
                <p className="text-sm font-semibold">Prepared By</p>
                <p className="mt-1">{profile?.full_name || 'Company Admin'}</p>
                <p className="mt-1 text-xs text-slate-400">{generatedAt} ({companyTimezone})</p>
              </div>
              <div className="sm:justify-self-end sm:w-72">
                <p className="text-sm font-semibold">Authorized Signatory</p>
                <div className="mt-10 border-b border-slate-500" />
                <p className="mt-2 text-xs text-slate-400">Name, signature &amp; company seal</p>
              </div>
            </footer>

            <div className="print-hidden mt-5 flex flex-wrap justify-end gap-2">
              <button type="button" onClick={exportCsv} className="min-h-10 rounded-lg border border-slate-700 px-4 py-2 text-sm">Export CSV / Excel</button>
              <button type="button" onClick={() => window.print()} className="min-h-10 rounded-lg bg-cyan-500 px-4 py-2 text-sm font-semibold text-slate-950">Print / Save as PDF</button>
            </div>
          </section>
        )}
      </div>
    </main>
  )
}
