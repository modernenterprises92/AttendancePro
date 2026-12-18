import { useCallback, useEffect, useState } from 'react'
import { supabase } from '../../lib/supabase'
import { useAuth } from '../../context/useAuth'
import { getAvailableLeaveBalance } from '../../lib/leaveManagement'

export default function LeaveShiftPage() {
  const { activeMembership, user } = useAuth()
  const companyId = activeMembership?.company_id
  const role = activeMembership?.role
  const [tab, setTab] = useState('leave')
  const [leaveTypes, setLeaveTypes] = useState([])
  const [leaveBalances, setLeaveBalances] = useState([])
  const [requests, setRequests] = useState([])
  const [requestEmployees, setRequestEmployees] = useState({})
  const [shifts, setShifts] = useState([])
  const [holidays, setHolidays] = useState([])
  const [shiftEmployees, setShiftEmployees] = useState([])
  const [shiftAssignments, setShiftAssignments] = useState([])
  const [companyTimezone, setCompanyTimezone] = useState('Asia/Kolkata')
  const [employeeId, setEmployeeId] = useState(null)
  const [editingRequest, setEditingRequest] = useState(null)
  const [editingShift, setEditingShift] = useState(null)
  const [editingHoliday, setEditingHoliday] = useState(null)
  const [editingLeaveType, setEditingLeaveType] = useState(null)
  const [halfDayRequest, setHalfDayRequest] = useState(false)
  const [error, setError] = useState('')
  const [success, setSuccess] = useState('')
  const canReviewLeaveRequests = role === 'COMPANY_ADMIN' || role === 'MANAGER'

  function getAvailableBalanceFor(employee, type, year) {
    const balance = leaveBalances.find((row) => (
      row.employee_id === employee
      && row.leave_type_id === type.id
      && row.year === Number(year)
    ))
    return getAvailableLeaveBalance(type, balance, new Date(), Number(year))
  }

  function getBalanceLabel(employee, type, year) {
    if (!type?.is_paid || type.code === 'LWP') return 'Unpaid (no paid entitlement)'
    return `${getAvailableBalanceFor(employee, type, year)?.toFixed(2) ?? '0.00'} d`
  }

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
    const [typeResult, requestResult, shiftResult, holidayResult, shiftEmployeeResult, assignmentResult, settingsResult] = await Promise.all([
      supabase.from('leave_types').select('id,name,code,is_paid,annual_allowance,accrual_per_month,supports_half_day,is_active').eq('company_id', companyId).order('name'),
      canReviewLeaveRequests
        ? supabase.from('leave_requests').select('id,employee_id,leave_type_id,start_date,end_date,reason,status,is_half_day,requested_days,paid_days,unpaid_days,leave_types(name,code,is_paid)').eq('company_id', companyId).order('created_at', { ascending: false })
        : employee.data
          ? supabase.from('leave_requests').select('id,employee_id,leave_type_id,start_date,end_date,reason,status,is_half_day,requested_days,paid_days,unpaid_days,leave_types(name,code,is_paid)').eq('company_id', companyId).eq('employee_id', employee.data.id).order('created_at', { ascending: false })
          : Promise.resolve({ data: [], error: null }),
      supabase.from('shifts').select('id,name,code,shift_type,start_time,end_time,grace_minutes,break_minutes,overtime_enabled,weekly_off_days,half_day_minutes,overtime_after_minutes,is_active').eq('company_id', companyId).order('name'),
      supabase.from('company_holidays').select('id,name,holiday_date,is_optional').eq('company_id', companyId).order('holiday_date'),
      role === 'COMPANY_ADMIN'
        ? supabase.from('employees').select('id,employee_code,full_name').eq('company_id', companyId).eq('employment_status', 'ACTIVE').order('full_name')
        : Promise.resolve({ data: [], error: null }),
      role === 'COMPANY_ADMIN'
        ? supabase.from('employee_shifts').select('id,employee_id,shift_id,effective_from,effective_to').eq('company_id', companyId).order('effective_from', { ascending: false })
        : Promise.resolve({ data: [], error: null }),
      supabase.from('company_settings').select('timezone').eq('company_id', companyId).maybeSingle(),
    ])

    setLeaveTypes(typeResult.data ?? [])
    const leaveRequests = requestResult.data ?? []
    setRequests(leaveRequests)
    setShifts(shiftResult.data ?? [])
    setHolidays(holidayResult.data ?? [])
    setShiftEmployees(shiftEmployeeResult.data ?? [])
    setShiftAssignments(assignmentResult.data ?? [])
    setCompanyTimezone(settingsResult.data?.timezone || 'Asia/Kolkata')
    const readErrors = [
      typeResult.error, requestResult.error, shiftResult.error, holidayResult.error,
      shiftEmployeeResult.error, assignmentResult.error, settingsResult.error,
    ].filter(Boolean)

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

    const relevantEmployeeIds = [...new Set([
      ...(employee.data?.id ? [employee.data.id] : []),
      ...leaveRequests.map((request) => request.employee_id),
    ])]
    const balanceRows = []
    for (let offset = 0; offset < relevantEmployeeIds.length; offset += 200) {
      const { data, error: balanceError } = await supabase
        .from('leave_balances')
        .select('employee_id,leave_type_id,year,opening_balance,accrued,used')
        .eq('company_id', companyId)
        .in('employee_id', relevantEmployeeIds.slice(offset, offset + 200))
        .order('year', { ascending: false })
      if (balanceError) readErrors.push(balanceError)
      else balanceRows.push(...(data ?? []))
    }
    setLeaveBalances(balanceRows)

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
    if (halfDayRequest && form.get('startDate') !== form.get('endDate')) {
      setError('Half-day leave must use the same start and end date.')
      return
    }
    const selectedType = leaveTypes.find((type) => type.id === form.get('leaveType'))
    if (halfDayRequest && !selectedType?.supports_half_day) {
      setError('The selected leave type does not support half-day requests.')
      return
    }
    const args = {
      p_leave_type_id: form.get('leaveType'),
      p_start_date: form.get('startDate'),
      p_end_date: form.get('endDate'),
      p_reason: form.get('reason')?.toString() || null,
    }
    const { error: rpcError } = editingRequest
      ? halfDayRequest
        ? await supabase.rpc('update_half_day_leave_request', {
            p_leave_request_id: editingRequest.id,
            p_leave_type_id: args.p_leave_type_id,
            p_leave_date: args.p_start_date,
            p_reason: args.p_reason,
          })
        : await supabase.rpc('update_leave_request', {
            p_leave_request_id: editingRequest.id,
            ...args,
          })
      : halfDayRequest
        ? await supabase.rpc('submit_half_day_leave_request', {
            p_company_id: companyId,
            p_leave_type_id: args.p_leave_type_id,
            p_leave_date: args.p_start_date,
            p_reason: args.p_reason,
          })
        : await supabase.rpc('submit_leave_request', {
            p_company_id: companyId,
            ...args,
          })
    if (rpcError) setError(rpcError.message)
    else {
      setSuccess(editingRequest ? 'Leave request updated.' : 'Leave request submitted.')
      setEditingRequest(null)
      setHalfDayRequest(false)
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
      is_paid: form.get('code')?.toString().trim().toUpperCase() !== 'LWP'
        && form.get('isPaid') === 'on',
      annual_allowance: Number(form.get('annualAllowance') || 0),
      accrual_per_month: Number(form.get('accrualPerMonth') || 0),
      supports_half_day: form.get('supportsHalfDay') === 'on',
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
      weekly_off_days: form.getAll('weeklyOffDays').map(Number),
      half_day_minutes: Number(form.get('halfDayMinutes') || 0),
      overtime_after_minutes: Number(form.get('overtimeAfterMinutes') || 0),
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

  async function assignShift(event) {
    event.preventDefault()
    const form = new FormData(event.currentTarget)
    setError('')
    setSuccess('')
    const { error: assignmentError } = await supabase.rpc('assign_employee_shift', {
      p_company_id: companyId,
      p_employee_id: form.get('employeeId'),
      p_shift_id: form.get('shiftId'),
      p_effective_from: form.get('effectiveFrom'),
      p_effective_to: form.get('effectiveTo') || null,
    })
    if (assignmentError) setError(assignmentError.message)
    else {
      setSuccess('Shift assigned. The previous assignment was closed at the day before the new effective date.')
      event.currentTarget.reset()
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
    <main className="min-h-[100dvh] min-w-0 overflow-x-clip bg-slate-950 px-4 pt-[max(2rem,env(safe-area-inset-top))] pb-[max(2rem,env(safe-area-inset-bottom))] text-slate-100 sm:px-6 lg:px-8">
      <div className="mx-auto min-w-0 max-w-6xl xl:max-w-7xl">
        <p className="text-sm font-semibold uppercase tracking-widest text-cyan-400">Time and leave</p>
        <h1 className="mt-2 text-3xl font-bold">Shifts and leave</h1>
        <p className="mt-2 text-sm text-slate-400">Review schedules, request leave, and manage company time-off settings.</p>
        <div className="mt-6 flex flex-wrap gap-2">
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
              {!canReviewLeaveRequests && employeeId && (
                <div className="mt-4 grid grid-cols-2 gap-2 sm:grid-cols-3">
                  {leaveTypes.filter((type) => type.is_paid && type.code !== 'LWP' && type.is_active).map((type) => (
                    <div key={type.id} className="rounded-lg bg-slate-950/70 p-3">
                      <p className="text-xs font-semibold text-slate-300">{type.code}</p>
                      <p className="mt-1 text-sm font-bold">
                        {getAvailableBalanceFor(employeeId, type, new Date().getFullYear())?.toFixed(2) ?? '0.00'} d
                      </p>
                      <p className="text-xs text-slate-500">available</p>
                    </div>
                  ))}
                </div>
              )}
              <form
                key={editingRequest?.id ?? 'new-leave'}
                onSubmit={submitLeave}
                onChange={(event) => {
                  if (event.target.name === 'halfDay') {
                    setHalfDayRequest(event.target.checked)
                    if (event.target.checked) {
                      event.currentTarget.elements.endDate.value = event.currentTarget.elements.startDate.value
                    }
                  } else if (event.target.name === 'startDate' && halfDayRequest) {
                    event.currentTarget.elements.endDate.value = event.target.value
                  }
                }}
                className="mt-4 space-y-3"
              >
                <select name="leaveType" required defaultValue={editingRequest?.leave_type_id ?? ''} className="w-full rounded-lg border border-slate-700 bg-slate-950 px-3 py-2.5">
                  <option value="">Leave type</option>
                  {leaveTypes.filter((type) => type.is_active).map((type) => (
                    <option key={type.id} value={type.id}>
                      {type.name} ({type.code}) · {type.is_paid && type.code !== 'LWP' ? 'Paid up to balance' : 'Unpaid'}
                    </option>
                  ))}
                </select>
                <input name="startDate" type="date" required defaultValue={editingRequest?.start_date ?? ''} className="w-full rounded-lg border border-slate-700 bg-slate-950 px-3 py-2.5" />
                <input name="endDate" type="date" required defaultValue={editingRequest?.end_date ?? ''} className="w-full rounded-lg border border-slate-700 bg-slate-950 px-3 py-2.5" />
                <label className="flex items-center gap-2 text-sm">
                  <input
                    name="halfDay"
                    type="checkbox"
                    checked={halfDayRequest}
                    onChange={(event) => {
                      setHalfDayRequest(event.target.checked)
                      if (event.target.checked) {
                        const form = event.currentTarget.form
                        form.elements.endDate.value = form.elements.startDate.value
                      }
                    }}
                  />
                  Half-day request (0.5 day)
                </label>
                <textarea name="reason" rows="3" defaultValue={editingRequest?.reason ?? ''} placeholder="Reason" className="w-full rounded-lg border border-slate-700 bg-slate-950 px-3 py-2.5" />
                <button type="submit" className="w-full rounded-lg bg-cyan-500 px-4 py-2.5 font-semibold text-slate-950">{editingRequest ? 'Save changes' : 'Submit request'}</button>
                {editingRequest && (
                  <button type="button" onClick={() => { setEditingRequest(null); setHalfDayRequest(false) }} className="w-full rounded-lg border border-slate-700 px-4 py-2 text-sm">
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
                      <div className="flex flex-wrap items-start justify-between gap-3">
                        <div className="min-w-0 flex-1">
                          <p className="font-semibold">{request.leave_types?.name}</p>
                          <p className="text-sm text-slate-400">
                            {request.start_date} to {request.end_date} · {Number(request.requested_days || 0).toFixed(2)} day(s)
                          </p>
                          {request.status === 'APPROVED' && (
                            <p className="mt-1 text-xs text-slate-300">
                              Paid {Number(request.paid_days || 0).toFixed(2)} d · LWP {Number(request.unpaid_days || 0).toFixed(2)} d
                            </p>
                          )}
                          {canReviewLeaveRequests && request.status === 'PENDING' && (
                            <p className="mt-1 text-xs text-cyan-300">
                              Balance before approval: {getBalanceLabel(
                                request.employee_id,
                                leaveTypes.find((type) => type.id === request.leave_type_id),
                                request.start_date.slice(0, 4),
                              )}
                            </p>
                          )}
                          {canReviewLeaveRequests && (
                            <p className="mt-1 text-sm text-cyan-300">
                              Requested by: {requestEmployees[request.employee_id]?.full_name || 'Employee record unavailable'}
                              {requestEmployees[request.employee_id]?.employee_code && ` · ${requestEmployees[request.employee_id].employee_code}`}
                            </p>
                          )}
                        </div>
                        <span className="shrink-0 rounded-full border border-slate-700 px-2 py-1 text-xs">{request.status}</span>
                      </div>
                      {canReviewLeaveRequests ? (
                        request.status === 'PENDING' && (
                          <div className="mt-3 flex flex-wrap gap-2">
                            <button type="button" onClick={() => { setEditingRequest(request); setHalfDayRequest(Boolean(request.is_half_day)) }} className="rounded-lg border border-slate-700 px-3 py-2 text-xs">Edit</button>
                            <button type="button" onClick={() => deleteLeaveRequest(request)} className="rounded-lg border border-red-800 px-3 py-2 text-xs text-red-300">Delete</button>
                            <button type="button" onClick={() => decide(request.id, 'APPROVED')} className="rounded-lg bg-emerald-500 px-3 py-2 text-xs font-semibold text-slate-950">Approve</button>
                            <button type="button" onClick={() => decide(request.id, 'REJECTED')} className="rounded-lg border border-red-800 px-3 py-2 text-xs text-red-200">Reject</button>
                          </div>
                        )
                      ) : request.status === 'PENDING' && request.employee_id === employeeId ? (
                        <div className="mt-3 flex flex-wrap gap-2">
                          <button type="button" onClick={() => { setEditingRequest(request); setHalfDayRequest(Boolean(request.is_half_day)) }} className="rounded-lg border border-slate-700 px-3 py-2 text-xs">Edit</button>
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
            <p className="mt-1 text-xs text-slate-400">CL, SL, EL and LWP are seeded for each company. Quotas are company policy; configure them here. Add Comp-Off as a custom type when needed.</p>
            <form key={editingLeaveType?.id ?? 'new-leave-type'} onSubmit={saveLeaveType} className="mt-4 grid gap-3 sm:grid-cols-2 lg:grid-cols-4">
              <input name="name" required defaultValue={editingLeaveType?.name ?? ''} placeholder="Leave type name" className="rounded-lg border border-slate-700 bg-slate-950 px-3 py-2.5" />
              <input name="code" required defaultValue={editingLeaveType?.code ?? ''} placeholder="Code" className="rounded-lg border border-slate-700 bg-slate-950 px-3 py-2.5" />
              <input name="annualAllowance" type="number" min="0" step="0.5" required defaultValue={editingLeaveType?.annual_allowance ?? 0} placeholder="Annual allowance" className="rounded-lg border border-slate-700 bg-slate-950 px-3 py-2.5" />
              <input name="accrualPerMonth" type="number" min="0" step="0.5" required defaultValue={editingLeaveType?.accrual_per_month ?? 0} placeholder="Accrual per month" className="rounded-lg border border-slate-700 bg-slate-950 px-3 py-2.5" />
              <label className="flex items-center gap-2 text-sm"><input name="isPaid" type="checkbox" defaultChecked={editingLeaveType?.is_paid ?? false} /> Paid</label>
              <label className="flex items-center gap-2 text-sm"><input name="supportsHalfDay" type="checkbox" defaultChecked={editingLeaveType?.supports_half_day ?? true} /> Allow half-day</label>
              <label className="flex items-center gap-2 text-sm"><input name="active" type="checkbox" defaultChecked={editingLeaveType?.is_active ?? true} /> Active</label>
              <button type="submit" className="rounded-lg bg-cyan-500 px-4 py-2.5 text-sm font-semibold text-slate-950">{editingLeaveType ? 'Save changes' : 'Add leave type'}</button>
              {editingLeaveType && <button type="button" onClick={() => setEditingLeaveType(null)} className="rounded-lg border border-slate-700 px-4 py-2.5 text-sm">Cancel</button>}
            </form>
            <div className="mt-4 space-y-2">
              {leaveTypes.map((type) => (
                <article key={type.id} className="flex flex-wrap items-center justify-between gap-3 rounded-lg border border-slate-800 p-3">
                  <div>
                    <p className="font-medium">{type.name} <span className="text-xs text-slate-400">({type.code})</span></p>
                    <p className="text-xs text-slate-400">
                      {type.is_paid && type.code !== 'LWP' ? 'Paid up to balance' : 'Unpaid'}
                      {' · '}Quota {type.annual_allowance} d
                      {' · '}Accrual {type.accrual_per_month} d/month
                      {' · '}{type.supports_half_day ? 'Half-day supported' : 'Full-day only'}
                      {' · '}{type.is_active ? 'Active' : 'Inactive'}
                    </p>
                  </div>
                  <div className="flex flex-wrap gap-2">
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
                <p className="mt-1 text-xs text-slate-400">Shift dates/times and late calculations use company timezone: {companyTimezone}.</p>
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
                  <label className="block text-sm">Grace period (minutes)
                    <input name="graceMinutes" type="number" min="0" max="240" defaultValue={editingShift?.grace_minutes ?? 10} className="mt-1 w-full rounded-lg border border-slate-700 bg-slate-950 px-3 py-2.5" />
                  </label>
                  <label className="block text-sm">Unpaid break (minutes)
                    <input name="breakMinutes" type="number" min="0" max="600" defaultValue={editingShift?.break_minutes ?? 0} className="mt-1 w-full rounded-lg border border-slate-700 bg-slate-950 px-3 py-2.5" />
                  </label>
                  <label className="block text-sm">Half-day threshold (worked minutes; 0 = half of scheduled shift)
                    <input name="halfDayMinutes" type="number" min="0" max="1440" defaultValue={editingShift?.half_day_minutes ?? 240} className="mt-1 w-full rounded-lg border border-slate-700 bg-slate-950 px-3 py-2.5" />
                  </label>
                  <label className="block text-sm">Overtime starts after extra minutes
                    <input name="overtimeAfterMinutes" type="number" min="0" max="1440" defaultValue={editingShift?.overtime_after_minutes ?? 0} className="mt-1 w-full rounded-lg border border-slate-700 bg-slate-950 px-3 py-2.5" />
                  </label>
                  <label className="flex items-center gap-2 text-sm"><input name="overtime" type="checkbox" defaultChecked={editingShift?.overtime_enabled ?? false} /> Overtime enabled</label>
                  <fieldset>
                    <legend className="text-sm">Weekly off days</legend>
                    <div className="mt-2 grid grid-cols-3 gap-2 text-xs min-[420px]:grid-cols-4 sm:grid-cols-7">
                      {['Sunday', 'Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday'].map((day, index) => (
                        <label key={day} className="flex min-h-10 items-center gap-2 rounded-lg border border-slate-700 px-2">
                          <input
                            type="checkbox"
                            name="weeklyOffDays"
                            value={index}
                            defaultChecked={(editingShift?.weekly_off_days ?? []).includes(index)}
                          />
                          {day.slice(0, 3)}
                        </label>
                      ))}
                    </div>
                  </fieldset>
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
                      <p className="mt-1 text-xs text-slate-500">Grace {shift.grace_minutes}m · Break {shift.break_minutes}m · Half-day below {shift.half_day_minutes || '½ shift'}m</p>
                      <p className="mt-1 text-xs text-slate-500">Weekly off: {(shift.weekly_off_days ?? []).map((day) => ['Sun', 'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat'][day]).join(', ') || 'Not set'} · Overtime {shift.overtime_enabled ? `after ${shift.overtime_after_minutes}m extra` : 'disabled'}</p>
                      {role === 'COMPANY_ADMIN' && (
                        <div className="mt-3 flex flex-wrap gap-2">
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

        {tab === 'shifts' && role === 'COMPANY_ADMIN' && (
          <section className="mt-6 grid gap-6 lg:grid-cols-[0.75fr_1.25fr]">
            <div className="rounded-xl border border-slate-800 bg-slate-900 p-5">
              <h2 className="text-xl font-semibold">Assign shift to employee</h2>
              <p className="mt-1 text-xs text-slate-400">New assignment closes any overlapping older assignment for this employee.</p>
              <form onSubmit={assignShift} className="mt-4 space-y-3">
                <select name="employeeId" required className="w-full rounded-lg border border-slate-700 bg-slate-950 px-3 py-2.5">
                  <option value="">Select employee</option>
                  {shiftEmployees.map((employee) => <option key={employee.id} value={employee.id}>{employee.full_name} · {employee.employee_code}</option>)}
                </select>
                <select name="shiftId" required className="w-full rounded-lg border border-slate-700 bg-slate-950 px-3 py-2.5">
                  <option value="">Select shift</option>
                  {shifts.filter((shift) => shift.is_active).map((shift) => <option key={shift.id} value={shift.id}>{shift.name}</option>)}
                </select>
                <label className="block text-sm">Effective from
                  <input name="effectiveFrom" type="date" required className="mt-1 w-full rounded-lg border border-slate-700 bg-slate-950 px-3 py-2.5" />
                </label>
                <label className="block text-sm">Effective to (optional)
                  <input name="effectiveTo" type="date" className="mt-1 w-full rounded-lg border border-slate-700 bg-slate-950 px-3 py-2.5" />
                </label>
                <button type="submit" className="w-full rounded-lg bg-cyan-500 px-4 py-2.5 font-semibold text-slate-950">Assign shift</button>
              </form>
            </div>
            <div className="rounded-xl border border-slate-800 bg-slate-900 p-5">
              <h2 className="text-xl font-semibold">Employee shift assignments</h2>
              {shiftAssignments.length === 0 ? <p className="mt-4 text-sm text-slate-400">No shift assignments.</p> : (
                <div className="mt-4 space-y-2">
                  {shiftAssignments.map((assignment) => (
                    <article key={assignment.id} className="rounded-lg border border-slate-800 p-3">
                      <p className="font-medium">
                        {shiftEmployees.find((employee) => employee.id === assignment.employee_id)?.full_name || 'Employee'}
                        {' · '}
                        {shifts.find((shift) => shift.id === assignment.shift_id)?.name || 'Shift'}
                      </p>
                      <p className="text-xs text-slate-400">{assignment.effective_from} to {assignment.effective_to || 'Ongoing'}</p>
                    </article>
                  ))}
                </div>
              )}
            </div>
          </section>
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
                        <div className="mt-3 flex flex-wrap gap-2">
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
