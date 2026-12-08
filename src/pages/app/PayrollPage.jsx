import { useCallback, useEffect, useState } from 'react'
import { supabase } from '../../lib/supabase'
import { formatMinor, formatMinorForPdf } from '../../lib/formatCurrency'
import { useAuth } from '../../context/useAuth'

function getLocalDateInputValue() {
  const date = new Date()
  date.setMinutes(date.getMinutes() - date.getTimezoneOffset())
  return date.toISOString().slice(0, 10)
}

const defaultAdvancePaidOn = getLocalDateInputValue()

function getPeriodStatusLabel(period) {
  if (period.is_archived) return 'Archived'
  if (period.status === 'UNLOCKED') return 'Unlocked'
  if (period.status === 'LOCKED') return 'Locked'
  return 'Draft'
}

function getPeriodStatusClasses(period) {
  if (period.is_archived) return 'border-slate-600 bg-slate-800 text-slate-300'
  if (period.status === 'LOCKED') return 'border-emerald-700 bg-emerald-950 text-emerald-300'
  if (period.status === 'UNLOCKED') return 'border-amber-700 bg-amber-950 text-amber-300'
  return 'border-cyan-800 bg-cyan-950 text-cyan-300'
}

export default function PayrollPage() {
  const { activeMembership } = useAuth()
  const companyId = activeMembership?.company_id
  const [periods, setPeriods] = useState([])
  const [employees, setEmployees] = useState([])
  const [salaryStructures, setSalaryStructures] = useState([])
  const [salaryAdvances, setSalaryAdvances] = useState([])
  const [selectedPeriod, setSelectedPeriod] = useState('')
  const [records, setRecords] = useState([])
  const [attendanceRows, setAttendanceRows] = useState([])
  const [attendanceRowsPeriodId, setAttendanceRowsPeriodId] = useState('')
  const [attendanceReportError, setAttendanceReportError] = useState('')
  const [editingSalary, setEditingSalary] = useState(null)
  const [editingRecord, setEditingRecord] = useState(null)
  const [advanceRequestId, setAdvanceRequestId] = useState(() => crypto.randomUUID())
  const [isSavingAdvance, setIsSavingAdvance] = useState(false)
  const [periodFilter, setPeriodFilter] = useState('ACTIVE')
  const [periodAction, setPeriodAction] = useState(null)
  const [auditPeriod, setAuditPeriod] = useState(null)
  const [isSavingPeriodAction, setIsSavingPeriodAction] = useState(false)
  const [error, setError] = useState('')
  const [success, setSuccess] = useState('')
  const selectedPeriodData = periods.find((period) => period.id === selectedPeriod)
  const selectedPeriodStatus = selectedPeriodData?.status
  const visibleAttendanceRows = attendanceRowsPeriodId === selectedPeriod ? attendanceRows : []
  const visibleAttendanceReportError = attendanceRowsPeriodId === selectedPeriod ? attendanceReportError : ''
  const visiblePeriods = periods.filter((period) => (
    periodFilter === 'ARCHIVED' ? period.is_archived : !period.is_archived
  ))
  const canEditSelectedPeriod = Boolean(
    selectedPeriodData
    && !selectedPeriodData.is_archived
    && ['DRAFT', 'UNLOCKED'].includes(selectedPeriodData.status),
  )
  const canViewSelectedPayslips = selectedPeriodStatus === 'LOCKED'
  const activeEmployees = employees.filter((employee) => employee.employment_status === 'ACTIVE')

  const loadData = useCallback(async () => {
    if (!companyId) {
      setPeriods([])
      setEmployees([])
      setSalaryStructures([])
      setSalaryAdvances([])
      return
    }
    setError('')
    const [periodResult, employeeResult, salaryResult, advanceResult] = await Promise.all([
      supabase.from('payroll_periods').select('id,period_start,period_end,status,locked_at,locked_by,unlocked_by,unlocked_at,unlock_reason,is_archived,archived_by,archived_at,archive_reason').eq('company_id', companyId).order('period_start', { ascending: false }),
      supabase.from('employees').select('id,employee_code,full_name,email,employment_status').eq('company_id', companyId).order('full_name'),
      supabase.from('salary_structures').select('id,employee_id,base_amount_minor,effective_from,effective_to,is_locked').eq('company_id', companyId).order('effective_from', { ascending: false }),
      supabase.from('salary_advances').select('id,employee_id,amount_minor,paid_on,payment_reference,reason,created_at,salary_advance_applications(amount_minor)').eq('company_id', companyId).order('paid_on', { ascending: false }).limit(50),
    ])
    setPeriods(periodResult.data ?? [])
    setEmployees(employeeResult.data ?? [])
    setSalaryStructures(salaryResult.data ?? [])
    setSalaryAdvances(advanceResult.data ?? [])
    const readErrors = [periodResult.error, employeeResult.error, salaryResult.error, advanceResult.error].filter(Boolean)
    if (readErrors.length) setError(readErrors.map((readError) => readError.message).join(' '))
  }, [companyId])

  async function loadRecords(periodId) {
    if (!periodId) {
      setRecords([])
      return
    }
    const { data, error: loadError } = await supabase
      .from('payroll_records')
      .select('id,employee_id,gross_amount_minor,deductions_minor,net_amount_minor,overtime_amount_minor,calculation_snapshot')
      .eq('company_id', companyId)
      .eq('payroll_period_id', periodId)
      .order('created_at')
    if (loadError) setError(loadError.message)
    else setRecords(data ?? [])
  }

  useEffect(() => {
    if (companyId) void Promise.resolve().then(loadData)
  }, [companyId, loadData])

  useEffect(() => {
    if (!selectedPeriod || !companyId) return
    supabase
      .from('payroll_records')
      .select('id,employee_id,gross_amount_minor,deductions_minor,net_amount_minor,overtime_amount_minor,calculation_snapshot')
      .eq('company_id', companyId)
      .eq('payroll_period_id', selectedPeriod)
      .order('created_at')
      .then(({ data, error: loadError }) => {
        if (loadError) setError(loadError.message)
        else setRecords(data ?? [])
      })
  }, [selectedPeriod, companyId])

  useEffect(() => {
    let active = true
    const period = periods.find((item) => item.id === selectedPeriod)
    if (!selectedPeriod || !companyId || !period) {
      return () => { active = false }
    }

    supabase
      .from('attendance_records')
      .select('employee_id,attendance_date,status,late_minutes,working_minutes,overtime_minutes,source,reason')
      .eq('company_id', companyId)
      .gte('attendance_date', period.period_start)
      .lte('attendance_date', period.period_end)
      .order('attendance_date')
      .then(({ data, error: reportError }) => {
        if (!active) return
        if (reportError) {
          setAttendanceReportError(reportError.message)
          setAttendanceRows([])
        } else {
          setAttendanceReportError('')
          setAttendanceRows(data ?? [])
        }
        setAttendanceRowsPeriodId(selectedPeriod)
      })
    return () => { active = false }
  }, [selectedPeriod, companyId, periods])

  async function createPeriod(event) {
    event.preventDefault()
    setError('')
    setSuccess('')
    const form = new FormData(event.currentTarget)
    const { data, error: rpcError } = await supabase.rpc('create_payroll_period', {
      p_company_id: companyId,
      p_period_start: form.get('periodStart'),
      p_period_end: form.get('periodEnd'),
    })
    if (rpcError) setError(rpcError.message)
    else {
      setSuccess('Payroll period created.')
      setSelectedPeriod(data)
      setRecords([])
      setEditingRecord(null)
      event.currentTarget.reset()
      await loadData()
    }
  }

  async function calculate(periodId = selectedPeriod) {
    if (!periodId) return
    setError('')
    setSuccess('')
    const { data, error: rpcError } = await supabase.rpc('calculate_payroll', {
      p_company_id: companyId,
      p_payroll_period_id: periodId,
    })
    if (rpcError) setError(rpcError.message)
    else {
      setSuccess(data > 0
        ? `Calculated ${data} payroll records.`
        : 'No records created. Add an active employee salary structure whose effective dates overlap this payroll period, then calculate again.')
      setSelectedPeriod(periodId)
      setEditingRecord(null)
      await loadData()
      await loadRecords(periodId)
    }
  }

  async function lockPeriod(periodId) {
    if (!periodId) return
    setError('')
    setSuccess('')
    const { error: rpcError } = await supabase.rpc('lock_payroll_period', {
      p_company_id: companyId,
      p_payroll_period_id: periodId,
    })
    if (rpcError) setError(rpcError.message)
    else {
      setSuccess('Payroll period locked.')
      if (selectedPeriod === periodId) setEditingRecord(null)
      await loadData()
    }
  }

  function requestPeriodAction(action, period) {
    setError('')
    setPeriodAction({ action, period })
  }

  async function submitPeriodAction(event) {
    event.preventDefault()
    if (!periodAction) return
    const form = new FormData(event.currentTarget)
    const reason = form.get('reason')?.toString().trim() ?? ''
    if (reason.length < 5 || reason.length > 500) {
      setError('Reason must be between 5 and 500 characters.')
      return
    }

    setError('')
    setSuccess('')
    const { action, period } = periodAction
    setIsSavingPeriodAction(true)
    try {
      const result = action === 'UNLOCK'
        ? await supabase.rpc('unlock_payroll_period', {
          p_company_id: companyId,
          p_payroll_period_id: period.id,
          p_reason: reason,
        })
        : await supabase.rpc('set_payroll_period_archived', {
          p_company_id: companyId,
          p_payroll_period_id: period.id,
          p_archived: action === 'ARCHIVE',
          p_reason: reason,
        })
      if (result.error) {
        setError(result.error.message)
        return
      }

      setSuccess(action === 'UNLOCK'
        ? 'Payroll period unlocked. Payslips are hidden until it is locked again.'
        : action === 'ARCHIVE'
          ? 'Payroll period archived; historical records and advance allocations are preserved.'
          : 'Payroll period restored to the active list.')
      setPeriodAction(null)
      await loadData()
      if (selectedPeriod === period.id) await loadRecords(period.id)
    } catch (actionError) {
      setError(actionError instanceof Error ? actionError.message : 'Unable to update payroll period.')
    } finally {
      setIsSavingPeriodAction(false)
    }
  }

  async function addSalary(event) {
    event.preventDefault()
    const formElement = event.currentTarget
    setError('')
    setSuccess('')
    const form = new FormData(event.currentTarget)
    const amount = Number(form.get('baseAmount') || 0)
    const { error: saveError } = await supabase.rpc('save_salary_structure', {
      p_company_id: companyId,
      p_structure_id: editingSalary?.id ?? null,
      p_employee_id: form.get('employeeId') || editingSalary?.employee_id,
      p_base_amount_minor: Math.round(amount * 100),
      p_effective_from: form.get('effectiveFrom'),
      p_effective_to: form.get('effectiveTo') || null,
    })
    if (saveError) setError(saveError.message)
    else {
      setSuccess(editingSalary ? 'Salary structure updated.' : 'Salary structure saved.')
      setEditingSalary(null)
      formElement.reset()
      await loadData()
    }
  }

  async function addSalaryAdvance(event) {
    event.preventDefault()
    const formElement = event.currentTarget
    const form = new FormData(formElement)
    const amount = Number(form.get('amount') || 0)
    const amountMinor = Math.round(amount * 100)
    if (!Number.isFinite(amount) || amountMinor <= 0) {
      setError('Enter an advance amount greater than zero.')
      return
    }
    setError('')
    setSuccess('')
    setIsSavingAdvance(true)
    try {
      const { error: saveError } = await supabase.rpc('record_salary_advance', {
        p_company_id: companyId,
        p_employee_id: form.get('employeeId'),
        p_amount_minor: amountMinor,
        p_paid_on: form.get('paidOn'),
        p_payment_reference: form.get('paymentReference')?.toString().trim() || null,
        p_reason: form.get('reason')?.toString().trim(),
        p_idempotency_key: advanceRequestId,
      })
      if (saveError) setError(saveError.message)
      else {
        setSuccess('Salary advance recorded. It will be recovered from eligible payroll net pay, with any balance carried forward.')
        formElement.reset()
        setAdvanceRequestId(crypto.randomUUID())
        await loadData()
      }
    } finally {
      setIsSavingAdvance(false)
    }
  }

  async function deleteSalary(structure) {
    const name = employeeName(structure.employee_id)
    if (!window.confirm(`Permanently delete the salary structure for ${name}? Linked payroll history will be protected.`)) return
    setError('')
    setSuccess('')
    const { error: deleteError } = await supabase.rpc('delete_salary_structure_if_unused', {
      p_company_id: companyId,
      p_structure_id: structure.id,
    })
    if (deleteError) setError(deleteError.message)
    else {
      setSuccess('Salary structure permanently deleted.')
      if (editingSalary?.id === structure.id) setEditingSalary(null)
      await loadData()
    }
  }

  async function correctPayrollRecord(event) {
    event.preventDefault()
    if (!editingRecord || !canEditSelectedPeriod) return
    const form = new FormData(event.currentTarget)
    setError('')
    setSuccess('')
    const { error: correctionError } = await supabase.rpc('correct_payroll_record', {
      p_company_id: companyId,
      p_payroll_record_id: editingRecord.id,
      p_gross_amount_minor: Math.round(Number(form.get('grossAmount')) * 100),
      p_deductions_minor: Math.round(Number(form.get('deductions')) * 100),
      p_overtime_amount_minor: Math.round(Number(form.get('overtime')) * 100),
      p_reason: form.get('reason')?.toString().trim(),
    })
    if (correctionError) setError(correctionError.message)
    else {
      setSuccess('Payroll correction saved and audit logged.')
      setEditingRecord(null)
      await loadRecords(selectedPeriod)
    }
  }

  async function deleteDraftPeriod(period) {
    if (!window.confirm(`Permanently delete this Draft payroll period (${period.period_start} to ${period.period_end}) and release its linked salary advance deductions? This cannot be undone.`)) return
    setError('')
    setSuccess('')
    const { error: deleteError } = await supabase.rpc('delete_payroll_period_if_empty', {
      p_company_id: companyId,
      p_payroll_period_id: period.id,
    })
    if (deleteError) setError(deleteError.message)
    else {
      setSuccess('Draft payroll period deleted. Linked salary advance deductions were released.')
      if (selectedPeriod === period.id) {
        setSelectedPeriod('')
        setRecords([])
        setEditingRecord(null)
      }
      await loadData()
    }
  }

  function employeeName(employeeId) {
    return employees.find((employee) => employee.id === employeeId)?.full_name ?? 'Employee'
  }

  function downloadAttendanceCsv() {
    const fields = ['Employee', 'Employee ID', 'Date', 'Status', 'Late minutes', 'Worked minutes', 'Overtime minutes', 'Source', 'Reason']
    const quoteCsv = (value) => `"${String(value ?? '').replaceAll('"', '""')}"`
    const lines = [
      fields.map(quoteCsv).join(','),
      ...visibleAttendanceRows.map((row) => [
        employeeName(row.employee_id),
        row.employee_id,
        row.attendance_date,
        row.status,
        row.late_minutes,
        row.working_minutes,
        row.overtime_minutes,
        row.source,
        row.reason,
      ].map(quoteCsv).join(',')),
    ]
    const url = URL.createObjectURL(new Blob([lines.join('\r\n')], { type: 'text/csv;charset=utf-8' }))
    const link = document.createElement('a')
    link.href = url
    link.download = `attendance-${selectedPeriod}.csv`
    link.click()
    URL.revokeObjectURL(url)
  }

  const attendanceTotals = visibleAttendanceRows.reduce((totals, row) => {
    const status = String(row.status || '').toUpperCase()
    if (['PRESENT', 'EARLY_DEPARTURE'].includes(status)) totals.present += 1
    if (status === 'LATE') totals.late += 1
    if (status === 'HALF_DAY') totals.halfDay += 1
    if (['ON_LEAVE', 'LEAVE'].includes(status)) totals.leave += 1
    if (row.source === 'admin_manual' || status === 'REGULARIZED') totals.regularized += 1
    totals.overtimeMinutes += Number(row.overtime_minutes || 0)
    return totals
  }, { present: 0, late: 0, halfDay: 0, leave: 0, regularized: 0, overtimeMinutes: 0 })

  const appliedMinorByAdvance = salaryAdvances.reduce((totals, advance) => {
    totals[advance.id] = (advance.salary_advance_applications ?? [])
      .reduce((sum, application) => sum + application.amount_minor, 0)
    return totals
  }, {})

  async function downloadPayslip(record) {
    if (!canViewSelectedPayslips) return
    const [{ jsPDF }, { default: autoTable }] = await Promise.all([
      import('jspdf'),
      import('jspdf-autotable'),
    ])
    const period = periods.find((item) => item.id === selectedPeriod)
    const doc = new jsPDF()
    doc.setFontSize(18)
    doc.text('Attendance Pro Enterprise - Payslip', 14, 18)
    doc.setFontSize(10)
    doc.text(`Employee: ${employeeName(record.employee_id)}`, 14, 28)
    doc.text(`Period: ${period?.period_start ?? ''} to ${period?.period_end ?? ''}`, 14, 34)
    const snapshot = record.calculation_snapshot ?? {}
    autoTable(doc, {
      startY: 42,
      head: [['Item', 'Amount']],
      body: [
        ...(snapshot.present_days !== undefined && snapshot.calendar_working_days !== undefined
          ? [['Present days', `${snapshot.present_days} / ${snapshot.calendar_working_days}`]]
          : []),
        ['Gross pay', formatMinorForPdf(record.gross_amount_minor)],
        ['Deductions', formatMinorForPdf(record.deductions_minor)],
        ...(snapshot.salary_advance_deduction_minor !== undefined
          ? [['Salary advance recovered', formatMinorForPdf(snapshot.salary_advance_deduction_minor)]]
          : []),
        ['Overtime', formatMinorForPdf(record.overtime_amount_minor)],
        ['Net pay', formatMinorForPdf(record.net_amount_minor)],
      ],
    })
    doc.save(`payslip-${record.employee_id}-${selectedPeriod}.pdf`)
  }

  return (
    <main className="min-h-[100dvh] bg-slate-950 px-4 pt-[max(2rem,env(safe-area-inset-top))] pb-[max(2rem,env(safe-area-inset-bottom))] text-slate-100">
      <div className="mx-auto max-w-6xl">
        <p className="text-sm font-semibold uppercase tracking-widest text-cyan-400">Payroll</p>
        <h1 className="mt-2 text-3xl font-bold">Payroll management</h1>

        {error && <div role="alert" className="mt-5 rounded-lg border border-red-800 bg-red-950/40 p-3 text-sm text-red-200">{error}</div>}
        {success && <div role="status" className="mt-5 rounded-lg border border-emerald-800 bg-emerald-950/40 p-3 text-sm text-emerald-200">{success}</div>}

        <div className="mt-6 grid gap-6 lg:grid-cols-[0.75fr_1.25fr]">
          <section className="rounded-xl border border-slate-800 bg-slate-900 p-5">
            <h2 className="text-xl font-semibold">Create payroll period</h2>
            <form onSubmit={createPeriod} className="mt-4 space-y-3">
              <input name="periodStart" type="date" required className="w-full rounded-lg border border-slate-700 bg-slate-950 px-3 py-2.5" />
              <input name="periodEnd" type="date" required className="w-full rounded-lg border border-slate-700 bg-slate-950 px-3 py-2.5" />
              <button type="submit" className="w-full rounded-lg bg-cyan-500 px-4 py-2.5 font-semibold text-slate-950">Create period</button>
            </form>

            <h2 className="mt-7 text-xl font-semibold">Configure salary</h2>
            <form key={editingSalary?.id ?? 'new-salary'} onSubmit={addSalary} className="mt-4 space-y-3">
              <select name="employeeId" required disabled={Boolean(editingSalary)} defaultValue={editingSalary?.employee_id ?? ''} className="w-full rounded-lg border border-slate-700 bg-slate-950 px-3 py-2.5 disabled:opacity-70">
                <option value="">Employee</option>
                {employees.filter((employee) => employee.employment_status === 'ACTIVE' || employee.id === editingSalary?.employee_id).map((employee) => <option key={employee.id} value={employee.id}>{employee.full_name}</option>)}
              </select>
              <input name="baseAmount" type="number" min="0" step="0.01" required defaultValue={editingSalary ? (editingSalary.base_amount_minor / 100).toFixed(2) : ''} placeholder="Monthly base amount" className="w-full rounded-lg border border-slate-700 bg-slate-950 px-3 py-2.5" />
              <input name="effectiveFrom" type="date" required defaultValue={editingSalary?.effective_from ?? ''} className="w-full rounded-lg border border-slate-700 bg-slate-950 px-3 py-2.5" />
              <input name="effectiveTo" type="date" defaultValue={editingSalary?.effective_to ?? ''} className="w-full rounded-lg border border-slate-700 bg-slate-950 px-3 py-2.5" />
              <button type="submit" className="w-full rounded-lg border border-cyan-700 px-4 py-2.5 font-semibold text-cyan-300">{editingSalary ? 'Save salary changes' : 'Save salary'}</button>
              {editingSalary && <button type="button" onClick={() => setEditingSalary(null)} className="w-full rounded-lg border border-slate-700 px-4 py-2 text-sm">Cancel edit</button>}
            </form>

            <h2 className="mt-7 text-xl font-semibold">Record salary advance</h2>
            <p className="mt-2 text-xs text-slate-400">Record money already paid to an employee. The next eligible payroll calculation deducts it from net pay; any unpaid balance carries forward.</p>
            <form key={companyId} onSubmit={addSalaryAdvance} className="mt-4 space-y-3">
              <select name="employeeId" required defaultValue="" className="w-full rounded-lg border border-slate-700 bg-slate-950 px-3 py-2.5">
                <option value="">Employee</option>
                {activeEmployees.map((employee) => <option key={employee.id} value={employee.id}>{employee.full_name}</option>)}
              </select>
              <input name="amount" type="number" min="0.01" max="21474836.47" step="0.01" required placeholder="Amount paid (INR)" className="w-full rounded-lg border border-slate-700 bg-slate-950 px-3 py-2.5" />
              <input name="paidOn" type="date" required defaultValue={defaultAdvancePaidOn} className="w-full rounded-lg border border-slate-700 bg-slate-950 px-3 py-2.5" />
              <input name="paymentReference" type="text" maxLength="120" placeholder="Payment reference (optional)" className="w-full rounded-lg border border-slate-700 bg-slate-950 px-3 py-2.5" />
              <textarea name="reason" required minLength="5" maxLength="500" rows="2" placeholder="Reason / payment note (5-500 characters)" className="w-full rounded-lg border border-slate-700 bg-slate-950 px-3 py-2.5" />
              <button type="submit" disabled={isSavingAdvance || activeEmployees.length === 0} className="w-full rounded-lg border border-cyan-700 px-4 py-2.5 font-semibold text-cyan-300 disabled:opacity-50">
                {isSavingAdvance ? 'Recording advance...' : 'Record advance'}
              </button>
            </form>
            {salaryAdvances.length > 0 && (
              <div className="mt-5 space-y-2 border-t border-slate-800 pt-4">
                <h3 className="text-sm font-semibold">Recent salary advances</h3>
                {salaryAdvances.map((advance) => {
                  const appliedMinor = appliedMinorByAdvance[advance.id] ?? 0
                  const outstandingMinor = Math.max(advance.amount_minor - appliedMinor, 0)
                  return (
                    <article key={advance.id} className="rounded-lg border border-slate-800 p-3 text-sm">
                      <p className="font-medium">{employeeName(advance.employee_id)} · {formatMinor(advance.amount_minor)}</p>
                      <p className="mt-1 text-xs text-slate-400">Paid {advance.paid_on} · Applied {formatMinor(appliedMinor)} · Remaining {formatMinor(outstandingMinor)}</p>
                      {advance.payment_reference && <p className="mt-1 text-xs text-slate-500">Reference: {advance.payment_reference}</p>}
                      <p className="mt-1 text-xs text-slate-500">{advance.reason}</p>
                    </article>
                  )
                })}
              </div>
            )}

            {salaryStructures.length > 0 && (
              <div className="mt-5 space-y-2 border-t border-slate-800 pt-4">
                <h3 className="text-sm font-semibold">Salary structures</h3>
                {salaryStructures.map((structure) => (
                  <article key={structure.id} className="rounded-lg border border-slate-800 p-3 text-sm">
                    <p className="font-medium">{employeeName(structure.employee_id)} · {formatMinor(structure.base_amount_minor)}</p>
                    <p className="mt-1 text-xs text-slate-400">{structure.effective_from} to {structure.effective_to || 'ongoing'}</p>
                    <div className="mt-2 flex gap-2">
                      <button type="button" disabled={structure.is_locked} onClick={() => setEditingSalary(structure)} className="rounded-md border border-slate-700 px-2 py-1 text-xs disabled:opacity-50">Edit</button>
                      <button type="button" disabled={structure.is_locked} onClick={() => deleteSalary(structure)} className="rounded-md border border-red-800 px-2 py-1 text-xs text-red-300 disabled:opacity-50">Delete</button>
                    </div>
                  </article>
                ))}
              </div>
            )}
          </section>

          <section className="rounded-xl border border-slate-800 bg-slate-900 p-5">
            <div className="flex flex-wrap items-center justify-between gap-3">
              <h2 className="text-xl font-semibold">Payroll records</h2>
              <div className="inline-flex rounded-lg border border-slate-700 p-1" role="group" aria-label="Payroll period filter">
                <button
                  type="button"
                  aria-pressed={periodFilter === 'ACTIVE'}
                  onClick={() => setPeriodFilter('ACTIVE')}
                  className={`min-h-10 rounded-md px-3 text-sm ${periodFilter === 'ACTIVE' ? 'bg-cyan-500 font-semibold text-slate-950' : 'text-slate-300'}`}
                >
                  Active
                </button>
                <button
                  type="button"
                  aria-pressed={periodFilter === 'ARCHIVED'}
                  onClick={() => setPeriodFilter('ARCHIVED')}
                  className={`min-h-10 rounded-md px-3 text-sm ${periodFilter === 'ARCHIVED' ? 'bg-cyan-500 font-semibold text-slate-950' : 'text-slate-300'}`}
                >
                  Archived
                </button>
              </div>
            </div>
            <div className="mt-4 space-y-3">
              {visiblePeriods.length === 0 ? (
                <p className="rounded-lg border border-slate-800 p-4 text-sm text-slate-400">
                  No {periodFilter === 'ARCHIVED' ? 'archived' : 'active'} payroll periods.
                </p>
              ) : visiblePeriods.map((period) => (
                <article key={period.id} className={`rounded-lg border p-4 ${selectedPeriod === period.id ? 'border-cyan-700 bg-slate-950' : 'border-slate-800 bg-slate-950/50'}`}>
                  <div className="flex flex-wrap items-start justify-between gap-3">
                    <div>
                      <p className="font-semibold">{period.period_start} to {period.period_end}</p>
                      <span className={`mt-2 inline-flex rounded-full border px-2.5 py-1 text-xs font-medium ${getPeriodStatusClasses(period)}`}>
                        {getPeriodStatusLabel(period)}
                      </span>
                      {period.is_archived && period.archive_reason && (
                        <p className="mt-2 text-xs text-slate-400">Archive note: {period.archive_reason}</p>
                      )}
                    </div>
                    <button
                      type="button"
                      onClick={() => {
                        setSelectedPeriod(period.id)
                        setRecords([])
                        setEditingRecord(null)
                      }}
                      className="min-h-10 rounded-lg border border-slate-700 px-3 py-2 text-sm"
                    >
                      {selectedPeriod === period.id
                        ? 'Viewing'
                        : period.status === 'LOCKED' ? 'View slips' : 'View records'}
                    </button>
                  </div>
                  <div className="mt-3 flex flex-wrap gap-2">
                    {!period.is_archived && period.status === 'DRAFT' && (
                      <>
                        <button type="button" onClick={() => calculate(period.id)} className="min-h-10 rounded-lg border border-cyan-800 px-3 py-2 text-sm text-cyan-300">Edit / Recalculate</button>
                        <button type="button" onClick={() => lockPeriod(period.id)} className="min-h-10 rounded-lg border border-emerald-800 px-3 py-2 text-sm text-emerald-300">Lock</button>
                        <button type="button" onClick={() => deleteDraftPeriod(period)} className="min-h-10 rounded-lg border border-red-800 px-3 py-2 text-sm text-red-300">Delete Draft</button>
                      </>
                    )}
                    {!period.is_archived && period.status === 'UNLOCKED' && (
                      <>
                        <button type="button" onClick={() => calculate(period.id)} className="min-h-10 rounded-lg border border-cyan-800 px-3 py-2 text-sm text-cyan-300">Edit / Recalculate</button>
                        <button type="button" onClick={() => lockPeriod(period.id)} className="min-h-10 rounded-lg border border-emerald-800 px-3 py-2 text-sm text-emerald-300">Re-Lock</button>
                        <button type="button" onClick={() => setAuditPeriod(period)} className="min-h-10 rounded-lg border border-slate-700 px-3 py-2 text-sm">View Audit Note</button>
                      </>
                    )}
                    {!period.is_archived && period.status === 'LOCKED' && (
                      <>
                        <button type="button" onClick={() => requestPeriodAction('UNLOCK', period)} className="min-h-10 rounded-lg border border-amber-800 px-3 py-2 text-sm text-amber-300">Unlock (Audited)</button>
                        <button type="button" onClick={() => requestPeriodAction('ARCHIVE', period)} className="min-h-10 rounded-lg border border-slate-700 px-3 py-2 text-sm">Archive</button>
                      </>
                    )}
                    {period.is_archived && (
                      <button type="button" onClick={() => requestPeriodAction('UNARCHIVE', period)} className="min-h-10 rounded-lg border border-cyan-800 px-3 py-2 text-sm text-cyan-300">Unarchive</button>
                    )}
                  </div>
                </article>
              ))}
            </div>
            {selectedPeriod && (
              <p className="mt-4 text-sm text-slate-400">
                Selected period: {selectedPeriodData?.period_start} to {selectedPeriodData?.period_end}
              </p>
            )}
            {selectedPeriod && <p className="mt-2 text-xs text-slate-500">Unlock needs an audit reason and is blocked when payroll has payments or issued payslips. Employee payslips are visible only while the period is Locked.</p>}
            {selectedPeriod && (
              <section className="mt-6 rounded-lg border border-slate-700 p-4" aria-labelledby="attendance-report-title">
                <div className="flex flex-wrap items-center justify-between gap-3">
                  <div>
                    <h3 id="attendance-report-title" className="font-semibold">Monthly attendance summary</h3>
                    <p className="mt-1 text-xs text-slate-400">{visibleAttendanceRows.length} attendance / regularization entries for this payroll period.</p>
                  </div>
                  <div className="flex gap-2">
                    <button type="button" disabled={!visibleAttendanceRows.length} onClick={downloadAttendanceCsv} className="min-h-10 rounded-lg border border-slate-700 px-3 py-2 text-sm disabled:opacity-50">Export CSV</button>
                    <button type="button" disabled={!visibleAttendanceRows.length} onClick={() => window.print()} className="min-h-10 rounded-lg border border-slate-700 px-3 py-2 text-sm disabled:opacity-50">Print report</button>
                  </div>
                </div>
                {visibleAttendanceReportError && <p role="alert" className="mt-3 text-sm text-red-300">{visibleAttendanceReportError}</p>}
                <div className="mt-4 grid grid-cols-2 gap-2 sm:grid-cols-3 lg:grid-cols-6">
                  {[
                    ['Present', attendanceTotals.present],
                    ['Late', attendanceTotals.late],
                    ['Half-day', attendanceTotals.halfDay],
                    ['Overtime', `${attendanceTotals.overtimeMinutes} min`],
                    ['Leave', attendanceTotals.leave],
                    ['Admin regularized', attendanceTotals.regularized],
                  ].map(([label, value]) => (
                    <div key={label} className="rounded-lg bg-slate-950 p-3">
                      <p className="text-xs text-slate-400">{label}</p>
                      <p className="mt-1 font-semibold">{value}</p>
                    </div>
                  ))}
                </div>
                {visibleAttendanceRows.length > 0 && (
                  <div className="mt-4 max-h-80 overflow-auto">
                    <table className="w-full text-left text-xs">
                      <thead className="sticky top-0 bg-slate-900 text-slate-400">
                        <tr>
                          <th className="p-2">Date</th>
                          <th className="p-2">Employee</th>
                          <th className="p-2">Status / source</th>
                          <th className="p-2">Late</th>
                          <th className="p-2">Worked</th>
                          <th className="p-2">Overtime</th>
                        </tr>
                      </thead>
                      <tbody>
                        {visibleAttendanceRows.map((row) => (
                          <tr key={`${row.employee_id}-${row.attendance_date}`} className="border-t border-slate-800">
                            <td className="p-2">{row.attendance_date}</td>
                            <td className="p-2">{employeeName(row.employee_id)}</td>
                            <td className="p-2">{row.status}{row.source === 'admin_manual' ? ' · Admin regularized' : ''}</td>
                            <td className="p-2">{row.late_minutes}m</td>
                            <td className="p-2">{row.working_minutes ?? '—'}m</td>
                            <td className="p-2">{row.overtime_minutes}m</td>
                          </tr>
                        ))}
                      </tbody>
                    </table>
                  </div>
                )}
              </section>
            )}
            {records.length === 0 ? (
              <p className="mt-5 text-sm text-slate-400">
                {selectedPeriod
                  ? 'No records for this period. Set up salary structures for active employees with dates overlapping the period, then select Calculate.'
                  : 'Select a payroll period to view its records.'}
              </p>
            ) : (
              <div className="mt-5 overflow-x-auto">
                <table className="w-full text-left text-sm">
                  <thead className="text-slate-400">
                    <tr><th className="p-2">Employee</th><th className="p-2">Gross</th><th className="p-2">Deductions</th><th className="p-2">Advance recovery</th><th className="p-2">Net</th><th className="p-2">Payslip</th><th className="p-2">Actions</th></tr>
                  </thead>
                  <tbody>
                    {records.map((record) => (
                      <tr key={record.id} className="border-t border-slate-800">
                        <td className="p-2">{employeeName(record.employee_id)}</td>
                        <td className="p-2">{formatMinor(record.gross_amount_minor)}</td>
                        <td className="p-2">{formatMinor(record.deductions_minor)}</td>
                        <td className="p-2">{formatMinor(record.calculation_snapshot?.salary_advance_deduction_minor ?? 0)}</td>
                        <td className="p-2 font-semibold">{formatMinor(record.net_amount_minor)}</td>
                        <td className="p-2">
                          {canViewSelectedPayslips ? (
                            <button type="button" onClick={() => downloadPayslip(record)} className="min-h-9 rounded-md border border-slate-700 px-3 py-1 text-xs">View / Export PDF</button>
                          ) : (
                            <span className="text-xs text-slate-500">Available after locking</span>
                          )}
                        </td>
                        <td className="p-2">
                          <button
                            type="button"
                            disabled={!canEditSelectedPeriod}
                            onClick={() => setEditingRecord(record)}
                            className="rounded-md border border-slate-700 px-2 py-1 text-xs disabled:opacity-50"
                          >
                            Correct
                          </button>
                        </td>
                      </tr>
                    ))}
                  </tbody>
                </table>
              </div>
            )}
            {editingRecord && canEditSelectedPeriod && (
              <form onSubmit={correctPayrollRecord} className="mt-5 rounded-xl border border-amber-700 p-4">
                <h3 className="font-semibold">Correct payroll record — {employeeName(editingRecord.employee_id)}</h3>
                <p className="mt-1 text-xs text-slate-400">Financial corrections are audit logged. Salary advance recovery is preserved and reduced only if corrected net pay requires it.</p>
                {editingRecord.calculation_snapshot?.salary_advance_deduction_minor > 0 && (
                  <p className="mt-1 text-xs text-amber-300">Current advance recovery: {formatMinor(editingRecord.calculation_snapshot.salary_advance_deduction_minor)}</p>
                )}
                <div className="mt-4 grid gap-3 sm:grid-cols-3">
                  <label className="text-sm">Gross
                    <input name="grossAmount" type="number" min="0" step="0.01" required defaultValue={(editingRecord.gross_amount_minor / 100).toFixed(2)} className="mt-1 w-full rounded-lg border border-slate-700 bg-slate-950 px-3 py-2" />
                  </label>
                  <label className="text-sm">Deductions
                    <input name="deductions" type="number" min="0" step="0.01" required defaultValue={(editingRecord.deductions_minor / 100).toFixed(2)} className="mt-1 w-full rounded-lg border border-slate-700 bg-slate-950 px-3 py-2" />
                  </label>
                  <label className="text-sm">Overtime
                    <input name="overtime" type="number" min="0" step="0.01" required defaultValue={(editingRecord.overtime_amount_minor / 100).toFixed(2)} className="mt-1 w-full rounded-lg border border-slate-700 bg-slate-950 px-3 py-2" />
                  </label>
                </div>
                <label className="mt-3 block text-sm">Correction reason
                  <textarea name="reason" required minLength="5" maxLength="500" rows="2" className="mt-1 w-full rounded-lg border border-slate-700 bg-slate-950 px-3 py-2" />
                </label>
                <div className="mt-3 flex gap-2">
                  <button type="submit" className="rounded-lg bg-cyan-500 px-4 py-2 text-sm font-semibold text-slate-950">Save correction</button>
                  <button type="button" onClick={() => setEditingRecord(null)} className="rounded-lg border border-slate-700 px-4 py-2 text-sm">Cancel</button>
                </div>
              </form>
            )}
          </section>
        </div>
      </div>
      {periodAction && (
        <div className="fixed inset-0 z-50 flex items-end justify-center bg-black/70 p-3 sm:items-center sm:p-6">
          <section
            role="dialog"
            aria-modal="true"
            aria-labelledby="payroll-period-action-title"
            className="w-full max-w-lg rounded-2xl border border-slate-700 bg-slate-900 p-5 shadow-2xl"
          >
            <h2 id="payroll-period-action-title" className="text-xl font-semibold">
              {periodAction.action === 'UNLOCK'
                ? 'Unlock payroll period'
                : periodAction.action === 'ARCHIVE'
                  ? 'Archive payroll period'
                  : 'Restore archived payroll'}
            </h2>
            <p className="mt-2 text-sm text-slate-400">
              {periodAction.period.period_start} to {periodAction.period.period_end}. Enter a reason (5–500 characters); this action is audit logged.
            </p>
            <form onSubmit={submitPeriodAction} className="mt-4 space-y-3">
              <label className="block text-sm" htmlFor="payroll-period-action-reason">
                {periodAction.action === 'UNLOCK' ? 'Unlock reason' : 'Archive / restore reason'}
              </label>
              <textarea
                id="payroll-period-action-reason"
                name="reason"
                required
                minLength="5"
                maxLength="500"
                rows="4"
                autoFocus
                className="w-full rounded-lg border border-slate-700 bg-slate-950 px-3 py-2.5"
              />
              <div className="flex flex-wrap justify-end gap-2">
                <button type="button" disabled={isSavingPeriodAction} onClick={() => setPeriodAction(null)} className="min-h-10 rounded-lg border border-slate-700 px-4 py-2 text-sm disabled:opacity-50">Cancel</button>
                <button type="submit" disabled={isSavingPeriodAction} className="min-h-10 rounded-lg bg-cyan-500 px-4 py-2 text-sm font-semibold text-slate-950 disabled:opacity-50">
                  {isSavingPeriodAction ? 'Saving...' : periodAction.action === 'UNLOCK' ? 'Unlock' : periodAction.action === 'ARCHIVE' ? 'Archive' : 'Unarchive'}
                </button>
              </div>
            </form>
          </section>
        </div>
      )}
      {auditPeriod && (
        <div className="fixed inset-0 z-50 flex items-end justify-center bg-black/70 p-3 sm:items-center sm:p-6">
          <section
            role="dialog"
            aria-modal="true"
            aria-labelledby="payroll-audit-note-title"
            className="w-full max-w-lg rounded-2xl border border-slate-700 bg-slate-900 p-5 shadow-2xl"
          >
            <h2 id="payroll-audit-note-title" className="text-xl font-semibold">Payroll unlock audit note</h2>
            <dl className="mt-4 space-y-3 text-sm">
              <div>
                <dt className="text-slate-400">Period</dt>
                <dd>{auditPeriod.period_start} to {auditPeriod.period_end}</dd>
              </div>
              <div>
                <dt className="text-slate-400">Unlock reason</dt>
                <dd className="mt-1 whitespace-pre-wrap">{auditPeriod.unlock_reason || 'No unlock note is available.'}</dd>
              </div>
              <div>
                <dt className="text-slate-400">Unlocked at</dt>
                <dd>{auditPeriod.unlocked_at ? new Date(auditPeriod.unlocked_at).toLocaleString() : 'Not available'}</dd>
              </div>
              <div>
                <dt className="text-slate-400">Unlocked by</dt>
                <dd>{auditPeriod.unlocked_by || 'Not available'}</dd>
              </div>
            </dl>
            <button type="button" onClick={() => setAuditPeriod(null)} className="mt-5 min-h-10 rounded-lg border border-slate-700 px-4 py-2 text-sm">Close</button>
          </section>
        </div>
      )}
    </main>
  )
}
