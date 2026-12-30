import { useCallback, useEffect, useState } from 'react'
import { supabase } from '../../lib/supabase'
import { formatMinor, formatMinorForPdf } from '../../lib/formatCurrency'
import { useAuth } from '../../context/useAuth'
import { getAttendanceSourceLabel } from '../../lib/attendanceSource'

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

function getPayrollPeriodDisplayLabel(period) {
  if (!period) return ''
  const monthLabel = new Intl.DateTimeFormat('en-IN', {
    month: 'long',
    year: 'numeric',
    timeZone: 'UTC',
  }).format(new Date(`${period.period_end}T00:00:00Z`))
  return `${monthLabel} · ${period.period_start} to ${period.period_end}`
}

function formatAdvanceCsvDate(dateString) {
  if (!dateString) return ''
  const date = new Date(`${dateString}T00:00:00Z`)
  if (Number.isNaN(date.getTime())) return ''
  const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec']
  return `${String(date.getUTCDate()).padStart(2, '0')}-${months[date.getUTCMonth()]}-${date.getUTCFullYear()}`
}

export default function PayrollPage() {
  const { activeMembership } = useAuth()
  const companyId = activeMembership?.company_id
  const [periods, setPeriods] = useState([])
  const [employees, setEmployees] = useState([])
  const [salaryStructures, setSalaryStructures] = useState([])
  const [salaryAdvances, setSalaryAdvances] = useState([])
  const [branches, setBranches] = useState([])
  const [salaryAdvanceFilters, setSalaryAdvanceFilters] = useState({
    from: '',
    to: '',
    employeeId: 'ALL',
    branchId: 'ALL',
  })
  const [advanceBalances, setAdvanceBalances] = useState([])
  const [advanceBalancesPeriodId, setAdvanceBalancesPeriodId] = useState('')
  const [advanceBalanceError, setAdvanceBalanceError] = useState('')
  const [advanceBalanceVersion, setAdvanceBalanceVersion] = useState(0)
  const [advanceCapDrafts, setAdvanceCapDrafts] = useState({})
  const [savingAdvanceCapEmployeeId, setSavingAdvanceCapEmployeeId] = useState('')
  const [ledgerEmployeeId, setLedgerEmployeeId] = useState('')
  const [advanceLedgerRows, setAdvanceLedgerRows] = useState([])
  const [advanceLedgerError, setAdvanceLedgerError] = useState('')
  const [loadingAdvanceLedger, setLoadingAdvanceLedger] = useState(false)
  const [advanceFormEmployeeId, setAdvanceFormEmployeeId] = useState('')
  const [advanceFormAmount, setAdvanceFormAmount] = useState('')
  const [advanceFormPaidOn, setAdvanceFormPaidOn] = useState(defaultAdvancePaidOn)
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

  useEffect(() => {
    if (!periodAction && !auditPeriod) return undefined
    const handleKeyDown = (event) => {
      if (event.key !== 'Escape' || isSavingPeriodAction) return
      setPeriodAction(null)
      setAuditPeriod(null)
    }
    window.addEventListener('keydown', handleKeyDown)
    return () => window.removeEventListener('keydown', handleKeyDown)
  }, [auditPeriod, isSavingPeriodAction, periodAction])
  const [error, setError] = useState('')
  const [success, setSuccess] = useState('')
  const selectedPeriodData = periods.find((period) => period.id === selectedPeriod)
  const selectedAdvancePeriodLabel = getPayrollPeriodDisplayLabel(selectedPeriodData)
  const selectedPeriodStatus = selectedPeriodData?.status
  const visibleAttendanceRows = attendanceRowsPeriodId === selectedPeriod ? attendanceRows : []
  const visibleAttendanceReportError = attendanceRowsPeriodId === selectedPeriod ? attendanceReportError : ''
  const visibleAdvanceBalances = advanceBalancesPeriodId === selectedPeriod ? advanceBalances : []
  const visibleAdvanceBalanceError = advanceBalancesPeriodId === selectedPeriod ? advanceBalanceError : ''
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
  const advanceSalaryForForm = salaryStructures.find((structure) => (
    structure.employee_id === advanceFormEmployeeId
    && structure.effective_from <= advanceFormPaidOn
    && (!structure.effective_to || structure.effective_to >= advanceFormPaidOn)
  ))
  const advanceFormAmountMinor = Math.round(Number(advanceFormAmount || 0) * 100)
  const advanceExceedsSalary = Boolean(
    advanceSalaryForForm && advanceFormAmountMinor > advanceSalaryForForm.base_amount_minor,
  )

  const loadData = useCallback(async () => {
    if (!companyId) {
      setPeriods([])
      setEmployees([])
      setSalaryStructures([])
      setSalaryAdvances([])
      setBranches([])
      return
    }
    setError('')
    const [periodResult, employeeResult, salaryResult, advanceResult, branchResult] = await Promise.all([
      supabase.from('payroll_periods').select('id,period_start,period_end,status,locked_at,locked_by,unlocked_by,unlocked_at,unlock_reason,is_archived,archived_by,archived_at,archive_reason').eq('company_id', companyId).order('period_start', { ascending: false }),
      supabase.from('employees').select('id,employee_code,full_name,email,employment_status,branch_id').eq('company_id', companyId).order('full_name'),
      supabase.from('salary_structures').select('id,employee_id,base_amount_minor,effective_from,effective_to,is_locked').eq('company_id', companyId).order('effective_from', { ascending: false }),
      supabase.from('salary_advances').select('id,employee_id,amount_minor,paid_on,payment_reference,reason,created_at,salary_advance_applications(amount_minor)').eq('company_id', companyId).order('paid_on', { ascending: false }).limit(50),
      supabase.from('company_branches').select('id,name,is_active').eq('company_id', companyId).order('name'),
    ])
    setPeriods(periodResult.data ?? [])
    setEmployees(employeeResult.data ?? [])
    setSalaryStructures(salaryResult.data ?? [])
    setSalaryAdvances(advanceResult.data ?? [])
    setBranches(branchResult.data ?? [])
    const readErrors = [periodResult.error, employeeResult.error, salaryResult.error, advanceResult.error, branchResult.error].filter(Boolean)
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
      .select('employee_id,attendance_date,status,remote_note,late_minutes,working_minutes,overtime_minutes,source,site_name,reason')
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

  useEffect(() => {
    let active = true
    if (!companyId || !selectedPeriod) return () => { active = false }

    supabase.rpc('get_payroll_advance_balances', {
      p_company_id: companyId,
      p_payroll_period_id: selectedPeriod,
    }).then(({ data, error: balanceError }) => {
      if (!active) return
      if (balanceError) {
        setAdvanceBalanceError(balanceError.message)
        setAdvanceBalances([])
      } else {
        const rows = data ?? []
        setAdvanceBalanceError('')
        setAdvanceBalances(rows)
        setAdvanceCapDrafts(Object.fromEntries(rows.map((row) => [
          row.employee_id,
          row.monthly_recovery_cap_minor == null
            ? ''
            : (Number(row.monthly_recovery_cap_minor) / 100).toFixed(2),
        ])))
      }
      setAdvanceBalancesPeriodId(selectedPeriod)
    })
    return () => { active = false }
  }, [companyId, selectedPeriod, advanceBalanceVersion])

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
    const employeeId = form.get('employeeId')?.toString()
    const paidOn = form.get('paidOn')?.toString()
    if (!Number.isFinite(amount) || amountMinor <= 0) {
      setError('Enter an advance amount greater than zero.')
      return
    }
    const employeeSalary = salaryStructures.find((structure) => (
      structure.employee_id === employeeId
      && structure.effective_from <= paidOn
      && (!structure.effective_to || structure.effective_to >= paidOn)
    ))
    if (employeeSalary && amountMinor > employeeSalary.base_amount_minor) {
      const warning = `Warning: this advance (${formatMinor(amountMinor)}) is higher than the employee's monthly salary (${formatMinor(employeeSalary.base_amount_minor)}). Continue?`
      if (!window.confirm(warning)) return
    } else if (!employeeSalary && !window.confirm(
      'No salary structure is effective on this advance date, so the monthly salary comparison is unavailable. Continue?',
    )) {
      return
    }

    setError('')
    setSuccess('')
    setIsSavingAdvance(true)
    try {
      const { error: saveError } = await supabase.rpc('record_salary_advance', {
        p_company_id: companyId,
        p_employee_id: employeeId,
        p_amount_minor: amountMinor,
        p_paid_on: paidOn,
        p_payment_reference: form.get('paymentReference')?.toString().trim() || null,
        p_reason: form.get('reason')?.toString().trim(),
        p_idempotency_key: advanceRequestId,
      })
      if (saveError) setError(saveError.message)
      else {
        const eligibleForSelectedPeriod = selectedPeriodData
          && paidOn <= selectedPeriodData.period_end
        setSuccess(eligibleForSelectedPeriod
          ? 'Salary advance recorded. Existing payroll rows do not update automatically; recalculate a Draft/Unlocked period if allowed, otherwise the balance carries to the next eligible payroll.'
          : 'Salary advance recorded. It will be recovered from eligible payroll net pay, with any balance carried forward.')
        formElement.reset()
        setAdvanceRequestId(crypto.randomUUID())
        setAdvanceFormEmployeeId('')
        setAdvanceFormAmount('')
        setAdvanceFormPaidOn(defaultAdvancePaidOn)
        setAdvanceBalanceVersion((version) => version + 1)
        await loadData()
      }
    } finally {
      setIsSavingAdvance(false)
    }
  }

  async function saveAdvanceRecoveryCap(event, employeeId) {
    event.preventDefault()
    const form = new FormData(event.currentTarget)
    const rawCap = form.get('monthlyCap')?.toString().trim() ?? ''
    const reason = form.get('reason')?.toString().trim() ?? ''
    const capAmount = rawCap === '' ? null : Number(rawCap)
    if (capAmount !== null && (!Number.isFinite(capAmount) || capAmount < 0)) {
      setError('Monthly recovery cap must be zero or a positive amount.')
      return
    }
    if (reason.length < 5 || reason.length > 500) {
      setError('Recovery cap reason must be between 5 and 500 characters.')
      return
    }

    setError('')
    setSuccess('')
    setSavingAdvanceCapEmployeeId(employeeId)
    try {
      const { error: saveError } = await supabase.rpc('set_payroll_advance_recovery_cap', {
        p_company_id: companyId,
        p_payroll_period_id: selectedPeriod,
        p_employee_id: employeeId,
        p_monthly_cap_minor: capAmount === null ? null : Math.round(capAmount * 100),
        p_reason: reason,
      })
      if (saveError) {
        setError(saveError.message)
      } else {
        setSuccess('Recovery cap saved and audited. If this employee already had a payroll row, its deduction and balance were updated immediately.')
        setAdvanceBalanceVersion((version) => version + 1)
        await loadRecords(selectedPeriod)
      }
    } catch (saveException) {
      setError(saveException instanceof Error ? saveException.message : 'Could not save the recovery cap.')
    } finally {
      setSavingAdvanceCapEmployeeId('')
    }
  }

  async function toggleAdvanceHistory(employeeId) {
    if (ledgerEmployeeId === employeeId) {
      setLedgerEmployeeId('')
      setAdvanceLedgerRows([])
      setAdvanceLedgerError('')
      return
    }

    setLedgerEmployeeId(employeeId)
    setAdvanceLedgerRows([])
    setAdvanceLedgerError('')
    setLoadingAdvanceLedger(true)
    try {
      const { data, error: ledgerError } = await supabase.rpc('get_salary_advance_ledger', {
        p_company_id: companyId,
        p_employee_id: employeeId,
      })
      if (ledgerError) setAdvanceLedgerError(ledgerError.message)
      else setAdvanceLedgerRows(data ?? [])
    } catch (ledgerException) {
      setAdvanceLedgerError(ledgerException instanceof Error ? ledgerException.message : 'Could not load the advance ledger.')
    } finally {
      setLoadingAdvanceLedger(false)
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
    const fields = ['Employee', 'Employee ID', 'Date', 'Status', 'Late minutes', 'Worked minutes', 'Overtime minutes', 'Source', 'Site', 'Remote / field note or reason']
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
        getAttendanceSourceLabel(row.source),
        row.site_name,
        row.remote_note || row.reason,
      ].map(quoteCsv).join(',')),
    ]
    const url = URL.createObjectURL(new Blob([lines.join('\r\n')], { type: 'text/csv;charset=utf-8' }))
    const link = document.createElement('a')
    link.href = url
    link.download = `attendance-${selectedPeriod}.csv`
    link.click()
    URL.revokeObjectURL(url)
  }

  function downloadPayrollCsv() {
    if (!selectedPeriod || records.length === 0) return
    const period = periods.find((item) => item.id === selectedPeriod)
    const fields = [
      'Employee', 'Employee ID', 'Period Start', 'Period End', 'Period Status',
      'Gross Pay', 'Deductions', 'Overtime', 'Advance Issued This Period',
      'Advance Deduction', 'Opening Advance Balance', 'Remaining Advance Balance',
      'Monthly Recovery Cap', 'Net Pay',
    ]
    const quoteCsv = (value) => `"${String(value ?? '').replaceAll('"', '""')}"`
    const balancesByEmployee = new Map(visibleAdvanceBalances.map((balance) => [balance.employee_id, balance]))
    const lines = [
      fields.map(quoteCsv).join(','),
      ...records.map((record) => {
        const snapshot = record.calculation_snapshot ?? {}
        const balance = balancesByEmployee.get(record.employee_id)
        return [
          employeeName(record.employee_id),
          record.employee_id,
          period?.period_start ?? '',
          period?.period_end ?? '',
          getPeriodStatusLabel(period),
          (record.gross_amount_minor / 100).toFixed(2),
          (record.deductions_minor / 100).toFixed(2),
          (record.overtime_amount_minor / 100).toFixed(2),
          ((snapshot.advances_issued_this_period_minor ?? balance?.advances_issued_this_period_minor ?? 0) / 100).toFixed(2),
          ((snapshot.salary_advance_deduction_minor ?? 0) / 100).toFixed(2),
          ((snapshot.advance_opening_balance_minor ?? balance?.opening_balance_minor ?? 0) / 100).toFixed(2),
          ((snapshot.advance_remaining_balance_minor ?? balance?.remaining_balance_minor ?? 0) / 100).toFixed(2),
          balance?.monthly_recovery_cap_minor == null
            ? ''
            : (Number(balance.monthly_recovery_cap_minor) / 100).toFixed(2),
          (record.net_amount_minor / 100).toFixed(2),
        ].map(quoteCsv).join(',')
      }),
    ]
    const blob = new Blob([`\ufeff${lines.join('\r\n')}`], { type: 'text/csv;charset=utf-8' })
    const url = URL.createObjectURL(blob)
    const link = document.createElement('a')
    link.href = url
    link.download = `payroll-records-${selectedPeriod}.csv`
    link.click()
    window.setTimeout(() => URL.revokeObjectURL(url), 1000)
  }

  async function downloadSalaryAdvancesCsv() {
    if (!companyId) return
    setError('')
    setSuccess('')

    let query = supabase
      .from('salary_advances')
      .select('id,employee_id,amount_minor,paid_on,payment_reference,reason')
      .eq('company_id', companyId)
      .order('paid_on', { ascending: false })
      .order('created_at', { ascending: false })

    if (salaryAdvanceFilters.from) query = query.gte('paid_on', salaryAdvanceFilters.from)
    if (salaryAdvanceFilters.to) query = query.lte('paid_on', salaryAdvanceFilters.to)

    let employeeIds = employees.map((employee) => employee.id)
    if (salaryAdvanceFilters.employeeId !== 'ALL') {
      employeeIds = employeeIds.filter((employeeId) => employeeId === salaryAdvanceFilters.employeeId)
    }
    if (salaryAdvanceFilters.branchId !== 'ALL') {
      employeeIds = employeeIds.filter((employeeId) => (
        employees.find((employee) => employee.id === employeeId)?.branch_id
        === salaryAdvanceFilters.branchId
      ))
    }
    if (employeeIds.length === 0) {
      setError('No employees match the selected salary advance filters.')
      return
    }
    query = query.in('employee_id', employeeIds)

    const { data, error: exportError } = await query
    if (exportError) {
      setError(exportError.message)
      return
    }
    const advances = data ?? []
    if (advances.length === 0) {
      setSuccess('No salary advance records match the selected filters.')
      return
    }

    const fields = [
      'Date',
      'Staff Name',
      'Status',
      'Site / Location',
      'Advance / Cash',
      'Traveling (₹)',
      'Check-In',
      'Check-Out',
      'Bill No',
      'Remark',
    ]
    const quoteCsv = (value) => `"${String(value ?? '').replaceAll('"', '""')}"`
    const lines = [
      fields.map(quoteCsv).join(','),
      ...advances.map((advance) => {
        const employee = employees.find((item) => item.id === advance.employee_id)
        const branch = branches.find((item) => item.id === employee?.branch_id)
        const reason = advance.reason?.trim() ?? ''
        return [
          formatAdvanceCsvDate(advance.paid_on),
          employee?.full_name ?? 'Employee',
          'ADVANCE',
          branch?.name ?? '',
          (Number(advance.amount_minor || 0) / 100).toFixed(2),
          '0.00',
          '',
          '',
          advance.payment_reference ?? '',
          `${reason}${reason ? ' | ' : ''}SyncID:${advance.id}`,
        ].map(quoteCsv).join(',')
      }),
    ]
    const blob = new Blob([`\ufeff${lines.join('\r\n')}`], { type: 'text/csv;charset=utf-8' })
    const url = URL.createObjectURL(blob)
    const link = document.createElement('a')
    link.href = url
    link.download = `salary-advances-${salaryAdvanceFilters.from || 'all'}-to-${salaryAdvanceFilters.to || 'all'}.csv`
    link.rel = 'noopener'
    document.body.appendChild(link)
    link.click()
    link.remove()
    window.setTimeout(() => URL.revokeObjectURL(url), 1000)
  }

  async function downloadPayrollPdf() {
    if (!selectedPeriod || records.length === 0) return
    const [{ jsPDF }, { default: autoTable }] = await Promise.all([
      import('jspdf'),
      import('jspdf-autotable'),
    ])
    const period = periods.find((item) => item.id === selectedPeriod)
    const balancesByEmployee = new Map(visibleAdvanceBalances.map((balance) => [balance.employee_id, balance]))
    const doc = new jsPDF({ orientation: 'landscape', unit: 'mm', format: 'a3' })
    doc.setFontSize(16)
    doc.text('Payroll Records', 14, 16)
    doc.setFontSize(9)
    doc.text(`Period: ${period?.period_start ?? ''} to ${period?.period_end ?? ''}`, 14, 23)
    doc.text(`Status: ${getPeriodStatusLabel(period)}`, 14, 28)

    autoTable(doc, {
      startY: 34,
      head: [[
        'Employee', 'Gross', 'Deductions', 'Overtime', 'Advance issued',
        'Advance deducted', 'Opening balance', 'Remaining balance', 'Monthly cap', 'Net pay',
      ]],
      body: records.map((record) => {
        const snapshot = record.calculation_snapshot ?? {}
        const balance = balancesByEmployee.get(record.employee_id)
        return [
          employeeName(record.employee_id),
          formatMinorForPdf(record.gross_amount_minor),
          formatMinorForPdf(record.deductions_minor),
          formatMinorForPdf(record.overtime_amount_minor),
          formatMinorForPdf(snapshot.advances_issued_this_period_minor ?? balance?.advances_issued_this_period_minor ?? 0),
          formatMinorForPdf(snapshot.salary_advance_deduction_minor ?? 0),
          formatMinorForPdf(snapshot.advance_opening_balance_minor ?? balance?.opening_balance_minor ?? 0),
          formatMinorForPdf(snapshot.advance_remaining_balance_minor ?? balance?.remaining_balance_minor ?? 0),
          balance?.monthly_recovery_cap_minor == null
            ? 'No cap'
            : formatMinorForPdf(Number(balance.monthly_recovery_cap_minor)),
          formatMinorForPdf(record.net_amount_minor),
        ]
      }),
      styles: { fontSize: 7, cellPadding: 2 },
      headStyles: { fillColor: [30, 41, 59] },
      margin: { left: 14, right: 14 },
      theme: 'grid',
    })
    doc.save(`payroll-records-${selectedPeriod}.pdf`)
  }

  const attendanceTotals = visibleAttendanceRows.reduce((totals, row) => {
    const status = String(row.status || '').toUpperCase()
    if (['PRESENT', 'EARLY_DEPARTURE'].includes(status)) totals.present += 1
    if (status === 'REMOTE') totals.remote += 1
    if (status === 'LATE') totals.late += 1
    if (status === 'HALF_DAY') totals.halfDay += 1
    if (['ON_LEAVE', 'LEAVE'].includes(status)) totals.leave += 1
    if (row.source === 'admin_manual' || status === 'REGULARIZED') totals.regularized += 1
    totals.overtimeMinutes += Number(row.overtime_minutes || 0)
    return totals
  }, { present: 0, remote: 0, late: 0, halfDay: 0, leave: 0, regularized: 0, overtimeMinutes: 0 })

  const payrollLeaveTotals = records.reduce((totals, record) => {
    const snapshot = record.calculation_snapshot ?? {}
    totals.paid += Number(snapshot.paid_leave_days || 0)
    totals.unpaid += Number(snapshot.unpaid_leave_days || 0)
    totals.unpaidAbsence += Number(snapshot.unpaid_absence_days || 0)
    return totals
  }, { paid: 0, unpaid: 0, unpaidAbsence: 0 })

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
        ...(snapshot.paid_leave_days != null
          ? [['Paid leave days', Number(snapshot.paid_leave_days).toFixed(2)]]
          : []),
        ...(snapshot.unpaid_leave_days != null || snapshot.unpaid_absence_days != null
          ? [[
            'LWP / unpaid days',
            Number(snapshot.unpaid_leave_days || 0).toFixed(2),
          ], [
            'Unapproved unpaid absence days',
            Number(snapshot.unpaid_absence_days || 0).toFixed(2),
          ]]
          : []),
        ['Gross pay', formatMinorForPdf(record.gross_amount_minor)],
        ['Deductions', formatMinorForPdf(record.deductions_minor)],
        ...(snapshot.total_advance_taken_minor != null
          ? [['Total advance taken', formatMinorForPdf(snapshot.total_advance_taken_minor)]]
          : []),
        ...(snapshot.advance_opening_balance_minor != null
          ? [['Opening advance balance', formatMinorForPdf(snapshot.advance_opening_balance_minor)]]
          : []),
        ...(snapshot.advances_issued_this_period_minor != null
          ? [['Advance issued this period', formatMinorForPdf(snapshot.advances_issued_this_period_minor)]]
          : []),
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
    doc.save(`payslip-${record.employee_id}-${selectedPeriod}.pdf`)
  }

  return (
    <main className="min-h-[100dvh] min-w-0 max-w-full overflow-x-hidden bg-slate-950 px-3 pt-[max(2rem,env(safe-area-inset-top))] pb-[max(2rem,env(safe-area-inset-bottom))] text-slate-100 sm:px-6 lg:px-8">
      <div className="mx-auto min-w-0 max-w-full w-full max-w-7xl 2xl:max-w-[100rem]">
        <p className="text-sm font-semibold uppercase tracking-widest text-cyan-400">Payroll</p>
        <h1 className="mt-2 text-3xl font-bold">Payroll management</h1>
        <p className="mt-2 text-sm text-slate-400">Prepare payroll periods, manage salary records, and review advances and payslips.</p>

        {error && <div role="alert" className="mt-5 rounded-lg border border-red-800 bg-red-950/40 p-3 text-sm text-red-200">{error}</div>}
        {success && <div role="status" className="mt-5 rounded-lg border border-emerald-800 bg-emerald-950/40 p-3 text-sm text-emerald-200">{success}</div>}

        <div className="mt-6 grid min-w-0 max-w-full gap-6 lg:grid-cols-[minmax(280px,360px)_minmax(0,1fr)] 2xl:grid-cols-[380px_minmax(0,1fr)]">
          <section className="min-w-0 max-w-full rounded-xl border border-slate-800 bg-slate-900 p-5">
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
              <select
                name="employeeId"
                required
                value={advanceFormEmployeeId}
                onChange={(event) => setAdvanceFormEmployeeId(event.target.value)}
                className="w-full rounded-lg border border-slate-700 bg-slate-950 px-3 py-2.5"
              >
                <option value="">Employee</option>
                {activeEmployees.map((employee) => <option key={employee.id} value={employee.id}>{employee.full_name}</option>)}
              </select>
              <input
                name="amount"
                type="number"
                min="0.01"
                max="21474836.47"
                step="0.01"
                required
                value={advanceFormAmount}
                onChange={(event) => setAdvanceFormAmount(event.target.value)}
                placeholder="Amount paid (INR)"
                className="w-full rounded-lg border border-slate-700 bg-slate-950 px-3 py-2.5"
              />
              <input
                name="paidOn"
                type="date"
                required
                value={advanceFormPaidOn}
                onChange={(event) => setAdvanceFormPaidOn(event.target.value)}
                className="w-full rounded-lg border border-slate-700 bg-slate-950 px-3 py-2.5"
              />
              {advanceExceedsSalary && (
                <p role="alert" className="rounded-lg border border-amber-800 bg-amber-950/40 p-3 text-sm text-amber-200">
                  Advance amount is above this employee's monthly salary of {formatMinor(advanceSalaryForForm.base_amount_minor)}. Extra balance will carry forward; net pay cannot go below zero.
                </p>
              )}
              {advanceFormEmployeeId && !advanceSalaryForForm && (
                <p className="text-xs text-amber-300">No salary structure is effective on this payment date; the confirmation will note that salary comparison is unavailable.</p>
              )}
              <input name="paymentReference" type="text" maxLength="120" placeholder="Payment reference (optional)" className="w-full rounded-lg border border-slate-700 bg-slate-950 px-3 py-2.5" />
              <textarea name="reason" required minLength="5" maxLength="500" rows="2" placeholder="Reason / payment note (5-500 characters)" className="w-full rounded-lg border border-slate-700 bg-slate-950 px-3 py-2.5" />
              <button type="submit" disabled={isSavingAdvance || activeEmployees.length === 0} aria-busy={isSavingAdvance} className="w-full rounded-lg border border-cyan-700 px-4 py-2.5 font-semibold text-cyan-300 disabled:opacity-50">
                {isSavingAdvance ? 'Recording advance...' : 'Record advance'}
              </button>
            </form>
            <div className="mt-5 min-w-0 max-w-full border-t border-slate-800 pt-4">
              <div className="flex min-w-0 flex-wrap items-center justify-between gap-3">
                <h3 className="text-sm font-semibold">Salary advance export</h3>
                <button
                  type="button"
                  onClick={downloadSalaryAdvancesCsv}
                  className="min-h-10 shrink-0 whitespace-nowrap rounded-lg border border-cyan-800 px-3 py-2 text-sm font-semibold text-cyan-300"
                >
                  Export Advances CSV
                </button>
              </div>
              <div className="mt-3 grid min-w-0 max-w-full gap-2 sm:grid-cols-2">
                <label className="min-w-0 text-xs text-slate-400">
                  From
                  <input
                    type="date"
                    value={salaryAdvanceFilters.from}
                    onChange={(event) => setSalaryAdvanceFilters((filters) => ({ ...filters, from: event.target.value }))}
                    className="mt-1 w-full min-w-0 rounded-md border border-slate-700 bg-slate-950 px-2 py-2 text-sm"
                  />
                </label>
                <label className="min-w-0 text-xs text-slate-400">
                  To
                  <input
                    type="date"
                    value={salaryAdvanceFilters.to}
                    onChange={(event) => setSalaryAdvanceFilters((filters) => ({ ...filters, to: event.target.value }))}
                    className="mt-1 w-full min-w-0 rounded-md border border-slate-700 bg-slate-950 px-2 py-2 text-sm"
                  />
                </label>
                <label className="min-w-0 text-xs text-slate-400">
                  Employee
                  <select
                    value={salaryAdvanceFilters.employeeId}
                    onChange={(event) => setSalaryAdvanceFilters((filters) => ({ ...filters, employeeId: event.target.value }))}
                    className="mt-1 w-full min-w-0 rounded-md border border-slate-700 bg-slate-950 px-2 py-2 text-sm"
                  >
                    <option value="ALL">All employees</option>
                    {employees.map((employee) => (
                      <option key={employee.id} value={employee.id}>{employee.full_name}</option>
                    ))}
                  </select>
                </label>
                <label className="min-w-0 text-xs text-slate-400">
                  Branch
                  <select
                    value={salaryAdvanceFilters.branchId}
                    onChange={(event) => setSalaryAdvanceFilters((filters) => ({ ...filters, branchId: event.target.value }))}
                    className="mt-1 w-full min-w-0 rounded-md border border-slate-700 bg-slate-950 px-2 py-2 text-sm"
                  >
                    <option value="ALL">All branches</option>
                    {branches.map((branch) => (
                      <option key={branch.id} value={branch.id}>{branch.name}</option>
                    ))}
                  </select>
                </label>
              </div>
            </div>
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
                    <div className="mt-2 flex flex-wrap gap-2">
                      <button type="button" disabled={structure.is_locked} onClick={() => setEditingSalary(structure)} className="rounded-md border border-slate-700 px-2 py-1 text-xs disabled:opacity-50">Edit</button>
                      <button type="button" disabled={structure.is_locked} onClick={() => deleteSalary(structure)} className="rounded-md border border-red-800 px-2 py-1 text-xs text-red-300 disabled:opacity-50">Delete</button>
                    </div>
                  </article>
                ))}
              </div>
            )}
          </section>

          <section className="min-w-0 max-w-full rounded-xl border border-slate-800 bg-slate-900 p-5">
            <div className="flex flex-wrap items-center justify-between gap-3">
              <h2 className="text-xl font-semibold">Payroll records</h2>
              <div className="flex min-w-0 flex-wrap items-center justify-end gap-2">
                {selectedPeriod && records.length > 0 && (
                  <>
                    <button type="button" onClick={downloadPayrollCsv} className="min-h-10 rounded-lg border border-slate-700 px-3 py-2 text-sm">Export CSV / Excel</button>
                    <button type="button" onClick={downloadPayrollPdf} className="min-h-10 rounded-lg border border-slate-700 px-3 py-2 text-sm">Export PDF</button>
                  </>
                )}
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
                        <button type="button" onClick={() => calculate(period.id)} className="min-h-10 shrink-0 whitespace-nowrap rounded-lg border border-cyan-800 px-3 py-2 text-sm text-cyan-300">Edit / Recalculate</button>
                        <button type="button" onClick={() => lockPeriod(period.id)} className="min-h-10 rounded-lg border border-emerald-800 px-3 py-2 text-sm text-emerald-300">Lock</button>
                        <button type="button" onClick={() => deleteDraftPeriod(period)} className="min-h-10 rounded-lg border border-red-800 px-3 py-2 text-sm text-red-300">Delete Draft</button>
                      </>
                    )}
                    {!period.is_archived && period.status === 'UNLOCKED' && (
                      <>
                        <button type="button" onClick={() => calculate(period.id)} className="min-h-10 shrink-0 whitespace-nowrap rounded-lg border border-cyan-800 px-3 py-2 text-sm text-cyan-300">Edit / Recalculate</button>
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
                  <div className="flex flex-wrap gap-2">
                    <button type="button" disabled={!visibleAttendanceRows.length} onClick={downloadAttendanceCsv} className="min-h-10 rounded-lg border border-slate-700 px-3 py-2 text-sm disabled:opacity-50">Export CSV</button>
                    <button type="button" disabled={!visibleAttendanceRows.length} onClick={() => window.print()} className="min-h-10 rounded-lg border border-slate-700 px-3 py-2 text-sm disabled:opacity-50">Print report</button>
                  </div>
                </div>
                {visibleAttendanceReportError && <p role="alert" className="mt-3 text-sm text-red-300">{visibleAttendanceReportError}</p>}
                <div className="mt-4 grid grid-cols-2 gap-2 sm:grid-cols-3 lg:grid-cols-6">
                  {[
                    ['Present', attendanceTotals.present],
                    ['Remote / field', attendanceTotals.remote],
                    ['Late', attendanceTotals.late],
                    ['Half-day', attendanceTotals.halfDay],
                    ['Overtime', `${attendanceTotals.overtimeMinutes} min`],
                    ['Leave', attendanceTotals.leave],
                    ['Paid leave days', payrollLeaveTotals.paid.toFixed(2)],
                    ['LWP / unpaid days', payrollLeaveTotals.unpaid.toFixed(2)],
                    ['Unapproved unpaid absence', payrollLeaveTotals.unpaidAbsence.toFixed(2)],
                    ['Admin regularized', attendanceTotals.regularized],
                  ].map(([label, value]) => (
                    <div key={label} className="rounded-lg bg-slate-950 p-3">
                      <p className="text-xs text-slate-400">{label}</p>
                      <p className="mt-1 font-semibold">{value}</p>
                    </div>
                  ))}
                </div>
                {visibleAttendanceRows.length > 0 && (
                  <div className="mt-4 max-h-80 min-w-0 overflow-auto">
                    <table className="min-w-[640px] w-full text-left text-xs">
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
                            <td className="p-2">
                              {row.status === 'REMOTE' ? 'REMOTE · Field' : row.status}{row.source === 'admin_manual' ? ' · Admin regularized' : ''}
                              {row.remote_note && <span className="block text-cyan-200">{row.remote_note}</span>}
                              <span className="block text-slate-400">{getAttendanceSourceLabel(row.source)}{row.site_name ? ` · ${row.site_name}` : ''}</span>
                            </td>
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
            {selectedPeriod && (
              <section className="mt-6 rounded-lg border border-cyan-900/70 p-4" aria-labelledby="advance-ledger-summary-title">
                <div>
                  <h3 id="advance-ledger-summary-title" className="font-semibold">
                    Employee advance balances — {selectedAdvancePeriodLabel}
                  </h3>
                  <p className="mt-1 text-xs text-slate-400">
                    Recovery current net pay aur optional monthly cap dono se limited hai. Blank cap = net pay tak; 0 = is period recovery pause. Draft/Unlocked deduction calculated aur provisional hai; Locked period finalized hota hai.
                  </p>
                </div>
                {visibleAdvanceBalanceError && <p role="alert" className="mt-3 text-sm text-red-300">{visibleAdvanceBalanceError}</p>}
                {!visibleAdvanceBalanceError && visibleAdvanceBalances.length === 0 && (
                  <p className="mt-3 text-sm text-slate-400">Advance balance summary load ho rahi hai ya is company mein employee rows nahi hain.</p>
                )}
                {visibleAdvanceBalances.length > 0 && (
                  <div className="mt-4 min-w-0 overflow-x-auto">
                    <table className="min-w-[1180px] w-full text-left text-xs">
                      <thead className="text-slate-400">
                        <tr>
                          <th className="p-2">Employee</th>
                          <th className="p-2">Total Advance Taken</th>
                          <th className="p-2">Opening Balance</th>
                          <th className="p-2">Issued This Period</th>
                          <th className="p-2">This Month's Deduction</th>
                          <th className="p-2">Remaining Due</th>
                          <th className="p-2">Monthly Installment Cap</th>
                          <th className="p-2">History</th>
                        </tr>
                      </thead>
                      <tbody>
                        {visibleAdvanceBalances.map((balance) => (
                          <tr key={balance.employee_id} className="border-t border-slate-800 align-top">
                            <td className="p-2 font-medium">{employeeName(balance.employee_id)}</td>
                            <td className="p-2">{formatMinor(Number(balance.total_advance_taken_minor))}</td>
                            <td className="p-2">{formatMinor(Number(balance.opening_balance_minor))}</td>
                            <td className="p-2">{formatMinor(Number(balance.advances_issued_this_period_minor))}</td>
                            <td className="p-2">{formatMinor(Number(balance.this_month_deduction_minor))}</td>
                            <td className="p-2 font-semibold">{formatMinor(Number(balance.remaining_balance_minor))}</td>
                            <td className="p-2">
                              {canEditSelectedPeriod ? (
                                <form onSubmit={(event) => saveAdvanceRecoveryCap(event, balance.employee_id)} className="min-w-64 space-y-2">
                                  <input
                                    name="monthlyCap"
                                    type="number"
                                    min="0"
                                    max="21474836.47"
                                    step="0.01"
                                    value={advanceCapDrafts[balance.employee_id] ?? ''}
                                    onChange={(event) => setAdvanceCapDrafts((drafts) => ({
                                      ...drafts,
                                      [balance.employee_id]: event.target.value,
                                    }))}
                                    placeholder="No cap (up to net pay)"
                                    aria-label={`Monthly advance recovery cap for ${employeeName(balance.employee_id)}`}
                                    className="w-full rounded-md border border-slate-700 bg-slate-950 px-2 py-2"
                                  />
                                  <input
                                    name="reason"
                                    required
                                    minLength="5"
                                    maxLength="500"
                                    placeholder="Change reason (5-500 chars)"
                                    aria-label={`Recovery cap change reason for ${employeeName(balance.employee_id)}`}
                                    className="w-full rounded-md border border-slate-700 bg-slate-950 px-2 py-2"
                                  />
                                  <button
                                    type="submit"
                                    disabled={savingAdvanceCapEmployeeId === balance.employee_id}
                                    className="min-h-10 rounded-md border border-cyan-800 px-3 py-1 text-cyan-300 disabled:opacity-50"
                                  >
                                    {savingAdvanceCapEmployeeId === balance.employee_id ? 'Saving...' : 'Save cap'}
                                  </button>
                                </form>
                              ) : (
                                balance.monthly_recovery_cap_minor == null
                                  ? 'No cap (net pay limit)'
                                  : formatMinor(Number(balance.monthly_recovery_cap_minor))
                              )}
                            </td>
                            <td className="p-2">
                              <button
                                type="button"
                                disabled={loadingAdvanceLedger}
                                onClick={() => toggleAdvanceHistory(balance.employee_id)}
                                className="min-h-10 rounded-md border border-slate-700 px-3 py-1 disabled:opacity-50"
                              >
                                {ledgerEmployeeId === balance.employee_id ? 'Hide history' : 'View history'}
                              </button>
                            </td>
                          </tr>
                        ))}
                      </tbody>
                    </table>
                  </div>
                )}
                {ledgerEmployeeId && (
                  <div className="mt-5 border-t border-slate-800 pt-4">
                    <h4 className="font-medium">Full advance transaction history - {employeeName(ledgerEmployeeId)}</h4>
                    {advanceLedgerError && <p role="alert" className="mt-2 text-sm text-red-300">{advanceLedgerError}</p>}
                    {loadingAdvanceLedger ? (
                      <p role="status" className="mt-2 text-sm text-slate-400">Loading ledger history...</p>
                    ) : advanceLedgerRows.length === 0 && !advanceLedgerError ? (
                      <p className="mt-2 text-sm text-slate-400">No advance or recovery transactions found.</p>
                    ) : (
                      <div className="mt-3 min-w-0 overflow-x-auto">
                        <table className="min-w-[760px] w-full text-left text-xs">
                          <thead className="text-slate-400">
                            <tr>
                              <th className="p-2">Date</th>
                              <th className="p-2">Transaction</th>
                              <th className="p-2">Amount</th>
                              <th className="p-2">Balance After</th>
                              <th className="p-2">Payroll Period / Reference</th>
                              <th className="p-2">Reason</th>
                            </tr>
                          </thead>
                          <tbody>
                            {advanceLedgerRows.map((entry) => (
                              <tr key={entry.transaction_id} className="border-t border-slate-800">
                                <td className="p-2">{entry.transaction_date}</td>
                                <td className="p-2">{entry.transaction_type === 'ADVANCE_ISSUED' ? 'Advance issued' : 'Payroll recovery'}</td>
                                <td className="p-2">{formatMinor(Number(entry.amount_minor))}</td>
                                <td className="p-2 font-medium">{formatMinor(Number(entry.balance_after_minor))}</td>
                                <td className="p-2">
                                  {entry.payroll_period_id
                                    ? `${entry.period_start} to ${entry.period_end}`
                                    : entry.payment_reference || '-'}
                                </td>
                                <td className="p-2">{entry.reason || '-'}</td>
                              </tr>
                            ))}
                          </tbody>
                        </table>
                      </div>
                    )}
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
              <>
                <div className="mt-5 grid min-w-0 max-w-full gap-3 md:hidden">
                  {records.map((record) => (
                    <article key={record.id} className="min-w-0 max-w-full rounded-xl border border-slate-700 bg-slate-950 p-4">
                      <div className="flex min-w-0 items-start justify-between gap-3">
                        <div className="min-w-0">
                          <p className="truncate text-base font-semibold">{employeeName(record.employee_id)}</p>
                          <p className="mt-1 text-xs text-slate-400">Payroll record</p>
                        </div>
                        <p className="shrink-0 tabular-nums text-right font-bold text-cyan-300">
                          {formatMinor(record.net_amount_minor)}
                        </p>
                      </div>
                      <dl className="mt-4 grid min-w-0 grid-cols-2 gap-3">
                        <div className="min-w-0 rounded-lg border border-slate-800 p-3">
                          <dt className="text-xs text-slate-400">Gross</dt>
                          <dd className="mt-1 tabular-nums text-sm font-semibold">{formatMinor(record.gross_amount_minor)}</dd>
                        </div>
                        <div className="min-w-0 rounded-lg border border-slate-800 p-3">
                          <dt className="text-xs text-slate-400">Deductions</dt>
                          <dd className="mt-1 tabular-nums text-sm font-semibold">{formatMinor(record.deductions_minor)}</dd>
                        </div>
                        <div className="min-w-0 rounded-lg border border-slate-800 p-3">
                          <dt className="text-xs text-slate-400">Advance recovery</dt>
                          <dd className="mt-1 tabular-nums text-sm font-semibold">{formatMinor(record.calculation_snapshot?.salary_advance_deduction_minor ?? 0)}</dd>
                        </div>
                        <div className="min-w-0 rounded-lg border border-cyan-900/70 p-3">
                          <dt className="text-xs text-slate-400">Net pay</dt>
                          <dd className="mt-1 tabular-nums text-sm font-bold text-cyan-300">{formatMinor(record.net_amount_minor)}</dd>
                        </div>
                      </dl>
                      <div className="mt-4 flex min-w-0 flex-wrap gap-2">
                        {canViewSelectedPayslips ? (
                          <button type="button" onClick={() => downloadPayslip(record)} className="min-h-10 min-w-0 flex-1 whitespace-nowrap rounded-lg border border-slate-700 px-3 py-2 text-sm">View / Export PDF</button>
                        ) : (
                          <span className="flex min-h-10 flex-1 items-center text-xs text-slate-500">Available after locking</span>
                        )}
                        <button
                          type="button"
                          disabled={!canEditSelectedPeriod}
                          onClick={() => setEditingRecord(record)}
                          className="min-h-10 shrink-0 whitespace-nowrap rounded-lg border border-slate-700 px-4 py-2 text-sm disabled:opacity-50"
                        >
                          Correct
                        </button>
                      </div>
                    </article>
                  ))}
                </div>
                <div className="mt-5 hidden min-w-0 max-w-full overflow-x-auto overscroll-x-contain md:block">
                  <table className="w-full min-w-[980px] text-left text-sm">
                    <thead className="text-slate-400">
                      <tr><th className="p-2">Employee</th><th className="p-2">Gross</th><th className="p-2">Deductions</th><th className="p-2">Advance recovery</th><th className="p-2">Net</th><th className="p-2">Payslip</th><th className="p-2">Actions</th></tr>
                    </thead>
                    <tbody>
                      {records.map((record) => (
                        <tr key={record.id} className="border-t border-slate-800">
                          <td className="p-2">{employeeName(record.employee_id)}</td>
                          <td className="tabular-nums p-2">{formatMinor(record.gross_amount_minor)}</td>
                          <td className="tabular-nums p-2">{formatMinor(record.deductions_minor)}</td>
                          <td className="tabular-nums p-2">{formatMinor(record.calculation_snapshot?.salary_advance_deduction_minor ?? 0)}</td>
                          <td className="tabular-nums p-2 font-semibold">{formatMinor(record.net_amount_minor)}</td>
                          <td className="p-2">
                            {canViewSelectedPayslips ? (
                              <button type="button" onClick={() => downloadPayslip(record)} className="min-h-10 shrink-0 whitespace-nowrap rounded-md border border-slate-700 px-3 py-1 text-xs">View / Export PDF</button>
                            ) : (
                              <span className="text-xs text-slate-500">Available after locking</span>
                            )}
                          </td>
                          <td className="p-2">
                            <button
                              type="button"
                              disabled={!canEditSelectedPeriod}
                              onClick={() => setEditingRecord(record)}
                              className="shrink-0 whitespace-nowrap rounded-md border border-slate-700 px-2 py-1 text-xs disabled:opacity-50"
                            >
                              Correct
                            </button>
                          </td>
                        </tr>
                      ))}
                    </tbody>
                  </table>
                </div>
              </>
            )}
            {editingRecord && canEditSelectedPeriod && (
              <form onSubmit={correctPayrollRecord} className="mt-5 min-w-0 max-w-full rounded-xl border border-amber-700 p-4">
                <h3 className="font-semibold">Correct payroll record — {employeeName(editingRecord.employee_id)}</h3>
                <p className="mt-1 text-xs text-slate-400">Financial corrections are audit logged. Salary advance recovery is preserved and reduced only if corrected net pay requires it.</p>
                {editingRecord.calculation_snapshot?.salary_advance_deduction_minor > 0 && (
                  <p className="mt-1 text-xs text-amber-300">Current advance recovery: {formatMinor(editingRecord.calculation_snapshot.salary_advance_deduction_minor)}</p>
                )}
                <div className="mt-4 grid min-w-0 max-w-full gap-3 sm:grid-cols-3">
                  <label className="min-w-0 text-sm">Gross
                    <input name="grossAmount" type="number" min="0" step="0.01" required defaultValue={(editingRecord.gross_amount_minor / 100).toFixed(2)} className="mt-1 w-full min-w-0 rounded-lg border border-slate-700 bg-slate-950 px-3 py-2 tabular-nums" />
                  </label>
                  <label className="min-w-0 text-sm">Deductions
                    <input name="deductions" type="number" min="0" step="0.01" required defaultValue={(editingRecord.deductions_minor / 100).toFixed(2)} className="mt-1 w-full min-w-0 rounded-lg border border-slate-700 bg-slate-950 px-3 py-2 tabular-nums" />
                  </label>
                  <label className="min-w-0 text-sm">Overtime
                    <input name="overtime" type="number" min="0" step="0.01" required defaultValue={(editingRecord.overtime_amount_minor / 100).toFixed(2)} className="mt-1 w-full min-w-0 rounded-lg border border-slate-700 bg-slate-950 px-3 py-2 tabular-nums" />
                  </label>
                </div>
                <label className="mt-3 block min-w-0 text-sm">Correction reason
                  <textarea name="reason" required minLength="5" maxLength="500" rows="2" className="mt-1 w-full min-w-0 rounded-lg border border-slate-700 bg-slate-950 px-3 py-2" />
                </label>
                <div className="mt-3 flex min-w-0 flex-wrap gap-2">
                  <button type="submit" className="min-h-11 shrink-0 whitespace-nowrap rounded-lg bg-cyan-500 px-4 py-2 text-sm font-semibold text-slate-950">Save correction</button>
                  <button type="button" onClick={() => setEditingRecord(null)} className="min-h-11 shrink-0 whitespace-nowrap rounded-lg border border-slate-700 px-4 py-2 text-sm">Cancel</button>
                </div>
              </form>
            )}
          </section>
        </div>
      </div>
      {periodAction && (
        <div className="fixed inset-0 z-50 flex items-end justify-center bg-black/70 p-3 sm:items-center sm:p-6" onMouseDown={(event) => {
          if (event.target === event.currentTarget && !isSavingPeriodAction) setPeriodAction(null)
        }}>
          <section
            role="dialog"
            aria-modal="true"
            aria-labelledby="payroll-period-action-title"
            className="max-h-[90dvh] w-full max-w-lg overflow-y-auto rounded-2xl border border-slate-700 bg-slate-900 p-5 shadow-2xl"
          >
            <header className="sticky -top-5 z-10 -mx-5 -mt-5 flex items-start justify-between gap-3 border-b border-slate-800 bg-slate-900/95 px-5 py-4 backdrop-blur">
              <h2 id="payroll-period-action-title" className="text-xl font-semibold">
                {periodAction.action === 'UNLOCK'
                  ? 'Unlock payroll period'
                  : periodAction.action === 'ARCHIVE'
                    ? 'Archive payroll period'
                    : 'Restore archived payroll'}
              </h2>
              <button type="button" aria-label="Close payroll action" disabled={isSavingPeriodAction} onClick={() => setPeriodAction(null)} className="shrink-0 rounded-md border border-slate-700 px-2 py-1 text-sm disabled:opacity-50">✕</button>
            </header>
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
                <button type="submit" disabled={isSavingPeriodAction} aria-busy={isSavingPeriodAction} className="min-h-10 rounded-lg bg-cyan-500 px-4 py-2 text-sm font-semibold text-slate-950 disabled:opacity-50">
                  {isSavingPeriodAction ? 'Saving...' : periodAction.action === 'UNLOCK' ? 'Unlock' : periodAction.action === 'ARCHIVE' ? 'Archive' : 'Unarchive'}
                </button>
              </div>
            </form>
          </section>
        </div>
      )}
      {auditPeriod && (
        <div className="fixed inset-0 z-50 flex items-end justify-center bg-black/70 p-3 sm:items-center sm:p-6" onMouseDown={(event) => {
          if (event.target === event.currentTarget) setAuditPeriod(null)
        }}>
          <section
            role="dialog"
            aria-modal="true"
            aria-labelledby="payroll-audit-note-title"
            className="max-h-[90dvh] w-full max-w-lg overflow-y-auto rounded-2xl border border-slate-700 bg-slate-900 p-5 shadow-2xl"
          >
            <header className="sticky -top-5 z-10 -mx-5 -mt-5 flex items-start justify-between gap-3 border-b border-slate-800 bg-slate-900/95 px-5 py-4 backdrop-blur">
              <h2 id="payroll-audit-note-title" className="text-xl font-semibold">Payroll unlock audit note</h2>
              <button type="button" aria-label="Close payroll audit note" onClick={() => setAuditPeriod(null)} className="shrink-0 rounded-md border border-slate-700 px-2 py-1 text-sm">✕</button>
            </header>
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
