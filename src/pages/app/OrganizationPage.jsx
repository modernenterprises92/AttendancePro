import { useEffect, useRef, useState } from 'react'
import { supabase } from '../../lib/supabase'
import { useAuth } from '../../context/useAuth'

const tabs = [
  { id: 'features', label: 'Feature Controls' },
  { id: 'branches', label: 'Branches' },
  { id: 'departments', label: 'Departments' },
  { id: 'designations', label: 'Designations' },
  { id: 'employees', label: 'Employees' },
  { id: 'geofences', label: 'Geofences' },
]

export default function OrganizationPage() {
  const { activeMembership } = useAuth()
  const companyId = activeMembership?.company_id
  const [tab, setTab] = useState('employees')
  const [rows, setRows] = useState([])
  const [branches, setBranches] = useState([])
  const [departments, setDepartments] = useState([])
  const [designations, setDesignations] = useState([])
  const [geofences, setGeofences] = useState([])
  const [loading, setLoading] = useState(false)
  const [error, setError] = useState('')
  const [success, setSuccess] = useState('')
  const [query, setQuery] = useState('')
  const [editingRow, setEditingRow] = useState(null)
  const [geofenceBranches, setGeofenceBranches] = useState([])

  // Company Master Feature Flags
  const [features, setFeatures] = useState({
    face_verification_enabled: true,
    face_enrollment_enabled: true,
    gps_attendance_enabled: true,
    geofencing_enabled: true,
    qr_attendance_enabled: true,
    remote_attendance_enabled: false,
  })
  const [savingFeatures, setSavingFeatures] = useState(false)

  // Admin Face Enrollment Modal State
  const [enrollTarget, setEnrollTarget] = useState(null)
  const [enrollConsent, setEnrollConsent] = useState(false)
  const [enrollBlob, setEnrollBlob] = useState(null)
  const [enrollPreview, setEnrollPreview] = useState('')
  const [cameraOpen, setCameraOpen] = useState(false)
  const [enrollingBusy, setEnrollingBusy] = useState(false)
  const videoRef = useRef(null)
  const streamRef = useRef(null)

  async function loadFeatures() {
    if (!companyId) return
    const { data, error: settingsError } = await supabase
      .from('company_settings')
      .select('face_verification_enabled,face_enrollment_enabled,gps_attendance_enabled,geofencing_enabled,qr_attendance_enabled,remote_attendance_enabled')
      .eq('company_id', companyId)
      .maybeSingle()

    if (!settingsError && data) {
      setFeatures({
        face_verification_enabled: data.face_verification_enabled ?? true,
        face_enrollment_enabled: data.face_enrollment_enabled ?? true,
        gps_attendance_enabled: data.gps_attendance_enabled ?? true,
        geofencing_enabled: data.geofencing_enabled ?? true,
        qr_attendance_enabled: data.qr_attendance_enabled ?? true,
        remote_attendance_enabled: data.remote_attendance_enabled ?? false,
      })
    }
  }

  async function saveCompanyFeatures(event) {
    event.preventDefault()
    if (!companyId) return
    setSavingFeatures(true)
    setError('')
    setSuccess('')
    const { error: rpcError } = await supabase.rpc('update_company_attendance_features', {
      p_company_id: companyId,
      p_face_verification_enabled: features.face_verification_enabled,
      p_face_enrollment_enabled: features.face_enrollment_enabled,
      p_gps_attendance_enabled: features.gps_attendance_enabled,
      p_geofencing_enabled: features.geofencing_enabled,
      p_qr_attendance_enabled: features.qr_attendance_enabled,
      p_remote_attendance_enabled: features.remote_attendance_enabled,
    })
    if (rpcError) setError(rpcError.message)
    else setSuccess('Company attendance features updated successfully.')
    setSavingFeatures(false)
  }

  async function loadRelated() {
    if (!companyId) return
    const [branchResult, departmentResult, designationResult, geofenceResult] = await Promise.all([
      supabase.from('company_branches').select('id,name,code,address,is_active').eq('company_id', companyId).order('name'),
      supabase.from('departments').select('id,name,code,is_active').eq('company_id', companyId).order('name'),
      supabase.from('designations').select('id,name,code,is_active').eq('company_id', companyId).order('name'),
      supabase.from('geofences').select('id,name,branch_id,is_active').eq('company_id', companyId).eq('is_active', true).order('name'),
    ])
    setBranches(branchResult.data ?? [])
    setDepartments(departmentResult.data ?? [])
    setDesignations(designationResult.data ?? [])
    setGeofences(geofenceResult.data ?? [])
  }

  async function loadRows(nextTab = tab) {
    if (!companyId || nextTab === 'features') return
    setLoading(true)
    setError('')
    const table = nextTab === 'branches' ? 'company_branches' : nextTab
    const select = nextTab === 'employees'
      ? 'id,employee_code,full_name,email,phone,employment_status,joining_date,branch_id,department_id,designation_id,attendance_mode,geofence_required,assigned_geofence_id,biometric_enrollment_status,biometric_deletion_pending'
      : nextTab === 'branches'
        ? 'id,name,code,address,is_active'
        : nextTab === 'geofences'
          ? 'id,name,branch_id,latitude,longitude,radius_meters,is_active'
          : 'id,name,code,is_active'

    const { data, error: loadError } = await supabase
      .from(table)
      .select(select)
      .eq('company_id', companyId)
      .order(nextTab === 'employees' ? 'full_name' : 'name')

    if (loadError) setError(loadError.message)
    else setRows(data ?? [])
    setLoading(false)
  }

  useEffect(() => {
    if (!companyId) return
    loadFeatures()
    loadRelated()
    if (tab !== 'features') {
      loadRows(tab)
    }
    if (tab === 'geofences') {
      supabase.from('company_branches')
        .select('id,name')
        .eq('company_id', companyId)
        .eq('is_active', true)
        .order('name')
        .then(({ data, error: branchError }) => {
          if (branchError) setError(branchError.message)
          else setGeofenceBranches(data ?? [])
        })
    }
  }, [companyId, tab])

  // Admin Face Enrollment Camera & Upload Helpers
  function closeEnrollModal() {
    streamRef.current?.getTracks().forEach((t) => t.stop())
    streamRef.current = null
    setCameraOpen(false)
    if (enrollPreview) URL.revokeObjectURL(enrollPreview)
    setEnrollPreview('')
    setEnrollBlob(null)
    setEnrollConsent(false)
    setEnrollTarget(null)
  }

  async function startEnrollCamera() {
    setError('')
    try {
      streamRef.current?.getTracks().forEach((t) => t.stop())
      const stream = await navigator.mediaDevices.getUserMedia({
        video: { facingMode: { ideal: 'user' }, width: { ideal: 1280 }, height: { ideal: 960 } },
        audio: false,
      })
      streamRef.current = stream
      setCameraOpen(true)
      setTimeout(() => {
        if (videoRef.current) {
          videoRef.current.srcObject = stream
          videoRef.current.play().catch(() => {})
        }
      }, 50)
    } catch (err) {
      setError(err.message || 'Camera access failed. Check HTTPS and browser camera permissions.')
    }
  }

  async function captureEnrollSnapshot() {
    const video = videoRef.current
    if (!video || !video.videoWidth) {
      setError('Camera preview is not ready yet.')
      return
    }
    const canvas = document.createElement('canvas')
    canvas.width = video.videoWidth
    canvas.height = video.videoHeight
    canvas.getContext('2d')?.drawImage(video, 0, 0, canvas.width, canvas.height)
    const blob = await new Promise((resolve) => canvas.toBlob(resolve, 'image/jpeg', 0.85))
    if (!blob) {
      setError('Failed to capture snapshot.')
      return
    }
    if (enrollPreview) URL.revokeObjectURL(enrollPreview)
    setEnrollBlob(blob)
    setEnrollPreview(URL.createObjectURL(blob))
    streamRef.current?.getTracks().forEach((t) => t.stop())
    setCameraOpen(false)
  }

  function handleEnrollFileUpload(event) {
    const file = event.target.files?.[0]
    if (!file) return
    if (enrollPreview) URL.revokeObjectURL(enrollPreview)
    setEnrollBlob(file)
    setEnrollPreview(URL.createObjectURL(file))
  }

  async function submitAdminFaceEnrollment() {
    if (!enrollTarget || !enrollBlob) {
      setError('Capture or upload a clear front face photo first.')
      return
    }
    if (!enrollConsent) {
      setError('Biometric enrollment consent confirmation is required.')
      return
    }
    setEnrollingBusy(true)
    setError('')
    setSuccess('')

    try {
      const storagePath = `${companyId}/enrollment/${enrollTarget.id}/${crypto.randomUUID()}.jpg`
      const upload = await supabase.storage
        .from('attendance-verifications')
        .upload(storagePath, enrollBlob, { contentType: 'image/jpeg', upsert: false })

      if (upload.error) throw upload.error

      const { data, error: invokeError } = await supabase.functions.invoke('manage-biometric-enrollment', {
        body: {
          action: 'enroll',
          company_id: companyId,
          employee_id: enrollTarget.id,
          storage_path: upload.data.path,
          consent: true,
        },
      })

      if (invokeError || data?.error) {
        throw new Error(data?.error || invokeError?.message || 'Face enrollment failed.')
      }

      setSuccess(`Face enrolled successfully for ${enrollTarget.full_name}.`)
      closeEnrollModal()
      await loadRows('employees')
    } catch (err) {
      setError(err.message || 'Unable to complete face enrollment.')
    } finally {
      setEnrollingBusy(false)
    }
  }

  async function addRow(event) {
    event.preventDefault()
    const formElement = event.currentTarget
    setError('')
    setSuccess('')
    const form = new FormData(event.currentTarget)
    let table = tab
    let values

    if (tab === 'branches') {
      table = 'company_branches'
      values = {
        name: form.get('name')?.toString().trim(),
        code: form.get('code')?.toString().trim() || null,
        address: form.get('address')?.toString().trim() || null,
      }
    } else if (tab === 'geofences') {
      const latitude = Number(form.get('latitude'))
      const longitude = Number(form.get('longitude'))
      const radius = Number(form.get('radius'))
      if (
        !Number.isFinite(latitude) || latitude < -90 || latitude > 90 ||
        !Number.isFinite(longitude) || longitude < -180 || longitude > 180 ||
        !Number.isInteger(radius) || radius < 1 || radius > 100000
      ) {
        setError('Enter valid coordinates and a radius from 1 to 100,000 meters.')
        return
      }
      values = {
        name: form.get('name')?.toString().trim(),
        branch_id: form.get('branchId')?.toString() || null,
        latitude,
        longitude,
        radius_meters: radius,
      }
    } else if (tab === 'departments' || tab === 'designations') {
      values = {
        name: form.get('name')?.toString().trim(),
        code: form.get('code')?.toString().trim() || null,
      }
    } else {
      const employeeCode = form.get('employeeCode')?.toString().trim()
      const fullName = form.get('fullName')?.toString().trim()
      const normalizedEmail = form.get('email')?.toString().trim().toLowerCase() || null
      if (!employeeCode || !fullName) {
        setError('Employee code and full name are required.')
        return
      }
      const attendanceMode = form.get('attendanceMode')?.toString() === 'GPS_ONLY' ? 'GPS_ONLY' : 'SELFIE_GPS'
      const geofenceRequired = form.get('geofenceRequired') === 'on'
      const assignedGeofenceId = form.get('assignedGeofenceId')?.toString() || null

      values = {
        employee_code: employeeCode,
        full_name: fullName,
        email: normalizedEmail,
        phone: form.get('phone')?.toString().trim() || null,
        branch_id: form.get('branchId')?.toString() || null,
        department_id: form.get('departmentId')?.toString() || null,
        designation_id: form.get('designationId')?.toString() || null,
        joining_date: form.get('joiningDate')?.toString() || null,
        attendance_mode: attendanceMode,
        geofence_required: geofenceRequired,
        assigned_geofence_id: assignedGeofenceId,
        ...(!editingRow ? { employment_status: 'ACTIVE', salary_type: 'MONTHLY' } : {}),
      }
    }

    const insertValues = { ...values, company_id: companyId }
    if (tab !== 'employees' && tab !== 'geofences') insertValues.is_active = true
    const result = editingRow
      ? await supabase.from(table).update(values).eq('id', editingRow.id).eq('company_id', companyId)
      : await supabase.from(table).insert(insertValues)

    if (result.error) setError(result.error.message)
    else {
      formElement.reset()
      setSuccess(`${tab === 'employees' ? 'Employee' : tab.slice(0, -1)} ${editingRow ? 'updated' : 'added'} successfully.`)
      setEditingRow(null)
      await loadRelated()
      await loadRows()
    }
  }

  function startEditing(row) {
    setEditingRow(row)
    setError('')
    setSuccess('')
  }

  async function deleteRow(row) {
    const label = tab === 'employees' ? row.full_name : row.name
    if (!window.confirm(`Permanently delete "${label}"? This action cannot be undone.`)) return

    setError('')
    setSuccess('')
    const result = tab === 'employees'
      ? await supabase.rpc('delete_employee_if_unreferenced', {
          p_company_id: companyId,
          p_employee_id: row.id,
        })
      : await supabase
        .from(tab === 'branches' ? 'company_branches' : tab)
        .delete()
        .eq('id', row.id)
        .eq('company_id', companyId)

    if (result.error) {
      setError(result.error.message)
      return
    }

    setEditingRow(null)
    setSuccess(`${tab === 'employees' ? 'Employee' : tab.slice(0, -1)} permanently deleted.`)
    await loadRelated()
    await loadRows()
  }

  async function toggleActive(row) {
    setError('')
    const table = tab === 'branches' ? 'company_branches' : tab
    const { error: updateError } = await supabase
      .from(table)
      .update({ is_active: !row.is_active })
      .eq('id', row.id)
      .eq('company_id', companyId)
    if (updateError) setError(updateError.message)
    else await loadRows()
  }

  async function toggleEmployeeAccess(row) {
    const isActive = row.employment_status === 'ACTIVE'
    const confirmation = isActive
      ? `Deactivate ${row.full_name}? Their employee access will be disabled. Their login account and attendance/payroll history will be kept.`
      : `Reactivate ${row.full_name}'s employee access?`
    if (!window.confirm(confirmation)) return

    setError('')
    setSuccess('')
    const { error: statusError } = await supabase.rpc('set_employee_access_status', {
      p_company_id: companyId,
      p_employee_id: row.id,
      p_is_active: !isActive,
    })
    if (statusError) {
      setError(statusError.message)
      return
    }

    if (editingRow?.id === row.id) setEditingRow(null)
    setSuccess(isActive
      ? 'Employee access deactivated. Account and history were retained.'
      : 'Employee access reactivated.')
    await loadRows()
  }

  async function retryBiometricDeletion(row) {
    setError('')
    setSuccess('')
    const result = await supabase.functions.invoke('manage-biometric-enrollment', {
      body: {
        action: 'retry_delete',
        company_id: companyId,
        employee_id: row.id,
      },
    })
    if (result.error) {
      setError(result.data?.error || result.error.message)
      return
    }
    setSuccess(`Provider biometric deletion confirmed for ${row.full_name}.`)
    await loadRows()
  }

  const filteredRows = rows.filter((row) => {
    const haystack = tab === 'employees'
      ? `${row.employee_code ?? ''} ${row.full_name ?? ''} ${row.email ?? ''} ${row.attendance_mode ?? ''}`
      : tab === 'geofences'
        ? `${row.name ?? ''} ${geofenceBranches.find((branch) => branch.id === row.branch_id)?.name ?? ''}`
        : `${row.name ?? ''} ${row.code ?? ''}`
    return haystack.toLowerCase().includes(query.toLowerCase())
  })

  return (
    <main className="min-h-screen bg-slate-950 px-4 py-8 text-slate-100">
      <div className="mx-auto max-w-6xl">
        <p className="text-sm font-semibold uppercase tracking-widest text-cyan-400">Company administration</p>
        <h1 className="mt-2 text-3xl font-bold">Organization &amp; Feature Controls</h1>

        <div className="mt-6 flex flex-wrap gap-2">
          {tabs.map((item) => (
            <button
              key={item.id}
              type="button"
              onClick={() => { setTab(item.id); setQuery(''); setEditingRow(null); setError(''); setSuccess('') }}
              className={`rounded-lg px-4 py-2 text-sm font-semibold ${tab === item.id ? 'bg-cyan-500 text-slate-950' : 'border border-slate-700 text-slate-300'}`}
            >
              {item.label}
            </button>
          ))}
        </div>

        {error && <div role="alert" className="mt-5 rounded-lg border border-red-800 bg-red-950/40 p-3 text-sm text-red-200">{error}</div>}
        {success && <div role="status" className="mt-5 rounded-lg border border-emerald-800 bg-emerald-950/40 p-3 text-sm text-emerald-200">{success}</div>}

        {tab === 'features' ? (
          <section className="mt-6 rounded-xl border border-slate-800 bg-slate-900 p-6">
            <h2 className="text-xl font-semibold">Master Attendance Feature Switches</h2>
            <p className="mt-1 text-sm text-slate-400">
              Enable or disable company-wide attendance modules. Individual employee overrides can be configured in the Employees tab.
            </p>
            <form onSubmit={saveCompanyFeatures} className="mt-5 grid gap-4 sm:grid-cols-2">
              {[
                ['face_enrollment_enabled', 'Face Enrollment Module', 'Allow admin & employees to register biometric face profiles'],
                ['face_verification_enabled', 'Selfie Face Verification', 'Enforce biometric face matching on Selfie + GPS check-in/out'],
                ['gps_attendance_enabled', 'GPS Location Capture', 'Require GPS coordinates for employee attendance'],
                ['geofencing_enabled', 'Geofence Boundary Enforcement', 'Restrict attendance within active branch/company geofences'],
                ['qr_attendance_enabled', 'QR Token Attendance', 'Allow scanning/entering company or site QR tokens'],
                ['remote_attendance_enabled', 'Remote Attendance Fallback', 'Allow check-in outside geofences when geofence is not locked'],
              ].map(([key, title, desc]) => (
                <label
                  key={key}
                  className="flex items-start justify-between gap-4 rounded-xl border border-slate-800 bg-slate-950/70 p-4 cursor-pointer"
                >
                  <div>
                    <p className="font-semibold text-slate-100">{title}</p>
                    <p className="mt-1 text-xs text-slate-400">{desc}</p>
                  </div>
                  <input
                    type="checkbox"
                    checked={Boolean(features[key])}
                    onChange={(e) => setFeatures((prev) => ({ ...prev, [key]: e.target.checked }))}
                    className="mt-1 h-5 w-5 rounded border-slate-700 bg-slate-950 accent-cyan-500"
                  />
                </label>
              ))}
              <div className="sm:col-span-2 pt-2">
                <button
                  type="submit"
                  disabled={savingFeatures}
                  className="rounded-lg bg-cyan-500 px-6 py-2.5 text-sm font-semibold text-slate-950 disabled:opacity-50"
                >
                  {savingFeatures ? 'Saving settings...' : 'Save Feature Settings'}
                </button>
              </div>
            </form>
          </section>
        ) : (
          <div className="mt-6 grid gap-6 lg:grid-cols-[0.8fr_1.2fr]">
            <section className="rounded-xl border border-slate-800 bg-slate-900 p-5">
              <h2 className="text-xl font-semibold">{editingRow ? 'Edit' : 'Add'} {tab === 'employees' ? 'employee' : tab.slice(0, -1)}</h2>
              <form key={`${tab}-${editingRow?.id ?? 'new'}`} onSubmit={addRow} className="mt-4 space-y-3">
                {tab === 'employees' ? (
                  <>
                    <label className="block text-sm">Employee code
                      <input name="employeeCode" required defaultValue={editingRow?.employee_code ?? ''} placeholder="e.g. EMP-011" className="mt-1 w-full rounded-lg border border-slate-700 bg-slate-950 px-3 py-2.5" />
                    </label>
                    <label className="block text-sm">Full name
                      <input name="fullName" required defaultValue={editingRow?.full_name ?? ''} placeholder="Employee's full name" className="mt-1 w-full rounded-lg border border-slate-700 bg-slate-950 px-3 py-2.5" />
                    </label>
                    <label className="block text-sm">Sign-in email
                      <input name="email" type="email" defaultValue={editingRow?.email ?? ''} placeholder="employee@example.com" className="mt-1 w-full rounded-lg border border-slate-700 bg-slate-950 px-3 py-2.5" />
                    </label>
                    <label className="block text-sm">Phone number
                      <input name="phone" type="tel" defaultValue={editingRow?.phone ?? ''} placeholder="Employee's phone number" className="mt-1 w-full rounded-lg border border-slate-700 bg-slate-950 px-3 py-2.5" />
                    </label>
                    <label className="block text-sm">Joining date
                      <input name="joiningDate" type="date" defaultValue={editingRow?.joining_date ?? ''} className="mt-1 w-full rounded-lg border border-slate-700 bg-slate-950 px-3 py-2.5" />
                    </label>

                    <div className="rounded-lg border border-slate-800 bg-slate-950/70 p-3 space-y-3">
                      <p className="text-xs font-semibold uppercase tracking-wider text-cyan-400">Attendance &amp; Geofence Policy</p>
                      <label className="block text-sm">Attendance mode
                        <select
                          name="attendanceMode"
                          defaultValue={editingRow?.attendance_mode ?? 'SELFIE_GPS'}
                          className="mt-1 w-full rounded-lg border border-slate-700 bg-slate-950 px-3 py-2.5"
                        >
                          <option value="SELFIE_GPS">Selfie + GPS</option>
                          <option value="GPS_ONLY">GPS Only</option>
                        </select>
                      </label>
                      <label className="flex items-center gap-2.5 text-sm text-slate-200">
                        <input
                          type="checkbox"
                          name="geofenceRequired"
                          defaultChecked={editingRow ? Boolean(editingRow.geofence_required) : true}
                          className="h-4 w-4 rounded border-slate-700 bg-slate-950"
                        />
                        <span>Enforce geofence boundary check</span>
                      </label>
                      <label className="block text-sm">Assigned geofence (optional)
                        <select
                          name="assignedGeofenceId"
                          defaultValue={editingRow?.assigned_geofence_id ?? ''}
                          className="mt-1 w-full rounded-lg border border-slate-700 bg-slate-950 px-3 py-2.5"
                        >
                          <option value="">Branch / Company-wide active geofences</option>
                          {geofences.map((gf) => (
                            <option key={gf.id} value={gf.id}>{gf.name}</option>
                          ))}
                        </select>
                      </label>
                    </div>

                    <label className="block text-sm">Branch
                      <select name="branchId" defaultValue={editingRow?.branch_id ?? ''} className="mt-1 w-full rounded-lg border border-slate-700 bg-slate-950 px-3 py-2.5">
                        <option value="">Select a branch</option>
                        {branches.map((branch) => <option key={branch.id} value={branch.id}>{branch.name}</option>)}
                      </select>
                    </label>
                    <label className="block text-sm">Department
                      <select name="departmentId" defaultValue={editingRow?.department_id ?? ''} className="mt-1 w-full rounded-lg border border-slate-700 bg-slate-950 px-3 py-2.5">
                        <option value="">Select a department</option>
                        {departments.map((department) => <option key={department.id} value={department.id}>{department.name}</option>)}
                      </select>
                    </label>
                    <label className="block text-sm">Designation
                      <select name="designationId" defaultValue={editingRow?.designation_id ?? ''} className="mt-1 w-full rounded-lg border border-slate-700 bg-slate-950 px-3 py-2.5">
                        <option value="">Select a designation</option>
                        {designations.map((designation) => <option key={designation.id} value={designation.id}>{designation.name}</option>)}
                      </select>
                    </label>
                  </>
                ) : tab === 'geofences' ? (
                  <>
                    <label className="block text-sm">Geofence name
                      <input name="name" required maxLength="120" defaultValue={editingRow?.name ?? ''} placeholder="Main office" className="mt-1 w-full rounded-lg border border-slate-700 bg-slate-950 px-3 py-2.5" />
                    </label>
                    <label className="block text-sm">Branch
                      <select name="branchId" defaultValue={editingRow?.branch_id ?? ''} className="mt-1 w-full rounded-lg border border-slate-700 bg-slate-950 px-3 py-2.5">
                        <option value="">Company-wide</option>
                        {geofenceBranches.map((branch) => <option key={branch.id} value={branch.id}>{branch.name}</option>)}
                      </select>
                    </label>
                    <div className="grid grid-cols-2 gap-3">
                      <label className="block text-sm">Latitude
                        <input name="latitude" type="number" step="any" min="-90" max="90" required defaultValue={editingRow?.latitude ?? ''} className="mt-1 w-full rounded-lg border border-slate-700 bg-slate-950 px-3 py-2.5" />
                      </label>
                      <label className="block text-sm">Longitude
                        <input name="longitude" type="number" step="any" min="-180" max="180" required defaultValue={editingRow?.longitude ?? ''} className="mt-1 w-full rounded-lg border border-slate-700 bg-slate-950 px-3 py-2.5" />
                      </label>
                    </div>
                    <label className="block text-sm">Radius (meters)
                      <input name="radius" type="number" min="1" max="100000" required defaultValue={editingRow?.radius_meters ?? 100} className="mt-1 w-full rounded-lg border border-slate-700 bg-slate-950 px-3 py-2.5" />
                    </label>
                  </>
                ) : (
                  <>
                    <label className="block text-sm">Name
                      <input name="name" required defaultValue={editingRow?.name ?? ''} placeholder="Name" className="mt-1 w-full rounded-lg border border-slate-700 bg-slate-950 px-3 py-2.5" />
                    </label>
                    <label className="block text-sm">Code
                      <input name="code" defaultValue={editingRow?.code ?? ''} placeholder="Code" className="mt-1 w-full rounded-lg border border-slate-700 bg-slate-950 px-3 py-2.5" />
                    </label>
                    {tab === 'branches' && (
                      <label className="block text-sm">Address
                        <textarea name="address" defaultValue={editingRow?.address ?? ''} placeholder="Address" rows="3" className="mt-1 w-full rounded-lg border border-slate-700 bg-slate-950 px-3 py-2.5" />
                      </label>
                    )}
                  </>
                )}
                <button type="submit" className="w-full rounded-lg bg-cyan-500 px-4 py-2.5 font-semibold text-slate-950">{editingRow ? 'Save changes' : 'Add'}</button>
                {editingRow && (
                  <button type="button" onClick={() => setEditingRow(null)} className="w-full rounded-lg border border-slate-700 px-4 py-2 text-sm">
                    Cancel edit
                  </button>
                )}
              </form>
            </section>

            <section className="rounded-xl border border-slate-800 bg-slate-900 p-5">
              <div className="flex items-center justify-between gap-3">
                <h2 className="text-xl font-semibold">{tabs.find((item) => item.id === tab)?.label}</h2>
                <input value={query} onChange={(event) => setQuery(event.target.value)} placeholder="Search" className="w-44 rounded-lg border border-slate-700 bg-slate-950 px-3 py-2 text-sm" />
              </div>

              {loading ? (
                <p className="mt-5 text-sm text-slate-400">Loading...</p>
              ) : filteredRows.length === 0 ? (
                <p className="mt-5 text-sm text-slate-400">No records found.</p>
              ) : (
                <div className="mt-4 overflow-x-auto">
                  <table className="w-full text-left text-sm">
                    <thead className="text-slate-400">
                      <tr>
                        {tab === 'employees' ? (
                          <>
                            <th className="p-2">Code</th>
                            <th className="p-2">Name</th>
                            <th className="p-2">Policy</th>
                            <th className="p-2">Face Enrollment</th>
                            <th className="p-2">Actions</th>
                          </>
                        ) : tab === 'geofences' ? (
                          <>
                            <th className="p-2">Name</th>
                            <th className="p-2">Branch</th>
                            <th className="p-2">Coordinates</th>
                            <th className="p-2">Radius</th>
                            <th className="p-2">Actions</th>
                          </>
                        ) : (
                          <>
                            <th className="p-2">Name</th>
                            <th className="p-2">Code</th>
                            <th className="p-2">Status</th>
                            <th className="p-2">Actions</th>
                          </>
                        )}
                      </tr>
                    </thead>
                    <tbody>
                      {filteredRows.map((row) => (
                        tab === 'employees' ? (
                          <tr key={row.id} className="border-t border-slate-800">
                            <td className="p-2">{row.employee_code}</td>
                            <td className="p-2">
                              <p className="font-medium">{row.full_name}</p>
                              <p className="text-xs text-slate-400">{row.email || '-'}</p>
                            </td>
                            <td className="p-2 text-xs">
                              <span className={`inline-block rounded px-2 py-0.5 font-semibold ${row.attendance_mode === 'GPS_ONLY' ? 'bg-emerald-950 text-emerald-300 border border-emerald-800' : 'bg-cyan-950 text-cyan-300 border border-cyan-800'}`}>
                                {row.attendance_mode === 'GPS_ONLY' ? 'GPS Only' : 'Selfie + GPS'}
                              </span>
                              <p className="mt-1 text-slate-400">
                                {row.geofence_required
                                  ? `Fence: ${geofences.find((g) => g.id === row.assigned_geofence_id)?.name ?? 'Branch/Company'}`
                                  : 'No geofence'}
                              </p>
                            </td>
                            <td className="p-2 text-xs">
                              <div className="flex flex-col items-start gap-1.5">
                                <span>{row.biometric_enrollment_status ?? 'NOT_ENROLLED'}</span>
                                <button
                                  type="button"
                                  onClick={() => { setEnrollTarget(row); setError(''); setSuccess('') }}
                                  className="rounded-md border border-cyan-700 bg-cyan-950/40 px-2.5 py-1 text-xs font-medium text-cyan-300 hover:bg-cyan-900/50"
                                >
                                  {row.biometric_enrollment_status === 'ACTIVE' ? 'Re-enroll Face' : '+ Add Face'}
                                </button>
                                {row.biometric_deletion_pending && (
                                  <button type="button" onClick={() => retryBiometricDeletion(row)} className="rounded-md border border-amber-800 px-2 py-0.5 text-xs text-amber-300">
                                    Retry delete
                                  </button>
                                )}
                              </div>
                            </td>
                            <td className="p-2">
                              <div className="flex flex-wrap gap-1.5">
                                <button type="button" onClick={() => toggleEmployeeAccess(row)} className={`rounded-md border px-2 py-1 text-xs ${row.employment_status === 'ACTIVE' ? 'border-amber-800 text-amber-300' : 'border-emerald-800 text-emerald-300'}`}>
                                  {row.employment_status === 'ACTIVE' ? 'Deactivate' : 'Reactivate'}
                                </button>
                                <button type="button" onClick={() => startEditing(row)} className="rounded-md border border-slate-700 px-2 py-1 text-xs">Edit</button>
                                <button type="button" onClick={() => deleteRow(row)} className="rounded-md border border-red-800 px-2 py-1 text-xs text-red-300">Delete</button>
                              </div>
                            </td>
                          </tr>
                        ) : tab === 'geofences' ? (
                          <tr key={row.id} className="border-t border-slate-800">
                            <td className="p-2 font-medium">{row.name}</td>
                            <td className="p-2">{geofenceBranches.find((branch) => branch.id === row.branch_id)?.name ?? 'Company-wide'}</td>
                            <td className="p-2 text-slate-400">{row.latitude}, {row.longitude}</td>
                            <td className="p-2">{row.radius_meters} m</td>
                            <td className="p-2">
                              <div className="flex gap-2">
                                <button type="button" onClick={() => toggleActive(row)} className="rounded-md border border-slate-700 px-2 py-1 text-xs">{row.is_active ? 'Active' : 'Inactive'}</button>
                                <button type="button" onClick={() => startEditing(row)} className="rounded-md border border-slate-700 px-2 py-1 text-xs">Edit</button>
                                <button type="button" onClick={() => deleteRow(row)} className="rounded-md border border-red-800 px-2 py-1 text-xs text-red-300">Delete</button>
                              </div>
                            </td>
                          </tr>
                        ) : (
                          <tr key={row.id} className="border-t border-slate-800">
                            <td className="p-2 font-medium">{row.name}</td>
                            <td className="p-2 text-slate-400">{row.code || '-'}</td>
                            <td className="p-2">
                              <button type="button" onClick={() => toggleActive(row)} className="rounded-md border border-slate-700 px-2 py-1 text-xs">
                                {row.is_active ? 'Active' : 'Inactive'}
                              </button>
                            </td>
                            <td className="p-2">
                              <div className="flex gap-2">
                                <button type="button" onClick={() => startEditing(row)} className="rounded-md border border-slate-700 px-2 py-1 text-xs">Edit</button>
                                <button type="button" onClick={() => deleteRow(row)} className="rounded-md border border-red-800 px-2 py-1 text-xs text-red-300">Delete</button>
                              </div>
                            </td>
                          </tr>
                        )
                      ))}
                    </tbody>
                  </table>
                </div>
              )}
            </section>
          </div>
        )}

        {/* Admin Face Enrollment Modal */}
        {enrollTarget && (
          <div className="fixed inset-0 z-50 flex items-center justify-center bg-black/75 p-4">
            <div className="w-full max-w-md rounded-2xl border border-slate-800 bg-slate-900 p-5 text-slate-100 shadow-2xl">
              <div className="flex items-center justify-between">
                <h3 className="text-lg font-bold">Enroll Face: {enrollTarget.full_name}</h3>
                <button type="button" onClick={closeEnrollModal} className="rounded-lg border border-slate-700 px-2.5 py-1 text-xs">Close</button>
              </div>
              <p className="mt-1 text-xs text-slate-400">Employee Code: {enrollTarget.employee_code}</p>

              <div className="mt-4 flex flex-wrap gap-2">
                <button type="button" onClick={startEnrollCamera} className="rounded-lg border border-slate-700 px-3 py-2 text-xs font-medium hover:bg-slate-800">
                  Open Camera
                </button>
                <label className="cursor-pointer rounded-lg border border-slate-700 px-3 py-2 text-xs font-medium hover:bg-slate-800">
                  Upload Photo
                  <input type="file" accept="image/jpeg,image/png" onChange={handleEnrollFileUpload} className="hidden" />
                </label>
              </div>

              {cameraOpen && (
                <div className="mt-3 space-y-2">
                  <video ref={videoRef} autoPlay muted playsInline className="max-h-64 w-full rounded-lg bg-black object-contain" />
                  <button type="button" onClick={captureEnrollSnapshot} className="w-full rounded-lg bg-cyan-500 py-2 text-xs font-semibold text-slate-950">
                    Capture Snapshot
                  </button>
                </div>
              )}

              {enrollPreview && (
                <img src={enrollPreview} alt="Enrollment preview" className="mt-3 h-48 w-full rounded-lg border border-slate-800 bg-slate-950 object-contain" />
              )}

              <label className="mt-4 flex items-start gap-2.5 text-xs text-slate-300">
                <input
                  type="checkbox"
                  checked={enrollConsent}
                  onChange={(e) => setEnrollConsent(e.target.checked)}
                  className="mt-0.5 rounded border-slate-700 bg-slate-950"
                />
                <span>Employee biometric consent has been obtained for face enrollment and attendance verification.</span>
              </label>

              <div className="mt-4 flex gap-2">
                <button
                  type="button"
                  disabled={enrollingBusy || !enrollBlob}
                  onClick={submitAdminFaceEnrollment}
                  className="flex-1 rounded-lg bg-cyan-500 py-2.5 text-sm font-semibold text-slate-950 disabled:opacity-50"
                >
                  {enrollingBusy ? 'Enrolling...' : 'Save Face Enrollment'}
                </button>
                <button type="button" onClick={closeEnrollModal} className="rounded-lg border border-slate-700 px-4 py-2.5 text-sm">
                  Cancel
                </button>
              </div>
            </div>
          </div>
        )}
      </div>
    </main>
  )
}
