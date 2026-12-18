import { useCallback, useEffect, useRef, useState } from 'react'
import { supabase } from '../../lib/supabase'
import { getSupabaseFunctionErrorDetails, getSupabaseFunctionErrorMessage } from '../../lib/functionError'
import { useAuth } from '../../context/useAuth'
import CenteredMessageDialog from '../../components/CenteredMessageDialog'
import CompanyAttendanceQrManager from '../../components/attendance/CompanyAttendanceQrManager'
import LocationPicker from '../../components/LocationPicker'
import { isValidCoordinates } from '../../lib/locationCoordinates'
import { QRCodeCanvas } from 'qrcode.react'
import { isZeroLoginQrSchemaError, ZERO_LOGIN_QR_MIGRATION_NOTICE } from '../../lib/zeroLoginQrSchema'

const tabs = [
  { id: 'branches', label: 'Branches' },
  { id: 'departments', label: 'Departments' },
  { id: 'designations', label: 'Designations' },
  { id: 'employees', label: 'Employees' },
  { id: 'geofences', label: 'Geofences' },
  { id: 'features', label: 'Feature Controls' },
]

const organizationSections = [
  { id: 'employees', label: 'Employees' },
  { id: 'attendance', label: 'Attendance & QR Policies' },
  { id: 'locations', label: 'Branches & Geofences' },
]

function getEmployeeAssignedGeofenceIds(employee) {
  const geofenceIds = Array.isArray(employee?.assigned_geofence_ids)
    ? employee.assigned_geofence_ids
    : []
  return geofenceIds.length
    ? geofenceIds
    : employee?.assigned_geofence_id
      ? [employee.assigned_geofence_id]
      : []
}

