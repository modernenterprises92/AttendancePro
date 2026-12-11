import { useCallback, useEffect, useState } from 'react'
import { supabase } from '../../lib/supabase'
import { getAttendanceSourceLabel } from '../../lib/attendanceSource'

const statuses = ['PRESENT', 'ABSENT', 'HALF_DAY', 'LATE', 'EARLY_DEPARTURE', 'ON_LEAVE']
const manualStatuses = ['PRESENT', 'HALF_DAY', 'REMOTE', 'LEAVE', 'REGULARIZED']

function localDateValue() {
  const date = new Date()
  date.setMinutes(date.getMinutes() - date.getTimezoneOffset())
  return date.toISOString().slice(0, 10)
}

function toLocalDateTimeValue(value) {
  if (!value) return ''
  const date = new Date(value)
  date.setMinutes(date.getMinutes() - date.getTimezoneOffset())
  return date.toISOString().slice(0, 16)
}

function formatTime(value) {
  return value ? new Date(value).toLocaleTimeString([], { hour: '2-digit', minute: '2-digit' }) : '—'
}

export default function TeamAttendanceManager({ companyId, isCompanyAdmin, onFaceRequirementChanged }) {
  const [date, setDate] = useState(localDateValue)
  const [employees, setEmployees] = useState([])
  const [records, setRecords] = useState([])
  const [onDutyRequests, setOnDutyRequests] = useState([])
  const [verificationHistory, setVerificationHistory] = useState([])
  const [editing, setEditing] = useState(null)
  const [form, setForm] = useState(null)
  const [loading, setLoading] = useState(true)
  const [saving, setSaving] = useState(false)
  const [savingFaceRequirementFor, setSavingFaceRequirementFor] = useState('')
  const [savingControlsFor, setSavingControlsFor] = useState('')
  const [manualOpen, setManualOpen] = useState(false)
  const [manualEmployeeId, setManualEmployeeId] = useState('')
  const [manualSearch, setManualSearch] = useState('')
  const [manualForm, setManualForm] = useState({
    punchType: 'both',
    status: 'PRESENT',
    checkIn: '',
    checkOut: '',
    reason: '',
  })
  const [error, setError] = useState('')
  const [success, setSuccess] = useState('')

  const loadAttendance = useCallback(async () => {
    if (!companyId || !supabase) return

    const employeeResult = await supabase
      .from('employees')
      .select('id,employee_code,full_name,email,attendance_mode,attendance_face_verification_required,gps_attendance_required,geofence_required,assigned_geofence_id,face_enrollment_allowed')
      .eq('company_id', companyId)
      .eq('employment_status', 'ACTIVE')
      .order('full_name')

    if (employeeResult.error) {
      setError(employeeResult.error.message)
      setEmployees([])
      setRecords([])
      setLoading(false)
      return
    }

    const nextEmployees = employeeResult.data ?? []
    setEmployees(nextEmployees)
    if (!nextEmployees.length) {
      setRecords([])
      setVerificationHistory([])
      setOnDutyRequests([])
      setLoading(false)
      return
    }

    const recordResult = await supabase
      .from('attendance_records')
      .select('id,employee_id,attendance_date,status,check_in_at,check_out_at,late_minutes,working_minutes,overtime_minutes,verified,verification_status,source,site_name,reason,marked_by')
      .eq('company_id', companyId)
      .eq('attendance_date', date)
      .in('employee_id', nextEmployees.map((employee) => employee.id))
      .order('check_in_at', { ascending: true })

    if (recordResult.error) {
      setError(recordResult.error.message)
      setRecords([])
      setVerificationHistory([])
      setOnDutyRequests([])
    }
    else {
      const nextRecords = recordResult.data ?? []
      setRecords(nextRecords)
      if (nextRecords.length) {
        const onDutyResult = await supabase
          .from('on_duty_attendance')
          .select('id,employee_id,attendance_record_id,visit_note,approval_status,review_note,check_in_event_id,check_out_event_id')
          .eq('company_id', companyId)
          .in('attendance_record_id', nextRecords.map((record) => record.id))
        if (onDutyResult.error) {
          setError(onDutyResult.error.message)
          setOnDutyRequests([])
        } else {
          setOnDutyRequests(onDutyResult.data ?? [])
        }
        const verificationResult = await supabase
          .from('attendance_verifications')
          .select('id,attendance_record_id,attendance_attempt_id,verification_status,identity_verified,confidence,minimum_confidence_used,liveness_verified,provider_request_id,created_at')
          .eq('company_id', companyId)
          .in('attendance_record_id', nextRecords.map((record) => record.id))
          .order('created_at', { ascending: false })
        if (verificationResult.error) {
          setError(verificationResult.error.message)
          setVerificationHistory([])
        } else {
          const nextVerifications = verificationResult.data ?? []
          const attemptIds = [...new Set(nextVerifications.map((verification) => verification.attendance_attempt_id).filter(Boolean))]
          if (attemptIds.length) {
            const attemptResult = await supabase
              .from('attendance_attempts')
              .select('id,event_type')
              .eq('company_id', companyId)
              .in('id', attemptIds)
            if (attemptResult.error) {
              setError(attemptResult.error.message)
              setVerificationHistory([])
            } else {
              const attemptById = new Map(attemptResult.data.map((attempt) => [attempt.id, attempt]))
              setVerificationHistory(nextVerifications.map((verification) => ({
                ...verification,
                event_type: attemptById.get(verification.attendance_attempt_id)?.event_type ?? null,
              })))
            }
          } else {
            setVerificationHistory(nextVerifications)
          }
        }
      } else {
        setVerificationHistory([])
        setOnDutyRequests([])
      }
    }
    setLoading(false)
  }, [companyId, date])

  useEffect(() => {
    // Supabase requests resolve asynchronously before this loader updates component state.
    // oxlint-disable-next-line react/set-state-in-effect
    loadAttendance()
  }, [loadAttendance])

  function startCorrection(employee, record) {
    setEditing(employee)
    setForm({
      status: record?.status ?? 'ABSENT',
      checkIn: toLocalDateTimeValue(record?.check_in_at),
      checkOut: toLocalDateTimeValue(record?.check_out_at),
      originalCheckIn: record?.check_in_at ?? null,
      originalCheckOut: record?.check_out_at ?? null,
      reason: '',
    })
    setError('')
    setSuccess('')
  }

  async function saveCorrection(event) {
    event.preventDefault()
    if (!editing || !form) return

    setSaving(true)
    setError('')
    setSuccess('')
    const { error: correctionError } = await supabase.rpc('admin_correct_attendance', {
      p_company_id: companyId,
      p_employee_id: editing.id,
      p_attendance_date: date,
      p_status: form.status,
      p_check_in_at: form.originalCheckIn,
      p_check_out_at: form.originalCheckOut,
      p_reason: form.reason.trim(),
    })

    if (correctionError) {
      setError(correctionError.message)
    } else {
      setSuccess(`Attendance status updated for ${editing.full_name}. Check-in/out times were unchanged and the change was audit logged.`)
      setEditing(null)
      setForm(null)
      await loadAttendance()
    }
    setSaving(false)
  }

  function openManualForm(employeeId = '') {
    setManualEmployeeId(employeeId)
    setManualSearch('')
    setManualForm({
      punchType: 'both',
      status: 'PRESENT',
      checkIn: '',
      checkOut: '',
      reason: '',
    })
    setManualOpen(true)
    setError('')
    setSuccess('')
  }

  async function saveManualAttendance(event) {
    event.preventDefault()
    const employee = employees.find((item) => item.id === manualEmployeeId)
    if (!employee) {
      setError('Select an active employee in this company.')
      return
    }

    setSaving(true)
    setError('')
    setSuccess('')
    const { error: manualError } = await supabase.rpc('admin_mark_attendance', {
      p_company_id: companyId,
      p_employee_id: employee.id,
      p_attendance_date: date,
      p_punch_type: manualForm.punchType,
      p_status: manualForm.status,
      p_check_in_time: manualForm.punchType === 'check_out' ? null : manualForm.checkIn || null,
      p_check_out_time: manualForm.punchType === 'check_in' ? null : manualForm.checkOut || null,
      p_reason: manualForm.reason.trim(),
    })

    if (manualError) {
      setError(manualError.message)
    } else {
      setSuccess(`Manual attendance saved for ${employee.full_name}. The change was audit logged.`)
      setManualOpen(false)
      await loadAttendance()
    }
    setSaving(false)
  }

  async function toggleFaceRequirement(employee) {
    const required = employee.attendance_face_verification_required !== false
    const nextRequired = !required
    if (!nextRequired && !window.confirm(`Allow ${employee.full_name} to record attendance without face verification? This exemption will be audit logged.`)) {
      return
    }

    const reason = window.prompt('Enter an audit reason (5-500 characters).')
    if (reason === null) return
    if (reason.trim().length < 5 || reason.trim().length > 500) {
      setError('The audit reason must be between 5 and 500 characters.')
      return
    }

    setSavingFaceRequirementFor(employee.id)
    setError('')
    setSuccess('')
    const { error: requirementError } = await supabase.rpc('set_employee_face_verification_required', {
      p_company_id: companyId,
      p_employee_id: employee.id,
      p_required: nextRequired,
      p_reason: reason.trim(),
    })
    if (requirementError) {
      setError(requirementError.message)
    } else {
      onFaceRequirementChanged?.(employee.id, nextRequired)
      setSuccess(nextRequired && ['GPS_ONLY', 'QR_GPS'].includes(employee.attendance_mode)
        ? `Face verification is now required for ${employee.full_name}; their attendance mode is set to Selfie + GPS. The change was audit logged.`
        : `Face verification is now ${nextRequired ? 'required' : 'not required'} for ${employee.full_name}. The change was audit logged.`)
      await loadAttendance()
    }
    setSavingFaceRequirementFor('')
  }

  async function reviewOnDuty(request, decision) {
    const reviewNote = window.prompt(`Optional ${decision.toLowerCase()} note`)?.trim() || null
    setError('')
    setSuccess('')
    const { error: reviewError } = await supabase.rpc('review_on_duty_attendance', {
      p_company_id: companyId,
      p_on_duty_attendance_id: request.id,
      p_decision: decision,
      p_review_note: reviewNote,
    })
    if (reviewError) setError(reviewError.message)
    else {
      setSuccess(`On-duty request ${decision.toLowerCase()}.`)
      await loadAttendance()
    }
  }

  async function toggleAttendanceControl(employee, field) {
    const nextValues = {
      gpsRequired: employee.gps_attendance_required !== false,
      geofenceRequired: employee.geofence_required !== false,
      faceEnrollmentAllowed: employee.face_enrollment_allowed !== false,
    }
    nextValues[field] = !nextValues[field]
    if (!nextValues.gpsRequired && (nextValues.geofenceRequired || employee.assigned_geofence_id)) {
      setError('GPS cannot be disabled while a geofence is required or assigned. Disable geofence first and remove any assigned fence.')
      return
    }
    const reason = window.prompt('Enter an audit reason (5-500 characters).')
    if (reason === null) return
    if (reason.trim().length < 5 || reason.trim().length > 500) {
      setError('The audit reason must be between 5 and 500 characters.')
      return
    }

    setSavingControlsFor(employee.id)
    setError('')
    setSuccess('')
    const { error: controlsError } = await supabase.rpc('set_employee_attendance_controls', {
      p_company_id: companyId,
      p_employee_id: employee.id,
      p_gps_required: nextValues.gpsRequired,
      p_geofence_required: nextValues.geofenceRequired,
      p_face_enrollment_allowed: nextValues.faceEnrollmentAllowed,
      p_reason: reason.trim(),
    })
    if (controlsError) setError(controlsError.message)
    else {
      setSuccess(`Attendance controls updated for ${employee.full_name}; the change was audit logged.`)
      await loadAttendance()
    }
    setSavingControlsFor('')
  }

  const recordByEmployee = new Map(records.map((record) => [record.employee_id, record]))
  const onDutyByEmployee = new Map(onDutyRequests.map((request) => [request.employee_id, request]))
  const verificationsByRecord = new Map()
  verificationHistory.forEach((verification) => {
    const history = verificationsByRecord.get(verification.attendance_record_id) ?? []
    history.push(verification)
    verificationsByRecord.set(verification.attendance_record_id, history)
  })

  return (
    <section className="mt-6 rounded-xl border border-slate-800 bg-slate-900 p-5">
      <div className="flex flex-wrap items-end justify-between gap-3">
        <div>
          <h2 className="text-xl font-semibold">Team attendance</h2>
          <p className="mt-1 text-sm text-slate-400">View team attendance, add manual punches, or correct status with an audit reason.</p>
        </div>
        <div className="flex flex-wrap items-end gap-3">
          <label className="text-sm text-slate-300">
            Attendance date
            <input
              type="date"
              value={date}
              max={localDateValue()}
              onChange={(event) => {
                setDate(event.target.value)
                setLoading(true)
                setError('')
                setSuccess('')
                setEditing(null)
                setForm(null)
              }}
              className="mt-1 block w-full rounded-lg border border-slate-700 bg-slate-950 px-3 py-2"
            />
          </label>
          {isCompanyAdmin && <button
            type="button"
            onClick={() => openManualForm()}
            disabled={!employees.length || saving}
            className="rounded-lg bg-cyan-500 px-4 py-2 text-sm font-semibold text-slate-950 disabled:opacity-50"
          >
            Add manual attendance
          </button>}
        </div>
      </div>

      {error && <div role="alert" className="mt-4 rounded-lg border border-red-800 bg-red-950/40 p-3 text-sm text-red-200">{error}</div>}
      {success && <div role="status" className="mt-4 rounded-lg border border-emerald-800 bg-emerald-950/40 p-3 text-sm text-emerald-200">{success}</div>}
      <p className="mt-3 text-xs text-slate-500">Manual punches require a reason and are tagged admin_manual. Status-only corrections remain separate.</p>

      {loading ? (
        <p className="mt-5 text-sm text-slate-400">Loading attendance...</p>
      ) : employees.length === 0 ? (
        <p className="mt-5 text-sm text-slate-400">No active employees found.</p>
      ) : (
        <div className="mt-4 overflow-x-auto">
          <table className="w-full text-left text-sm">
            <thead className="text-slate-400">
              <tr>
                <th className="p-2">Employee</th>
                <th className="p-2">Face verification</th>
                <th className="p-2">Status</th>
                <th className="p-2">Late / work / OT</th>
                <th className="p-2">Check in</th>
                <th className="p-2">Check out</th>
                <th className="p-2">Source</th>
                <th className="p-2">On-duty approval</th>
                <th className="p-2">Face verification history</th>
                <th className="p-2">Action</th>
              </tr>
            </thead>
            <tbody>
              {employees.map((employee) => {
                const record = recordByEmployee.get(employee.id)
                const onDutyRequest = onDutyByEmployee.get(employee.id)
                return (
                  <tr key={employee.id} className="border-t border-slate-800">
                    <td className="p-2">
                      <p className="font-medium">{employee.full_name}</p>
                      <p className="text-xs text-slate-500">{employee.employee_code}</p>
                    </td>
                    <td className="p-2">
                      <p className="text-xs">{employee.attendance_face_verification_required ? 'Required' : 'Admin-exempt'}</p>
                      {isCompanyAdmin && <button
                        type="button"
                        disabled={Boolean(savingFaceRequirementFor) || saving}
                        onClick={() => toggleFaceRequirement(employee)}
                        className="mt-1 rounded-md border border-slate-700 px-2 py-1 text-xs disabled:opacity-50"
                      >
                        {savingFaceRequirementFor === employee.id
                          ? 'Saving...'
                          : employee.attendance_face_verification_required
                            ? 'Allow without face'
                            : 'Require face'}
                      </button>
                      }
                      {isCompanyAdmin && (
                        <div className="mt-2 flex max-w-56 flex-wrap gap-1">
                          {[
                            ['gpsRequired', employee.gps_attendance_required !== false, 'GPS'],
                            ['geofenceRequired', employee.geofence_required !== false, 'Geofence'],
                            ['faceEnrollmentAllowed', employee.face_enrollment_allowed !== false, 'Enrollment'],
                          ].map(([field, enabled, label]) => (
                            <button
                              key={field}
                              type="button"
                              disabled={Boolean(savingControlsFor) || saving}
                              onClick={() => toggleAttendanceControl(employee, field)}
                              title={field === 'faceEnrollmentAllowed' ? 'Controls new face enrollment; does not delete an existing template.' : `Per-employee ${label.toLowerCase()} policy`}
                              className="min-h-9 rounded-md border border-slate-700 px-2 py-1 text-[11px] disabled:opacity-50"
                            >
                              {savingControlsFor === employee.id ? 'Saving...' : `${label}: ${enabled ? 'On' : 'Off'}`}
                            </button>
                          ))}
                        </div>
                      )}
                    </td>
                    <td className="p-2">{record?.status ?? 'NOT_RECORDED'}</td>
                    <td className="p-2 text-xs">
                      Late {record?.late_minutes ?? 0}m
                      <span className="block text-slate-400">Worked {record?.working_minutes ?? '—'}m · OT {record?.overtime_minutes ?? 0}m</span>
                    </td>
                    <td className="p-2">{formatTime(record?.check_in_at)}</td>
                    <td className="p-2">{formatTime(record?.check_out_at)}</td>
                    <td className="p-2">
                      {record ? (
                        <>
                          <span title={record.reason || undefined}>{getAttendanceSourceLabel(record.source)}</span>
                          {record.site_name && <span className="mt-1 block text-xs text-slate-400">{record.site_name}</span>}
                        </>
                      ) : '—'}
                    </td>
                    <td className="p-2">
                      {onDutyRequest ? (
                        <div className="min-w-40">
                          <span className={onDutyRequest.approval_status === 'APPROVED' ? 'text-emerald-300' : onDutyRequest.approval_status === 'REJECTED' ? 'text-red-300' : 'text-amber-300'}>
                            {onDutyRequest.approval_status}
                          </span>
                          <p className="mt-1 max-w-xs whitespace-normal text-xs text-slate-400">{onDutyRequest.visit_note}</p>
                          {onDutyRequest.approval_status === 'PENDING' && (
                            <div className="mt-2 flex gap-2">
                              <button type="button" onClick={() => reviewOnDuty(onDutyRequest, 'APPROVED')} className="min-h-9 rounded-md bg-emerald-500 px-2 py-1 text-xs font-semibold text-slate-950">Approve</button>
                              <button type="button" onClick={() => reviewOnDuty(onDutyRequest, 'REJECTED')} className="min-h-9 rounded-md border border-red-800 px-2 py-1 text-xs text-red-200">Reject</button>
                            </div>
                          )}
                        </div>
                      ) : '—'}
                    </td>
                    <td className="p-2">
                      {(verificationsByRecord.get(record?.id) ?? []).length ? (
                        <ul className="space-y-2">
                          {(verificationsByRecord.get(record.id) ?? []).map((verification) => (
                            <li key={verification.id} className="text-xs">
                              <span className={verification.verification_status === 'VERIFIED' ? 'text-emerald-300' : 'text-amber-300'}>
                                {verification.event_type ? `${verification.event_type} · ` : ''}{verification.verification_status}
                              </span>
                              <span className="block text-slate-500">
                                {verification.created_at ? new Date(verification.created_at).toLocaleString() : '—'}
                                {verification.confidence !== null ? ` · confidence ${Number(verification.confidence).toFixed(2)}` : ''}
                                {verification.minimum_confidence_used !== null ? ` / minimum ${Number(verification.minimum_confidence_used).toFixed(2)}` : ''}
                                {verification.identity_verified ? ' · identity passed' : ''}
                                {verification.liveness_verified ? ' · liveness passed' : ''}
                              </span>
                              {verification.provider_request_id && (
                                <span className="block break-all text-slate-500">Provider request: {verification.provider_request_id}</span>
                              )}
                            </li>
                          ))}
                        </ul>
                      ) : (
                        <span className="text-xs text-slate-500">{record?.verification_status ?? 'No verification'}</span>
                      )}
                    </td>
                    <td className="p-2">
                      {isCompanyAdmin && <button
                        type="button"
                        onClick={() => startCorrection(employee, record)}
                        className="rounded-md border border-slate-700 px-2 py-1 text-xs hover:bg-slate-800"
                      >
                        Correct
                      </button>}
                    </td>
                  </tr>
                )
              })}
            </tbody>
          </table>
        </div>
      )}

      {manualOpen && (
        <form onSubmit={saveManualAttendance} className="mt-5 rounded-lg border border-cyan-900 bg-slate-950 p-4">
          <div className="flex flex-wrap items-start justify-between gap-3">
            <div>
              <h3 className="font-semibold">Manual attendance</h3>
              <p className="mt-1 text-xs text-slate-400">For {date}; existing punches are merged for this employee and date.</p>
            </div>
            <button type="button" onClick={() => setManualOpen(false)} className="rounded-md border border-slate-700 px-3 py-1 text-sm">
              Close
            </button>
          </div>
          <div className="mt-4 grid gap-3 sm:grid-cols-2 lg:grid-cols-3">
            <label className="text-sm">
              Attendance date
              <input
                type="date"
                required
                value={date}
                max={localDateValue()}
                onChange={(event) => {
                  setDate(event.target.value)
                  setLoading(true)
                  setError('')
                  setSuccess('')
                }}
                className="mt-1 block w-full rounded-lg border border-slate-700 bg-slate-900 px-3 py-2"
              />
            </label>
            <label className="text-sm">
              Search employee
              <input
                type="search"
                value={manualSearch}
                onChange={(event) => setManualSearch(event.target.value)}
                placeholder="Name, email, or employee code"
                className="mt-1 block w-full rounded-lg border border-slate-700 bg-slate-900 px-3 py-2"
              />
            </label>
            <label className="text-sm">
              Employee
              <select
                required
                value={manualEmployeeId}
                onChange={(event) => setManualEmployeeId(event.target.value)}
                className="mt-1 block w-full rounded-lg border border-slate-700 bg-slate-900 px-3 py-2"
              >
                <option value="">Select employee</option>
                {employees
                  .filter((employee) => `${employee.full_name} ${employee.email ?? ''} ${employee.employee_code ?? ''}`
                    .toLowerCase().includes(manualSearch.trim().toLowerCase()))
                  .map((employee) => (
                    <option key={employee.id} value={employee.id}>
                      {employee.full_name} · {employee.employee_code}
                    </option>
                  ))}
              </select>
            </label>
            <label className="text-sm">
              Punch type
              <select
                value={manualForm.punchType}
                disabled={manualForm.status === 'LEAVE'}
                onChange={(event) => setManualForm({ ...manualForm, punchType: event.target.value })}
                className="mt-1 block w-full rounded-lg border border-slate-700 bg-slate-900 px-3 py-2 disabled:opacity-60"
              >
                <option value="check_in">Check-in</option>
                <option value="check_out">Check-out</option>
                <option value="both">Both punches</option>
              </select>
            </label>
            <label className="text-sm">
              Status
              <select
                value={manualForm.status}
                onChange={(event) => {
                  const status = event.target.value
                  setManualForm({
                    ...manualForm,
                    status,
                    punchType: status === 'LEAVE' ? 'both' : manualForm.punchType,
                    checkIn: status === 'LEAVE' ? '' : manualForm.checkIn,
                    checkOut: status === 'LEAVE' ? '' : manualForm.checkOut,
                  })
                }}
                className="mt-1 block w-full rounded-lg border border-slate-700 bg-slate-900 px-3 py-2"
              >
                {manualStatuses.map((status) => (
                  <option key={status} value={status}>{status.replace('_', ' ')}</option>
                ))}
              </select>
            </label>
            <label className="text-sm">
              Check-in time
              <input
                type="time"
                value={manualForm.checkIn}
                disabled={manualForm.status === 'LEAVE' || manualForm.punchType === 'check_out'}
                required={manualForm.status !== 'LEAVE' && manualForm.punchType !== 'check_out'}
                onChange={(event) => setManualForm({ ...manualForm, checkIn: event.target.value })}
                className="mt-1 block w-full rounded-lg border border-slate-700 bg-slate-900 px-3 py-2 disabled:opacity-60"
              />
            </label>
            <label className="text-sm">
              Check-out time
              <input
                type="time"
                value={manualForm.checkOut}
                disabled={manualForm.status === 'LEAVE' || manualForm.punchType === 'check_in'}
                required={manualForm.status !== 'LEAVE' && manualForm.punchType !== 'check_in'}
                onChange={(event) => setManualForm({ ...manualForm, checkOut: event.target.value })}
                className="mt-1 block w-full rounded-lg border border-slate-700 bg-slate-900 px-3 py-2 disabled:opacity-60"
              />
            </label>
          </div>
          <label className="mt-3 block text-sm">
            Reason / note (required, 5-500 characters)
            <textarea
              required
              minLength={5}
              maxLength={500}
              rows="2"
              value={manualForm.reason}
              onChange={(event) => setManualForm({ ...manualForm, reason: event.target.value })}
              className="mt-1 block w-full rounded-lg border border-slate-700 bg-slate-900 px-3 py-2"
            />
          </label>
          <div className="mt-4 flex flex-wrap gap-2">
            <button type="submit" disabled={saving} className="rounded-lg bg-cyan-500 px-4 py-2 text-sm font-semibold text-slate-950 disabled:opacity-50">
              {saving ? 'Saving...' : 'Save manual attendance'}
            </button>
            <button type="button" disabled={saving} onClick={() => setManualOpen(false)} className="rounded-lg border border-slate-700 px-4 py-2 text-sm">
              Cancel
            </button>
          </div>
        </form>
      )}

      {editing && form && (
        <form onSubmit={saveCorrection} className="mt-5 rounded-lg border border-cyan-900 bg-slate-950 p-4">
          <h3 className="font-semibold">Correct attendance: {editing.full_name}</h3>
          <p className="mt-1 text-xs text-slate-400">{date}</p>
          <div className="mt-4 grid gap-3 sm:grid-cols-3">
            <label className="text-sm">
              Status
              <select
                value={form.status}
                onChange={(event) => setForm({ ...form, status: event.target.value })}
                className="mt-1 block w-full rounded-lg border border-slate-700 bg-slate-900 px-3 py-2"
              >
                {statuses.map((status) => <option key={status} value={status}>{status.replace('_', ' ')}</option>)}
              </select>
            </label>
            <label className="text-sm">
              Check-in
              <input
                type="datetime-local"
                value={form.checkIn}
                disabled
                onChange={(event) => setForm({ ...form, checkIn: event.target.value })}
                className="mt-1 block w-full rounded-lg border border-slate-700 bg-slate-900 px-3 py-2 disabled:opacity-70"
              />
            </label>
            <label className="text-sm">
              Check-out
              <input
                type="datetime-local"
                value={form.checkOut}
                disabled
                onChange={(event) => setForm({ ...form, checkOut: event.target.value })}
                className="mt-1 block w-full rounded-lg border border-slate-700 bg-slate-900 px-3 py-2 disabled:opacity-70"
              />
            </label>
          </div>
          <label className="mt-3 block text-sm">
            Reason for correction (required)
            <textarea
              required
              minLength={5}
              maxLength={500}
              rows="2"
              value={form.reason}
              onChange={(event) => setForm({ ...form, reason: event.target.value })}
              className="mt-1 block w-full rounded-lg border border-slate-700 bg-slate-900 px-3 py-2"
            />
          </label>
          <div className="mt-4 flex gap-2">
            <button type="submit" disabled={saving} className="rounded-lg bg-cyan-500 px-4 py-2 text-sm font-semibold text-slate-950 disabled:opacity-50">
              {saving ? 'Saving...' : 'Save correction'}
            </button>
            <button type="button" disabled={saving} onClick={() => { setEditing(null); setForm(null) }} className="rounded-lg border border-slate-700 px-4 py-2 text-sm">
              Cancel
            </button>
          </div>
        </form>
      )}
    </section>
  )
}
