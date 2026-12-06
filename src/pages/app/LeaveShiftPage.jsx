import { useCallback, useEffect, useState } from 'react'
import { supabase } from '../../lib/supabase'
import { useAuth } from '../../context/useAuth'

export default function LeaveShiftPage() {
  const { activeMembership, user } = useAuth()
  const companyId = activeMembership?.company_id
  const role = activeMembership?.role
  const [tab, setTab] = useState('leave')
  const [leaveTypes, setLeaveTypes] = useState([])
  const [requests, setRequests] = useState([])
  const [requestEmployees, setRequestEmployees] = useState({})
  const [shifts, setShifts] = useState([])
  const [holidays, setHolidays] = useState([])
  const [employeeId, setEmployeeId] = useState(null)
  const [editingRequest, setEditingRequest] = useState(null)
  const [editingShift, setEditingShift] = useState(null)
  const [editingHoliday, setEditingHoliday] = useState(null)
  const [editingLeaveType, setEditingLeaveType] = useState(null)
  const [error, setError] = useState('')
  const [success, setSuccess] = useState('')

  const loadData = useCallback(async () => {
    if (!companyId || !user) return
    setError('')
    setRequests([])
    setRequestEmployees({})
    const employee = await supabase
      .from('employees')
      .select('id')
      .eq('company_id', companyId)
      .eq('user_id', user.id)
      .maybeSingle()
    if (employee.error) {
      setError(employee.error.message)
      return
    }
    setEmployeeId(employee.data?.id ?? null)

    const canReviewLeaveRequests = role === 'COMPANY_ADMIN' || role === 'MANAGER'
    const [typeResult, requestResult, shiftResult, holidayResult] = await Promise.all([
      supabase.from('leave_types').select('id,name,code,is_paid,annual_allowance,is_active').eq('company_id', companyId).order('name'),
      canReviewLeaveRequests
        ? supabase.from('leave_requests').select('id,employee_id,leave_type_id,start_date,end_date,reason,status,leave_types(name)').eq('company_id', companyId).order('created_at', { ascending: false })
        : employee.data
          ? supabase.from('leave_requests').select('id,employee_id,leave_type_id,start_date,end_date,reason,status,leave_types(name)').eq('company_id', companyId).eq('employee_id', employee.data.id).order('created_at', { ascending: false })
          : Promise.resolve({ data: [], error: null }),
      supabase.from('shifts').select('id,name,code,shift_type,start_time,end_time,grace_minutes,break_minutes,overtime_enabled,is_active').eq('company_id', companyId).order('name'),
      supabase.from('company_holidays').select('id,name,holiday_date,is_optional').eq('company_id', companyId).order('holiday_date'),
    ])

    setLeaveTypes(typeResult.data ?? [])
    const leaveRequests = requestResult.data ?? []
    setRequests(leaveRequests)
    setShifts(shiftResult.data ?? [])
    setHolidays(holidayResult.data ?? [])
    const readErrors = [typeResult.error, requestResult.error, shiftResult.error, holidayResult.error].filter(Boolean)

    if (canReviewLeaveRequests && leaveRequests.length > 0) {
      const employeeIds = [...new Set(leaveRequests.map((request) => request.employee_id))]
      const employeesResult = await supabase
        .from('employees')
        .select('id,employee_code,full_name')
        .eq('company_id', companyId)
        .in('id', employeeIds)
      if (employeesResult.error) readErrors.push(employeesResult.error)
      else {
        const employeesById = {}
        for (const employeeRecord of employeesResult.data ?? []) {
          employeesById[employeeRecord.id] = employeeRecord
        }
        setRequestEmployees(employeesById)
      }
    }

    if (readErrors.length) setError(readErrors.map((readError) => readError.message).join(' '))
  }, [companyId, role, user])

  useEffect(() => {
    // Load remotely sourced records after the component mounts.
    // oxlint-disable-next-line react/set-state-in-effect
    loadData()
  }, [loadData])

  async function submitLeave(event) {
    event.preventDefault()
    const formElement = event.currentTarget
    setError('')
    setSuccess('')
    const form = new FormData(event.currentTarget)
    const args = {
      p_leave_type_id: form.get('leaveType'),
      p_start_date: form.get('startDate'),
      p_end_date: form.get('endDate'),
      p_reason: form.get('reason')?.toString() || null,
    }
    const { error: rpcError } = editingRequest
      ? await supabase.rpc('update_leave_request', {
          p_leave_request_id: editingRequest.id,
          ...args,
        })
      : await supabase.rpc('submit_leave_request', {
          p_company_id: companyId,
          ...args,
        })
    if (rpcError) setError(rpcError.message)
    else {
      setSuccess(editingRequest ? 'Leave request updated.' : 'Leave request submitted.')
      setEditingRequest(null)
      formElement.reset()
      await loadData()
    }
  }

  async function deleteLeaveRequest(request) {
    if (!window.confirm('Permanently delete this pending leave request? This cannot be undone.')) return
    setError('')
    setSuccess('')
    const { error: deleteError } = await supabase.rpc('delete_leave_request', {
      p_leave_request_id: request.id,
    })
    if (deleteError) setError(deleteError.message)
    else {
      setSuccess('Leave request permanently deleted.')
      if (editingRequest?.id === request.id) setEditingRequest(null)
      await loadData()
    }
  }

  async function saveLeaveType(event) {
    event.preventDefault()
    const formElement = event.currentTarget
    const form = new FormData(formElement)
    setError('')
    setSuccess('')
    const values = {
      name: form.get('name')?.toString().trim(),
      code: form.get('code')?.toString().trim().toUpperCase(),
      is_paid: form.get('isPaid') === 'on',
      annual_allowance: Number(form.get('annualAllowance') || 0),
      is_active: form.get('active') === 'on',
    }
    const { error: saveError } = editingLeaveType
      ? await supabase.from('leave_types').update(values).eq('id', editingLeaveType.id).eq('company_id', companyId)
      : await supabase.from('leave_types').insert({ ...values, company_id: companyId })
    if (saveError) setError(saveError.message)
    else {
      setSuccess(editingLeaveType ? 'Leave type updated.' : 'Leave type added.')
      setEditingLeaveType(null)
      formElement.reset()
      await loadData()
    }
  }

  async function deleteLeaveType(type) {
    if (!window.confirm(`Permanently delete leave type "${type.name}"? Types with leave or balance history are protected.`)) return
    setError('')
    setSuccess('')
    const { error: deleteError } = await supabase.rpc('delete_leave_type_if_unused', {
      p_company_id: companyId,
      p_leave_type_id: type.id,
    })
    if (deleteError) setError(deleteError.message)
    else {
      setSuccess('Leave type permanently deleted.')
      if (editingLeaveType?.id === type.id) setEditingLeaveType(null)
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
    const formElement = event.currentTarget
    setError('')
    setSuccess('')
    const form = new FormData(event.currentTarget)
    const values = {
      name: form.get('name')?.toString().trim(),
      code: form.get('code')?.toString().trim() || null,
      shift_type: form.get('shiftType'),
      start_time: form.get('startTime') || null,
      end_time: form.get('endTime') || null,
      grace_minutes: Number(form.get('graceMinutes') || 0),
      break_minutes: Number(form.get('breakMinutes') || 0),
      overtime_enabled: form.get('overtime') === 'on',
    }
    const { error: saveError } = editingShift
      ? await supabase.from('shifts').update(values).eq('id', editingShift.id).eq('company_id', companyId)
      : await supabase.from('shifts').insert({ ...values, company_id: companyId, is_active: true })
    if (saveError) setError(saveError.message)
    else {
      setSuccess(editingShift ? 'Shift updated.' : 'Shift created.')
      setEditingShift(null)
      formElement.reset()
      await loadData()
    }
  }

  async function deleteShift(shift) {
    if (!window.confirm(`Permanently delete shift "${shift.name}"? This action cannot be undone.`)) return
    setError('')
    setSuccess('')
    const { error: deleteError } = await supabase.rpc('delete_shift_if_unassigned', {
      p_company_id: companyId,
      p_shift_id: shift.id,
    })
    if (deleteError) setError(deleteError.message)
    else {
      setSuccess('Shift permanently deleted.')
      if (editingShift?.id === shift.id) setEditingShift(null)
      await loadData()
    }
  }

  async function addHoliday(event) {
    event.preventDefault()
    const formElement = event.currentTarget
    setError('')
    setSuccess('')
    const form = new FormData(event.currentTarget)
    const values = {
      name: form.get('name')?.toString().trim(),
      holiday_date: form.get('holidayDate'),
      is_optional: form.get('optional') === 'on',
    }
    const { error: saveError } = editingHoliday
      ? await supabase.from('company_holidays').update(values).eq('id', editingHoliday.id).eq('company_id', companyId)
      : await supabase.from('company_holidays').insert({ ...values, company_id: companyId })
    if (saveError) setError(saveError.message)
    else {
      setSuccess(editingHoliday ? 'Holiday updated.' : 'Holiday added.')
      setEditingHoliday(null)
      formElement.reset()
      await loadData()
    }
  }

  async function deleteHoliday(holiday) {
    if (!window.confirm(`Permanently delete holiday "${holiday.name}"? This action cannot be undone.`)) return
    setError('')
    setSuccess('')
    const { error: deleteError } = await supabase
      .from('company_holidays')
      .delete()
      .eq('id', holiday.id)
      .eq('company_id', companyId)
    if (deleteError) setError(deleteError.message)
    else {
      setSuccess('Holiday permanently deleted.')
      if (editingHoliday?.id === holiday.id) setEditingHoliday(null)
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
            <button key={item} type="button" onClick={() => {
              setTab(item)
              setEditingRequest(null)
              setEditingShift(null)
              setEditingHoliday(null)
              setEditingLeaveType(null)
            }} className={`rounded-lg px-4 py-2 text-sm font-semibold ${tab === item ? 'bg-cyan-500 text-slate-950' : 'border border-slate-700'}`}>
              {item[0].toUpperCase() + item.slice(1)}
            </button>
          ))}
        </div>
        {error && <div role="alert" className="mt-5 rounded-lg border border-red-800 bg-red-950/40 p-3 text-sm text-red-200">{error}</div>}
        {success && <div role="status" className="mt-5 rounded-lg border border-emerald-800 bg-emerald-950/40 p-3 text-sm text-emerald-200">{success}</div>}

        {tab === 'leave' && (
          <div className="mt-6 grid gap-6 lg:grid-cols-[0.75fr_1.25fr]">
            <section className="rounded-xl border border-slate-800 bg-slate-900 p-5">
              <h2 className="text-xl font-semibold">{editingRequest ? 'Edit leave request' : 'Apply for leave'}</h2>
              <form key={editingRequest?.id ?? 'new-leave'} onSubmit={submitLeave} className="mt-4 space-y-3">
                <select name="leaveType" required defaultValue={editingRequest?.leave_type_id ?? ''} className="w-full rounded-lg border border-slate-700 bg-slate-950 px-3 py-2.5">
                  <option value="">Leave type</option>
                  {leaveTypes.filter((type) => type.is_active).map((type) => <option key={type.id} value={type.id}>{type.name}</option>)}
                </select>
                <input name="startDate" type="date" required defaultValue={editingRequest?.start_date ?? ''} className="w-full rounded-lg border border-slate-700 bg-slate-950 px-3 py-2.5" />
                <input name="endDate" type="date" required defaultValue={editingRequest?.end_date ?? ''} className="w-full rounded-lg border border-slate-700 bg-slate-950 px-3 py-2.5" />
                <textarea name="reason" rows="3" defaultValue={editingRequest?.reason ?? ''} placeholder="Reason" className="w-full rounded-lg border border-slate-700 bg-slate-950 px-3 py-2.5" />
                <button type="submit" className="w-full rounded-lg bg-cyan-500 px-4 py-2.5 font-semibold text-slate-950">{editingRequest ? 'Save changes' : 'Submit request'}</button>
                {editingRequest && (
                  <button type="button" onClick={() => setEditingRequest(null)} className="w-full rounded-lg border border-slate-700 px-4 py-2 text-sm">
                    Cancel edit
                  </button>
                )}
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
                          {(role === 'COMPANY_ADMIN' || role === 'MANAGER') && (
                            <p className="mt-1 text-sm text-cyan-300">
                              Requested by: {requestEmployees[request.employee_id]?.full_name || 'Employee record unavailable'}
                              {requestEmployees[request.employee_id]?.employee_code && ` · ${requestEmployees[request.employee_id].employee_code}`}
                            </p>
                          )}
                        </div>
                        <span className="rounded-full border border-slate-700 px-2 py-1 text-xs">{request.status}</span>
                      </div>
                      {role === 'COMPANY_ADMIN' || role === 'MANAGER' ? (
                        request.status === 'PENDING' && (
                          <div className="mt-3 flex gap-2">
                            <button type="button" onClick={() => setEditingRequest(request)} className="rounded-lg border border-slate-700 px-3 py-2 text-xs">Edit</button>
                            <button type="button" onClick={() => deleteLeaveRequest(request)} className="rounded-lg border border-red-800 px-3 py-2 text-xs text-red-300">Delete</button>
                            <button type="button" onClick={() => decide(request.id, 'APPROVED')} className="rounded-lg bg-emerald-500 px-3 py-2 text-xs font-semibold text-slate-950">Approve</button>
                            <button type="button" onClick={() => decide(request.id, 'REJECTED')} className="rounded-lg border border-red-800 px-3 py-2 text-xs text-red-200">Reject</button>
                          </div>
                        )
                      ) : request.status === 'PENDING' && request.employee_id === employeeId ? (
                        <div className="mt-3 flex gap-2">
                          <button type="button" onClick={() => setEditingRequest(request)} className="rounded-lg border border-slate-700 px-3 py-2 text-xs">Edit</button>
                          <button type="button" onClick={() => deleteLeaveRequest(request)} className="rounded-lg border border-red-800 px-3 py-2 text-xs text-red-300">Delete</button>
                        </div>
                      ) : null}
                    </article>
                  ))}
                </div>
              )}
            </section>
          </div>
        )}

        {tab === 'leave' && role === 'COMPANY_ADMIN' && (
          <section className="mt-6 rounded-xl border border-slate-800 bg-slate-900 p-5">
            <h2 className="text-xl font-semibold">{editingLeaveType ? 'Edit leave type' : 'Leave types'}</h2>
            <form key={editingLeaveType?.id ?? 'new-leave-type'} onSubmit={saveLeaveType} className="mt-4 grid gap-3 sm:grid-cols-2 lg:grid-cols-5">
              <input name="name" required defaultValue={editingLeaveType?.name ?? ''} placeholder="Leave type name" className="rounded-lg border border-slate-700 bg-slate-950 px-3 py-2.5" />
              <input name="code" required defaultValue={editingLeaveType?.code ?? ''} placeholder="Code" className="rounded-lg border border-slate-700 bg-slate-950 px-3 py-2.5" />
              <input name="annualAllowance" type="number" min="0" step="0.5" required defaultValue={editingLeaveType?.annual_allowance ?? 0} placeholder="Annual allowance" className="rounded-lg border border-slate-700 bg-slate-950 px-3 py-2.5" />
              <label className="flex items-center gap-2 text-sm"><input name="isPaid" type="checkbox" defaultChecked={editingLeaveType?.is_paid ?? false} /> Paid</label>
              <label className="flex items-center gap-2 text-sm"><input name="active" type="checkbox" defaultChecked={editingLeaveType?.is_active ?? true} /> Active</label>
              <button type="submit" className="rounded-lg bg-cyan-500 px-4 py-2.5 text-sm font-semibold text-slate-950">{editingLeaveType ? 'Save changes' : 'Add leave type'}</button>
              {editingLeaveType && <button type="button" onClick={() => setEditingLeaveType(null)} className="rounded-lg border border-slate-700 px-4 py-2.5 text-sm">Cancel</button>}
            </form>
            <div className="mt-4 space-y-2">
              {leaveTypes.map((type) => (
                <article key={type.id} className="flex flex-wrap items-center justify-between gap-3 rounded-lg border border-slate-800 p-3">
                  <div>
                    <p className="font-medium">{type.name} <span className="text-xs text-slate-400">({type.code})</span></p>
                    <p className="text-xs text-slate-400">{type.is_paid ? 'Paid' : 'Unpaid'} · {type.annual_allowance} days · {type.is_active ? 'Active' : 'Inactive'}</p>
                  </div>
                  <div className="flex gap-2">
                    <button type="button" onClick={() => setEditingLeaveType(type)} className="rounded-md border border-slate-700 px-2 py-1 text-xs">Edit</button>
                    <button type="button" onClick={() => deleteLeaveType(type)} className="rounded-md border border-red-800 px-2 py-1 text-xs text-red-300">Delete</button>
                  </div>
                </article>
              ))}
            </div>
          </section>
        )}

        {tab === 'shifts' && (
          <div className="mt-6 grid gap-6 lg:grid-cols-[0.75fr_1.25fr]">
            {role === 'COMPANY_ADMIN' && (
              <section className="rounded-xl border border-slate-800 bg-slate-900 p-5">
                <h2 className="text-xl font-semibold">{editingShift ? 'Edit shift' : 'Create shift'}</h2>
                <form key={editingShift?.id ?? 'new-shift'} onSubmit={addShift} className="mt-4 space-y-3">
                  <input name="name" required defaultValue={editingShift?.name ?? ''} placeholder="Shift name" className="w-full rounded-lg border border-slate-700 bg-slate-950 px-3 py-2.5" />
                  <input name="code" defaultValue={editingShift?.code ?? ''} placeholder="Code" className="w-full rounded-lg border border-slate-700 bg-slate-950 px-3 py-2.5" />
                  <select name="shiftType" defaultValue={editingShift?.shift_type ?? 'FIXED'} className="w-full rounded-lg border border-slate-700 bg-slate-950 px-3 py-2.5">
                    <option value="FIXED">Fixed</option>
                    <option value="FLEXIBLE">Flexible</option>
                    <option value="ROTATING">Rotating</option>
                    <option value="NIGHT">Night</option>
                  </select>
                  <div className="grid grid-cols-2 gap-3">
                    <input name="startTime" type="time" defaultValue={editingShift?.start_time ?? ''} className="rounded-lg border border-slate-700 bg-slate-950 px-3 py-2.5" />
                    <input name="endTime" type="time" defaultValue={editingShift?.end_time ?? ''} className="rounded-lg border border-slate-700 bg-slate-950 px-3 py-2.5" />
                  </div>
                  <input name="graceMinutes" type="number" min="0" defaultValue={editingShift?.grace_minutes ?? 0} placeholder="Grace minutes" className="w-full rounded-lg border border-slate-700 bg-slate-950 px-3 py-2.5" />
                  <input name="breakMinutes" type="number" min="0" defaultValue={editingShift?.break_minutes ?? 0} placeholder="Break minutes" className="w-full rounded-lg border border-slate-700 bg-slate-950 px-3 py-2.5" />
                  <label className="flex items-center gap-2 text-sm"><input name="overtime" type="checkbox" defaultChecked={editingShift?.overtime_enabled ?? false} /> Overtime enabled</label>
                  <button type="submit" className="w-full rounded-lg bg-cyan-500 px-4 py-2.5 font-semibold text-slate-950">{editingShift ? 'Save changes' : 'Create shift'}</button>
                  {editingShift && <button type="button" onClick={() => setEditingShift(null)} className="w-full rounded-lg border border-slate-700 px-4 py-2 text-sm">Cancel edit</button>}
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
                      {role === 'COMPANY_ADMIN' && (
                        <div className="mt-3 flex gap-2">
                          <button type="button" onClick={() => setEditingShift(shift)} className="rounded-lg border border-slate-700 px-3 py-2 text-xs">Edit</button>
                          <button type="button" onClick={() => deleteShift(shift)} className="rounded-lg border border-red-800 px-3 py-2 text-xs text-red-300">Delete</button>
                        </div>
                      )}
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
                <h2 className="text-xl font-semibold">{editingHoliday ? 'Edit holiday' : 'Add holiday'}</h2>
                <form key={editingHoliday?.id ?? 'new-holiday'} onSubmit={addHoliday} className="mt-4 space-y-3">
                  <input name="name" required defaultValue={editingHoliday?.name ?? ''} placeholder="Holiday name" className="w-full rounded-lg border border-slate-700 bg-slate-950 px-3 py-2.5" />
                  <input name="holidayDate" type="date" required defaultValue={editingHoliday?.holiday_date ?? ''} className="w-full rounded-lg border border-slate-700 bg-slate-950 px-3 py-2.5" />
                  <label className="flex items-center gap-2 text-sm"><input name="optional" type="checkbox" defaultChecked={editingHoliday?.is_optional ?? false} /> Optional holiday</label>
                  <button type="submit" className="w-full rounded-lg bg-cyan-500 px-4 py-2.5 font-semibold text-slate-950">{editingHoliday ? 'Save changes' : 'Add holiday'}</button>
                  {editingHoliday && <button type="button" onClick={() => setEditingHoliday(null)} className="w-full rounded-lg border border-slate-700 px-4 py-2 text-sm">Cancel edit</button>}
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
                      {role === 'COMPANY_ADMIN' && (
                        <div className="mt-3 flex gap-2">
                          <button type="button" onClick={() => setEditingHoliday(holiday)} className="rounded-lg border border-slate-700 px-3 py-2 text-xs">Edit</button>
                          <button type="button" onClick={() => deleteHoliday(holiday)} className="rounded-lg border border-red-800 px-3 py-2 text-xs text-red-300">Delete</button>
                        </div>
                      )}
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