export default function OrganizationPage() {
  const { activeMembership, activeCompany, activeCompanyId, isSuperAdmin } = useAuth()
  const companyId = activeCompanyId
  const isCompanyAdmin = ['COMPANY_ADMIN', 'OWNER', 'ADMIN'].includes(activeMembership?.role)
  const canManageCompany = isCompanyAdmin || isSuperAdmin
  const [tab, setTab] = useState('employees')
  const [sectionTab, setSectionTab] = useState('employees')
  const [rows, setRows] = useState([])
  const [branches, setBranches] = useState([])
  const [departments, setDepartments] = useState([])
  const [designations, setDesignations] = useState([])
  const [loading, setLoading] = useState(false)
  const [error, setError] = useState('')
  const [schemaNotice, setSchemaNotice] = useState('')
  const [featuresReady, setFeaturesReady] = useState(false)
  const [featuresCompanyId, setFeaturesCompanyId] = useState('')
  const [managers, setManagers] = useState([])
  const [managerCompanyId, setManagerCompanyId] = useState('')
  const [managerEmail, setManagerEmail] = useState('')
  const [managerBusy, setManagerBusy] = useState(false)
  const [success, setSuccess] = useState('')
  const [query, setQuery] = useState('')
  const [employeeFilter, setEmployeeFilter] = useState('ALL')
  const [employeePage, setEmployeePage] = useState(1)
  const [manageEmployeeId, setManageEmployeeId] = useState('')
  const [editingRow, setEditingRow] = useState(null)
  const [savingGeofenceAssignmentsFor, setSavingGeofenceAssignmentsFor] = useState('')
  const [geofenceBranches, setGeofenceBranches] = useState([])
  const [assignedGeofences, setAssignedGeofences] = useState([])
  const [features, setFeatures] = useState({
    face_enrollment_enabled: true,
    face_verification_enabled: true,
    gps_attendance_enabled: true,
    geofencing_enabled: true,
    qr_attendance_enabled: true,
    remote_attendance_enabled: false,
    allow_web_qr_pin_punch: false,
    allow_supervisor_kiosk_mode: false,
  })
  const [credentialResult, setCredentialResult] = useState(null)
  const [credentialBusy, setCredentialBusy] = useState('')
  const badgeQrCanvasRef = useRef(null)
  const [enrollmentTarget, setEnrollmentTarget] = useState(null)
  const [enrollmentBlob, setEnrollmentBlob] = useState(null)
  const [enrollmentPreview, setEnrollmentPreview] = useState('')
  const [enrollmentConsent, setEnrollmentConsent] = useState(false)
  const [enrollmentBusy, setEnrollmentBusy] = useState(false)
  const [enrollmentError, setEnrollmentError] = useState('')
  const [enrollmentCameraOpen, setEnrollmentCameraOpen] = useState(false)
  const [enrollmentCameraReady, setEnrollmentCameraReady] = useState(false)
  const [geofenceLocation, setGeofenceLocation] = useState({ latitude: '', longitude: '', accuracy: null })
  const [geofenceRadius, setGeofenceRadius] = useState('100')
  const [savingOrganizationRecord, setSavingOrganizationRecord] = useState(false)
  const enrollmentVideoRef = useRef(null)
  const enrollmentStreamRef = useRef(null)
  const enrollmentSubmitLockRef = useRef(false)
  const orgLoadSequenceRef = useRef(0)
  const managerRequestSequenceRef = useRef(0)
  const organizationSaveInFlightRef = useRef(false)
  const companyFeaturesReady = featuresReady && featuresCompanyId === companyId
  const managedEmployee = rows.find((row) => row.id === manageEmployeeId)
  const hasCredentialOrEnrollmentDialog = Boolean(credentialResult || enrollmentTarget)

  const reportSchemaError = useCallback((errorValue) => {
    if (!isZeroLoginQrSchemaError(errorValue)) return false
    setSchemaNotice(ZERO_LOGIN_QR_MIGRATION_NOTICE)
    return true
  }, [])

  useEffect(() => {
    if (!manageEmployeeId) return undefined
    const previousOverflow = document.body.style.overflow
    const handleKeyDown = (event) => {
      if (event.key === 'Escape') setManageEmployeeId('')
    }
    document.body.style.overflow = 'hidden'
    window.addEventListener('keydown', handleKeyDown)
    return () => {
      document.body.style.overflow = previousOverflow
      window.removeEventListener('keydown', handleKeyDown)
    }
  }, [manageEmployeeId])

  const loadManagers = useCallback(async () => {
    if (!companyId || !canManageCompany || !supabase) return false
    const requestSequence = ++managerRequestSequenceRef.current
    const { data, error: managerError } = await supabase.rpc('list_company_kiosk_managers', {
      p_company_id: companyId,
    })
    if (requestSequence !== managerRequestSequenceRef.current) return false
    if (managerError) {
      reportSchemaError(managerError)
      setError(managerError.message)
      return false
    }
    setManagers(data ?? [])
    setManagerCompanyId(companyId)
    return true
  }, [canManageCompany, companyId, reportSchemaError])

  useEffect(() => {
    void loadManagers()
    return () => { managerRequestSequenceRef.current += 1 }
  }, [loadManagers])

  async function assignKioskManager(event) {
    event.preventDefault()
    if (!companyId || !managerEmail.trim() || managerBusy) return
    setError('')
    setSuccess('')
    setManagerBusy(true)
    const { error: assignError } = await supabase.rpc('assign_company_kiosk_manager', {
      p_company_id: companyId,
      p_email: managerEmail.trim(),
    })
    if (assignError) {
      reportSchemaError(assignError)
      setError(assignError.message)
    } else {
      setManagerEmail('')
      setSuccess('Kiosk Manager access assigned. The user can now sign in with their existing verified account.')
      await loadManagers()
    }
    setManagerBusy(false)
  }

  async function revokeKioskManager(manager) {
    if (!companyId || managerBusy) return
    if (!window.confirm(`Remove kiosk manager access for ${manager.email}?`)) return
    setError('')
    setSuccess('')
    setManagerBusy(true)
    const { error: revokeError } = await supabase.rpc('revoke_company_kiosk_manager', {
      p_company_id: companyId,
      p_user_id: manager.user_id,
    })
    if (revokeError) {
      reportSchemaError(revokeError)
      setError(revokeError.message)
    } else {
      setSuccess('Kiosk Manager access removed.')
      await loadManagers()
    }
    setManagerBusy(false)
  }

  const stopEnrollmentCamera = useCallback(() => {
    enrollmentStreamRef.current?.getTracks().forEach((track) => track.stop())
    enrollmentStreamRef.current = null
    setEnrollmentCameraOpen(false)
    setEnrollmentCameraReady(false)
  }, [])

  useEffect(() => {
    const stopCaptureOnBackground = () => {
      if (document.visibilityState !== 'hidden') return
      enrollmentStreamRef.current?.getTracks().forEach((track) => track.stop())
      enrollmentStreamRef.current = null
      setEnrollmentCameraOpen(false)
      setEnrollmentCameraReady(false)
    }

    document.addEventListener('visibilitychange', stopCaptureOnBackground)
    return () => document.removeEventListener('visibilitychange', stopCaptureOnBackground)
  }, [])

  const closeEnrollmentModal = useCallback(() => {
    stopEnrollmentCamera()
    if (enrollmentPreview) URL.revokeObjectURL(enrollmentPreview)
    setEnrollmentTarget(null)
    setEnrollmentBlob(null)
    setEnrollmentPreview('')
    setEnrollmentConsent(false)
    setEnrollmentError('')
  }, [enrollmentPreview, stopEnrollmentCamera])

  useEffect(() => {
    if (!hasCredentialOrEnrollmentDialog) return undefined
    const handleKeyDown = (event) => {
      if (event.key !== 'Escape') return
      if (enrollmentTarget) {
        if (!enrollmentBusy) closeEnrollmentModal()
      } else {
        setCredentialResult(null)
      }
    }
    window.addEventListener('keydown', handleKeyDown)
    return () => window.removeEventListener('keydown', handleKeyDown)
  }, [closeEnrollmentModal, credentialResult, enrollmentBusy, enrollmentTarget, hasCredentialOrEnrollmentDialog])

  useEffect(() => {
    if (!enrollmentCameraOpen || !enrollmentVideoRef.current || !enrollmentStreamRef.current) return undefined
    const video = enrollmentVideoRef.current
    video.srcObject = enrollmentStreamRef.current
    video.play().catch(() => {
      enrollmentStreamRef.current?.getTracks().forEach((track) => track.stop())
      enrollmentStreamRef.current = null
      setEnrollmentCameraOpen(false)
      setEnrollmentCameraReady(false)
      setEnrollmentError('Unable to start camera preview. Check browser camera permission and retry.')
    })
    return () => {
      video.srcObject = null
    }
  }, [enrollmentCameraOpen])

  useEffect(() => () => {
    enrollmentStreamRef.current?.getTracks().forEach((track) => track.stop())
    if (enrollmentPreview) URL.revokeObjectURL(enrollmentPreview)
  }, [enrollmentPreview])

  async function setEnrollmentImage(file) {
    if (!file || !file.type.startsWith('image/')) {
      setEnrollmentError('Choose an image file to enroll.')
      return
    }
    if (file.size > 10_000_000) {
      setEnrollmentError('Choose an image smaller than 10 MB.')
      return
    }
    const imageUrl = URL.createObjectURL(file)
    try {
      const image = new Image()
      image.src = imageUrl
      await image.decode()
      const scale = Math.min(1, 1280 / Math.max(image.naturalWidth, image.naturalHeight))
      const canvas = document.createElement('canvas')
      canvas.width = Math.max(1, Math.round(image.naturalWidth * scale))
      canvas.height = Math.max(1, Math.round(image.naturalHeight * scale))
      const context = canvas.getContext('2d')
      if (!context) throw new Error('Unable to prepare the enrollment image.')
      context.drawImage(image, 0, 0, canvas.width, canvas.height)
      let quality = 0.82
      let blob = await new Promise((resolve) => canvas.toBlob(resolve, 'image/jpeg', quality))
      while (blob && blob.size > 1_500_000 && quality > 0.58) {
        quality -= 0.08
        blob = await new Promise((resolve) => canvas.toBlob(resolve, 'image/jpeg', quality))
      }
      if (!blob || blob.size > 1_500_000) throw new Error('Image is too large to upload safely.')
      if (enrollmentPreview) URL.revokeObjectURL(enrollmentPreview)
      setEnrollmentBlob(blob)
      setEnrollmentPreview(URL.createObjectURL(blob))
      setEnrollmentError('')
      stopEnrollmentCamera()
    } catch (imageError) {
      setEnrollmentError(imageError.message || 'Unable to process the enrollment image.')
    } finally {
      URL.revokeObjectURL(imageUrl)
    }
  }

  async function openEnrollmentCamera() {
    setEnrollmentError('')
    if (!navigator.mediaDevices?.getUserMedia) {
      setEnrollmentError('Camera capture is unavailable. Use a supported browser over HTTPS.')
      return
    }
    try {
      stopEnrollmentCamera()
      enrollmentStreamRef.current = await navigator.mediaDevices.getUserMedia({
        video: { facingMode: { ideal: 'user' }, width: { ideal: 1280 }, height: { ideal: 960 } },
        audio: false,
      })
      if (document.visibilityState === 'hidden') {
        enrollmentStreamRef.current.getTracks().forEach((track) => track.stop())
        enrollmentStreamRef.current = null
        return
      }
      setEnrollmentCameraOpen(true)
    } catch (cameraError) {
      setEnrollmentError(cameraError?.name === 'NotAllowedError'
        ? 'Camera permission was denied. Allow camera access in browser settings.'
        : cameraError?.name === 'NotFoundError'
          ? 'No camera is available on this device.'
          : cameraError.message || 'Unable to access the camera.')
    }
  }

  async function captureEnrollmentPhoto() {
    const video = enrollmentVideoRef.current
    if (!video || !enrollmentCameraReady || !video.videoWidth || !video.videoHeight) {
      setEnrollmentError('Wait for the camera preview before taking a photo.')
      return
    }
    const scale = Math.min(1, 1280 / Math.max(video.videoWidth, video.videoHeight))
    const canvas = document.createElement('canvas')
    canvas.width = Math.max(1, Math.round(video.videoWidth * scale))
    canvas.height = Math.max(1, Math.round(video.videoHeight * scale))
    const context = canvas.getContext('2d')
    if (!context) {
      setEnrollmentError('Unable to prepare the enrollment image.')
      return
    }
    context.drawImage(video, 0, 0, canvas.width, canvas.height)
    let quality = 0.82
    let blob = await new Promise((resolve) => canvas.toBlob(resolve, 'image/jpeg', quality))
    while (blob && blob.size > 1_500_000 && quality > 0.58) {
      quality -= 0.08
      blob = await new Promise((resolve) => canvas.toBlob(resolve, 'image/jpeg', quality))
    }
    if (!blob || blob.size > 1_500_000) {
      setEnrollmentError('Captured image is too large. Move closer and try again.')
      return
    }
    if (enrollmentPreview) URL.revokeObjectURL(enrollmentPreview)
    setEnrollmentBlob(blob)
    setEnrollmentPreview(URL.createObjectURL(blob))
    setEnrollmentError('')
    stopEnrollmentCamera()
  }

  async function saveAdminFaceEnrollment() {
    if (!companyId || !enrollmentTarget || !enrollmentBlob || !enrollmentConsent) {
      setEnrollmentError('Capture or upload a photo and confirm employee consent before saving.')
      return
    }
    if (enrollmentSubmitLockRef.current) return
    enrollmentSubmitLockRef.current = true
    setEnrollmentBusy(true)
    setEnrollmentError('')
    try {
      const imageBase64 = await new Promise((resolve, reject) => {
        const reader = new FileReader()
        reader.onload = () => {
          const result = typeof reader.result === 'string' ? reader.result : ''
          const commaIndex = result.indexOf(',')
          if (commaIndex < 0) reject(new Error('Unable to prepare the enrollment photo.'))
          else resolve(result.slice(commaIndex + 1))
        }
        reader.onerror = () => reject(new Error('Unable to read the enrollment photo.'))
        reader.readAsDataURL(enrollmentBlob)
      })
      const result = await supabase.functions.invoke('manage-biometric-enrollment', {
        body: {
          action: 'enroll',
          company_id: companyId,
          employee_id: enrollmentTarget.id,
          consent: true,
          image_base64: imageBase64,
        },
      })
      if (result.error) {
        const details = await getSupabaseFunctionErrorDetails(result.error)
        if (details?.enrollment_status === 'ACTIVE') {
          closeEnrollmentModal()
          await loadRows('employees')
          setSuccess(`Face enrollment saved for ${enrollmentTarget.full_name}.`)
          setError(await getSupabaseFunctionErrorMessage(result.error))
          return
        }
        throw new Error(await getSupabaseFunctionErrorMessage(result.error))
      }
      if (result.data?.enrollment_status !== 'ACTIVE') {
        throw new Error('The biometric service did not confirm that enrollment is active.')
      }
      setSuccess(`Face enrollment saved for ${enrollmentTarget.full_name}.`)
      if (typeof result.data?.warning === 'string') setError(result.data.warning)
      closeEnrollmentModal()
      await loadRows('employees')
    } catch (saveError) {
      setEnrollmentError(saveError.message || 'Face enrollment failed.')
    } finally {
      setEnrollmentBusy(false)
      enrollmentSubmitLockRef.current = false
    }
  }

  const loadFeatures = useCallback(async () => {
    if (!companyId) return
    setFeaturesReady(false)
    const { data, error: settingsError } = await supabase
      .from('company_settings')
      .select('face_enrollment_enabled,face_verification_enabled,gps_attendance_enabled,geofencing_enabled,qr_attendance_enabled,remote_attendance_enabled,allow_web_qr_pin_punch,allow_supervisor_kiosk_mode')
      .eq('company_id', companyId)
      .maybeSingle()
    if (settingsError) {
      if (!reportSchemaError(settingsError)) setError(settingsError.message)
      return
    }
    if (data) {
      setFeatures(data)
      const hasZeroLoginColumns = typeof data.allow_web_qr_pin_punch === 'boolean'
        && typeof data.allow_supervisor_kiosk_mode === 'boolean'
      setFeaturesReady(hasZeroLoginColumns)
      setFeaturesCompanyId(companyId)
      setSchemaNotice(hasZeroLoginColumns ? '' : ZERO_LOGIN_QR_MIGRATION_NOTICE)
    } else {
      setError('Company settings were not found for the active company.')
    }
  }, [companyId, reportSchemaError])

  async function saveAttendanceFeatures(event) {
    event.preventDefault()
    if (!companyId || !companyFeaturesReady) return
    setError('')
    setSuccess('')
    const { error: saveError } = await supabase.rpc('update_company_attendance_features', {
      p_company_id: companyId,
      p_face_verification_enabled: features.face_verification_enabled,
      p_face_enrollment_enabled: features.face_enrollment_enabled,
      p_gps_attendance_enabled: features.gps_attendance_enabled,
      p_geofencing_enabled: features.geofencing_enabled,
      p_qr_attendance_enabled: features.qr_attendance_enabled,
      p_remote_attendance_enabled: features.remote_attendance_enabled,
    })
    if (saveError) {
      reportSchemaError(saveError)
      setError(saveError.message)
      return
    }
    setSuccess('Company attendance features saved.')
  }

  async function saveZeroLoginFeatures(event) {
    event.preventDefault()
    if (!companyId || !companyFeaturesReady) return
    setError('')
    setSuccess('')
    const { error: qrSaveError } = await supabase.rpc('update_company_zero_login_features', {
      p_company_id: companyId,
      p_allow_web_qr_pin_punch: features.allow_web_qr_pin_punch,
      p_allow_supervisor_kiosk_mode: features.allow_supervisor_kiosk_mode,
    })
    if (qrSaveError) {
      reportSchemaError(qrSaveError)
      setError(qrSaveError.message)
    } else {
      setSuccess('Zero-Login QR and Kiosk settings saved.')
    }
  }

  async function loadRelated() {
    if (!companyId) return
    const [branchResult, departmentResult, designationResult] = await Promise.all([
      supabase.from('company_branches').select('id,name,code,address,is_active').eq('company_id', companyId).order('name'),
      supabase.from('departments').select('id,name,code,is_active').eq('company_id', companyId).order('name'),
      supabase.from('designations').select('id,name,code,is_active').eq('company_id', companyId).order('name'),
    ])
    setBranches(branchResult.data ?? [])
    setDepartments(departmentResult.data ?? [])
    setDesignations(designationResult.data ?? [])
  }

  async function loadRows(nextTab = tab) {
    if (!companyId) return
    const requestSequence = orgLoadSequenceRef.current
    if (nextTab === 'features') {
      await loadFeatures()
      return
    }
    setLoading(true)
    setError('')
    const table = nextTab === 'branches'
      ? 'company_branches'
      : nextTab
    const select = nextTab === 'employees'
      ? 'id,employee_code,full_name,email,phone,employment_status,joining_date,branch_id,department_id,designation_id,biometric_enrollment_status,biometric_deletion_pending,attendance_mode,attendance_face_verification_required,gps_attendance_required,geofence_required,assigned_geofence_id,assigned_geofence_ids,allow_web_qr_pin'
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

    if (requestSequence !== orgLoadSequenceRef.current) return
    if (loadError) {
      reportSchemaError(loadError)
      setError(loadError.message)
    } else {
      if (nextTab === 'employees' && data?.some((row) => typeof row.allow_web_qr_pin !== 'boolean')) {
        setSchemaNotice(ZERO_LOGIN_QR_MIGRATION_NOTICE)
      }
      setRows(data ?? [])
    }
    setLoading(false)
  }

  useEffect(() => {
    const requestSequence = ++orgLoadSequenceRef.current
    let active = true
    setRows([])
    setEmployeePage(1)
    setBranches([])
    setDepartments([])
    setDesignations([])
    setGeofenceBranches([])
    setAssignedGeofences([])
    setLoading(Boolean(companyId && tab !== 'features'))
    setFeaturesReady(false)
    setSchemaNotice('')
    if (!companyId) {
      setLoading(false)
      return () => { active = false }
    }

    Promise.all([
      supabase.from('company_branches').select('id,name,code,address,is_active').eq('company_id', companyId).order('name'),
      supabase.from('departments').select('id,name,code,is_active').eq('company_id', companyId).order('name'),
      supabase.from('designations').select('id,name,code,is_active').eq('company_id', companyId).order('name'),
      supabase.from('company_settings')
        .select('face_enrollment_enabled,face_verification_enabled,gps_attendance_enabled,geofencing_enabled,qr_attendance_enabled,remote_attendance_enabled,allow_web_qr_pin_punch,allow_supervisor_kiosk_mode')
        .eq('company_id', companyId)
        .maybeSingle(),
    ]).then(([branchResult, departmentResult, designationResult, featureResult]) => {
      if (!active || requestSequence !== orgLoadSequenceRef.current) return
      setBranches(branchResult.data ?? [])
      setDepartments(departmentResult.data ?? [])
      setDesignations(designationResult.data ?? [])
      if (featureResult.error) {
        if (!reportSchemaError(featureResult.error)) setError(featureResult.error.message)
      } else if (featureResult.data) {
        setFeatures(featureResult.data)
        const hasZeroLoginColumns = typeof featureResult.data.allow_web_qr_pin_punch === 'boolean'
          && typeof featureResult.data.allow_supervisor_kiosk_mode === 'boolean'
        setFeaturesReady(hasZeroLoginColumns)
        setFeaturesCompanyId(companyId)
        if (!hasZeroLoginColumns) setSchemaNotice(ZERO_LOGIN_QR_MIGRATION_NOTICE)
      } else {
        setSchemaNotice('Company settings are unavailable for this company. Verify company setup and Supabase migrations.')
      }
    })

    if (tab === 'features') {
      return () => { active = false }
    }
    const table = tab === 'branches' ? 'company_branches' : tab
    const select = tab === 'employees'
      ? 'id,employee_code,full_name,email,phone,employment_status,joining_date,branch_id,department_id,designation_id,biometric_enrollment_status,biometric_deletion_pending,attendance_mode,attendance_face_verification_required,gps_attendance_required,geofence_required,assigned_geofence_id,assigned_geofence_ids,allow_web_qr_pin'
      : tab === 'branches'
        ? 'id,name,code,address,is_active'
        : tab === 'geofences'
          ? 'id,name,branch_id,latitude,longitude,radius_meters,is_active'
        : 'id,name,code,is_active'

    supabase
      .from(table)
      .select(select)
      .eq('company_id', companyId)
      .order(tab === 'employees' ? 'full_name' : 'name')
      .then(({ data, error: loadError }) => {
        if (!active || requestSequence !== orgLoadSequenceRef.current) return
        if (loadError) {
          reportSchemaError(loadError)
          setError(loadError.message)
        } else {
          if (tab === 'employees' && data?.some((row) => typeof row.allow_web_qr_pin !== 'boolean')) {
            setSchemaNotice(ZERO_LOGIN_QR_MIGRATION_NOTICE)
          }
          setRows(data ?? [])
        }
        setLoading(false)
      })
    if (tab === 'geofences') {
      supabase.from('company_branches')
        .select('id,name')
        .eq('company_id', companyId)
        .eq('is_active', true)
        .order('name')
        .then(({ data, error: branchError }) => {
          if (!active || requestSequence !== orgLoadSequenceRef.current) return
          if (branchError) setError(branchError.message)
          else setGeofenceBranches(data ?? [])
        })
    }
    if (tab === 'employees') {
      supabase.from('geofences')
        .select('id,name,branch_id,radius_meters,is_active')
        .eq('company_id', companyId)
        .eq('is_active', true)
        .order('name')
        .then(({ data, error: geofenceError }) => {
          if (!active || requestSequence !== orgLoadSequenceRef.current) return
          if (geofenceError) setError(geofenceError.message)
          else setAssignedGeofences(data ?? [])
        })
    }
    return () => { active = false }
  }, [companyId, tab, loadFeatures, reportSchemaError])

  async function addRow(event) {
    event.preventDefault()
    if (organizationSaveInFlightRef.current) return
    organizationSaveInFlightRef.current = true
    setSavingOrganizationRecord(true)
    const releaseSave = () => {
      organizationSaveInFlightRef.current = false
      setSavingOrganizationRecord(false)
    }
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
        !isValidCoordinates(latitude, longitude) ||
        !Number.isInteger(radius) || radius < 1 || radius > 100000
      ) {
        setError('Enter valid coordinates and a radius from 1 to 100,000 meters.')
        releaseSave()
        return
      }
      values = {
        name: form.get('name')?.toString().trim(),
        branch_id: form.get('branchId')?.toString() || null,
        latitude,
        longitude,
        radius_meters: radius,
      }
      if (!editingRow) {
        const { data: duplicateRows, error: duplicateError } = await supabase
          .from('geofences')
          .select('id')
          .eq('company_id', companyId)
          .eq('name', values.name)
          .eq('latitude', latitude)
          .eq('longitude', longitude)
          .eq('radius_meters', radius)
          .limit(1)
        if (duplicateError) {
          setError(duplicateError.message)
          organizationSaveInFlightRef.current = false
          setSavingOrganizationRecord(false)
          return
        }
        if (duplicateRows?.length) {
          setSuccess('An identical geofence already exists.')
          organizationSaveInFlightRef.current = false
          setSavingOrganizationRecord(false)
          return
        }
      }
    } else if (tab === 'departments' || tab === 'designations') {
      values = {
        name: form.get('name')?.toString().trim(),
        code: form.get('code')?.toString().trim() || null,
      }
    } else {
      const employeeCode = form.get('employeeCode')?.toString().trim()
      const fullName = form.get('fullName')?.toString().trim()
      if (!employeeCode || !fullName) {
        setError('Employee code and full name are required.')
        releaseSave()
        return
      }
      values = {
        employee_code: employeeCode,
        full_name: fullName,
        email: form.get('email')?.toString().trim().toLowerCase() || null,
        phone: form.get('phone')?.toString().trim() || null,
        branch_id: form.get('branchId')?.toString() || null,
        department_id: form.get('departmentId')?.toString() || null,
        designation_id: form.get('designationId')?.toString() || null,
        joining_date: form.get('joiningDate')?.toString() || null,
        attendance_mode: form.get('attendanceMode')?.toString() || 'SELFIE_GPS',
        gps_attendance_required: form.get('gpsAttendanceRequired') === 'on',
        geofence_required: form.get('geofenceRequired') === 'on',
        assigned_geofence_ids: form.getAll('assignedGeofenceIds').map((value) => value.toString()),
        assigned_geofence_id: form.getAll('assignedGeofenceIds')[0]?.toString() || null,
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
      if (tab === 'geofences') {
        setGeofenceLocation({ latitude: '', longitude: '', accuracy: null })
        setGeofenceRadius('100')
      }
      await loadRelated()
      await loadRows()
    }
    organizationSaveInFlightRef.current = false
    setSavingOrganizationRecord(false)
  }

  function startEditing(row) {
    setEditingRow(row)
    if (tab === 'geofences') {
      setGeofenceLocation({
        latitude: String(row.latitude ?? ''),
        longitude: String(row.longitude ?? ''),
        accuracy: null,
      })
      setGeofenceRadius(String(row.radius_meters ?? 100))
    }
    setError('')
    setSuccess('')
  }

  function openFaceEnrollment(row) {
    setEnrollmentTarget(row)
    setEnrollmentError('')
    setEnrollmentConsent(false)
    setEnrollmentBlob(null)
    setEnrollmentPreview('')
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
      const details = await getSupabaseFunctionErrorDetails(result.error)
      if (details?.enrollment_status === 'NOT_ENROLLED' && details?.deletion_pending === false) {
        await loadRows('employees')
      }
      setError(await getSupabaseFunctionErrorMessage(result.error))
      return
    }
    setSuccess(`Provider biometric deletion confirmed for ${row.full_name}.`)
    await loadRows()
  }

  async function updateEmployeeAttendancePolicy(row, changes) {
    setError('')
    setSuccess('')
    const { error: updateError } = await supabase
      .from('employees')
      .update(changes)
      .eq('id', row.id)
      .eq('company_id', companyId)
    if (updateError) {
      setError(updateError.message)
      return
    }
    setSuccess(`Attendance policy updated for ${row.full_name}.`)
    await loadRows('employees')
  }

  async function updateEmployeeGeofenceAssignments(row, geofenceId, isSelected) {
    if (savingGeofenceAssignmentsFor) return
    const nextGeofenceIds = new Set(getEmployeeAssignedGeofenceIds(row))
    if (isSelected) nextGeofenceIds.add(geofenceId)
    else nextGeofenceIds.delete(geofenceId)
    const assignedGeofenceIds = [...nextGeofenceIds]

    setSavingGeofenceAssignmentsFor(row.id)
    try {
      await updateEmployeeAttendancePolicy(row, {
        assigned_geofence_ids: assignedGeofenceIds,
        assigned_geofence_id: assignedGeofenceIds[0] ?? null,
      })
    } finally {
      setSavingGeofenceAssignmentsFor('')
    }
  }

  async function updateEmployeeWebQrAccess(row, enabled) {
    setError('')
    setSuccess('')
    const { error: updateError } = await supabase.rpc('update_employee_web_qr_pin_access', {
      p_company_id: companyId,
      p_employee_id: row.id,
      p_enabled: enabled,
    })
    if (updateError) {
      reportSchemaError(updateError)
      setError(updateError.message)
      return
    }
    setSchemaNotice('')
    setSuccess(`Web QR + PIN access ${enabled ? 'enabled' : 'disabled'} for ${row.full_name}.`)
    await loadRows('employees')
  }

  async function manageQrCredential(row, action, pin = null) {
    setCredentialBusy(`${row.id}-${action}`)
    setError('')
    const result = await supabase.functions.invoke('manage-qr-credentials', {
      body: {
        company_id: companyId,
        employee_id: row.id,
        action,
        ...(pin ? { pin } : {}),
      },
    })
    if (result.error) {
      const message = await getSupabaseFunctionErrorMessage(result.error)
      reportSchemaError(message)
      setError(message)
      setCredentialBusy('')
      return
    }
    if (action === 'generate_pin' || action === 'set_pin') {
      setCredentialResult({ type: 'pin', employee: row, pin: result.data?.pin })
      if (!result.data?.pin) setError('PIN was updated but could not be displayed. Generate a new PIN and share it with the employee.')
    } else if (action === 'generate_badge') {
      setCredentialResult({
        type: 'badge',
        employee: row,
        token: result.data?.badge_token,
        companyName: activeCompany?.name || 'Attendance Pro',
      })
      if (!result.data?.badge_token) setError('Badge was generated but the one-time print token was not returned.')
    } else if (action === 'revoke_badge') {
      setCredentialResult(null)
      setSuccess(`Employee QR badge revoked for ${row.full_name}.`)
    }
    setCredentialBusy('')
  }

  function setEmployeePin(row) {
    const pin = window.prompt(`Set a new four-digit attendance PIN for ${row.full_name}.`)
    if (pin === null) return
    if (!/^[0-9]{4}$/.test(pin)) {
      setError('PIN must contain exactly four digits.')
      return
    }
    manageQrCredential(row, 'set_pin', pin)
  }

  function escapeHtml(value) {
    return String(value ?? '').replace(/[&<>"']/g, (character) => ({
      '&': '&amp;',
      '<': '&lt;',
      '>': '&gt;',
      '"': '&quot;',
      "'": '&#39;',
    })[character])
  }

  function openBadgePrintWindow() {
    const qrCanvas = badgeQrCanvasRef.current
    if (!credentialResult?.token || !qrCanvas) {
      setError('The employee badge QR is not ready to print.')
      return
    }
    const image = qrCanvas.toDataURL('image/png')
    const employee = credentialResult.employee
    const department = departments.find((item) => item.id === employee.department_id)?.name || '—'
    const printWindow = window.open('', '_blank')
    if (!printWindow) {
      setError('Allow pop-ups to print the employee badge.')
      return
    }
    printWindow.document.write(`<!doctype html><html><head><title>Employee QR Badge</title>
      <style>body{font-family:Arial,sans-serif;margin:0;padding:24px}.card{width:360px;border:2px solid #111;border-radius:16px;padding:20px;text-align:center}.card img{width:220px;height:220px}.name{font-size:22px;font-weight:bold}.meta{margin:8px 0;color:#333}@media print{body{padding:0}}</style>
      </head><body><main class="card"><h2>${escapeHtml(credentialResult.companyName)}</h2>
      <img src="${image}" alt="Employee QR badge"><p class="name">${escapeHtml(employee.full_name)}</p>
      <p class="meta">Employee Code: ${escapeHtml(employee.employee_code)}</p>
      <p class="meta">Department: ${escapeHtml(department)}</p></main>
      <script>window.onload=()=>window.print()</script></body></html>`)
    printWindow.document.close()
  }

  function downloadBadgePng() {
    const qrCanvas = badgeQrCanvasRef.current
    if (!credentialResult?.token || !qrCanvas) {
      setError('The employee badge QR is not ready to download.')
      return
    }
    const image = new Image()
    image.onload = () => {
      const canvas = document.createElement('canvas')
      canvas.width = 900
      canvas.height = 1100
      const context = canvas.getContext('2d')
      if (!context) {
        setError('Unable to prepare the employee badge image.')
        return
      }
      const employee = credentialResult.employee
      const department = departments.find((item) => item.id === employee.department_id)?.name || '—'
      context.fillStyle = '#ffffff'
      context.fillRect(0, 0, canvas.width, canvas.height)
      context.strokeStyle = '#111827'
      context.lineWidth = 8
      context.strokeRect(20, 20, canvas.width - 40, canvas.height - 40)
      context.textAlign = 'center'
      context.fillStyle = '#111827'
      context.font = 'bold 42px Arial'
      context.fillText(credentialResult.companyName, canvas.width / 2, 100, 800)
      context.drawImage(image, 230, 160, 440, 440)
      context.font = 'bold 44px Arial'
      context.fillText(employee.full_name, canvas.width / 2, 680, 800)
      context.font = '30px Arial'
      context.fillText(`Employee Code: ${employee.employee_code}`, canvas.width / 2, 750, 800)
      context.fillText(`Department: ${department}`, canvas.width / 2, 815, 800)
      canvas.toBlob((blob) => {
        if (!blob) {
          setError('Unable to create the employee badge download.')
          return
        }
        const url = URL.createObjectURL(blob)
        const link = document.createElement('a')
        link.href = url
        link.download = `${employee.employee_code}-qr-badge.png`
        link.click()
        URL.revokeObjectURL(url)
      }, 'image/png')
    }
    image.onerror = () => setError('Unable to create the employee badge download.')
    image.src = qrCanvas.toDataURL('image/png')
  }

  const filteredRows = rows.filter((row) => {
    if (tab === 'employees') {
      const branchName = branches.find((branch) => branch.id === row.branch_id)?.name ?? ''
      const haystack = `${row.employee_code ?? ''} ${row.full_name ?? ''} ${row.email ?? ''} ${branchName}`
      const matchesSearch = haystack.toLowerCase().includes(query.trim().toLowerCase())
      const matchesFilter = employeeFilter === 'ALL'
        || (employeeFilter === 'ACTIVE' && row.employment_status === 'ACTIVE')
        || (employeeFilter === 'WEB_QR' && row.allow_web_qr_pin === true)
        || (employeeFilter === 'FACE_NOT_ENROLLED' && row.biometric_enrollment_status !== 'ENROLLED')
      return matchesSearch && matchesFilter
    }

    const haystack = tab === 'geofences'
      ? `${row.name ?? ''} ${geofenceBranches.find((branch) => branch.id === row.branch_id)?.name ?? ''}`
      : `${row.name ?? ''} ${row.code ?? ''}`
    return haystack.toLowerCase().includes(query.trim().toLowerCase())
  })
  const employeePageCount = Math.max(1, Math.ceil(filteredRows.length / 20))
  const visibleRows = tab === 'employees'
    ? filteredRows.slice((employeePage - 1) * 20, employeePage * 20)
    : filteredRows

  const employeePagination = tab === 'employees' && filteredRows.length > 0 ? (
    <div className="flex flex-wrap items-center justify-between gap-2 border-t border-slate-800 pt-3 text-xs text-slate-400">
      <span>Showing {Math.min((employeePage - 1) * 20 + 1, filteredRows.length)}–{Math.min(employeePage * 20, filteredRows.length)} of {filteredRows.length}</span>
      <div className="flex items-center gap-2">
        <button type="button" disabled={employeePage <= 1} onClick={() => setEmployeePage((page) => page - 1)} className="rounded-md border border-slate-700 px-3 py-1.5 text-slate-200 disabled:opacity-40">Previous</button>
        <span>Page {employeePage} / {employeePageCount}</span>
        <button type="button" disabled={employeePage >= employeePageCount} onClick={() => setEmployeePage((page) => page + 1)} className="rounded-md border border-slate-700 px-3 py-1.5 text-slate-200 disabled:opacity-40">Next</button>
      </div>
    </div>
  ) : null

  return (
    <main className="min-h-screen bg-slate-950 px-4 py-8 text-slate-100">
      <div className="mx-auto max-w-6xl">
        <p className="text-sm font-semibold uppercase tracking-widest text-cyan-400">Company administration</p>
        <h1 className="mt-2 text-3xl font-bold">Organization</h1>
        <p className="mt-2 text-sm text-slate-400">Manage employees, attendance policies, branches, and geofences for {activeCompany?.name || 'your company'}.</p>

        <nav className="sticky top-[9rem] z-20 mt-5 flex gap-2 overflow-x-auto rounded-xl border border-slate-800 bg-slate-950/95 p-2 backdrop-blur md:top-0" aria-label="Organization sections">
          {organizationSections.map((section) => (
            <button
              key={section.id}
              type="button"
              onClick={() => {
                setSectionTab(section.id)
                setTab(section.id === 'employees' ? 'employees' : section.id === 'attendance' ? 'features' : 'branches')
                setQuery('')
                setEmployeeFilter('ALL')
                setEditingRow(null)
                setManageEmployeeId('')
              }}
              aria-current={sectionTab === section.id ? 'page' : undefined}
              className={`shrink-0 rounded-lg px-3 py-2 text-sm font-semibold ${sectionTab === section.id ? 'bg-cyan-500 text-slate-950' : 'border border-slate-700 text-slate-300'}`}
            >
              {section.label}
            </button>
          ))}
        </nav>

        {schemaNotice && (
          <div role="alert" className="mt-5 rounded-lg border border-amber-800 bg-amber-950/40 p-4 text-sm text-amber-100">
            <p className="font-semibold">Database migration required</p>
            <p className="mt-1">{schemaNotice}</p>
          </div>
        )}

        {sectionTab === 'attendance' && canManageCompany && companyId && (
          <section className="mt-6 rounded-xl border border-cyan-800 bg-slate-900 p-5">
            <div className="flex flex-wrap items-start justify-between gap-3">
              <div>
                <h2 className="text-xl font-semibold">Zero-Login QR &amp; Kiosk Attendance Settings</h2>
                <p className="mt-1 text-sm text-slate-400">
                  {activeCompany?.name || 'Active company'} — company-wide attendance methods. Employee-level access is managed in Employees.
                </p>
              </div>
              <span className="rounded-full border border-slate-700 px-3 py-1 text-xs text-slate-300">
                {companyFeaturesReady ? 'Settings loaded' : 'Loading settings…'}
              </span>
            </div>
            <form onSubmit={saveZeroLoginFeatures} className="mt-5 grid gap-3 sm:grid-cols-2">
              <label className="flex items-start gap-3 rounded-lg border border-slate-800 bg-slate-950 p-4">
                <input
                  type="checkbox"
                  checked={features.allow_web_qr_pin_punch}
                  disabled={!companyFeaturesReady}
                  onChange={(event) => setFeatures((current) => ({ ...current, allow_web_qr_pin_punch: event.target.checked }))}
                />
                <span>
                  <span className="block font-medium">Allow No-Login Web QR Punch (Employee Code + 4-Digit PIN)</span>
                  <span className="mt-1 block text-xs text-slate-400">Workers scan the company/site QR with a phone camera. GPS, geofence, and required face checks still apply.</span>
                </span>
              </label>
              <label className="flex items-start gap-3 rounded-lg border border-slate-800 bg-slate-950 p-4">
                <input
                  type="checkbox"
                  checked={features.allow_supervisor_kiosk_mode}
                  disabled={!companyFeaturesReady}
                  onChange={(event) => setFeatures((current) => ({ ...current, allow_supervisor_kiosk_mode: event.target.checked }))}
                />
                <span>
                  <span className="block font-medium">Allow Supervisor Kiosk QR Badge Scanner</span>
                  <span className="mt-1 block text-xs text-slate-400">Allows Company Admins and Managers to operate the site-scoped kiosk.</span>
                </span>
              </label>
              <div className="sm:col-span-2">
                <button type="submit" disabled={!companyFeaturesReady} className="rounded-lg bg-cyan-500 px-4 py-2.5 font-semibold text-slate-950 disabled:cursor-not-allowed disabled:opacity-50">
                  Save feature controls
                </button>
              </div>
            </form>
          </section>
        )}

        {sectionTab === 'attendance' && canManageCompany && companyId && (
          <section className="mt-4 rounded-xl border border-slate-700 bg-slate-900 p-5">
            <h2 className="text-xl font-semibold">Kiosk Operator Login</h2>
            <p className="mt-2 text-sm text-slate-400">
              Supervisor alag role nahi hai—operator ke liye <strong>MANAGER</strong> access assign hota hai. Pehle user `/signup` se account banaye aur email verify kare; yahan uska existing login email assign karein. Password admin set ya dekhta nahi hai.
            </p>
            <form onSubmit={assignKioskManager} className="mt-4 flex flex-col gap-3 sm:flex-row">
              <label className="flex-1 text-sm">Verified login email
                <input
                  type="email"
                  required
                  value={managerEmail}
                  onChange={(event) => setManagerEmail(event.target.value)}
                  placeholder="supervisor@example.com"
                  className="mt-1 w-full rounded-lg border border-slate-700 bg-slate-950 px-3 py-2.5"
                />
              </label>
              <button type="submit" disabled={managerBusy || !companyFeaturesReady} className="self-end rounded-lg bg-cyan-500 px-4 py-2.5 font-semibold text-slate-950 disabled:cursor-not-allowed disabled:opacity-50">
                {managerBusy ? 'Saving…' : 'Assign Manager access'}
              </button>
            </form>
            <div className="mt-4 border-t border-slate-800 pt-4">
              <h3 className="font-semibold">Active kiosk operators</h3>
              {managerCompanyId !== companyId ? (
                <p className="mt-2 text-sm text-slate-400">Loading operators…</p>
              ) : managers.length === 0 ? (
                <p className="mt-2 text-sm text-slate-400">No Manager accounts assigned.</p>
              ) : (
                <ul className="mt-2 divide-y divide-slate-800">
                  {managers.map((manager) => (
                    <li key={manager.user_id} className="flex flex-wrap items-center justify-between gap-3 py-3">
                      <span>
                        <span className="block font-medium">{manager.full_name || manager.email}</span>
                        <span className="text-sm text-slate-400">{manager.email}</span>
                      </span>
                      <button type="button" disabled={managerBusy} onClick={() => void revokeKioskManager(manager)} className="rounded-md border border-red-800 px-3 py-2 text-sm text-red-300 disabled:opacity-50">
                        Remove Kiosk Access
                      </button>
                    </li>
                  ))}
                </ul>
              )}
            </div>
          </section>
        )}

        {sectionTab === 'attendance' && canManageCompany && companyId && <CompanyAttendanceQrManager />}

        {sectionTab === 'locations' && (
        <div className="mt-5 flex flex-wrap gap-2" role="tablist" aria-label="Organization records">
          {tabs.filter((item) => item.id !== 'employees' && item.id !== 'features').map((item) => (
            <button
              key={item.id}
              type="button"
              role="tab"
              aria-selected={tab === item.id}
              onClick={() => {
                setTab(item.id)
                setQuery('')
                setEditingRow(null)
                if (item.id === 'geofences') {
                  setGeofenceLocation({ latitude: '', longitude: '', accuracy: null })
                  setGeofenceRadius('100')
                }
              }}
              className={`rounded-lg px-4 py-2 text-sm font-semibold ${tab === item.id ? 'bg-cyan-500 text-slate-950' : 'border border-slate-700 text-slate-300'}`}
            >
              {item.label}
            </button>
          ))}
        </div>
        )}

        {(error || success || enrollmentError) && (
          <CenteredMessageDialog
            message={error || success || enrollmentError}
            title={error || enrollmentError ? 'Organization message' : 'Organization update'}
            variant={error || enrollmentError ? 'error' : 'success'}
            onClose={() => {
              setError('')
              setSuccess('')
              setEnrollmentError('')
            }}
          />
        )}

        {sectionTab === 'attendance' ? tab === 'features' ? (
          canManageCompany ? (
            <section className="mt-6 rounded-xl border border-slate-800 bg-slate-900 p-5">
              <h2 className="text-xl font-semibold">Feature Controls</h2>
              <p className="mt-2 text-sm text-slate-400">Choose which attendance methods and verification controls are available across this company.</p>
              <form onSubmit={saveAttendanceFeatures} className="mt-5 grid gap-4 sm:grid-cols-2">
                {[
                  ['face_enrollment_enabled', 'Face enrollment'],
                  ['face_verification_enabled', 'Face verification'],
                  ['gps_attendance_enabled', 'GPS attendance'],
                  ['geofencing_enabled', 'Geofencing'],
                  ['qr_attendance_enabled', 'QR attendance'],
                  ['remote_attendance_enabled', 'Remote attendance'],
                ].map(([key, label]) => (
                  <label key={key} className="flex items-center gap-3 rounded-lg border border-slate-800 bg-slate-950 p-4 text-sm">
                    <input
                      type="checkbox"
                      checked={Boolean(features[key])}
                      onChange={(event) => setFeatures((current) => ({ ...current, [key]: event.target.checked }))}
                    />
                    <span>
                      {label}
                      {key === 'remote_attendance_enabled' && (
                        <span className="mt-1 block text-xs text-slate-500">
                          Enables the employee Remote / Field attendance option with GPS and an optional note. The employee's assigned or required geofence, GPS, face-verification, and attendance-mode policies still apply.
                        </span>
                      )}
                      {key === 'allow_web_qr_pin_punch' && (
                        <span className="mt-1 block text-xs text-slate-500">
                          Enables the public /q/ site QR flow. Existing employee GPS/geofence and required face identity/liveness policies still apply.
                        </span>
                      )}
                      {key === 'allow_supervisor_kiosk_mode' && (
                        <span className="mt-1 block text-xs text-slate-500">
                          Allows active Company Admins and Managers to run a site-scoped kiosk for this company.
                        </span>
                      )}
                    </span>
                  </label>
                ))}
                <div className="sm:col-span-2">
                  <button type="submit" disabled={!companyFeaturesReady} className="rounded-lg bg-cyan-500 px-4 py-2.5 font-semibold text-slate-950 disabled:cursor-not-allowed disabled:opacity-50">
                    Save feature controls
                  </button>
                </div>
              </form>
            </section>
          ) : (
            <p className="mt-6 text-sm text-slate-400">Company Admin access is required to manage feature controls.</p>
          )
        ) : null : sectionTab === 'employees' || sectionTab === 'locations' ? (
        <div className={`mt-6 grid gap-6 ${tab === 'geofences' ? '' : 'lg:grid-cols-[0.75fr_1.25fr]'}`}>
          <section className={`rounded-xl border border-slate-800 bg-slate-900 p-5 ${tab === 'employees' ? 'order-2 lg:order-1' : ''}`}>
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
                  <p className="-mt-2 text-xs text-slate-400">Use the employee's verified sign-in email. Their account links when they sign in.</p>
                  <label className="block text-sm">Phone number
                    <input name="phone" type="tel" defaultValue={editingRow?.phone ?? ''} placeholder="Employee's phone number" className="mt-1 w-full rounded-lg border border-slate-700 bg-slate-950 px-3 py-2.5" />
                  </label>
                  <label className="block text-sm">Joining date
                    <input name="joiningDate" type="date" defaultValue={editingRow?.joining_date ?? ''} className="mt-1 w-full rounded-lg border border-slate-700 bg-slate-950 px-3 py-2.5" />
                  </label>
                  {editingRow && <p className="text-sm text-slate-400">Employee access: {editingRow.employment_status}</p>}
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
                  <label className="block text-sm">Attendance mode
                    <select name="attendanceMode" defaultValue={editingRow?.attendance_mode ?? 'SELFIE_GPS'} className="mt-1 w-full rounded-lg border border-slate-700 bg-slate-950 px-3 py-2.5">
                      <option value="SELFIE_GPS">Selfie + GPS</option>
                      <option value="GPS_ONLY">GPS Only</option>
                      <option value="QR_GPS">QR + GPS</option>
                    </select>
                  </label>
                  <label className="flex items-start gap-3 text-sm text-slate-300">
                    <input name="geofenceRequired" type="checkbox" defaultChecked={editingRow?.geofence_required ?? true} className="mt-1" />
                    <span>Enforce geofence boundary check</span>
                  </label>
                  <label className="flex items-start gap-3 text-sm text-slate-300">
                    <input name="gpsAttendanceRequired" type="checkbox" defaultChecked={editingRow?.gps_attendance_required ?? true} className="mt-1" />
                    <span>Require live GPS for attendance</span>
                  </label>
                  <fieldset className="rounded-lg border border-slate-700 p-3">
                    <legend className="px-1 text-sm">Authorized sites / geofences</legend>
                    <p className="mb-2 text-xs text-slate-400">Select every active site where this employee may punch. Leave all unchecked to use the company/employee policy.</p>
                    <div className="max-h-44 space-y-2 overflow-y-auto">
                      {assignedGeofences.map((fence) => (
                        <label key={fence.id} className="flex items-start gap-2 text-sm text-slate-300">
                          <input
                            name="assignedGeofenceIds"
                            type="checkbox"
                            value={fence.id}
                            defaultChecked={getEmployeeAssignedGeofenceIds(editingRow).includes(fence.id)}
                            className="mt-1"
                          />
                          <span>{fence.name}{fence.branch_id ? ` · ${branches.find((branch) => branch.id === fence.branch_id)?.name ?? 'Branch'}` : ' · Company-wide'}</span>
                        </label>
                      ))}
                      {!assignedGeofences.length && <p className="text-xs text-slate-500">Create an active geofence first.</p>}
                    </div>
                  </fieldset>
                </>
              ) : tab === 'geofences' ? (
                <>
                  <LocationPicker
                    companyId={companyId}
                    latitude={geofenceLocation.latitude}
                    longitude={geofenceLocation.longitude}
                    accuracy={geofenceLocation.accuracy}
                    radiusMeters={Number(geofenceRadius)}
                    onLocationChange={setGeofenceLocation}
                  />
                  <p className="-mt-1 text-xs text-slate-400">Picker coordinates set the geofence reference only. Employee punches still require the live GPS checks configured for their profile.</p>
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
                      <input name="latitude" type="number" step="any" min="-90" max="90" required value={geofenceLocation.latitude} onChange={(event) => setGeofenceLocation((current) => ({ ...current, latitude: event.target.value, accuracy: null }))} className="mt-1 w-full rounded-lg border border-slate-700 bg-slate-950 px-3 py-2.5" />
                    </label>
                    <label className="block text-sm">Longitude
                      <input name="longitude" type="number" step="any" min="-180" max="180" required value={geofenceLocation.longitude} onChange={(event) => setGeofenceLocation((current) => ({ ...current, longitude: event.target.value, accuracy: null }))} className="mt-1 w-full rounded-lg border border-slate-700 bg-slate-950 px-3 py-2.5" />
                    </label>
                  </div>
                  <label className="block text-sm">Radius (meters)
                    <input name="radius" type="number" min="1" max="100000" required value={geofenceRadius} onChange={(event) => setGeofenceRadius(event.target.value)} className="mt-1 w-full rounded-lg border border-slate-700 bg-slate-950 px-3 py-2.5" />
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
              <button type="submit" disabled={savingOrganizationRecord} aria-busy={savingOrganizationRecord} className="w-full rounded-lg bg-cyan-500 px-4 py-2.5 font-semibold text-slate-950 disabled:cursor-not-allowed disabled:opacity-50">
                {savingOrganizationRecord ? 'Saving...' : editingRow ? 'Save changes' : 'Add'}
              </button>
              {editingRow && (
                <button type="button" onClick={() => {
                  setEditingRow(null)
                  if (tab === 'geofences') {
                    setGeofenceLocation({ latitude: '', longitude: '', accuracy: null })
                    setGeofenceRadius('100')
                  }
                }} className="w-full rounded-lg border border-slate-700 px-4 py-2 text-sm">
                  Cancel edit
                </button>
              )}
            </form>
          </section>

          <section className={`min-w-0 rounded-xl border border-slate-800 bg-slate-900 p-5 ${tab === 'geofences' ? 'lg:col-span-2' : ''} ${tab === 'employees' ? 'order-1 lg:order-2' : ''}`}>
            <h2 className="text-xl font-semibold">{tabs.find((item) => item.id === tab)?.label}</h2>

            {tab === 'employees' ? (
              <div className="sticky top-[12.5rem] z-10 -mx-5 mt-3 space-y-2 border-b border-slate-800 bg-slate-900/95 px-5 pb-3 pt-1 backdrop-blur md:top-14">
                <input value={query} onChange={(event) => {
                  setQuery(event.target.value)
                  setEmployeePage(1)
                }} placeholder="Search name, code, email, or branch" className="w-full rounded-lg border border-slate-700 bg-slate-950 px-3 py-2.5 text-sm" />
                <div className="-mx-1 flex gap-2 overflow-x-auto px-1 pb-1" aria-label="Employee filters">
                  {[
                    ['ALL', 'All'],
                    ['ACTIVE', 'Active'],
                    ['WEB_QR', 'Web QR Enabled'],
                    ['FACE_NOT_ENROLLED', 'Face Not Enrolled'],
                  ].map(([filter, label]) => (
                    <button
                      key={filter}
                      type="button"
                      aria-pressed={employeeFilter === filter}
                      onClick={() => {
                        setEmployeeFilter(filter)
                        setEmployeePage(1)
                      }}
                      className={`shrink-0 rounded-full px-3 py-1.5 text-xs font-medium ${employeeFilter === filter ? 'bg-cyan-500 text-slate-950' : 'border border-slate-700 text-slate-300'}`}
                    >
                      {label}
                    </button>
                  ))}
                </div>
                {employeePagination}
              </div>
            ) : (
              <input value={query} onChange={(event) => setQuery(event.target.value)} placeholder="Search" className="mt-3 w-full rounded-lg border border-slate-700 bg-slate-950 px-3 py-2 text-sm md:w-44" />
            )}

            {tab === 'employees' && !loading && visibleRows.length > 0 && (
              <div className="mt-3 grid gap-2 xl:hidden">
                {visibleRows.map((row) => {
                  const branchName = branches.find((branch) => branch.id === row.branch_id)?.name || 'No branch'
                  const faceStatus = row.biometric_deletion_pending
                    ? 'Deletion pending'
                    : row.biometric_enrollment_status ?? 'NOT_ENROLLED'
                  const attendanceLabel = row.attendance_mode === 'GPS_ONLY'
                    ? 'GPS Only'
                    : row.attendance_mode === 'QR_GPS'
                      ? 'QR + GPS'
                      : 'Selfie + GPS'
                  return (
                    <article key={row.id} className="rounded-lg border border-slate-700 bg-slate-950 px-3 py-2.5">
                      <div className="flex min-w-0 items-center justify-between gap-2">
                        <p className="min-w-0 truncate text-sm font-semibold">{row.employee_code} · {row.full_name}</p>
                        <span className={`shrink-0 rounded-full px-2 py-1 text-[10px] font-semibold ${row.employment_status === 'ACTIVE' ? 'bg-emerald-950 text-emerald-300' : 'bg-slate-800 text-slate-300'}`}>
                          {row.employment_status}
                        </span>
                      </div>
                      <div className="mt-1 flex min-w-0 items-center justify-between gap-2">
                        <p className="min-w-0 truncate text-[11px] text-slate-400">{branchName} · {attendanceLabel} · {faceStatus}</p>
                        <button type="button" data-feedback-target="manage-employee-panel" onClick={() => setManageEmployeeId(row.id)} className="shrink-0 rounded-md border border-cyan-800 px-3 py-1.5 text-xs font-semibold text-cyan-300">
                          Manage
                        </button>
                      </div>
                    </article>
                  )
                })}
              </div>
            )}

            {loading ? (
              <p className="mt-5 text-sm text-slate-400">Loading...</p>
            ) : filteredRows.length === 0 ? (
              <p className="mt-5 text-sm text-slate-400">No records found.</p>
            ) : (
              <div className={`${tab === 'employees' ? 'hidden xl:block' : 'block'} mt-4 w-full min-w-0 overflow-x-auto overscroll-x-contain`}>
                <table className={`${tab === 'employees' ? 'min-w-[1000px]' : ''} w-full text-left text-sm`}>
                  <thead className="text-slate-400">
                    <tr>
                      {tab === 'employees' ? (
                        <>
                          <th className="p-2">Code</th><th className="p-2">Name</th><th className="p-2">Email</th><th className="p-2">Attendance policy</th><th className="p-2">Status</th><th className="p-2">Face enrollment</th><th className="p-2">Actions</th>
                        </>
                      ) : tab === 'geofences' ? (
                        <>
                          <th className="p-2">Name</th><th className="p-2">Branch</th><th className="p-2">Coordinates</th><th className="p-2">Radius</th><th className="p-2">Actions</th>
                        </>
                      ) : (
                        <>
                          <th className="p-2">Name</th><th className="p-2">Code</th><th className="p-2">Status</th><th className="p-2">Actions</th>
                        </>
                      )}
                    </tr>
                  </thead>
                  <tbody>
                    {visibleRows.map((row) => (
                      tab === 'employees' ? (
                        <tr key={row.id} className="border-t border-slate-800">
                          <td className="p-2">{row.employee_code}</td>
                          <td className="p-2 font-medium">{row.full_name}</td>
                          <td className="p-2 text-slate-400">{row.email || '-'}</td>
                          <td className="min-w-52 space-y-2 p-2 text-xs">
                            <label className="block">Attendance mode
                              <select value={row.attendance_mode ?? 'SELFIE_GPS'} onChange={(event) => updateEmployeeAttendancePolicy(row, { attendance_mode: event.target.value })} className="mt-1 w-full rounded border border-slate-700 bg-slate-950 px-2 py-1.5">
                                <option value="SELFIE_GPS">Selfie + GPS</option>
                                <option value="GPS_ONLY">GPS Only</option>
                                <option value="QR_GPS">QR + GPS</option>
                              </select>
                            </label>
                            <label className="flex items-center gap-2">
                              <input type="checkbox" checked={row.geofence_required !== false} onChange={(event) => updateEmployeeAttendancePolicy(row, { geofence_required: event.target.checked })} />
                              Enforce geofence
                            </label>
                            <label className="flex items-center gap-2">
                              <input type="checkbox" checked={row.gps_attendance_required !== false} onChange={(event) => updateEmployeeAttendancePolicy(row, { gps_attendance_required: event.target.checked })} />
                              Require GPS
                            </label>
                            <fieldset className="rounded border border-slate-700 p-2">
                              <legend className="px-1">Authorized sites</legend>
                              <div className="max-h-32 space-y-1 overflow-y-auto">
                                {assignedGeofences.map((fence) => (
                                  <label key={fence.id} className="flex items-start gap-1.5">
                                    <input
                                      type="checkbox"
                                      checked={getEmployeeAssignedGeofenceIds(row).includes(fence.id)}
                                      disabled={Boolean(savingGeofenceAssignmentsFor)}
                                      onChange={(event) => updateEmployeeGeofenceAssignments(row, fence.id, event.target.checked)}
                                    />
                                    <span>{fence.name}</span>
                                  </label>
                                ))}
                                {!assignedGeofences.length && <span className="text-slate-500">No active geofences</span>}
                              </div>
                            </fieldset>
                            <label className="flex items-center gap-2">
                              <input type="checkbox" checked={row.allow_web_qr_pin === true} disabled={typeof row.allow_web_qr_pin !== 'boolean'} onChange={(event) => updateEmployeeWebQrAccess(row, event.target.checked)} />
                              Allow Web QR + PIN (also gates kiosk Code + PIN)
                            </label>
                          </td>
                          <td className="p-2">{row.employment_status}</td>
                          <td className="p-2">
                            {row.biometric_deletion_pending ? (
                              <button type="button" onClick={() => retryBiometricDeletion(row)} className="rounded-md border border-amber-800 px-2 py-1 text-xs text-amber-300">
                                Deletion pending · Retry
                              </button>
                            ) : row.biometric_enrollment_status ?? 'NOT_ENROLLED'}
                          </td>
                          <td className="min-w-[30rem] p-2">
                            <div className="flex flex-wrap gap-2">
                              <button type="button" onClick={() => toggleEmployeeAccess(row)} className={`rounded-md border px-2 py-1 text-xs ${row.employment_status === 'ACTIVE' ? 'border-amber-800 text-amber-300' : 'border-emerald-800 text-emerald-300'}`}>
                                {row.employment_status === 'ACTIVE' ? 'Deactivate' : 'Reactivate'}
                              </button>
                              <button type="button" data-feedback-target="employee-credential-panel" aria-busy={credentialBusy === `${row.id}-generate_pin`} disabled={row.employment_status !== 'ACTIVE' || Boolean(credentialBusy)} onClick={() => manageQrCredential(row, 'generate_pin')} className="rounded-md border border-violet-800 px-2 py-1 text-xs text-violet-200 disabled:opacity-50">
                                {credentialBusy === `${row.id}-generate_pin` ? 'Generating...' : 'Generate / reset PIN'}
                              </button>
                              <button type="button" data-feedback-target="employee-credential-panel" disabled={row.employment_status !== 'ACTIVE' || Boolean(credentialBusy)} onClick={() => setEmployeePin(row)} className="rounded-md border border-violet-800 px-2 py-1 text-xs text-violet-200 disabled:opacity-50">
                                Set / Reset 4-Digit PIN
                              </button>
                              <button type="button" data-feedback-target="employee-credential-panel" aria-busy={credentialBusy === `${row.id}-generate_badge`} disabled={row.employment_status !== 'ACTIVE' || Boolean(credentialBusy)} onClick={() => manageQrCredential(row, 'generate_badge')} className="rounded-md border border-cyan-800 px-2 py-1 text-xs text-cyan-200 disabled:opacity-50">
                                {credentialBusy === `${row.id}-generate_badge` ? 'Generating...' : 'Employee QR Badge: Generate / Rotate'}
                              </button>
                              <button type="button" onClick={() => {
                                if (window.confirm(`Revoke ${row.full_name}'s current attendance badge?`)) manageQrCredential(row, 'revoke_badge')
                              }} className="rounded-md border border-red-900 px-2 py-1 text-xs text-red-300">
                                Revoke badge
                              </button>
                              <button type="button" disabled={row.employment_status !== 'ACTIVE' || !features.face_enrollment_enabled} onClick={() => {
                                setEnrollmentTarget(row)
                                setEnrollmentError('')
                                setEnrollmentConsent(false)
                                setEnrollmentBlob(null)
                                setEnrollmentPreview('')
                              }} className="rounded-md border border-cyan-800 px-2 py-1 text-xs text-cyan-300 disabled:opacity-50">
                                Enroll face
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
        ) : null}
      </div>
      {managedEmployee && (
        <div
          className="fixed inset-0 z-40 flex items-end bg-black/70 md:hidden"
          role="presentation"
          onMouseDown={(event) => {
            if (event.target === event.currentTarget) setManageEmployeeId('')
          }}
        >
          <section
            id="manage-employee-panel"
            role="dialog"
            aria-modal="true"
            aria-labelledby="manage-employee-title"
            className="max-h-[88dvh] w-full overflow-y-auto rounded-t-2xl border border-slate-700 bg-slate-900 p-4 pb-[max(1.25rem,env(safe-area-inset-bottom))] shadow-xl"
          >
            <div className="sticky -top-4 z-10 -mx-4 -mt-4 flex items-center justify-between gap-3 border-b border-slate-800 bg-slate-900/95 px-4 py-3 backdrop-blur">
              <div className="min-w-0">
                <h2 id="manage-employee-title" className="truncate text-lg font-semibold">Manage employee</h2>
                <p className="truncate text-xs text-slate-400">{managedEmployee.employee_code} · {managedEmployee.full_name}</p>
              </div>
              <button type="button" aria-label="Close employee management" onClick={() => setManageEmployeeId('')} className="shrink-0 rounded-md border border-slate-700 px-3 py-2 text-sm">✕</button>
            </div>

            <div className="mt-4 space-y-4 text-sm">
              <label className="block">Attendance mode
                <select value={managedEmployee.attendance_mode ?? 'SELFIE_GPS'} onChange={(event) => updateEmployeeAttendancePolicy(managedEmployee, { attendance_mode: event.target.value })} className="mt-1 w-full rounded-lg border border-slate-700 bg-slate-950 px-3 py-2.5">
                  <option value="SELFIE_GPS">Selfie + GPS</option>
                  <option value="GPS_ONLY">GPS Only</option>
                  <option value="QR_GPS">QR + GPS</option>
                </select>
              </label>
              <label className="flex items-start gap-3">
                <input type="checkbox" checked={managedEmployee.geofence_required !== false} onChange={(event) => updateEmployeeAttendancePolicy(managedEmployee, { geofence_required: event.target.checked })} className="mt-1" />
                <span>Enforce geofence</span>
              </label>
              <label className="flex items-start gap-3">
                <input type="checkbox" checked={managedEmployee.gps_attendance_required !== false} onChange={(event) => updateEmployeeAttendancePolicy(managedEmployee, { gps_attendance_required: event.target.checked })} className="mt-1" />
                <span>Require GPS</span>
              </label>
              <fieldset className="rounded-lg border border-slate-700 p-3">
                <legend className="px-1">Authorized sites</legend>
                <p className="mb-2 text-xs text-slate-400">This employee can punch at any selected active site.</p>
                <div className="max-h-44 space-y-2 overflow-y-auto">
                  {assignedGeofences.map((fence) => (
                    <label key={fence.id} className="flex items-start gap-2 text-sm text-slate-300">
                      <input
                        type="checkbox"
                        checked={getEmployeeAssignedGeofenceIds(managedEmployee).includes(fence.id)}
                        disabled={Boolean(savingGeofenceAssignmentsFor)}
                        onChange={(event) => updateEmployeeGeofenceAssignments(managedEmployee, fence.id, event.target.checked)}
                        className="mt-1"
                      />
                      <span>{fence.name}{fence.branch_id ? ` · ${branches.find((branch) => branch.id === fence.branch_id)?.name ?? 'Branch'}` : ' · Company-wide'}</span>
                    </label>
                  ))}
                  {!assignedGeofences.length && <p className="text-xs text-slate-500">No active geofences.</p>}
                </div>
              </fieldset>
              <label className="flex items-start gap-3">
                <input type="checkbox" checked={managedEmployee.allow_web_qr_pin === true} disabled={typeof managedEmployee.allow_web_qr_pin !== 'boolean'} onChange={(event) => updateEmployeeWebQrAccess(managedEmployee, event.target.checked)} className="mt-1" />
                <span>Allow Web QR + PIN (also gates kiosk Code + PIN)</span>
              </label>

              <div className="rounded-lg border border-slate-800 bg-slate-950 p-3">
                <p className="text-xs text-slate-400">Face enrollment</p>
                {managedEmployee.biometric_deletion_pending ? (
                  <button type="button" onClick={() => retryBiometricDeletion(managedEmployee)} className="mt-2 rounded-md border border-amber-800 px-3 py-2 text-xs text-amber-300">
                    Deletion pending · Retry
                  </button>
                ) : (
                  <span className="mt-2 inline-block rounded-full border border-slate-700 px-2 py-1 text-xs text-slate-300">{managedEmployee.biometric_enrollment_status ?? 'NOT_ENROLLED'}</span>
                )}
              </div>

              <div className="grid grid-cols-1 gap-2 min-[420px]:grid-cols-2">
                <button type="button" onClick={() => toggleEmployeeAccess(managedEmployee)} className={`rounded-md border px-3 py-2.5 text-sm ${managedEmployee.employment_status === 'ACTIVE' ? 'border-amber-800 text-amber-300' : 'border-emerald-800 text-emerald-300'}`}>
                  {managedEmployee.employment_status === 'ACTIVE' ? 'Deactivate' : 'Reactivate'}
                </button>
                <button type="button" data-feedback-target="employee-credential-panel" aria-busy={credentialBusy === `${managedEmployee.id}-generate_pin`} disabled={managedEmployee.employment_status !== 'ACTIVE' || Boolean(credentialBusy)} onClick={() => manageQrCredential(managedEmployee, 'generate_pin')} className="rounded-md border border-violet-800 px-3 py-2.5 text-sm text-violet-200 disabled:opacity-50">
                  {credentialBusy === `${managedEmployee.id}-generate_pin` ? 'Generating...' : 'Generate / reset PIN'}
                </button>
                <button type="button" data-feedback-target="employee-credential-panel" disabled={managedEmployee.employment_status !== 'ACTIVE' || Boolean(credentialBusy)} onClick={() => setEmployeePin(managedEmployee)} className="rounded-md border border-violet-800 px-3 py-2.5 text-sm text-violet-200 disabled:opacity-50">
                  Set / Reset 4-Digit PIN
                </button>
                <button type="button" data-feedback-target="employee-credential-panel" aria-busy={credentialBusy === `${managedEmployee.id}-generate_badge`} disabled={managedEmployee.employment_status !== 'ACTIVE' || Boolean(credentialBusy)} onClick={() => manageQrCredential(managedEmployee, 'generate_badge')} className="rounded-md border border-cyan-800 px-3 py-2.5 text-sm text-cyan-200 disabled:opacity-50">
                  {credentialBusy === `${managedEmployee.id}-generate_badge` ? 'Generating...' : 'Employee QR Badge: Generate / Rotate'}
                </button>
                <button type="button" onClick={() => {
                  if (window.confirm(`Revoke ${managedEmployee.full_name}'s current attendance badge?`)) manageQrCredential(managedEmployee, 'revoke_badge')
                }} className="rounded-md border border-red-900 px-3 py-2.5 text-sm text-red-300">
                  Revoke Employee QR Badge
                </button>
                <button type="button" data-feedback-target="admin-face-enrollment-panel" disabled={managedEmployee.employment_status !== 'ACTIVE' || !features.face_enrollment_enabled} onClick={() => {
                  setManageEmployeeId('')
                  openFaceEnrollment(managedEmployee)
                }} className="rounded-md border border-cyan-800 px-3 py-2.5 text-sm text-cyan-300 disabled:opacity-50">
                  {managedEmployee.biometric_enrollment_status === 'ENROLLED' ? 'Re-enroll face' : 'Enroll face'}
                </button>
                <button type="button" onClick={() => {
                  setManageEmployeeId('')
                  startEditing(managedEmployee)
                }} className="rounded-md border border-slate-700 px-3 py-2.5 text-sm">Edit</button>
                <button type="button" onClick={() => {
                  setManageEmployeeId('')
                  deleteRow(managedEmployee)
                }} className="rounded-md border border-red-800 px-3 py-2.5 text-sm text-red-300">Delete</button>
              </div>
            </div>
          </section>
        </div>
      )}
      {credentialResult && (
        <div className="fixed inset-0 z-50 flex items-center justify-center bg-black/70 p-4" onMouseDown={(event) => {
          if (event.target === event.currentTarget) setCredentialResult(null)
        }}>
          <section id="employee-credential-panel" role="dialog" aria-modal="true" aria-labelledby="employee-credential-title" className="max-h-[90dvh] w-full max-w-md overflow-y-auto rounded-xl border border-slate-700 bg-slate-900 p-5 shadow-xl">
            <div className="sticky -top-5 z-10 -mx-5 -mt-5 flex items-start justify-between gap-3 border-b border-slate-800 bg-slate-900/95 px-5 py-4 backdrop-blur">
              <div>
                <h2 id="employee-credential-title" className="text-xl font-semibold">
                  {credentialResult.type === 'pin' ? 'Attendance PIN' : 'Employee QR badge'}
                </h2>
                <p className="mt-1 text-sm text-slate-400">{credentialResult.employee.full_name} · {credentialResult.employee.employee_code}</p>
              </div>
              <button type="button" aria-label="Close credential preview" onClick={() => setCredentialResult(null)} className="shrink-0 rounded-md border border-slate-700 px-3 py-2 text-sm">✕</button>
            </div>
            {credentialResult.type === 'pin' ? (
              <>
                <p className="mt-4 rounded-lg border border-amber-800 bg-amber-950/40 p-3 text-sm text-amber-100">
                  Share this PIN with the employee securely. It is shown only now; the database stores a bcrypt hash.
                </p>
                <p className="mt-5 text-center font-mono text-4xl font-bold tracking-[0.4em] text-cyan-300">{credentialResult.pin}</p>
                <button type="button" onClick={() => {
                  navigator.clipboard?.writeText(credentialResult.pin)
                    .then(() => setSuccess('PIN copied to clipboard.'))
                    .catch(() => setError('Clipboard access was denied.'))
                }} className="mt-5 w-full rounded-lg border border-slate-700 px-4 py-2.5 text-sm">Copy PIN</button>
              </>
            ) : (
              <>
                <div className="mx-auto mt-4 w-fit rounded-lg bg-white p-3">
                  <QRCodeCanvas ref={badgeQrCanvasRef} value={credentialResult.token} size={220} level="Q" includeMargin />
                </div>
                <div className="mt-4 rounded-lg bg-white p-4 text-center text-slate-900">
                  <p className="font-bold">{credentialResult.companyName}</p>
                  <p className="mt-2 text-lg font-semibold">{credentialResult.employee.full_name}</p>
                  <p className="mt-1 text-sm">Employee Code: {credentialResult.employee.employee_code}</p>
                  <p className="mt-1 text-sm">Department: {departments.find((item) => item.id === credentialResult.employee.department_id)?.name || '—'}</p>
                </div>
                <p className="mt-3 text-xs text-amber-200">This is a one-time badge token. Rotate and print a new badge if this QR is lost or exposed.</p>
                <div className="mt-4 flex gap-2">
                  <button type="button" onClick={downloadBadgePng} className="flex-1 rounded-lg border border-slate-700 px-3 py-2.5 text-sm">Download PNG</button>
                  <button type="button" onClick={openBadgePrintWindow} className="flex-1 rounded-lg bg-cyan-500 px-3 py-2.5 text-sm font-semibold text-slate-950">Print badge</button>
                </div>
              </>
            )}
          </section>
        </div>
      )}
      {enrollmentTarget && (
        <div className="fixed inset-0 z-50 flex items-center justify-center bg-black/70 p-4" role="presentation" onMouseDown={(event) => {
          if (event.target === event.currentTarget && !enrollmentBusy) closeEnrollmentModal()
        }}>
          <section id="admin-face-enrollment-panel" role="dialog" aria-modal="true" aria-labelledby="admin-face-enrollment-title" className="max-h-[90vh] w-full max-w-xl overflow-y-auto rounded-xl border border-slate-700 bg-slate-900 p-5 shadow-xl [max-height:90dvh]">
            <div className="sticky -top-5 z-10 -mx-5 -mt-5 flex items-start justify-between gap-4 border-b border-slate-800 bg-slate-900/95 px-5 py-4 backdrop-blur">
              <div>
                <h2 id="admin-face-enrollment-title" className="text-xl font-semibold">Admin face enrollment</h2>
                <p className="mt-1 text-sm text-slate-400">Enroll {enrollmentTarget.full_name} using the configured trusted provider.</p>
              </div>
              <button type="button" aria-label="Close face enrollment" onClick={closeEnrollmentModal} disabled={enrollmentBusy} className="shrink-0 rounded-md border border-slate-700 px-3 py-2 text-sm">✕</button>
            </div>
            {enrollmentCameraOpen && (
              <video
                ref={enrollmentVideoRef}
                autoPlay
                muted
                playsInline
                onLoadedMetadata={() => setEnrollmentCameraReady(true)}
                className="mt-4 max-h-80 w-full rounded-lg bg-black object-contain"
              />
            )}
            {enrollmentPreview && <img src={enrollmentPreview} alt="Face enrollment preview" className="mt-4 max-h-80 w-full rounded-lg bg-slate-950 object-contain" />}
            <div className="mt-4 flex flex-wrap gap-3">
              <button type="button" onClick={openEnrollmentCamera} disabled={enrollmentBusy || enrollmentCameraOpen} className="rounded-lg border border-slate-700 px-4 py-2.5 text-sm disabled:opacity-50">Open Camera</button>
              {enrollmentCameraOpen && (
                <>
                  <button type="button" onClick={captureEnrollmentPhoto} disabled={!enrollmentCameraReady || enrollmentBusy} className="rounded-lg border border-slate-700 px-4 py-2.5 text-sm disabled:opacity-50">Take Photo</button>
                  <button type="button" onClick={stopEnrollmentCamera} disabled={enrollmentBusy} className="rounded-lg border border-slate-700 px-4 py-2.5 text-sm">Cancel Camera</button>
                </>
              )}
              <label className="cursor-pointer rounded-lg border border-slate-700 px-4 py-2.5 text-sm">
                Upload Photo
                <input type="file" accept="image/*" className="sr-only" disabled={enrollmentBusy} onChange={(event) => setEnrollmentImage(event.target.files?.[0])} />
              </label>
            </div>
            <label className="mt-4 flex items-start gap-3 text-sm text-slate-300">
              <input type="checkbox" checked={enrollmentConsent} onChange={(event) => setEnrollmentConsent(event.target.checked)} disabled={enrollmentBusy} className="mt-1" />
              <span>I confirm that the employee has explicitly consented to secure face enrollment and provider processing.</span>
            </label>
            <button type="button" onClick={saveAdminFaceEnrollment} disabled={enrollmentBusy || !enrollmentBlob || !enrollmentConsent} className="mt-5 w-full rounded-lg bg-cyan-500 px-4 py-2.5 font-semibold text-slate-950 disabled:opacity-50">
              {enrollmentBusy ? 'Saving Face Enrollment...' : 'Save Face Enrollment'}
            </button>
          </section>
        </div>
      )}
    </main>
  )
}
