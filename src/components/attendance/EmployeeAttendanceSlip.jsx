import { useEffect, useState } from 'react'
import { supabase } from '../../lib/supabase'

function currentMonth() {
  const now = new Date()
  return `${now.getFullYear()}-${String(now.getMonth() + 1).padStart(2, '0')}`
}

function monthEnd(month) {
  const [year, monthNumber] = month.split('-').map(Number)
  return new Date(Date.UTC(year, monthNumber, 0)).toISOString().slice(0, 10)
}

function formatTime(value, timeZone) {
  return value
    ? new Intl.DateTimeFormat('en-IN', {
        timeZone,
        hour: '2-digit',
        minute: '2-digit',
      }).format(new Date(value))
    : '-'
}

export default function EmployeeAttendanceSlip({ companyId, employeeId, timeZone = 'Asia/Kolkata' }) {
  const [month, setMonth] = useState(currentMonth)
  const [employee, setEmployee] = useState(null)
  const [records, setRecords] = useState([])
  const [loading, setLoading] = useState(true)
  const [error, setError] = useState('')

  useEffect(() => {
    let active = true

    async function loadMonth() {
      if (!companyId || !employeeId || !month) {
        setEmployee(null)
        setRecords([])
        setLoading(false)
        return
      }

      setLoading(true)
      setError('')
      setEmployee(null)
      setRecords([])
      const monthStart = `${month}-01`
      const [employeeResult, recordsResult] = await Promise.all([
        supabase
          .from('employees')
          .select('id,employee_code,full_name')
          .eq('company_id', companyId)
          .eq('id', employeeId)
          .maybeSingle(),
        supabase
          .from('attendance_records')
          .select('attendance_date,status,check_in_at,check_out_at')
          .eq('company_id', companyId)
          .eq('employee_id', employeeId)
          .gte('attendance_date', monthStart)
          .lte('attendance_date', monthEnd(month))
          .order('attendance_date', { ascending: true }),
      ])

      if (!active) return
      const readErrors = [employeeResult.error, recordsResult.error].filter(Boolean)
      if (readErrors.length) {
        setError(readErrors.map((readError) => readError.message).join(' '))
      } else {
        setEmployee(employeeResult.data)
        setRecords(recordsResult.data ?? [])
      }
      setLoading(false)
    }

    loadMonth()
    return () => {
      active = false
    }
  }, [companyId, employeeId, month])

  async function downloadAttendanceSlip() {
    if (!employee || records.length === 0) return
    const [{ jsPDF }, { default: autoTable }] = await Promise.all([
      import('jspdf'),
      import('jspdf-autotable'),
    ])
    const doc = new jsPDF()
    const monthLabel = new Intl.DateTimeFormat('en', { month: 'long', year: 'numeric' })
      .format(new Date(`${month}-01T00:00:00`))
    const totals = records.reduce((counts, record) => {
      counts[record.status] = (counts[record.status] || 0) + 1
      return counts
    }, {})

    doc.setFontSize(18)
    doc.text('Attendance Pro Enterprise - Attendance Statement', 14, 18)
    doc.setFontSize(10)
    doc.text(`Employee: ${employee.full_name || 'Employee'} · ${employee.employee_code || ''}`, 14, 27)
    doc.text(`Month: ${monthLabel} · Company timezone: ${timeZone}`, 14, 34)
    const summaryLines = doc.splitTextToSize(
      `Recorded days: ${records.length} · ${Object.entries(totals).map(([status, count]) => `${status}: ${count}`).join(' · ')}`,
      180,
    )
    doc.text(summaryLines, 14, 41)
    const noteY = 41 + summaryLines.length * 5
    const noteLines = doc.splitTextToSize(
      'Only saved attendance records are listed; dates without a record are not inferred as absences.',
      180,
    )
    doc.text(noteLines, 14, noteY)
    autoTable(doc, {
      startY: noteY + noteLines.length * 5 + 2,
      head: [['Date', 'Status', 'Check-in', 'Check-out']],
      body: records.map((record) => [
        record.attendance_date,
        record.status,
        formatTime(record.check_in_at, timeZone),
        formatTime(record.check_out_at, timeZone),
      ]),
    })
    doc.save(`attendance-${month}.pdf`)
  }

  return (
    <section className="mt-6 min-w-0 rounded-xl border border-slate-800 bg-slate-900 p-4 sm:p-5">
      <div className="flex flex-wrap items-end justify-between gap-3">
        <div>
          <h2 className="text-xl font-semibold">Monthly attendance statement</h2>
          <p className="mt-1 text-sm text-slate-400">Download your recorded attendance entries as a PDF.</p>
        </div>
        <label className="text-sm">Month
          <input
            type="month"
            value={month}
            onChange={(event) => setMonth(event.target.value)}
            className="mt-1 block min-h-11 w-full rounded-lg border border-slate-700 bg-slate-950 px-3 py-2 sm:w-auto"
          />
        </label>
      </div>
      {error && <p role="alert" className="mt-4 text-sm text-red-300">{error}</p>}
      {loading ? (
        <p role="status" className="mt-4 text-sm text-slate-400">Loading attendance records...</p>
      ) : error ? null : records.length === 0 ? (
        <p className="mt-4 text-sm text-slate-400">No attendance records for this month; there is no PDF to download.</p>
      ) : (
        <div className="mt-4 flex flex-wrap items-center justify-between gap-3">
          <p className="text-sm text-slate-300">{records.length} recorded attendance day(s).</p>
          <button type="button" onClick={downloadAttendanceSlip} className="min-h-11 w-full rounded-lg bg-cyan-500 px-4 py-2.5 text-sm font-semibold text-slate-950 sm:w-auto">
            Download attendance PDF
          </button>
        </div>
      )}
    </section>
  )
}
