import { useEffect, useState } from 'react'
import { supabase } from '../../lib/supabase'
import { formatMinor, formatMinorForPdf } from '../../lib/formatCurrency'
import { useAuth } from '../../context/useAuth'

export default function MyPayslipsPage() {
  const { activeMembership, user } = useAuth()
  const companyId = activeMembership?.company_id
  const [employee, setEmployee] = useState(null)
  const [slips, setSlips] = useState([])
  const [loading, setLoading] = useState(true)
  const [error, setError] = useState('')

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

  return (
    <main className="min-h-[100dvh] bg-slate-950 px-4 pt-[max(2rem,env(safe-area-inset-top))] pb-[max(2rem,env(safe-area-inset-bottom))] text-slate-100">
      <div className="mx-auto max-w-4xl">
        <p className="text-sm font-semibold uppercase tracking-widest text-cyan-400">My payroll</p>
        <h1 className="mt-2 text-3xl font-bold">My payslips</h1>
        <p className="mt-2 text-sm text-slate-400">Payslip PDFs become available after your Company Admin locks the payroll period.</p>
        {error && <div role="alert" className="mt-5 rounded-lg border border-red-800 bg-red-950/40 p-3 text-sm text-red-200">{error}</div>}
        {loading ? (
          <p role="status" className="mt-6 text-sm text-slate-400">Loading your payroll records...</p>
        ) : error ? null : slips.length === 0 ? (
          <section className="mt-6 rounded-xl border border-slate-800 bg-slate-900 p-5">
            <p className="text-sm text-slate-300">No payroll records have been generated for you yet. Ask the Company Admin to add your salary structure, create a matching payroll period, and calculate payroll.</p>
          </section>
        ) : (
          <div className="mt-6 space-y-3">
            {slips.map((slip) => (
              <article key={slip.id} className="flex flex-wrap items-center justify-between gap-4 rounded-xl border border-slate-800 bg-slate-900 p-5">
                <div>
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
                  <button type="button" onClick={() => downloadPayslip(slip)} className="rounded-lg bg-cyan-500 px-4 py-2.5 text-sm font-semibold text-slate-950">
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
