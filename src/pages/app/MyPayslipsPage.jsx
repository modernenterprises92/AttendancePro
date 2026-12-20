import { useEffect, useState } from 'react'
import { supabase } from '../../lib/supabase'
import { formatMinor, formatMinorForPdf } from '../../lib/formatCurrency'
import { useAuth } from '../../context/useAuth'

function hasLeaveDaySnapshot(snapshot) {
  return ['paid_leave_days', 'unpaid_leave_days', 'unpaid_absence_days']
    .every((key) => snapshot[key] != null)
}

export default function MyPayslipsPage() {
  const { activeMembership, user } = useAuth()
  const companyId = activeMembership?.company_id
  const [employee, setEmployee] = useState(null)
  const [slips, setSlips] = useState([])
  const [loading, setLoading] = useState(true)
  const [error, setError] = useState('')
  const [reportMode, setReportMode] = useState('MONTHLY')
  const [reportMonth, setReportMonth] = useState(() => {
    const now = new Date()
    return `${now.getFullYear()}-${String(now.getMonth() + 1).padStart(2, '0')}`
  })
  const [reportYear, setReportYear] = useState(String(new Date().getFullYear()))
  const [yearType, setYearType] = useState('CALENDAR')

  useEffect(() => {
    let active = true

    async function loadPayslips() {
      setLoading(true)
      setError('')
      setEmployee(null)
      setSlips([])
      if (!companyId || !user) {
        setLoading(false)
        return
      }

      const employeeResult = await supabase
        .from('employees')
        .select('id,employee_code,full_name')
        .eq('company_id', companyId)
        .eq('user_id', user.id)
        .maybeSingle()
      if (!active) return
      if (employeeResult.error) {
        setError(employeeResult.error.message)
        setLoading(false)
        return
      }
      if (!employeeResult.data) {
        setError('Your account is not linked to an employee record in the active company.')
        setLoading(false)
        return
      }
      setEmployee(employeeResult.data)

      const recordsResult = await supabase
        .from('payroll_records')
        .select('id,payroll_period_id,employee_id,gross_amount_minor,deductions_minor,net_amount_minor,overtime_amount_minor,calculation_snapshot')
        .eq('company_id', companyId)
        .eq('employee_id', employeeResult.data.id)
        .order('created_at', { ascending: false })
      if (!active) return
      if (recordsResult.error) {
        setError(recordsResult.error.message)
        setLoading(false)
        return
      }

      const records = recordsResult.data ?? []
      const periodIds = [...new Set(records.map((record) => record.payroll_period_id))]
      if (periodIds.length === 0) {
        setLoading(false)
        return
      }
      const periodsResult = await supabase
        .from('payroll_periods')
        .select('id,period_start,period_end,status,is_archived')
        .eq('company_id', companyId)
        .eq('status', 'LOCKED')
        .in('id', periodIds)
      if (!active) return
      if (periodsResult.error) {
        setError(periodsResult.error.message)
        setLoading(false)
        return
      }
      const periodsById = Object.fromEntries((periodsResult.data ?? []).map((period) => [period.id, period]))
      const slipsWithPeriods = records
        .map((record) => ({ ...record, period: periodsById[record.payroll_period_id] }))
        .filter((record) => record.period?.status === 'LOCKED')
      if (slipsWithPeriods.length !== records.length) {
        setError('Payroll records exist, but period details are not visible. Ask the administrator to apply the latest database migration and confirm your active company.')
      }
      setSlips(slipsWithPeriods)
      setLoading(false)
    }

    loadPayslips()
    return () => {
      active = false
    }
  }, [companyId, user])

  async function downloadPayslip(record) {
    if (record.period?.status !== 'LOCKED') return
    const [{ jsPDF }, { default: autoTable }] = await Promise.all([
      import('jspdf'),
      import('jspdf-autotable'),
    ])
    const doc = new jsPDF()
    const snapshot = record.calculation_snapshot ?? {}
    doc.setFontSize(18)
    doc.text('Attendance Pro Enterprise - Payslip', 14, 18)
    doc.setFontSize(10)
    doc.text(`Employee: ${employee.full_name || 'Employee'} · ${employee.employee_code || ''}`, 14, 28)
    doc.text(`Period: ${record.period.period_start} to ${record.period.period_end}`, 14, 34)
    autoTable(doc, {
      startY: 42,
      head: [['Item', 'Amount']],
      body: [
        ...(snapshot.present_days !== undefined && snapshot.calendar_working_days !== undefined
          ? [['Present days', `${snapshot.present_days} / ${snapshot.calendar_working_days}`]]
          : []),
        ...(snapshot.paid_leave_days != null
          ? [['Paid leave days', Number(snapshot.paid_leave_days).toFixed(2)]]
          : []),
        ...(snapshot.unpaid_leave_days != null
          ? [['LWP / unpaid leave days', Number(snapshot.unpaid_leave_days).toFixed(2)]]
          : []),
        ...(snapshot.unpaid_absence_days != null
          ? [['Unapproved unpaid absence days', Number(snapshot.unpaid_absence_days).toFixed(2)]]
          : []),
        ['Gross pay', formatMinorForPdf(record.gross_amount_minor)],
        ['Deductions', formatMinorForPdf(record.deductions_minor)],
        ...(snapshot.salary_advance_deduction_minor != null
          ? [['Advance deducted this month', formatMinorForPdf(snapshot.salary_advance_deduction_minor)]]
          : []),
        ...(snapshot.advance_remaining_balance_minor != null
          ? [['Remaining advance balance', formatMinorForPdf(snapshot.advance_remaining_balance_minor)]]
          : []),
        ['Overtime', formatMinorForPdf(record.overtime_amount_minor)],
        ['Net pay', formatMinorForPdf(record.net_amount_minor)],
      ],
    })
    doc.save(`payslip-${record.period.period_start}-${record.period.period_end}.pdf`)
  }

  function getSelfReportBounds() {
    if (reportMode === 'MONTHLY') {
      const [year, month] = reportMonth.split('-').map(Number)
      if (!year || !month) return null
      return {
        startDate: `${reportMonth}-01`,
        endDate: new Date(Date.UTC(year, month, 0)).toISOString().slice(0, 10),
        label: new Intl.DateTimeFormat('en-IN', {
          month: 'long',
          year: 'numeric',
          timeZone: 'UTC',
        }).format(new Date(Date.UTC(year, month - 1, 1))),
      }
    }
    const year = Number(reportYear)
    if (!year) return null
    const financial = yearType === 'FINANCIAL'
    const endYear = financial ? year + 1 : year
    const startMonth = financial ? 4 : 1
    const endMonth = financial ? 3 : 12
    return {
      startDate: `${year}-${String(startMonth).padStart(2, '0')}-01`,
      endDate: new Date(Date.UTC(endYear, endMonth, 0)).toISOString().slice(0, 10),
      label: financial ? `FY ${year}-${String(year + 1).slice(-2)} (Apr–Mar)` : `Calendar year ${year}`,
    }
  }

  const selfReportBounds = getSelfReportBounds()
  const selfReportSlips = selfReportBounds
    ? slips.filter((slip) => (
      slip.period.period_end >= selfReportBounds.startDate
      && slip.period.period_end <= selfReportBounds.endDate
    ))
    : []
  const selfReportTotals = selfReportSlips.reduce((totals, slip) => {
    const snapshot = slip.calculation_snapshot ?? {}
    totals.gross += Number(slip.gross_amount_minor || 0)
    totals.deductions += Number(slip.deductions_minor || 0)
    totals.net += Number(slip.net_amount_minor || 0)
    totals.advanceTaken += Number(snapshot.advances_issued_this_period_minor || 0)
    totals.advanceDeducted += Number(snapshot.salary_advance_deduction_minor || 0)
    totals.paidLeaveDays += Number(snapshot.paid_leave_days || 0)
    totals.unpaidLeaveDays += Number(snapshot.unpaid_leave_days || 0)
    totals.unpaidAbsenceDays += Number(snapshot.unpaid_absence_days || 0)
    totals.leaveDataComplete &&= hasLeaveDaySnapshot(snapshot)
    const periodEnd = slip.period.period_end
    if (!totals.latestPeriodEnd || periodEnd > totals.latestPeriodEnd) {
      totals.latestPeriodEnd = periodEnd
      totals.closingBalance = snapshot.advance_remaining_balance_minor == null
        ? null
        : Number(snapshot.advance_remaining_balance_minor)
    }
    return totals
  }, {
    gross: 0,
    deductions: 0,
    net: 0,
    advanceTaken: 0,
    advanceDeducted: 0,
    paidLeaveDays: 0,
    unpaidLeaveDays: 0,
    unpaidAbsenceDays: 0,
    leaveDataComplete: true,
    latestPeriodEnd: '',
    closingBalance: null,
  })

  const yearlySelfReportRows = reportMode === 'YEARLY'
    ? selfReportSlips.reduce((rows, slip) => {
      const key = slip.period.period_end.slice(0, 7)
      const row = rows.get(key) ?? {
        month: key,
        gross: 0,
        deductions: 0,
        net: 0,
        advanceTaken: 0,
        advanceDeducted: 0,
        paidLeaveDays: 0,
        unpaidLeaveDays: 0,
        unpaidAbsenceDays: 0,
        leaveDataComplete: true,
        closingBalance: null,
        latestPeriodEnd: '',
      }
      const snapshot = slip.calculation_snapshot ?? {}
      row.gross += Number(slip.gross_amount_minor || 0)
      row.deductions += Number(slip.deductions_minor || 0)
      row.net += Number(slip.net_amount_minor || 0)
      row.advanceTaken += Number(snapshot.advances_issued_this_period_minor || 0)
      row.advanceDeducted += Number(snapshot.salary_advance_deduction_minor || 0)
      row.paidLeaveDays += Number(snapshot.paid_leave_days || 0)
      row.unpaidLeaveDays += Number(snapshot.unpaid_leave_days || 0)
      row.unpaidAbsenceDays += Number(snapshot.unpaid_absence_days || 0)
      row.leaveDataComplete &&= hasLeaveDaySnapshot(snapshot)
      if (!row.latestPeriodEnd || slip.period.period_end > row.latestPeriodEnd) {
        row.latestPeriodEnd = slip.period.period_end
        row.closingBalance = snapshot.advance_remaining_balance_minor == null
          ? null
          : Number(snapshot.advance_remaining_balance_minor)
      }
      rows.set(key, row)
      return rows
    }, new Map())
    : new Map()
  const yearlySelfReportRowsSorted = [...yearlySelfReportRows.values()]
    .sort((left, right) => left.month.localeCompare(right.month))

  async function downloadSelfReport() {
    if (!employee || !selfReportBounds || !selfReportSlips.length) return
    const [{ jsPDF }, { default: autoTable }] = await Promise.all([
      import('jspdf'),
      import('jspdf-autotable'),
    ])
    const doc = new jsPDF()
    const title = `${reportMode === 'MONTHLY' ? 'Monthly' : 'Yearly'} Payroll Report`
    doc.setFontSize(18)
    doc.text(`Attendance Pro Enterprise - ${title}`, 14, 18)
    doc.setFontSize(10)
    doc.text(`Employee: ${employee.full_name || 'Employee'} · ${employee.employee_code || ''}`, 14, 28)
    doc.text(`Period: ${selfReportBounds.label}`, 14, 34)

    const summaryRows = [
      ['Gross salary', selfReportTotals.gross],
      ['Deductions', selfReportTotals.deductions],
      ['Advance taken', selfReportTotals.advanceTaken],
      ['Advance deducted', selfReportTotals.advanceDeducted],
      ['Paid leave days', selfReportTotals.leaveDataComplete ? selfReportTotals.paidLeaveDays : null, false],
      ['LWP / unpaid leave days', selfReportTotals.leaveDataComplete ? selfReportTotals.unpaidLeaveDays : null, false],
      ['Unapproved unpaid absence days', selfReportTotals.leaveDataComplete ? selfReportTotals.unpaidAbsenceDays : null, false],
      ['Net payable', selfReportTotals.net],
      ['Closing advance balance', selfReportTotals.closingBalance],
    ].map(([label, amount, isCurrency = true]) => [
      label,
      amount == null
        ? 'Not available in historical payslip data'
        : isCurrency
          ? formatMinorForPdf(amount)
          : `${Number(amount).toFixed(2)} days`,
    ])
    autoTable(doc, {
      startY: 42,
      head: [['Selected period total', 'Amount']],
      body: summaryRows,
    })

    if (reportMode === 'YEARLY') {
      autoTable(doc, {
        startY: doc.lastAutoTable.finalY + 8,
        head: [['Month', 'Gross', 'Paid Leave', 'LWP / Unpaid', 'Unpaid Absence', 'Advance Taken', 'Advance Deducted', 'Net Payable', 'Closing Balance']],
        body: yearlySelfReportRowsSorted.map((row) => [
          row.month,
          formatMinorForPdf(row.gross),
          row.leaveDataComplete ? row.paidLeaveDays.toFixed(2) : 'Not available',
          row.leaveDataComplete ? row.unpaidLeaveDays.toFixed(2) : 'Not available',
          row.leaveDataComplete ? row.unpaidAbsenceDays.toFixed(2) : 'Not available',
          formatMinorForPdf(row.advanceTaken),
          formatMinorForPdf(row.advanceDeducted),
          formatMinorForPdf(row.net),
          row.closingBalance == null
            ? 'Not available'
            : formatMinorForPdf(row.closingBalance),
        ]),
      })
    } else {
      autoTable(doc, {
        startY: doc.lastAutoTable.finalY + 8,
        head: [['Pay period', 'Gross', 'Paid Leave', 'LWP / Unpaid', 'Unpaid Absence', 'Deductions', 'Advance Taken', 'Advance Deducted', 'Net Payable', 'Closing Balance']],
        body: selfReportSlips.map((slip) => {
          const snapshot = slip.calculation_snapshot ?? {}
          return [
            `${slip.period.period_start} to ${slip.period.period_end}`,
            formatMinorForPdf(slip.gross_amount_minor),
            snapshot.paid_leave_days == null ? 'Not available' : Number(snapshot.paid_leave_days).toFixed(2),
            snapshot.unpaid_leave_days == null ? 'Not available' : Number(snapshot.unpaid_leave_days).toFixed(2),
            snapshot.unpaid_absence_days == null ? 'Not available' : Number(snapshot.unpaid_absence_days).toFixed(2),
            formatMinorForPdf(slip.deductions_minor),
            snapshot.advances_issued_this_period_minor == null
              ? 'Not available'
              : formatMinorForPdf(snapshot.advances_issued_this_period_minor),
            snapshot.salary_advance_deduction_minor == null
              ? 'Not available'
              : formatMinorForPdf(snapshot.salary_advance_deduction_minor),
            formatMinorForPdf(slip.net_amount_minor),
            snapshot.advance_remaining_balance_minor == null
              ? 'Not available'
              : formatMinorForPdf(snapshot.advance_remaining_balance_minor),
          ]
        }),
      })
    }
    doc.save(`my-payroll-${reportMode.toLowerCase()}-${selfReportBounds.startDate}.pdf`)
  }

  return (
    <main className="min-h-[100dvh] min-w-0 overflow-x-clip bg-slate-950 px-4 pt-[max(2rem,env(safe-area-inset-top))] pb-[max(2rem,env(safe-area-inset-bottom))] text-slate-100 sm:px-6 lg:px-8">
      <div className="mx-auto min-w-0 max-w-5xl xl:max-w-6xl">
        <p className="text-sm font-semibold uppercase tracking-widest text-cyan-400">My payroll</p>
        <h1 className="mt-2 text-3xl font-bold">My payslips</h1>
        <p className="mt-2 text-sm text-slate-400">Payslip PDFs become available after your Company Admin locks the payroll period.</p>
        {error && <div role="alert" className="mt-5 rounded-lg border border-red-800 bg-red-950/40 p-3 text-sm text-red-200">{error}</div>}
        {!loading && employee && (
          <section className="mt-6 min-w-0 rounded-xl border border-slate-800 bg-slate-900 p-4 sm:p-5">
            <h2 className="text-xl font-semibold">My monthly / yearly payroll report</h2>
            <p className="mt-1 text-sm text-slate-400">Yeh report sirf aapke finalized Locked/Archived payslips se banti hai.</p>
            <div className="mt-4 grid gap-3 sm:grid-cols-3">
              <label className="text-sm">Period
                <select value={reportMode} onChange={(event) => setReportMode(event.target.value)} className="mt-1 block min-h-11 w-full rounded-lg border border-slate-700 bg-slate-950 px-3">
                  <option value="MONTHLY">Monthly</option>
                  <option value="YEARLY">Yearly</option>
                </select>
              </label>
              {reportMode === 'MONTHLY' ? (
                <label className="text-sm">Month + Year
                  <input type="month" value={reportMonth} onChange={(event) => setReportMonth(event.target.value)} className="mt-1 block min-h-11 w-full rounded-lg border border-slate-700 bg-slate-950 px-3" />
                </label>
              ) : (
                <>
                  <label className="text-sm">Year
                    <select value={reportYear} onChange={(event) => setReportYear(event.target.value)} className="mt-1 block min-h-11 w-full rounded-lg border border-slate-700 bg-slate-950 px-3">
                      {Array.from({ length: 16 }, (_, index) => new Date().getFullYear() - index).map((value) => (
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
            </div>
            {selfReportSlips.length ? (
              <>
                <div className="mt-4 grid grid-cols-2 gap-2 sm:grid-cols-3 lg:grid-cols-6">
                  {[
                    ['Gross salary', selfReportTotals.gross],
                    ['Advance taken', selfReportTotals.advanceTaken],
                    ['Advance deducted', selfReportTotals.advanceDeducted],
                    ['Paid leave days', selfReportTotals.leaveDataComplete ? selfReportTotals.paidLeaveDays : null, false],
                    ['LWP / unpaid days', selfReportTotals.leaveDataComplete ? selfReportTotals.unpaidLeaveDays : null, false],
                    ['Unpaid absence days', selfReportTotals.leaveDataComplete ? selfReportTotals.unpaidAbsenceDays : null, false],
                    ['Net payable', selfReportTotals.net],
                    ['Closing advance balance', selfReportTotals.closingBalance],
                  ].map(([label, value, isCurrency = true]) => (
                    <div key={label} className="rounded-lg bg-slate-950/60 p-3">
                      <p className="text-xs text-slate-400">{label}</p>
                      <p className="mt-1 text-sm font-semibold">
                        {value == null
                          ? 'Not available'
                          : isCurrency
                            ? formatMinor(value)
                            : `${Number(value).toFixed(2)} days`}
                      </p>
                    </div>
                  ))}
                </div>
                {reportMode === 'YEARLY' && (
                  <div className="mt-4 min-w-0 overflow-x-auto">
                    <table className="min-w-[700px] w-full text-left text-xs">
                      <thead className="text-slate-400">
                        <tr>
                          <th className="p-2">Month</th>
                          <th className="p-2">Gross</th>
                          <th className="p-2">Paid Leave</th>
                          <th className="p-2">LWP / Unpaid</th>
                          <th className="p-2">Unpaid Absence</th>
                          <th className="p-2">Advance Taken</th>
                          <th className="p-2">Advance Deducted</th>
                          <th className="p-2">Net Payable</th>
                          <th className="p-2">Closing Balance</th>
                        </tr>
                      </thead>
                      <tbody>
                        {yearlySelfReportRowsSorted.map((row) => (
                          <tr key={row.month} className="border-t border-slate-800">
                            <td className="p-2">{row.month}</td>
                            <td className="p-2">{formatMinor(row.gross)}</td>
                            <td className="p-2">{row.leaveDataComplete ? row.paidLeaveDays.toFixed(2) : 'Not available'}</td>
                            <td className="p-2">{row.leaveDataComplete ? row.unpaidLeaveDays.toFixed(2) : 'Not available'}</td>
                            <td className="p-2">{row.leaveDataComplete ? row.unpaidAbsenceDays.toFixed(2) : 'Not available'}</td>
                            <td className="p-2">{formatMinor(row.advanceTaken)}</td>
                            <td className="p-2">{formatMinor(row.advanceDeducted)}</td>
                            <td className="p-2">{formatMinor(row.net)}</td>
                            <td className="p-2">{row.closingBalance == null ? 'Not available' : formatMinor(row.closingBalance)}</td>
                          </tr>
                        ))}
                      </tbody>
                    </table>
                  </div>
                )}
                <button type="button" onClick={downloadSelfReport} className="mt-4 min-h-11 w-full rounded-lg bg-cyan-500 px-4 py-2.5 text-sm font-semibold text-slate-950 sm:w-auto">
                  Download selected report PDF
                </button>
              </>
            ) : (
              <p className="mt-4 text-sm text-slate-400">Selected period mein locked payslip available nahi hai.</p>
            )}
          </section>
        )}
        {loading ? (
          <p role="status" className="mt-6 text-sm text-slate-400">Loading your payroll records...</p>
        ) : error ? null : slips.length === 0 ? (
          <section className="mt-6 min-w-0 rounded-xl border border-slate-800 bg-slate-900 p-4 sm:p-5">
            <p className="text-sm text-slate-300">No payroll records have been generated for you yet. Ask the Company Admin to add your salary structure, create a matching payroll period, and calculate payroll.</p>
          </section>
        ) : (
          <div className="mt-6 space-y-3">
            {slips.map((slip) => (
              <article key={slip.id} className="flex min-w-0 flex-wrap items-center justify-between gap-4 rounded-xl border border-slate-800 bg-slate-900 p-4 sm:p-5">
                <div className="min-w-0">
                  <h2 className="font-semibold">{slip.period.period_start} to {slip.period.period_end}</h2>
                  <p className="mt-1 text-sm text-slate-400">
                    Net pay: {formatMinor(slip.net_amount_minor)} · {slip.period.is_archived ? 'Archived' : 'Locked'}
                  </p>
                  <dl className="mt-3 grid gap-2 text-sm sm:grid-cols-2">
                    <div className="rounded-lg bg-slate-950/70 p-3">
                      <dt className="text-xs text-slate-400">Advance deducted this month</dt>
                      <dd className="mt-1 font-medium">
                        {slip.calculation_snapshot?.salary_advance_deduction_minor != null
                          ? formatMinor(slip.calculation_snapshot.salary_advance_deduction_minor)
                          : 'Not available for this historical payslip'}
                      </dd>
                    </div>
                    <div className="rounded-lg bg-slate-950/70 p-3">
                      <dt className="text-xs text-slate-400">Remaining advance balance</dt>
                      <dd className="mt-1 font-medium">
                        {slip.calculation_snapshot?.advance_remaining_balance_minor != null
                          ? formatMinor(slip.calculation_snapshot.advance_remaining_balance_minor)
                          : 'Not available for this historical payslip'}
                      </dd>
                    </div>
                  </dl>
                </div>
                {slip.period.status === 'LOCKED' ? (
                  <button type="button" onClick={() => downloadPayslip(slip)} className="min-h-11 w-full rounded-lg bg-cyan-500 px-4 py-2.5 text-sm font-semibold text-slate-950 sm:w-auto">
                    Download PDF
                  </button>
                ) : (
                  <span className="text-sm text-amber-300">Available after payroll is locked</span>
                )}
              </article>
            ))}
          </div>
        )}
      </div>
    </main>
  )
}
