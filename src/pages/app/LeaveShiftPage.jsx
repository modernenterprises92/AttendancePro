import { useEffect, useState } from 'react'
import { supabase } from '../../lib/supabase'
import { useAuth } from '../../context/useAuth'

export default function LeaveShiftPage() {
  const { activeMembership, user } = useAuth()
  const companyId = activeMembership?.company_id
  const role = activeMembership?.role
  const [tab, setTab] = useState('leave')
  const [leaveTypes, setLeaveTypes] = useState([])
  const [requests, setRequests] = useState([])
  const [shifts, setShifts] = useState([])
  const [holidays, setHolidays] = useState([])
  const [error, setError] = useState('')
  const [success, setSuccess] = useState('')

  async function loadData() {
    if (!companyId) return
    setError('')
    const employee = await supabase
      .from('employees')
      .select('id')
      .eq('company_id', companyId)
      .eq('user_id', user.id)
      .maybeSingle()

    const [typeResult, requestResult, shiftResult, holidayResult] = await Promise.all([
      supabase.from('leave_types').select('id,name,code,is_paid,annual_allowance').eq('company_id', companyId).eq('is_active', true).order('name'),
      employee.data
        ? supabase.from('leave_requests').select('id,start_date,end_date,reason,status,leave_types(name)').eq('company_id', companyId).eq('employee_id', employee.data.id).order('created_at', { ascending: false })
        : supabase.from('leave_requests').select('id,employee_id,start_date,end_date,reason,status,leave_types(name)').eq('company_id', companyId).order('created_at', { ascending: false }),
      supabase.from('shifts').select('id,name,code,shift_type,start_time,end_time,grace_minutes,break_minutes,overtime_enabled,is_active').eq('company_id', companyId).order('name'),
      supabase.from('company_holidays').select('id,name,holiday_date,is_optional').eq('company_id', companyId).order('holiday_date'),
    ])

    setLeaveTypes(typeResult.data ?? [])
    setRequests(requestResult.data ?? [])
    setShifts(shiftResult.data ?? [])
    setHolidays(holidayResult.data ?? [])
  }

  useEffect(() => {
    if (!companyId) return
    supabase
      .from('employees')
      .select('id')
      .eq('company_id', companyId)
      .eq('user_id', user.id)
      .maybeSingle()
      .then(async ({ data: employee }) => {
        const [typeResult, requestResult, shiftResult, holidayResult] = await Promise.all([
          supabase.from('leave_types').select('id,name,code,is_paid,annual_allowance').eq('company_id', companyId).eq('is_active', true).order('name'),
          employee
            ? supabase.from('leave_requests').select('id,start_date,end_date,reason,status,leave_types(name)').eq('company_id', companyId).eq('employee_id', employee.id).order('created_at', { ascending: false })
            : supabase.from('leave_requests').select('id,employee_id,start_date,end_date,reason,status,leave_types(name)').eq('company_id', companyId).order('created_at', { ascending: false }),
          supabase.from('shifts').select('id,name,code,shift_type,start_time,end_time,grace_minutes,break_minutes,overtime_enabled,is_active').eq('company_id', companyId).order('name'),
          supabase.from('company_holidays').select('id,name,holiday_date,is_optional').eq('company_id', companyId).order('holiday_date'),
        ])
        setLeaveTypes(typeResult.data ?? [])
        setRequests(requestResult.data ?? [])
        setShifts(shiftResult.data ?? [])
        setHolidays(holidayResult.data ?? [])
      })
  }, [companyId, user])

  async function submitLeave(event) {
    event.preventDefault()
    setError('')
    setSuccess('')
    const form = new FormData(event.currentTarget)
    const { error: rpcError } = await supabase.rpc('submit_leave_request', {
      p_company_id: companyId,
      p_leave_type_id: form.get('leaveType'),
      p_start_date: form.get('startDate'),
      p_end_date: form.get('endDate'),
      p_reason: form.get('reason')?.toString() || null,
    })
    if (rpcError) setError(rpcError.message)
    else {
      setSuccess('Leave request submitted.')
      event.currentTarget.reset()
      await loadData()
    }
  }

  async function decide(requestId, decision) {
    setError('')
    const notes = window.prompt('Optional review note')?.trim() || null
    const { error: rpcError } = await supabase.rpc('decide_leave_request', {
      p_leave_request_id: requestId,
      p_decision: decision,
      p_notes: notes,
    })
    if (rpcError) setError(rpcError.message)
    else await loadData()
  }

  async function addShift(event) {
    event.preventDefault()
    setError('')
    const form = new FormData(event.currentTarget)
    const { error: insertError } = await supabase.from('shifts').insert({
      company_id: companyId,
      name: form.get('name')?.toString().trim(),
      code: form.get('code')?.toString().trim() || null,
      shift_type: form.get('shiftType'),
      start_time: form.get('startTime') || null,
      end_time: form.get('endTime') || null,
      grace_minutes: Number(form.get('graceMinutes') || 0),
      break_minutes: Number(form.get('breakMinutes') || 0),
      overtime_enabled: form.get('overtime') === 'on',
      is_active: true,
    })
    if (insertError) setError(insertError.message)
    else {
      event.currentTarget.reset()
      await loadData()
    }
  }

  async function addHoliday(event) {
    event.preventDefault()
    setError('')
    const form = new FormData(event.currentTarget)
    const { error: insertError } = await supabase.from('company_holidays').insert({
      company_id: companyId,
      name: form.get('name')?.toString().trim(),
      holiday_date: form.get('holidayDate'),
      is_optional: form.get('optional') === 'on',
    })
    if (insertError) setError(insertError.message)
    else {
      event.currentTarget.reset()
      await loadData()
    }
  }

  return (
    <main className="min-h-screen bg-slate-950 px-4 py-8 text-slate-100">
      <div className="mx-auto max-w-6xl">
        <p className="text-sm font-semibold uppercase tracking-widest text-cyan-400">Time and leave</p>
        <h1 className="mt-2 text-3xl font-bold">Shifts and leave</h1>
        <div className="mt-6 flex gap-2">
          {['leave', 'shifts', 'holidays'].map((item) => (
            <button key={item} type="button" onClick={() => setTab(item)} className={`rounded-lg px-4 py-2 text-sm font-semibold ${tab === item ? 'bg-cyan-500 text-slate-950' : 'border border-slate-700'}`}>
              {item[0].toUpperCase() + item.slice(1)}
            </button>
          ))}
        </div>
        {error && <div role="alert" className="mt-5 rounded-lg border border-red-800 bg-red-950/40 p-3 text-sm text-red-200">{error}</div>}
        {success && <div role="status" className="mt-5 rounded-lg border border-emerald-800 bg-emerald-950/40 p-3 text-sm text-emerald-200">{success}</div>}

        {tab === 'leave' && (
          <div className="mt-6 grid gap-6 lg:grid-cols-[0.75fr_1.25fr]">
            <section className="rounded-xl border border-slate-800 bg-slate-900 p-5">
              <h2 className="text-xl font-semibold">Apply for leave</h2>
              <form onSubmit={submitLeave} className="mt-4 space-y-3">
                <select name="leaveType" required className="w-full rounded-lg border border-slate-700 bg-slate-950 px-3 py-2.5">
                  <option value="">Leave type</option>
                  {leaveTypes.map((type) => <option key={type.id} value={type.id}>{type.name}</option>)}
                </select>
                <input name="startDate" type="date" required className="w-full rounded-lg border border-slate-700 bg-slate-950 px-3 py-2.5" />
                <input name="endDate" type="date" required className="w-full rounded-lg border border-slate-700 bg-slate-950 px-3 py-2.5" />
                <textarea name="reason" rows="3" placeholder="Reason" className="w-full rounded-lg border border-slate-700 bg-slate-950 px-3 py-2.5" />
                <button type="submit" className="w-full rounded-lg bg-cyan-500 px-4 py-2.5 font-semibold text-slate-950">Submit request</button>
              </form>
            </section>
            <section className="rounded-xl border border-slate-800 bg-slate-900 p-5">
              <h2 className="text-xl font-semibold">Leave requests</h2>
              {requests.length === 0 ? <p className="mt-4 text-sm text-slate-400">No leave requests.</p> : (
                <div className="mt-4 space-y-3">
                  {requests.map((request) => (
                    <article key={request.id} className="rounded-lg border border-slate-800 p-4">
                      <div className="flex items-center justify-between gap-3">
                        <div>
                          <p className="font-semibold">{request.leave_types?.name}</p>
                          <p className="text-sm text-slate-400">{request.start_date} to {request.end_date}</p>
                        </div>
                        <span className="rounded-full border border-slate-700 px-2 py-1 text-xs">{request.status}</span>
                      </div>
                      {role === 'COMPANY_ADMIN' || role === 'MANAGER' ? (
                        request.status === 'PENDING' && (
                          <div className="mt-3 flex gap-2">
                            <button type="button" onClick={() => decide(request.id, 'APPROVED')} className="rounded-lg bg-emerald-500 px-3 py-2 text-xs font-semibold text-slate-950">Approve</button>
                            <button type="button" onClick={() => decide(request.id, 'REJECTED')} className="rounded-lg border border-red-800 px-3 py-2 text-xs text-red-200">Reject</button>
                          </div>
                        )
                      ) : null}
                    </article>
                  ))}
                </div>
              )}
            </section>
          </div>
        )}

        {tab === 'shifts' && (
          <div className="mt-6 grid gap-6 lg:grid-cols-[0.75fr_1.25fr]">
            {role === 'COMPANY_ADMIN' && (
              <section className="rounded-xl border border-slate-800 bg-slate-900 p-5">
                <h2 className="text-xl font-semibold">Create shift</h2>
                <form onSubmit={addShift} className="mt-4 space-y-3">
                  <input name="name" required placeholder="Shift name" className="w-full rounded-lg border border-slate-700 bg-slate-950 px-3 py-2.5" />
                  <input name="code" placeholder="Code" className="w-full rounded-lg border border-slate-700 bg-slate-950 px-3 py-2.5" />
                  <select name="shiftType" className="w-full rounded-lg border border-slate-700 bg-slate-950 px-3 py-2.5">
                    <option value="FIXED">Fixed</option>
                    <option value="FLEXIBLE">Flexible</option>
                    <option value="ROTATING">Rotating</option>
                    <option value="NIGHT">Night</option>
                  </select>
                  <div className="grid grid-cols-2 gap-3">
                    <input name="startTime" type="time" className="rounded-lg border border-slate-700 bg-slate-950 px-3 py-2.5" />
                    <input name="endTime" type="time" className="rounded-lg border border-slate-700 bg-slate-950 px-3 py-2.5" />
                  </div>
                  <input name="graceMinutes" type="number" min="0" defaultValue="0" placeholder="Grace minutes" className="w-full rounded-lg border border-slate-700 bg-slate-950 px-3 py-2.5" />
                  <input name="breakMinutes" type="number" min="0" defaultValue="0" placeholder="Break minutes" className="w-full rounded-lg border border-slate-700 bg-slate-950 px-3 py-2.5" />
                  <label className="flex items-center gap-2 text-sm"><input name="overtime" type="checkbox" /> Overtime enabled</label>
                  <button type="submit" className="w-full rounded-lg bg-cyan-500 px-4 py-2.5 font-semibold text-slate-950">Create shift</button>
                </form>
              </section>
            )}
            <section className="rounded-xl border border-slate-800 bg-slate-900 p-5">
              <h2 className="text-xl font-semibold">Company shifts</h2>
              {shifts.length === 0 ? <p className="mt-4 text-sm text-slate-400">No shifts configured.</p> : (
                <div className="mt-4 grid gap-3 sm:grid-cols-2">
                  {shifts.map((shift) => (
                    <article key={shift.id} className="rounded-lg border border-slate-800 p-4">
                      <p className="font-semibold">{shift.name}</p>
                      <p className="mt-1 text-sm text-slate-400">{shift.shift_type} · {shift.start_time || '--'} to {shift.end_time || '--'}</p>
                      <p className="mt-1 text-xs text-slate-500">Grace {shift.grace_minutes}m · Break {shift.break_minutes}m</p>
                    </article>
                  ))}
                </div>
              )}
            </section>
          </div>
        )}

        {tab === 'holidays' && (
          <div className="mt-6 grid gap-6 lg:grid-cols-[0.75fr_1.25fr]">
            {role === 'COMPANY_ADMIN' && (
              <section className="rounded-xl border border-slate-800 bg-slate-900 p-5">
                <h2 className="text-xl font-semibold">Add holiday</h2>
                <form onSubmit={addHoliday} className="mt-4 space-y-3">
                  <input name="name" required placeholder="Holiday name" className="w-full rounded-lg border border-slate-700 bg-slate-950 px-3 py-2.5" />
                  <input name="holidayDate" type="date" required className="w-full rounded-lg border border-slate-700 bg-slate-950 px-3 py-2.5" />
                  <label className="flex items-center gap-2 text-sm"><input name="optional" type="checkbox" /> Optional holiday</label>
                  <button type="submit" className="w-full rounded-lg bg-cyan-500 px-4 py-2.5 font-semibold text-slate-950">Add holiday</button>
                </form>
              </section>
            )}
            <section className="rounded-xl border border-slate-800 bg-slate-900 p-5">
              <h2 className="text-xl font-semibold">Company holidays</h2>
              {holidays.length === 0 ? <p className="mt-4 text-sm text-slate-400">No holidays configured.</p> : (
                <div className="mt-4 grid gap-3 sm:grid-cols-2 lg:grid-cols-3">
                  {holidays.map((holiday) => (
                    <article key={holiday.id} className="rounded-lg border border-slate-800 p-4">
                      <p className="font-semibold">{holiday.name}</p>
                      <p className="mt-1 text-sm text-slate-400">{holiday.holiday_date}</p>
                    </article>
                  ))}
                </div>
              )}
            </section>
          </div>
        )}
      </div>
    </main>
  )
}
