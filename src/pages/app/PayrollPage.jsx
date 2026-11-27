import { useEffect, useState } from 'react'
import { supabase } from '../../lib/supabase'
import { useAuth } from '../../context/useAuth'

export default function PayrollPage() {
  const { activeMembership } = useAuth()
  const companyId = activeMembership?.company_id
  const [periods, setPeriods] = useState([])
  const [employees, setEmployees] = useState([])
  const [selectedPeriod, setSelectedPeriod] = useState('')
  const [records, setRecords] = useState([])
  const [error, setError] = useState('')
  const [success, setSuccess] = useState('')

  async function loadData() {
    if (!companyId) return
    setError('')
    const [periodResult, employeeResult] = await Promise.all([
      supabase.from('payroll_periods').select('id,period_start,period_end,status,locked_at').eq('company_id', companyId).order('period_start', { ascending: false }),
      supabase.from('employees').select('id,employee_code,full_name,email,employment_status').eq('company_id', companyId).eq('employment_status', 'ACTIVE').order('full_name'),
    ])
    setPeriods(periodResult.data ?? [])
    setEmployees(employeeResult.data ?? [])
  }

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
    if (!companyId) return
    Promise.all([
      supabase.from('payroll_periods').select('id,period_start,period_end,status,locked_at').eq('company_id', companyId).order('period_start', { ascending: false }),
      supabase.from('employees').select('id,employee_code,full_name,email,employment_status').eq('company_id', companyId).eq('employment_status', 'ACTIVE').order('full_name'),
    ]).then(([periodResult, employeeResult]) => {
      setPeriods(periodResult.data ?? [])
      setEmployees(employeeResult.data ?? [])
    })
  }, [companyId])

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
      event.currentTarget.reset()
      await loadData()
    }
  }

  async function calculate() {
    if (!selectedPeriod) return
    setError('')
    setSuccess('')
    const { data, error: rpcError } = await supabase.rpc('calculate_payroll', {
      p_company_id: companyId,
      p_payroll_period_id: selectedPeriod,
    })
    if (rpcError) setError(rpcError.message)
    else {
      setSuccess(`Calculated ${data} payroll records.`)
      await loadData()
      await loadRecords(selectedPeriod)
    }
  }

  async function lockPeriod() {
    if (!selectedPeriod) return
    setError('')
    setSuccess('')
    const { error: rpcError } = await supabase.rpc('lock_payroll_period', {
      p_company_id: companyId,
      p_payroll_period_id: selectedPeriod,
    })
    if (rpcError) setError(rpcError.message)
    else {
      setSuccess('Payroll period locked.')
      await loadData()
    }
  }

  async function addSalary(event) {
    event.preventDefault()
    setError('')
    const form = new FormData(event.currentTarget)
    const amount = Number(form.get('baseAmount') || 0)
    const { error: insertError } = await supabase.from('salary_structures').insert({
      company_id: companyId,
      employee_id: form.get('employeeId'),
      base_amount_minor: Math.round(amount * 100),
      currency: 'INR',
      effective_from: form.get('effectiveFrom'),
      effective_to: null,
      is_locked: false,
    })
    if (insertError) setError(insertError.message)
    else {
      setSuccess('Salary structure saved.')
      event.currentTarget.reset()
    }
  }

  function formatMinor(amount) {
    return new Intl.NumberFormat('en-IN', { style: 'currency', currency: 'INR' }).format((amount || 0) / 100)
  }

  function employeeName(employeeId) {
    return employees.find((employee) => employee.id === employeeId)?.full_name ?? 'Employee'
  }

  async function downloadPayslip(record) {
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
    autoTable(doc, {
      startY: 42,
      head: [['Item', 'Amount']],
      body: [
        ['Gross pay', formatMinor(record.gross_amount_minor)],
        ['Deductions', formatMinor(record.deductions_minor)],
        ['Overtime', formatMinor(record.overtime_amount_minor)],
        ['Net pay', formatMinor(record.net_amount_minor)],
      ],
    })
    doc.save(`payslip-${record.employee_id}-${selectedPeriod}.pdf`)
  }

  return (
    <main className="min-h-screen bg-slate-950 px-4 py-8 text-slate-100">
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
            <form onSubmit={addSalary} className="mt-4 space-y-3">
              <select name="employeeId" required className="w-full rounded-lg border border-slate-700 bg-slate-950 px-3 py-2.5">
                <option value="">Employee</option>
                {employees.map((employee) => <option key={employee.id} value={employee.id}>{employee.full_name}</option>)}
              </select>
              <input name="baseAmount" type="number" min="0" step="0.01" required placeholder="Monthly base amount" className="w-full rounded-lg border border-slate-700 bg-slate-950 px-3 py-2.5" />
              <input name="effectiveFrom" type="date" required className="w-full rounded-lg border border-slate-700 bg-slate-950 px-3 py-2.5" />
              <button type="submit" className="w-full rounded-lg border border-cyan-700 px-4 py-2.5 font-semibold text-cyan-300">Save salary</button>
            </form>
          </section>

          <section className="rounded-xl border border-slate-800 bg-slate-900 p-5">
            <div className="flex flex-wrap items-center justify-between gap-3">
              <h2 className="text-xl font-semibold">Payroll records</h2>
              <select value={selectedPeriod} onChange={(event) => {
                setSelectedPeriod(event.target.value)
                setRecords([])
              }} className="max-w-full rounded-lg border border-slate-700 bg-slate-950 px-3 py-2">
                <option value="">Select period</option>
                {periods.map((period) => (
                  <option key={period.id} value={period.id}>{period.period_start} to {period.period_end} · {period.status}</option>
                ))}
              </select>
            </div>
            {selectedPeriod && (
              <div className="mt-4 flex gap-2">
                <button type="button" onClick={calculate} className="rounded-lg bg-cyan-500 px-3 py-2 text-sm font-semibold text-slate-950">Calculate</button>
                <button type="button" onClick={lockPeriod} className="rounded-lg border border-amber-700 px-3 py-2 text-sm text-amber-300">Lock period</button>
              </div>
            )}
            {records.length === 0 ? <p className="mt-5 text-sm text-slate-400">No payroll records.</p> : (
              <div className="mt-5 overflow-x-auto">
                <table className="w-full text-left text-sm">
                  <thead className="text-slate-400">
                    <tr><th className="p-2">Employee</th><th className="p-2">Gross</th><th className="p-2">Deductions</th><th className="p-2">Net</th><th className="p-2">Payslip</th></tr>
                  </thead>
                  <tbody>
                    {records.map((record) => (
                      <tr key={record.id} className="border-t border-slate-800">
                        <td className="p-2">{employeeName(record.employee_id)}</td>
                        <td className="p-2">{formatMinor(record.gross_amount_minor)}</td>
                        <td className="p-2">{formatMinor(record.deductions_minor)}</td>
                        <td className="p-2 font-semibold">{formatMinor(record.net_amount_minor)}</td>
                        <td className="p-2">
                          <button type="button" onClick={() => downloadPayslip(record)} className="rounded-md border border-slate-700 px-2 py-1 text-xs">PDF</button>
                        </td>
                      </tr>
                    ))}
                  </tbody>
                </table>
              </div>
            )}
          </section>
        </div>
      </div>
    </main>
  )
}
