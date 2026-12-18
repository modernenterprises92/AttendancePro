import { useCallback, useEffect, useState } from 'react'
import { supabase } from '../../lib/supabase'
import { getAttendanceSourceLabel } from '../../lib/attendanceSource'
import AttendanceDayTimeline from './AttendanceDayTimeline'
import { loadAttendanceTimeline } from '../../lib/attendanceTimeline'

const statuses = ['PRESENT', 'ABSENT', 'HALF_DAY', 'LATE', 'EARLY_DEPARTURE', 'ON_LEAVE']
const manualStatuses = ['PRESENT', 'HALF_DAY', 'REMOTE', 'LEAVE', 'REGULARIZED']
const EMPLOYEE_PAGE_SIZE = 10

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

export default function TeamAttendanceManager({
  companyId,
  isCompanyAdmin,
  onFaceRequirementChanged,
  timeZone = 'Asia/Kolkata',
}) {
  const [date, setDate] = useState(localDateValue)
  const [employees, setEmployees] = useState([])
  const [records, setRecords] = useState([])
  const [attendanceBreaks, setAttendanceBreaks] = useState([])
  const [siteVisits, setSiteVisits] = useState([])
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
  const [employeeSearch, setEmployeeSearch] = useState('')
  const [statusFilter, setStatusFilter] = useState('ALL')
  const [employeePage, setEmployeePage] = useState(1)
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
      .select('id,employee_code,full_name,email,attendance_mode,attendance_face_verification_required,gps_attendance_required,geofence_required,assigned_geofence_id,assigned_geofence_ids,face_enrollment_allowed')
      .eq('company_id', companyId)
      .eq('employment_status', 'ACTIVE')
      .order('full_name')

    if (employeeResult.error) {
      setError(employeeResult.error.message)
      setEmployees([])
      setRecords([])
      setAttendanceBreaks([])
      setSiteVisits([])
      setLoading(false)
      return
    }

    const employeeRows = employeeResult.data ?? []
    const assignedGeofenceIds = [...new Set(employeeRows.flatMap((employee) => (
      Array.isArray(employee.assigned_geofence_ids) && employee.assigned_geofence_ids.length
        ? employee.assigned_geofence_ids
        : employee.assigned_geofence_id
          ? [employee.assigned_geofence_id]
          : []
    )))]
    const geofenceResult = assignedGeofenceIds.length
      ? await supabase
        .from('geofences')
        .select('id,name')
        .eq('company_id', companyId)
        .eq('is_active', true)
        .in('id', assignedGeofenceIds)
      : { data: [], error: null }
    if (geofenceResult.error) setError(geofenceResult.error.message)
    const geofenceById = new Map((geofenceResult.data ?? []).map((geofence) => [geofence.id, geofence]))
    const nextEmployees = employeeRows.map((employee) => {
      const employeeGeofenceIds = Array.isArray(employee.assigned_geofence_ids) && employee.assigned_geofence_ids.length
        ? employee.assigned_geofence_ids
        : employee.assigned_geofence_id
          ? [employee.assigned_geofence_id]
          : []
      return {
        ...employee,
        authorized_sites: employeeGeofenceIds
          .map((id) => geofenceById.get(id))
          .filter(Boolean),
      }
    })
    setEmployees(nextEmployees)
    if (!nextEmployees.length) {
      setRecords([])
      setAttendanceBreaks([])
      setSiteVisits([])
      setVerificationHistory([])
      setOnDutyRequests([])
      setLoading(false)
      return
    }

    const recordResult = await supabase
      .from('attendance_records')
      .select('id,employee_id,attendance_date,status,check_in_at,check_out_at,check_in_lat,check_in_lng,check_out_lat,check_out_lng,remote_note,late_minutes,working_minutes,overtime_minutes,verified,verification_status,source,site_name,check_in_site_name,check_out_site_name,reason,marked_by')
      .eq('company_id', companyId)
      .eq('attendance_date', date)
      .in('employee_id', nextEmployees.map((employee) => employee.id))
      .order('check_in_at', { ascending: true })

    if (recordResult.error) {
      setError(recordResult.error.message)
      setRecords([])
      setAttendanceBreaks([])
      setSiteVisits([])
      setVerificationHistory([])
      setOnDutyRequests([])
    }
    else {
      const nextRecords = recordResult.data ?? []
      setRecords(nextRecords)
      try {
        const timeline = await loadAttendanceTimeline(
          supabase,
          companyId,
          nextRecords.map((record) => record.id),
          {
            employeeIds: nextEmployees.map((employee) => employee.id),
            startDate: date,
            endDate: date,
          },
        )
        setAttendanceBreaks(timeline.breaks)
        setSiteVisits(timeline.siteVisits)
      } catch (timelineError) {
        setError(timelineError.message || 'Unable to load break and site visit history.')
        setAttendanceBreaks([])
        setSiteVisits([])
      }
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
    if (!nextValues.gpsRequired && (
      nextValues.geofenceRequired
      || employee.assigned_geofence_id
      || employee.assigned_geofence_ids?.length
    )) {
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
  const timelineByRecordId = new Map()
  const siteVisitsByEmployeeDate = new Map()
  attendanceBreaks.forEach((attendanceBreak) => {
    const timeline = timelineByRecordId.get(attendanceBreak.attendance_record_id) ?? { breaks: [], siteVisits: [] }
    timeline.breaks.push(attendanceBreak)
    timelineByRecordId.set(attendanceBreak.attendance_record_id, timeline)
  })
  siteVisits.forEach((visit) => {
    if (visit.attendance_record_id) {
      const timeline = timelineByRecordId.get(visit.attendance_record_id) ?? { breaks: [], siteVisits: [] }
      timeline.siteVisits.push(visit)
      timelineByRecordId.set(visit.attendance_record_id, timeline)
    }
    const key = `${visit.employee_id}:${visit.attendance_date}`
    const rows = siteVisitsByEmployeeDate.get(key) ?? []
    rows.push(visit)
    siteVisitsByEmployeeDate.set(key, rows)
  })
  const filteredEmployees = employees.filter((employee) => {
    const searchText = `${employee.full_name ?? ''} ${employee.employee_code ?? ''} ${employee.email ?? ''}`.toLowerCase()
    const recordStatus = recordByEmployee.get(employee.id)?.status ?? 'NOT_RECORDED'
    return searchText.includes(employeeSearch.trim().toLowerCase())
      && (statusFilter === 'ALL' || recordStatus === statusFilter)
  })
  const employeePageCount = Math.max(1, Math.ceil(filteredEmployees.length / EMPLOYEE_PAGE_SIZE))
  const currentEmployeePage = Math.min(employeePage, employeePageCount)
  const visibleEmployees = filteredEmployees.slice(
    (currentEmployeePage - 1) * EMPLOYEE_PAGE_SIZE,
    currentEmployeePage * EMPLOYEE_PAGE_SIZE,
  )
  const firstVisibleEmployee = filteredEmployees.length
    ? (currentEmployeePage - 1) * EMPLOYEE_PAGE_SIZE + 1
    : 0
  const lastVisibleEmployee = Math.min(currentEmployeePage * EMPLOYEE_PAGE_SIZE, filteredEmployees.length)
  const renderEmployeePagination = () => (
    <div className="mt-4 flex flex-wrap items-center justify-between gap-3 rounded-lg border border-slate-800 bg-slate-950 px-3 py-2">
      <p className="text-xs text-slate-400">
        Showing {firstVisibleEmployee}–{lastVisibleEmployee} of {filteredEmployees.length} employees
      </p>
      <div className="flex items-center gap-2">
        <button
          type="button"
          onClick={() => setEmployeePage(currentEmployeePage - 1)}
          disabled={currentEmployeePage <= 1}
          aria-label="Previous employee page"
          className="min-h-9 rounded-md border border-slate-700 px-3 text-xs font-medium disabled:opacity-40"
        >
          Previous
        </button>
        <span className="min-w-16 text-center text-xs text-slate-400">
          Page {currentEmployeePage} of {employeePageCount}
        </span>
        <button
          type="button"
          onClick={() => setEmployeePage(currentEmployeePage + 1)}
          disabled={currentEmployeePage >= employeePageCount}
          aria-label="Next employee page"
          className="min-h-9 rounded-md border border-slate-700 px-3 text-xs font-medium disabled:opacity-40"
        >
          Next
        </button>
      </div>
    </div>
  )
  const attendanceSummary = [
    { label: 'Active employees', value: employees.length },
    { label: 'Attendance recorded', value: recordByEmployee.size },
    { label: 'Not recorded', value: Math.max(0, employees.length - recordByEmployee.size) },
    { label: 'On-duty pending', value: onDutyRequests.filter((request) => request.approval_status === 'PENDING').length },
  ]

  return (
    <section className="mt-6 min-w-0 rounded-xl border border-slate-800 bg-slate-900 p-4 sm:p-5">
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
                setEmployeePage(1)
                setLoading(true)
                setError('')
                setSuccess('')
                setEditing(null)
                setForm(null)
              }}
              className="mt-1 block min-h-11 w-full rounded-lg border border-slate-700 bg-slate-950 px-3 py-2"
            />
          </label>
          {isCompanyAdmin && <button
            type="button"
            data-feedback-target="team-manual-attendance-panel"
            onClick={() => openManualForm()}
            disabled={!employees.length || saving}
            className="min-h-11 w-full rounded-lg bg-cyan-500 px-4 py-2 text-sm font-semibold text-slate-950 disabled:opacity-50 sm:w-auto"
          >
            Add manual attendance
          </button>}
        </div>
      </div>

      {error && <div role="alert" className="mt-4 rounded-lg border border-red-800 bg-red-950/40 p-3 text-sm text-red-200">{error}</div>}
      {success && <div role="status" className="mt-4 rounded-lg border border-emerald-800 bg-emerald-950/40 p-3 text-sm text-emerald-200">{success}</div>}
      <p className="mt-3 text-xs text-slate-500">Manual punches require a reason and are tagged admin_manual. Status-only corrections remain separate.</p>

      {!loading && employees.length > 0 && (
        <>
          <div className="mt-4 grid grid-cols-2 gap-3 lg:grid-cols-4">
            {attendanceSummary.map((item) => (
              <div key={item.label} className="min-w-0 rounded-lg border border-slate-800 bg-slate-950 p-3">
                <p className="text-xs text-slate-400">{item.label}</p>
                <p className="mt-1 text-xl font-semibold text-slate-100">{item.value}</p>
              </div>
            ))}
          </div>
          <div className="mt-4 grid gap-3 sm:grid-cols-2">
            <label className="text-sm text-slate-300">
              Search team
              <input
                type="search"
                value={employeeSearch}
                onChange={(event) => {
                  setEmployeeSearch(event.target.value)
                  setEmployeePage(1)
                }}
                placeholder="Name, employee code, or email"
                className="mt-1 block min-h-11 w-full rounded-lg border border-slate-700 bg-slate-950 px-3 py-2"
              />
            </label>
            <label className="text-sm text-slate-300">
              Attendance status
              <select
                value={statusFilter}
                onChange={(event) => {
                  setStatusFilter(event.target.value)
                  setEmployeePage(1)
                }}
                className="mt-1 block min-h-11 w-full rounded-lg border border-slate-700 bg-slate-950 px-3 py-2"
              >
                <option value="ALL">All statuses</option>
                <option value="NOT_RECORDED">Not recorded</option>
                <option value="PRESENT">Present</option>
                <option value="ABSENT">Absent</option>
                <option value="HALF_DAY">Half day</option>
                <option value="LATE">Late</option>
                <option value="EARLY_DEPARTURE">Early departure</option>
                <option value="ON_LEAVE">On leave</option>
                <option value="LEAVE">Leave</option>
                <option value="REGULARIZED">Regularized</option>
                <option value="REMOTE">Remote</option>
              </select>
            </label>
          </div>
        </>
      )}

      {loading ? (
        <p className="mt-5 text-sm text-slate-400">Loading attendance...</p>
      ) : employees.length === 0 ? (
        <p className="mt-5 text-sm text-slate-400">No active employees found.</p>
      ) : filteredEmployees.length === 0 ? (
        <p className="mt-5 rounded-lg border border-slate-800 bg-slate-950 p-4 text-sm text-slate-400">No team members match this search or status.</p>
      ) : (
        <>
          {employeePageCount > 1 && renderEmployeePagination()}
          <div className="mt-4 grid gap-3 xl:hidden">
            {visibleEmployees.map((employee) => {
              const record = recordByEmployee.get(employee.id)
              const onDutyRequest = onDutyByEmployee.get(employee.id)
              const dailySiteVisits = siteVisitsByEmployeeDate.get(`${employee.id}:${date}`) ?? []
              const verifications = verificationsByRecord.get(record?.id) ?? []
              return (
                <article key={employee.id} className="min-w-0 rounded-lg border border-slate-800 bg-slate-950 p-4">
                  <div className="flex min-w-0 flex-wrap items-start justify-between gap-2">
                    <div className="min-w-0">
                      <h3 className="break-words font-semibold">{employee.full_name}</h3>
                      <p className="mt-0.5 text-xs text-slate-400">{employee.employee_code}</p>
                    </div>
                    <span className="shrink-0 rounded-full border border-slate-700 px-2.5 py-1 text-xs font-semibold text-slate-200">
                      {record?.status ?? 'NOT_RECORDED'}
                    </span>
                  </div>

                  <dl className="mt-4 grid grid-cols-2 gap-3 text-sm">
                    <div className="min-w-0 rounded-lg border border-slate-800 p-3">
                      <dt className="text-xs text-slate-400">Check in</dt>
                      <dd className="mt-1 font-medium">{formatTime(record?.check_in_at)}</dd>
                      {record?.check_in_site_name && <dd className="mt-1 text-xs text-cyan-300">{record.check_in_site_name}</dd>}
                    </div>
                    <div className="min-w-0 rounded-lg border border-slate-800 p-3">
                      <dt className="text-xs text-slate-400">Check out</dt>
                      <dd className="mt-1 font-medium">{formatTime(record?.check_out_at)}</dd>
                      {record?.check_out_site_name && <dd className="mt-1 text-xs text-cyan-300">{record.check_out_site_name}</dd>}
                    </div>
                    <div className="col-span-2 rounded-lg border border-slate-800 p-3 text-xs">
                      <dt className="text-slate-400">Late / worked / overtime</dt>
                      <dd className="mt-1 font-medium">
                        {record?.late_minutes ?? 0}m late · {record?.working_minutes ?? '—'}m worked · {record?.overtime_minutes ?? 0}m OT
                      </dd>
                    </div>
                  </dl>

                  <details className="mt-3 rounded-lg border border-slate-800 p-3">
                    <summary className="cursor-pointer text-sm font-medium text-cyan-300">More details, sites &amp; controls</summary>
                    <div className="mt-3">
                      {(record || dailySiteVisits.length > 0) && (
                        <AttendanceDayTimeline
                          record={record}
                          breaks={timelineByRecordId.get(record?.id)?.breaks}
                          siteVisits={dailySiteVisits}
                          timeZone={timeZone}
                          title={`${employee.full_name}'s attendance timeline`}
                        />
                      )}

                      {record?.status === 'REMOTE' && (
                        <div className="mt-3 rounded-lg border border-cyan-900 bg-cyan-950/30 p-3 text-xs">
                          <p className="font-semibold text-cyan-200">Remote · Field</p>
                          {record.remote_note && <p className="mt-1 break-words text-slate-300">{record.remote_note}</p>}
                          {(record.check_in_lat != null && record.check_in_lng != null) && (
                            <p className="mt-2 text-slate-400">GPS in: {Number(record.check_in_lat).toFixed(5)}, {Number(record.check_in_lng).toFixed(5)}</p>
                          )}
                          {(record.check_out_lat != null && record.check_out_lng != null) && (
                            <p className="mt-1 text-slate-400">GPS out: {Number(record.check_out_lat).toFixed(5)}, {Number(record.check_out_lng).toFixed(5)}</p>
                          )}
                        </div>
                      )}

                      <div className="mt-3 flex flex-wrap items-center gap-x-3 gap-y-1 text-xs text-slate-400">
                        <span>Source: {record ? getAttendanceSourceLabel(record.source) : '—'}</span>
                        {record?.site_name && <span className="break-words">{record.site_name}</span>}
                        <span>Face: {record?.verification_status ?? 'No verification'}</span>
                      </div>
                      {employee.authorized_sites.length > 0 && (
                        <p className="mt-2 text-xs text-slate-400">
                          Authorized sites: {employee.authorized_sites.map((site) => site.name).join(', ')}
                        </p>
                      )}
                      {record?.reason && <p className="mt-2 break-words text-xs text-slate-500">Note: {record.reason}</p>}

                      {onDutyRequest && (
                        <div className="mt-3 rounded-lg border border-slate-800 p-3">
                          <p className="text-xs text-slate-400">On-duty approval</p>
                          <p className={`mt-1 text-sm font-semibold ${onDutyRequest.approval_status === 'APPROVED' ? 'text-emerald-300' : onDutyRequest.approval_status === 'REJECTED' ? 'text-red-300' : 'text-amber-300'}`}>
                            {onDutyRequest.approval_status}
                          </p>
                          {onDutyRequest.visit_note && <p className="mt-1 break-words text-xs text-slate-400">{onDutyRequest.visit_note}</p>}
                          {onDutyRequest.approval_status === 'PENDING' && (
                            <div className="mt-3 flex flex-wrap gap-2">
                              <button type="button" onClick={() => reviewOnDuty(onDutyRequest, 'APPROVED')} className="min-h-10 rounded-md bg-emerald-500 px-3 py-2 text-xs font-semibold text-slate-950">Approve</button>
                              <button type="button" onClick={() => reviewOnDuty(onDutyRequest, 'REJECTED')} className="min-h-10 rounded-md border border-red-800 px-3 py-2 text-xs text-red-200">Reject</button>
                            </div>
                          )}
                        </div>
                      )}

                      <details className="mt-3 rounded-lg border border-slate-800 p-3">
                        <summary className="cursor-pointer text-sm font-medium">Face verification &amp; controls</summary>
                        <div className="mt-3">
                          <p className="text-xs text-slate-400">Face verification: {employee.attendance_face_verification_required ? 'Required' : 'Admin-exempt'}</p>
                          {isCompanyAdmin && (
                            <>
                              <button
                                type="button"
                                disabled={Boolean(savingFaceRequirementFor) || saving}
                                onClick={() => toggleFaceRequirement(employee)}
                                className="mt-2 min-h-10 rounded-md border border-slate-700 px-3 py-2 text-xs disabled:opacity-50"
                              >
                                {savingFaceRequirementFor === employee.id
                                  ? 'Saving...'
                                  : employee.attendance_face_verification_required
                                    ? 'Allow without face'
                                    : 'Require face'}
                              </button>
                              <div className="mt-3 flex flex-wrap gap-2">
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
                                    className="min-h-10 rounded-md border border-slate-700 px-3 py-2 text-xs disabled:opacity-50"
                                  >
                                    {savingControlsFor === employee.id ? 'Saving...' : `${label}: ${enabled ? 'On' : 'Off'}`}
                                  </button>
                                ))}
                              </div>
                            </>
                          )}
                          <div className="mt-4 border-t border-slate-800 pt-3">
                            <p className="text-xs font-medium text-slate-300">Face verification history</p>
                            {verifications.length ? (
                              <ul className="mt-2 space-y-3">
                                {verifications.map((verification) => (
                                  <li key={verification.id} className="text-xs">
                                    <span className={verification.verification_status === 'VERIFIED' ? 'text-emerald-300' : 'text-amber-300'}>
                                      {verification.event_type ? `${verification.event_type} · ` : ''}{verification.verification_status}
                                    </span>
                                    <span className="mt-1 block break-words text-slate-500">
                                      {verification.created_at ? new Date(verification.created_at).toLocaleString() : '—'}
                                      {verification.confidence !== null ? ` · confidence ${Number(verification.confidence).toFixed(2)}` : ''}
                                      {verification.minimum_confidence_used !== null ? ` / minimum ${Number(verification.minimum_confidence_used).toFixed(2)}` : ''}
                                      {verification.identity_verified ? ' · identity passed' : ''}
                                      {verification.liveness_verified ? ' · liveness passed' : ''}
                                    </span>
                                    {verification.provider_request_id && (
                                      <span className="mt-1 block break-all text-slate-500">Provider request: {verification.provider_request_id}</span>
                                    )}
                                  </li>
                                ))}
                              </ul>
                            ) : (
                              <p className="mt-2 text-xs text-slate-500">{record?.verification_status ?? 'No verification'}</p>
                            )}
                          </div>
                        </div>
                      </details>
                    </div>
                  </details>

                  {isCompanyAdmin && (
                    <button
                      type="button"
                      data-feedback-target="team-attendance-correction-panel"
                      onClick={() => startCorrection(employee, record)}
                      className="mt-3 min-h-11 w-full rounded-lg border border-slate-700 px-4 py-2 text-sm font-medium hover:bg-slate-800"
                    >
                      Correct attendance
                    </button>
                  )}
                </article>
              )
            })}
          </div>

          <div className="mt-4 hidden min-w-0 overflow-x-auto overscroll-x-contain xl:block">
          <table className="min-w-[1100px] w-full text-left text-sm">
            <thead className="text-slate-400">
              <tr>
                <th className="p-2">Employee</th>
                <th className="p-2">Face verification</th>
                <th className="p-2">Status</th>
                <th className="p-2">Late / work / OT</th>
                <th className="p-2">Check in</th>
                <th className="p-2">Check out</th>
                <th className="p-2">Source</th>
                <th className="p-2">Day timeline</th>
                <th className="p-2">On-duty approval</th>
                <th className="p-2">Face verification history</th>
                <th className="p-2">Action</th>
              </tr>
            </thead>
            <tbody>
              {visibleEmployees.map((employee) => {
                const record = recordByEmployee.get(employee.id)
                const onDutyRequest = onDutyByEmployee.get(employee.id)
                const dailySiteVisits = siteVisitsByEmployeeDate.get(`${employee.id}:${date}`) ?? []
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
                              className="min-h-10 rounded-md border border-slate-700 px-2 py-1 text-[11px] disabled:opacity-50"
                            >
                              {savingControlsFor === employee.id ? 'Saving...' : `${label}: ${enabled ? 'On' : 'Off'}`}
                            </button>
                          ))}
                        </div>
                      )}
                    </td>
                    <td className="p-2">
                      {record?.status === 'REMOTE' ? (
                        <>
                          <span className="rounded-full border border-cyan-800 bg-cyan-950/50 px-2 py-1 text-xs font-semibold text-cyan-200">REMOTE · Field</span>
                          {record.remote_note && <p className="mt-2 max-w-xs whitespace-normal text-xs text-slate-400">{record.remote_note}</p>}
                          {record.check_in_lat != null && record.check_in_lng != null && (
                            <p className="mt-1 text-xs text-slate-500">GPS in: {Number(record.check_in_lat).toFixed(5)}, {Number(record.check_in_lng).toFixed(5)}</p>
                          )}
                          {record.check_out_lat != null && record.check_out_lng != null && (
                            <p className="mt-1 text-xs text-slate-500">GPS out: {Number(record.check_out_lat).toFixed(5)}, {Number(record.check_out_lng).toFixed(5)}</p>
                          )}
                        </>
                      ) : record?.status ?? 'NOT_RECORDED'}
                    </td>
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
                          {record.check_in_site_name && <span className="mt-1 block text-xs text-cyan-300">In: {record.check_in_site_name}</span>}
                          {record.check_out_site_name && <span className="mt-1 block text-xs text-cyan-300">Out: {record.check_out_site_name}</span>}
                          {!record.check_in_site_name && !record.check_out_site_name && record.site_name && (
                            <span className="mt-1 block text-xs text-slate-400">{record.site_name}</span>
                          )}
                        </>
                      ) : '—'}
                    </td>
                    <td className="p-2">
                      {record || dailySiteVisits.length > 0 ? (
                        <details className="min-w-52">
                          <summary className="cursor-pointer text-cyan-300">View timeline</summary>
                          <AttendanceDayTimeline
                            record={record}
                            breaks={timelineByRecordId.get(record?.id)?.breaks}
                            siteVisits={dailySiteVisits}
                            timeZone={timeZone}
                            title={`${employee.full_name}'s attendance timeline`}
                          />
                        </details>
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
                              <button type="button" onClick={() => reviewOnDuty(onDutyRequest, 'APPROVED')} className="min-h-10 rounded-md bg-emerald-500 px-2 py-1 text-xs font-semibold text-slate-950">Approve</button>
                              <button type="button" onClick={() => reviewOnDuty(onDutyRequest, 'REJECTED')} className="min-h-10 rounded-md border border-red-800 px-2 py-1 text-xs text-red-200">Reject</button>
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
                        data-feedback-target="team-attendance-correction-panel"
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
          {employeePageCount > 1 && renderEmployeePagination()}
        </>
      )}

      {manualOpen && (
        <form id="team-manual-attendance-panel" onSubmit={saveManualAttendance} className="mt-5 scroll-mt-24 rounded-lg border border-cyan-900 bg-slate-950 p-4">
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
        <form id="team-attendance-correction-panel" onSubmit={saveCorrection} className="mt-5 scroll-mt-24 rounded-lg border border-cyan-900 bg-slate-950 p-4">
          <h3 className="font-semibold">Correct attendance status: {editing.full_name}</h3>
          <p className="mt-1 text-xs text-slate-400">{date}</p>
          <p className="mt-2 rounded-lg border border-slate-800 bg-slate-900 p-3 text-xs text-slate-300">
            Check-in and check-out times are read-only here. To adjust punch times, use audited manual attendance; the record will be marked admin_manual and unverified.
          </p>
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
            <button
              type="button"
              data-feedback-target="team-manual-attendance-panel"
              disabled={saving}
              onClick={() => {
                openManualForm(editing.id)
                setEditing(null)
                setForm(null)
              }}
              className="min-h-10 rounded-lg border border-slate-700 px-4 py-2 text-sm disabled:opacity-50"
            >
              Edit punch times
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
