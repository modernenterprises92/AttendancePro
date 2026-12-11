import { useCallback, useEffect, useLayoutEffect, useRef, useState } from 'react'
import { QRCodeCanvas } from 'qrcode.react'
import { supabase } from '../../lib/supabase'
import { getSupabaseFunctionErrorDetails, getSupabaseFunctionErrorMessage } from '../../lib/functionError'
import { useAuth } from '../../context/useAuth'
import CenteredMessageDialog from '../../components/CenteredMessageDialog'
import OfflineStatus from '../../components/pwa/OfflineStatus'
import TeamAttendanceManager from '../../components/attendance/TeamAttendanceManager'
import SupervisorKiosk from '../../components/attendance/SupervisorKiosk'
import EmployeeAttendanceSlip from '../../components/attendance/EmployeeAttendanceSlip'
import { isZeroLoginQrSchemaError, ZERO_LOGIN_QR_MIGRATION_NOTICE } from '../../lib/zeroLoginQrSchema'
import {
  getBlockedAttendanceEvents,
  getPendingAttendanceEvents,
  markAttendanceEventBlocked,
  markAttendanceEventSynced,
  markAttendanceEventSyncFailed,
  queueOfflineAttendance,
} from '../../lib/offlineAttendanceQueue'

function getAttendanceQrToken(value) {
  const text = value.trim()
  if (/^[a-f0-9]{64}$/i.test(text)) return text
  try {
    const url = new URL(text)
    const match = url.pathname.match(/^\/q\/([a-f0-9]{64})\/?$/i)
    return match?.[1] ?? null
  } catch {
    return null
  }
}

function dateTimePartsInZone(date, timeZone) {
  const parts = new Intl.DateTimeFormat('en-CA', {
    timeZone,
    year: 'numeric',
    month: '2-digit',
    day: '2-digit',
    hour: '2-digit',
    minute: '2-digit',
    second: '2-digit',
    hourCycle: 'h23',
  }).formatToParts(date)
  return Object.fromEntries(parts.map(({ type, value }) => [type, value]))
}

function dateTimeInputInZone(date, timeZone) {
  const parts = dateTimePartsInZone(date, timeZone)
  return `${parts.year}-${parts.month}-${parts.day}T${parts.hour}:${parts.minute}`
}

function companyDateTimeInputToIso(value, timeZone) {
  try {
    const match = /^(\d{4})-(\d{2})-(\d{2})T(\d{2}):(\d{2})$/.exec(value)
    if (!match) return null
    const [, yearText, monthText, dayText, hourText, minuteText] = match
    const wanted = {
      year: Number(yearText),
      month: Number(monthText),
      day: Number(dayText),
      hour: Number(hourText),
      minute: Number(minuteText),
      second: 0,
    }
    const wallTime = Date.UTC(wanted.year, wanted.month - 1, wanted.day, wanted.hour, wanted.minute)
    if (new Date(wallTime).toISOString().slice(0, 16) !== value) return null

    const offsets = new Set()
    for (let hour = -36; hour <= 36; hour += 6) {
      const sample = new Date(wallTime + hour * 60 * 60 * 1000)
      const parts = dateTimePartsInZone(sample, timeZone)
      const represented = Date.UTC(
        Number(parts.year),
        Number(parts.month) - 1,
        Number(parts.day),
        Number(parts.hour),
        Number(parts.minute),
        Number(parts.second),
      )
      offsets.add(represented - sample.getTime())
    }

    const candidates = Array.from(offsets, (offset) => wallTime - offset)
      .map((timestamp) => ({ timestamp, parts: dateTimePartsInZone(new Date(timestamp), timeZone) }))
    const exact = candidates.filter(({ parts }) =>
      Number(parts.year) === wanted.year &&
      Number(parts.month) === wanted.month &&
      Number(parts.day) === wanted.day &&
      Number(parts.hour) === wanted.hour &&
      Number(parts.minute) === wanted.minute)

    if (exact.length) {
      // For ambiguous fall-back times, choose the standard-time occurrence, matching PostgreSQL.
      return new Date(Math.max(...exact.map(({ timestamp }) => timestamp))).toISOString()
    }

    const nextValid = candidates
      .map(({ timestamp, parts }) => ({
        timestamp,
        represented: Date.UTC(
          Number(parts.year),
          Number(parts.month) - 1,
          Number(parts.day),
          Number(parts.hour),
          Number(parts.minute),
          Number(parts.second),
        ),
      }))
      .filter(({ represented }) => represented > wallTime)
      .sort((left, right) => left.represented - right.represented)[0]
    return nextValid ? new Date(nextValid.timestamp).toISOString() : null
  } catch {
    return null
  }
}

function createIdempotencyKey() {
  return typeof crypto.randomUUID === 'function'
    ? crypto.randomUUID()
    : `${Date.now()}-${Math.random().toString(36).slice(2)}`
}

export default function AttendancePage() {
  const { activeMembership, activeCompany, activeCompanyId, isSuperAdmin, employeeLinkStatus, user, memberships, selectCompany } = useAuth()
  const companyId = activeCompanyId
  const userId = user?.id
  const role = activeMembership?.role
  const isCompanyAdmin = isSuperAdmin || ['COMPANY_ADMIN', 'OWNER', 'ADMIN'].includes(role)
  const canManageAttendance = isSuperAdmin || ['COMPANY_ADMIN', 'MANAGER', 'OWNER', 'ADMIN'].includes(role)
  const [schemaNotice, setSchemaNotice] = useState('')
  const [attendanceLoading, setAttendanceLoading] = useState(true)
  const [employeeId, setEmployeeId] = useState(null)
  const [todayRecord, setTodayRecord] = useState(null)
  const [events, setEvents] = useState([])
  const [location, setLocation] = useState(null)
  const [locationError, setLocationError] = useState('')
  const [qrToken, setQrToken] = useState('')
  const [qrScannerOpen, setQrScannerOpen] = useState(false)
  const [qrScannerError, setQrScannerError] = useState('')
  const [qrImageBusy, setQrImageBusy] = useState(false)
  const [generatedQr, setGeneratedQr] = useState(null)
  const [qrRecords, setQrRecords] = useState([])
  const [qrBranches, setQrBranches] = useState([])
  const [qrName, setQrName] = useState('Company QR')
  const [qrScope, setQrScope] = useState('COMPANY')
  const [selectedQrBranch, setSelectedQrBranch] = useState('')
  const [qrLocationName, setQrLocationName] = useState('')
  const [qrLocationLat, setQrLocationLat] = useState('')
  const [qrLocationLng, setQrLocationLng] = useState('')
  const [companyTimezone, setCompanyTimezone] = useState('Asia/Kolkata')
  const [attendanceMode, setAttendanceMode] = useState('SELFIE_GPS')
  const [geofenceRequired, setGeofenceRequired] = useState(true)
  const [assignedGeofenceId, setAssignedGeofenceId] = useState(null)
  const [companyFeatures, setCompanyFeatures] = useState({
    face_verification_enabled: true,
    face_enrollment_enabled: true,
    gps_attendance_enabled: true,
    geofencing_enabled: true,
    qr_attendance_enabled: true,
    remote_attendance_enabled: false,
  })
  const [qrValidFrom, setQrValidFrom] = useState(() => dateTimeInputInZone(new Date(), 'Asia/Kolkata'))
  const [qrExpiryPreview, setQrExpiryPreview] = useState(null)
  const [qrExpiryPreviewError, setQrExpiryPreviewError] = useState('')
  const [qrValidityPreset, setQrValidityPreset] = useState('1_DAY')
  const [customQrDays, setCustomQrDays] = useState('')
  const [customQrMonths, setCustomQrMonths] = useState('')
  const [customQrYears, setCustomQrYears] = useState('')
  const [qrAttendanceMode, setQrAttendanceMode] = useState('BOTH')
  const [preventDuplicateQr, setPreventDuplicateQr] = useState(true)
  const [qrSearch, setQrSearch] = useState('')
  const [qrStatusFilter, setQrStatusFilter] = useState('ALL')
  const [qrMonthFilter, setQrMonthFilter] = useState('')
  const [qrYearFilter, setQrYearFilter] = useState('')
  const [qrScopeFilter, setQrScopeFilter] = useState('ALL')
  const [qrSiteFilter, setQrSiteFilter] = useState('ALL')
  const [qrValidityFilter, setQrValidityFilter] = useState('ALL')
  const [qrMaxUses, setQrMaxUses] = useState(500)
  const [limitQrUses, setLimitQrUses] = useState(true)
  const [qrHistory, setQrHistory] = useState(null)
  const [error, setError] = useState('')
  const [busy, setBusy] = useState('')
  const [consent, setConsent] = useState(false)
  const [enrollmentConsent, setEnrollmentConsent] = useState(false)
  const [faceEnrolled, setFaceEnrolled] = useState(false)
  const [biometricDeletionPending, setBiometricDeletionPending] = useState(false)
  const [selfiePurpose, setSelfiePurpose] = useState('ATTENDANCE')
  const [selfiePreview, setSelfiePreview] = useState('')
  const [selfieBlob, setSelfieBlob] = useState(null)
  const [selfieCameraOpen, setSelfieCameraOpen] = useState(false)
  const [selfieCameraReady, setSelfieCameraReady] = useState(false)
  const [selfieCameraError, setSelfieCameraError] = useState('')
  const [selfieCameras, setSelfieCameras] = useState([])
  const [selectedSelfieCameraId, setSelectedSelfieCameraId] = useState('')
  const [selfieUploadProgress, setSelfieUploadProgress] = useState(null)
  const [selfieUploadStage, setSelfieUploadStage] = useState('')
  const [selfieProviderConfigured, setSelfieProviderConfigured] = useState(null)
  const [selfieProviderError, setSelfieProviderError] = useState('')
  const [faceVerificationRequired, setFaceVerificationRequired] = useState(true)
  const [fieldMode, setFieldMode] = useState(false)
  const [fieldVisitNote, setFieldVisitNote] = useState('')
  const [gpsAttendanceRequired, setGpsAttendanceRequired] = useState(true)
  const [faceEnrollmentAllowed, setFaceEnrollmentAllowed] = useState(true)
  const [syncMessage, setSyncMessage] = useState('')
  const [pendingAttendanceAttempt, setPendingAttendanceAttempt] = useState(null)
  const attendanceScopeRef = useRef({ companyId, userId })
  const attendanceLoadSequenceRef = useRef(0)
  const currentPendingAttendanceAttempt = pendingAttendanceAttempt?.companyId === companyId
    && pendingAttendanceAttempt?.employeeId === employeeId
    && pendingAttendanceAttempt?.userId === userId
    ? pendingAttendanceAttempt
    : null
  const qrVideoRef = useRef(null)
  const qrCanvasRef = useRef(null)
  const qrValidFromTouched = useRef(false)
  const selfieVideoRef = useRef(null)
  const selfieStreamRef = useRef(null)
  const attendanceAttemptSubmitLockRef = useRef(false)
  const faceVerificationSubmitLockRef = useRef(false)
  const faceEnrollmentSubmitLockRef = useRef(false)

  useLayoutEffect(() => {
    attendanceScopeRef.current = { companyId, userId }
  }, [companyId, userId])

  function getAttendanceReadinessError(requireAttendanceSelfie = false) {
    const requirements = []
    if (selfieProviderConfigured === null) {
      requirements.push('wait for the face-provider configuration check to finish')
    } else if (selfieProviderConfigured !== true) {
      requirements.push('ask your company admin to configure the trusted face provider')
    }
    if (!faceEnrolled) requirements.push('complete face enrollment below')
    if (!consent) requirements.push('check the attendance selfie consent box below')
    if (requireAttendanceSelfie && selfiePurpose !== 'ATTENDANCE') {
      requirements.push('capture a fresh attendance selfie instead of an enrollment selfie')
    }
    return `Check-in and check-out are blocked until you ${requirements.join('; ')}.`
  }

  const loadAttendance = useCallback(async () => {
    const requestSequence = ++attendanceLoadSequenceRef.current
    const requestCompanyId = companyId
    const requestUserId = user?.id
    const isCurrentRequest = () => (
      requestSequence === attendanceLoadSequenceRef.current
      && attendanceScopeRef.current.companyId === requestCompanyId
      && attendanceScopeRef.current.userId === requestUserId
    )

    if (!companyId || !supabase || !user) {
      setEmployeeId(null)
      setTodayRecord(null)
      setEvents([])
      setPendingAttendanceAttempt(null)
      setAttendanceLoading(false)
      return
    }

    setAttendanceLoading(true)
    setError('')
    const employee = await supabase
      .from('employees')
      .select('id,attendance_mode,geofence_required,assigned_geofence_id,attendance_face_verification_required,gps_attendance_required,face_enrollment_allowed')
      .eq('company_id', companyId)
      .eq('user_id', user.id)
      .maybeSingle()
    if (!isCurrentRequest()) return
    if (employee.error) {
      setError(employee.error.message)
      setEmployeeId(null)
      setTodayRecord(null)
      setEvents([])
      setAttendanceLoading(false)
      return
    }
    if (!employee.data) {
      setEmployeeId(null)
      setTodayRecord(null)
      setEvents([])
      setAttendanceLoading(false)
      return
    }
    setEmployeeId(employee.data.id)
    const featureResult = await supabase
      .from('company_settings')
      .select('timezone,face_verification_enabled,face_enrollment_enabled,gps_attendance_enabled,geofencing_enabled,qr_attendance_enabled,remote_attendance_enabled')
      .eq('company_id', companyId)
      .maybeSingle()
    if (!isCurrentRequest()) return
    if (featureResult.error) setError(featureResult.error.message)
    else if (featureResult.data) {
      setCompanyFeatures(featureResult.data)
      setCompanyTimezone(featureResult.data.timezone || 'Asia/Kolkata')
      setFaceVerificationRequired(
        employee.data.attendance_mode !== 'GPS_ONLY'
        && employee.data.attendance_mode !== 'QR_GPS'
        && featureResult.data.face_verification_enabled !== false
        && employee.data.attendance_face_verification_required !== false,
      )
    }
    setAttendanceMode(employee.data.attendance_mode || 'SELFIE_GPS')
    setGeofenceRequired(employee.data.geofence_required !== false)
    setAssignedGeofenceId(employee.data.assigned_geofence_id ?? null)
    setGpsAttendanceRequired(employee.data.gps_attendance_required !== false)
    setFaceEnrollmentAllowed(employee.data.face_enrollment_allowed !== false)

    const activeAttemptResult = await supabase
      .from('attendance_attempts')
      .select('id,event_type,idempotency_key,state,expires_at,on_duty_note')
      .eq('company_id', companyId)
      .eq('employee_id', employee.data.id)
      .eq('user_id', user.id)
      .in('state', ['STARTED', 'VERIFYING', 'VERIFIED'])
      .gt('expires_at', new Date().toISOString())
      .order('created_at', { ascending: false })
      .limit(1)
      .maybeSingle()
    if (!isCurrentRequest()) return
    if (activeAttemptResult.error) setError(activeAttemptResult.error.message)
    if (activeAttemptResult.data) {
      let verificationId = null
      let storagePath = null
      const verificationResult = await supabase
        .from('attendance_verifications')
        .select('id,photo_id,verification_status')
        .eq('company_id', companyId)
        .eq('attendance_attempt_id', activeAttemptResult.data.id)
        .maybeSingle()
      if (!isCurrentRequest()) return
      if (verificationResult.error) setError(verificationResult.error.message)
      if (verificationResult.data) {
        verificationId = verificationResult.data.id
        if (verificationResult.data.photo_id) {
          const photoResult = await supabase
            .from('attendance_photos')
            .select('storage_path')
            .eq('id', verificationResult.data.photo_id)
            .maybeSingle()
          if (!isCurrentRequest()) return
          if (photoResult.error) setError(photoResult.error.message)
          storagePath = photoResult.data?.storage_path ?? null
        }
      }
      setPendingAttendanceAttempt({
        ...activeAttemptResult.data,
        onDuty: Boolean(activeAttemptResult.data.on_duty_note),
        companyId,
        employeeId: employee.data.id,
        userId,
        eventType: activeAttemptResult.data.event_type,
        verificationId,
        storagePath,
        verificationStatus: verificationResult.data?.verification_status ?? null,
      })
    } else {
      setPendingAttendanceAttempt(null)
    }

    const today = dateTimePartsInZone(new Date(), featureResult.data?.timezone || 'Asia/Kolkata')
    const attendanceDate = `${today.year}-${today.month}-${today.day}`
    const [recordResult, eventResult] = await Promise.all([
      supabase.from('attendance_records').select('*').eq('employee_id', employee.data.id).eq('attendance_date', attendanceDate).maybeSingle(),
      supabase.from('attendance_events').select('id,event_type,occurred_at,sync_status,payload').eq('employee_id', employee.data.id).order('occurred_at', { ascending: false }).limit(10),
    ])
    if (!isCurrentRequest()) return
    setTodayRecord(recordResult.data)
    setEvents(eventResult.data ?? [])
    const readErrors = [recordResult.error, eventResult.error].filter(Boolean)
    if (readErrors.length) setError(readErrors.map((readError) => readError.message).join(' '))
    setAttendanceLoading(false)
  }, [companyId, user, userId])

  const loadQrManagement = useCallback(async () => {
    if (!isCompanyAdmin || !companyId || !supabase) return
    const [branchesResult, qrResult, settingsResult] = await Promise.all([
      supabase
        .from('company_branches')
        .select('id,name,code,is_active')
        .eq('company_id', companyId)
        .eq('is_active', true)
        .order('name'),
      supabase
        .from('qr_tokens')
        .select('id,name,branch_id,valid_from,expires_at,max_uses,use_count,status,attendance_mode,location_name,location_lat,location_lng,revoked_at,created_at,validity_days,validity_months,validity_years,qr_metadata')
        .eq('company_id', companyId)
        .order('created_at', { ascending: false })
        .limit(200),
      supabase
        .from('company_settings')
        .select('timezone,allow_web_qr_pin_punch,allow_supervisor_kiosk_mode')
        .eq('company_id', companyId)
        .maybeSingle(),
    ])
    if (branchesResult.error) setError(branchesResult.error.message)
    else setQrBranches(branchesResult.data ?? [])
    if (qrResult.error) setError(qrResult.error.message)
    else setQrRecords(qrResult.data ?? [])
    if (settingsResult.error) {
      if (isZeroLoginQrSchemaError(settingsResult.error)) setSchemaNotice(ZERO_LOGIN_QR_MIGRATION_NOTICE)
      setError(settingsResult.error.message)
    } else if (
      !settingsResult.data
      || typeof settingsResult.data.allow_web_qr_pin_punch !== 'boolean'
      || typeof settingsResult.data.allow_supervisor_kiosk_mode !== 'boolean'
    ) {
      setSchemaNotice(ZERO_LOGIN_QR_MIGRATION_NOTICE)
    } else {
      setSchemaNotice('')
      const nextTimezone = settingsResult.data?.timezone || 'UTC'
      setCompanyTimezone(nextTimezone)
      if (!qrValidFromTouched.current) {
        setQrValidFrom(dateTimeInputInZone(new Date(), nextTimezone))
      }
    }
  }, [companyId, isCompanyAdmin, isSuperAdmin])

  useEffect(() => {
    attendanceLoadSequenceRef.current += 1
    setEmployeeId(null)
    setTodayRecord(null)
    setEvents([])
    setPendingAttendanceAttempt(null)
    setLocation(null)
    setLocationError('')
    setQrToken('')
    setQrScannerOpen(false)
    setQrScannerError('')
    setQrImageBusy(false)
    setGeneratedQr(null)
    setQrHistory(null)
    setQrStatusFilter('ALL')
    setQrSearch('')
    setAttendanceMode('SELFIE_GPS')
    setGeofenceRequired(true)
    setAssignedGeofenceId(null)
    setFaceVerificationRequired(true)
    setCompanyFeatures({
      face_verification_enabled: true,
      face_enrollment_enabled: true,
      gps_attendance_enabled: true,
      geofencing_enabled: true,
      qr_attendance_enabled: true,
      remote_attendance_enabled: false,
    })
    setFaceEnrolled(false)
    setBiometricDeletionPending(false)
    setSelfieProviderConfigured(null)
    setSelfieProviderError('')
    setConsent(false)
    setEnrollmentConsent(false)
    setSelfieBlob(null)
    setSelfiePreview('')
    setSelfieCameraError('')
    selfieStreamRef.current?.getTracks().forEach((track) => track.stop())
    selfieStreamRef.current = null
    setSelfieCameraOpen(false)
    setSelfieCameraReady(false)
    setError('')
    setSyncMessage('')
    setBusy('')
    attendanceAttemptSubmitLockRef.current = false
    faceVerificationSubmitLockRef.current = false
    faceEnrollmentSubmitLockRef.current = false
    setAttendanceLoading(Boolean(companyId && userId))
  }, [companyId, userId])

  useEffect(() => {
    if (!attendanceLoading) return undefined
    const timeout = window.setTimeout(() => {
      attendanceLoadSequenceRef.current += 1
      setAttendanceLoading(false)
      setError('Loading attendance timed out. Retry after checking your connection.')
    }, 12000)
    return () => window.clearTimeout(timeout)
  }, [attendanceLoading, companyId, userId])

  useEffect(() => {
    // Load the employee profile and attendance records from Supabase.
    // oxlint-disable-next-line react/set-state-in-effect
    loadAttendance()
  }, [loadAttendance])

  useEffect(() => {
    loadQrManagement()
  }, [loadQrManagement])

  useEffect(() => {
    setQrScope('COMPANY')
    setSelectedQrBranch('')
    setQrHistory(null)
    qrValidFromTouched.current = false
  }, [companyId])

  useEffect(() => {
    if (!companyId || !isCompanyAdmin || !supabase) return undefined
    const validity = resolveQrValiditySeconds()
    const validFrom = companyDateTimeInputToIso(qrValidFrom, companyTimezone)
    if (!validity || !validFrom) {
      setQrExpiryPreview(null)
      setQrExpiryPreviewError(validFrom ? 'Enter a positive validity duration.' : 'Enter a valid company-local start date and time.')
      return undefined
    }

    let active = true
    supabase.rpc('calculate_qr_expiry', {
      p_valid_from: validFrom,
      p_valid_days: validity.days,
      p_valid_months: validity.months,
      p_valid_years: validity.years,
      p_timezone: companyTimezone,
    }).then(({ data, error: previewError }) => {
      if (!active) return
      if (previewError) {
        setQrExpiryPreview(null)
        setQrExpiryPreviewError(previewError.message)
      } else {
        setQrExpiryPreview(data)
        setQrExpiryPreviewError('')
      }
    })
    return () => {
      active = false
    }
  }, [companyId, companyTimezone, customQrDays, customQrMonths, customQrYears, isCompanyAdmin, qrValidFrom, qrValidityPreset])

  useEffect(() => {
    if (!qrScannerOpen || !qrVideoRef.current) return undefined

    let active = true
    let controls
    async function startQrScanner() {
      try {
        const { BrowserQRCodeReader } = await import('@zxing/browser')
        if (!active || !qrVideoRef.current) return
        const reader = new BrowserQRCodeReader()
        controls = await reader.decodeFromConstraints({
          video: { facingMode: { ideal: 'environment' } },
          audio: false,
        }, qrVideoRef.current, (result) => {
          if (!active || !result) return
          const scannedToken = getAttendanceQrToken(result.getText())
          if (!scannedToken) {
            setQrScannerError('This QR code is not an Attendance Pro token.')
            return
          }
          setQrToken(scannedToken)
          setQrScannerError('')
          setQrScannerOpen(false)
        })
        if (!active) controls.stop()
      } catch (scannerError) {
        if (active) {
          setQrScannerError(scannerError.message || 'Unable to start the QR scanner. Check camera permission and HTTPS.')
          setQrScannerOpen(false)
        }
      }
    }

    startQrScanner()

    return () => {
      active = false
      controls?.stop()
    }
  }, [qrScannerOpen])

  async function scanQrImage(event) {
    const input = event.currentTarget
    const image = input.files?.[0]
    input.value = ''
    if (!image) return
    setQrScannerError('')
    setQrImageBusy(true)
    const imageUrl = URL.createObjectURL(image)
    try {
      const { BrowserQRCodeReader } = await import('@zxing/browser')
      const reader = new BrowserQRCodeReader()
      const result = await reader.decodeFromImageUrl(imageUrl)
      const scannedToken = getAttendanceQrToken(result.getText())
      if (!scannedToken) {
        setQrScannerError('The selected image does not contain a valid Attendance Pro QR token.')
        return
      }
      setQrToken(scannedToken)
      setQrScannerOpen(false)
      setQrScannerError('')
      setSyncMessage('QR token read from the selected image. Capture GPS and submit attendance while online.')
    } catch (decodeError) {
      setQrScannerError(decodeError?.name === 'NotFoundException'
        ? 'No QR code was found in that image.'
        : 'Unable to read a QR code from that image. Choose a clear, unobstructed QR image.')
    } finally {
      URL.revokeObjectURL(imageUrl)
      setQrImageBusy(false)
    }
  }

  useEffect(() => {
    if (!supabase || !user) return undefined
    let active = true
    if (!companyId) {
      setSelfieProviderConfigured(false)
      setFaceEnrolled(false)
      return undefined
    }
    supabase.functions.invoke('manage-biometric-enrollment', {
      body: { action: 'capability', company_id: companyId },
    })
      .then(async ({ data, error: capabilityError }) => {
        if (capabilityError) {
          const errorMessage = await getSupabaseFunctionErrorMessage(capabilityError)
          if (!active) return
          setSelfieProviderError(errorMessage)
          setSelfieProviderConfigured(false)
          return
        }
        if (!active) return
        setSelfieProviderError('')
        setSelfieProviderConfigured(data?.provider_configured === true)
        setFaceEnrolled(data?.employee_enrolled === true)
        setFaceVerificationRequired(
          attendanceMode !== 'GPS_ONLY'
          && attendanceMode !== 'QR_GPS'
          && companyFeatures.face_verification_enabled !== false
          && data?.face_verification_required !== false,
        )
        setFaceEnrollmentAllowed(data?.face_enrollment_allowed !== false)
        setBiometricDeletionPending(data?.deletion_pending === true)
      })
    return () => {
      active = false
    }
  }, [companyId, user, attendanceMode, companyFeatures.face_verification_enabled])

  useEffect(() => () => {
    if (selfiePreview) URL.revokeObjectURL(selfiePreview)
  }, [selfiePreview])

  useEffect(() => {
    if (!selfieCameraOpen || !selfieStreamRef.current || !selfieVideoRef.current) return undefined

    const video = selfieVideoRef.current
    video.srcObject = selfieStreamRef.current
    video.play().catch(() => {
      selfieStreamRef.current?.getTracks().forEach((track) => track.stop())
      selfieStreamRef.current = null
      setSelfieCameraOpen(false)
      setSelfieCameraReady(false)
      setSelfieCameraError('Unable to start the camera preview. Check browser camera permission.')
    })

    return () => {
      video.srcObject = null
    }
  }, [selfieCameraOpen])

  useEffect(() => () => {
    selfieStreamRef.current?.getTracks().forEach((track) => track.stop())
    selfieStreamRef.current = null
  }, [])

  useEffect(() => {
    const stopCaptureOnBackground = () => {
      if (document.visibilityState !== 'hidden') return
      selfieStreamRef.current?.getTracks().forEach((track) => track.stop())
      selfieStreamRef.current = null
      setSelfieCameraOpen(false)
      setSelfieCameraReady(false)
      setQrScannerOpen(false)
    }

    document.addEventListener('visibilitychange', stopCaptureOnBackground)
    return () => document.removeEventListener('visibilitychange', stopCaptureOnBackground)
  }, [])

  useEffect(() => {
    if (!supabase || !user || !companyId) return undefined
    let active = true
    const replay = async () => {
      if (!active) return
      setSyncMessage('')
      try {
        const blockedEvents = await getBlockedAttendanceEvents(user.id, companyId)
        const blockedMessage = blockedEvents.length
          ? `${blockedEvents.length} older offline check-in/out event(s) were blocked and not recorded. Retry online with a fresh face verification.`
          : ''
        if (!navigator.onLine) {
          if (active && blockedMessage) setSyncMessage(blockedMessage)
          return
        }
        const pending = await getPendingAttendanceEvents(user.id, companyId)
        let syncedCount = 0
        let failedCount = 0
        for (const event of pending) {
          if (event.userId !== user.id || event.companyId !== companyId) continue
          if (['CHECK_IN', 'CHECK_OUT'].includes(event.eventType)) {
            await markAttendanceEventBlocked(event.idempotencyKey, user.id, companyId)
            continue
          }
          const occurredAt = event.occurredAt || event.createdAt
          try {
            const { error: rpcError } = await supabase.rpc('record_attendance_event', {
              p_company_id: event.companyId,
              p_event_type: event.eventType,
              p_idempotency_key: event.idempotencyKey,
              p_latitude: event.latitude,
              p_longitude: event.longitude,
              p_qr_token: event.qrToken,
              p_occurred_at: occurredAt,
            })
            if (rpcError) {
              await markAttendanceEventSyncFailed(
                event.idempotencyKey,
                user.id,
                companyId,
                rpcError,
              )
              failedCount += 1
              continue
            }
            await markAttendanceEventSynced(event.idempotencyKey, user.id, companyId)
            syncedCount += 1
          } catch (eventError) {
            await markAttendanceEventSyncFailed(
              event.idempotencyKey,
              user.id,
              companyId,
              eventError,
            )
            failedCount += 1
          }
        }
        if (active && syncedCount) {
          const syncSummary = failedCount
            ? `${syncedCount} synchronized; ${failedCount} remain pending.`
            : `${syncedCount} offline attendance event(s) synchronized.`
          setSyncMessage([syncSummary, blockedMessage].filter(Boolean).join(' '))
          await loadAttendance()
        } else if (active && failedCount) {
          setSyncMessage([`${failedCount} offline attendance event(s) remain pending.`, blockedMessage].filter(Boolean).join(' '))
        } else if (active && blockedMessage) {
          setSyncMessage(blockedMessage)
        }
      } catch (syncError) {
        if (active) setSyncMessage(syncError.message || 'Unable to synchronize pending attendance.')
      }
    }
    replay()
    window.addEventListener('online', replay)
    return () => {
      active = false
      window.removeEventListener('online', replay)
    }
  }, [companyId, user, loadAttendance])

  function captureLocation(requireFresh = false) {
    setLocationError('')
    if (!navigator.geolocation) {
      setLocationError('GPS location is not available in this browser.')
      return
    }
    navigator.geolocation.getCurrentPosition(
      (position) => setLocation({
        latitude: position.coords.latitude,
        longitude: position.coords.longitude,
        capturedAt: Date.now(),
      }),
      () => setLocationError('Unable to access your current location.'),
      { enableHighAccuracy: true, timeout: 10000, maximumAge: requireFresh ? 0 : 30000 },
    )
  }

  async function finalizeExemptAttendanceAttempt(attempt) {
    setBusy('FINALIZE')
    setError('')
    const finalizeFunction = attempt.onDuty
      ? 'finalize_on_duty_attendance_attempt'
      : 'finalize_attendance_attempt'
    const { error: finalizeError } = await supabase.rpc(finalizeFunction, {
      p_attempt_id: attempt.id,
    })
    if (finalizeError) {
      setError(finalizeError.message)
      setBusy('')
      return
    }

    setPendingAttendanceAttempt(null)
    setSyncMessage(attendanceMode === 'GPS_ONLY'
      ? `${attempt.eventType.replace('_', ' ')} recorded using GPS-only attendance policy.`
      : attendanceMode === 'QR_GPS'
        ? `${attempt.eventType.replace('_', ' ')} recorded using QR + GPS attendance policy.`
      : `${attempt.eventType.replace('_', ' ')} recorded under the company-admin face-verification exemption.`)
    setBusy('')
    await loadAttendance()
  }

  async function submitEvent(eventType) {
    if (!companyId) {
      setError('No active company membership.')
      return
    }
    if (!employeeId) {
      setError('Your account is not linked to an employee record.')
      return
    }
    const startsAttendanceAttempt = ['CHECK_IN', 'CHECK_OUT'].includes(eventType)
    if (startsAttendanceAttempt && attendanceAttemptSubmitLockRef.current) return
    if (startsAttendanceAttempt) attendanceAttemptSubmitLockRef.current = true
    setBusy(eventType)
    setError('')
    const idempotencyKey = createIdempotencyKey()
    const occurredAt = new Date().toISOString()
    if (['CHECK_IN', 'CHECK_OUT'].includes(eventType)) {
      if (fieldMode && (
        attendanceMode !== 'SELFIE_GPS'
        || !faceVerificationRequired
        || companyFeatures.face_verification_enabled !== true
      )) {
        setError('Field / on-duty punching requires mandatory Selfie + GPS verification enabled for your employee profile.')
        setBusy('')
        attendanceAttemptSubmitLockRef.current = false
        return
      }
      if (fieldMode && qrToken.trim()) {
        setError('QR mode cannot be combined with Field / On-Duty mode. Clear the QR token and use a live selfie instead.')
        setBusy('')
        attendanceAttemptSubmitLockRef.current = false
        return
      }
      if (fieldMode && fieldVisitNote.trim().length < 5) {
        setError('Enter a visit purpose or client/site note (at least 5 characters) before starting on-duty attendance.')
        setBusy('')
        attendanceAttemptSubmitLockRef.current = false
        return
      }
      if (fieldMode && (!location?.capturedAt || Date.now() - location.capturedAt > 60000)) {
        setError('Capture a fresh live GPS fix within one minute before using Field / On-Duty mode.')
        setBusy('')
        attendanceAttemptSubmitLockRef.current = false
        return
      }
      if (!navigator.onLine) {
        setError('Check-in and check-out require an internet connection for server-side attendance finalization; nothing was queued.')
        setBusy('')
        attendanceAttemptSubmitLockRef.current = false
        return
      }
      if (companyFeatures.gps_attendance_enabled !== true) {
        setError('GPS attendance is disabled by your company admin.')
        setBusy('')
        attendanceAttemptSubmitLockRef.current = false
        return
      }
      const locationRequired = gpsAttendanceRequired
        || geofenceRequired
        || Boolean(assignedGeofenceId)
        || fieldMode
        || attendanceMode === 'QR_GPS'
        || (companyFeatures.geofencing_enabled === true && companyFeatures.remote_attendance_enabled !== true)
      if (locationRequired && (location?.latitude == null || location?.longitude == null)) {
        setError('Capture your GPS location before checking in or out.')
        setBusy('')
        attendanceAttemptSubmitLockRef.current = false
        return
      }
      if (qrToken.trim() && companyFeatures.qr_attendance_enabled !== true) {
        setError('QR attendance is disabled by your company admin.')
        setBusy('')
        attendanceAttemptSubmitLockRef.current = false
        return
      }
      if (attendanceMode === 'QR_GPS' && !qrToken.trim()) {
        setError('QR + GPS mode requires a valid QR token. Scan a QR, choose a QR image, or enter the token manually.')
        setBusy('')
        attendanceAttemptSubmitLockRef.current = false
        return
      }
      if (pendingAttendanceAttempt && !currentPendingAttendanceAttempt) {
        setPendingAttendanceAttempt(null)
        setSelfieBlob(null)
        setSelfiePreview('')
      }
      if (currentPendingAttendanceAttempt) {
        setError('Finish or abandon the pending attendance attempt before starting another event.')
        setBusy('')
        attendanceAttemptSubmitLockRef.current = false
        return
      }
      if (!['GPS_ONLY', 'QR_GPS'].includes(attendanceMode) && companyFeatures.face_verification_enabled !== true) {
        setError('Face verification is disabled by your company admin. Ask them to enable it or assign GPS Only mode.')
        setBusy('')
        attendanceAttemptSubmitLockRef.current = false
        return
      }
      if (fieldMode && (selfieProviderConfigured !== true || !faceEnrolled || !consent)) {
        setError(getAttendanceReadinessError())
        setBusy('')
        attendanceAttemptSubmitLockRef.current = false
        return
      }
      if (faceVerificationRequired && (selfieProviderConfigured !== true || !faceEnrolled || !consent)) {
        setError(getAttendanceReadinessError())
        setBusy('')
        attendanceAttemptSubmitLockRef.current = false
        return
      }
      if (selfiePreview) URL.revokeObjectURL(selfiePreview)
      setSelfiePreview('')
      setSelfieBlob(null)
      let attemptId
      let attemptError
      try {
        const result = await supabase.rpc(fieldMode ? 'begin_on_duty_attendance_attempt' : 'begin_attendance_attempt', {
          p_company_id: companyId,
          p_event_type: eventType,
          p_idempotency_key: idempotencyKey,
          p_latitude: locationRequired ? location?.latitude ?? null : null,
          p_longitude: locationRequired ? location?.longitude ?? null : null,
          ...(fieldMode
            ? { p_visit_note: fieldVisitNote.trim() }
            : { p_qr_token: qrToken.trim() || null }),
        })
        attemptId = result.data
        attemptError = result.error
      } catch (startError) {
        setError(startError.message || 'The attendance server could not start a verifiable attempt.')
        setBusy('')
        attendanceAttemptSubmitLockRef.current = false
        return
      }
      if (attemptError || !attemptId) {
        setError(attemptError?.message || 'The attendance server did not start a verifiable attempt.')
        setBusy('')
        attendanceAttemptSubmitLockRef.current = false
        return
      }
      const attendanceAttempt = {
        id: attemptId,
        companyId,
        employeeId,
        userId,
        eventType,
        onDuty: fieldMode,
        visitNote: fieldMode ? fieldVisitNote.trim() : null,
        idempotencyKey,
        verificationId: null,
        storagePath: null,
      }
      setPendingAttendanceAttempt(attendanceAttempt)
      if (['GPS_ONLY', 'QR_GPS'].includes(attendanceMode) || !faceVerificationRequired) {
        await finalizeExemptAttendanceAttempt(attendanceAttempt)
        attendanceAttemptSubmitLockRef.current = false
        return
      }
      setSelfiePurpose('ATTENDANCE')
      setSyncMessage(`${eventType.replace('_', ' ')} attempt started. Capture and verify a fresh selfie; attendance is not recorded yet.`)
      setBusy('')
      await captureSelfie('ATTENDANCE', true)
      attendanceAttemptSubmitLockRef.current = false
      return
    }

    const payload = {
      p_company_id: companyId,
      p_event_type: eventType,
      p_idempotency_key: idempotencyKey,
      p_latitude: location?.latitude ?? null,
      p_longitude: location?.longitude ?? null,
      p_qr_token: ['CHECK_IN', 'CHECK_OUT'].includes(eventType) ? qrToken.trim() || null : null,
      p_occurred_at: occurredAt,
    }
    if (!navigator.onLine) {
      if (payload.p_qr_token) {
        setError('QR attendance requires an internet connection and was not queued.')
      } else {
        try {
          await queueOfflineAttendance({
            idempotencyKey,
            companyId,
            eventType,
            latitude: payload.p_latitude,
            longitude: payload.p_longitude,
            qrToken: payload.p_qr_token,
            occurredAt,
            createdAt: occurredAt,
          }, user.id)
          setSyncMessage('Break event saved offline as PENDING_SYNC.')
        } catch (queueError) {
          setError(queueError.message || 'This attendance event cannot be queued offline.')
        }
      }
      setBusy('')
      return
    }
    const { data: eventId, error: rpcError } = await supabase.rpc('record_attendance_event', payload)
    if (rpcError) setError(rpcError.message)
    else if (!eventId) setError('The attendance server did not confirm the event.')
    else {
      if (payload.p_qr_token) setQrToken('')
      setSyncMessage(`${eventType.replace('_', ' ')} recorded by the attendance server.`)
      await loadAttendance()
    }
    setBusy('')
  }

  function resolveQrValiditySeconds() {
    const preset = qrValidityPreset
    if (preset === 'CUSTOM') {
      const days = customQrDays.trim() ? Number(customQrDays) : 0
      const months = customQrMonths.trim() ? Number(customQrMonths) : 0
      const years = customQrYears.trim() ? Number(customQrYears) : 0
      if (![days, months, years].every((value) => Number.isInteger(value) && value >= 0)) return null
      if (days + months + years < 1) return null
      return { days, months, years }
    }
    const presets = {
      '1_DAY': { days: 1, months: 0, years: 0 },
      '7_DAYS': { days: 7, months: 0, years: 0 },
      '15_DAYS': { days: 15, months: 0, years: 0 },
      '30_DAYS': { days: 30, months: 0, years: 0 },
      '1_MONTH': { days: 0, months: 1, years: 0 },
      '2_MONTHS': { days: 0, months: 2, years: 0 },
      '3_MONTHS': { days: 0, months: 3, years: 0 },
      '6_MONTHS': { days: 0, months: 6, years: 0 },
      '9_MONTHS': { days: 0, months: 9, years: 0 },
      '12_MONTHS': { days: 0, months: 12, years: 0 },
      '1_YEAR': { days: 0, months: 0, years: 1 },
      '2_YEARS': { days: 0, months: 0, years: 2 },
    }
    return presets[preset] ?? null
  }

  function captureQrLocation() {
    setLocationError('')
    if (!navigator.geolocation) {
      setError('GPS location is not available in this browser.')
      return
    }
    navigator.geolocation.getCurrentPosition(
      (position) => {
        setQrLocationLat(position.coords.latitude.toFixed(7))
        setQrLocationLng(position.coords.longitude.toFixed(7))
        setSyncMessage('QR attendance latitude and longitude captured from this device.')
      },
      () => setError('Unable to capture QR attendance location. Allow location permission and try again.'),
      { enableHighAccuracy: true, timeout: 10000, maximumAge: 30000 },
    )
  }

  async function createQrToken() {
    if (!supabase || !companyId) return
    const validity = resolveQrValiditySeconds()
    if (!validity) {
      setError('Configure at least one positive custom validity value.')
      return
    }
    if (!qrName.trim()) {
      setError('QR name is required.')
      return
    }
    if (!qrValidFrom) {
      setError('Valid-from date and time are required.')
      return
    }
    const validFrom = companyDateTimeInputToIso(qrValidFrom, companyTimezone)
    if (!validFrom) {
      setError('Valid-from date and time are invalid for the selected company timezone.')
      return
    }
    if (qrScope === 'SITE' && !selectedQrBranch) {
      setError('Select a site for a Site QR.')
      return
    }
    if (limitQrUses && (!Number.isInteger(qrMaxUses) || qrMaxUses < 1 || qrMaxUses > 1_000_000)) {
      setError('Usage limit must be between 1 and 1,000,000.')
      return
    }
    const lat = qrLocationLat.trim() ? Number(qrLocationLat) : null
    const lng = qrLocationLng.trim() ? Number(qrLocationLng) : null
    if ((lat === null) !== (lng === null)) {
      setError('Provide both latitude and longitude for a location.')
      return
    }

    setBusy('CREATE_QR')
    setError('')
    const { data, error: createError } = await supabase.rpc('create_enterprise_attendance_qr', {
      p_company_id: companyId,
      p_name: qrName.trim(),
      p_branch_id: qrScope === 'SITE' ? selectedQrBranch : null,
      p_location_name: qrLocationName.trim() || null,
      p_location_lat: lat,
      p_location_lng: lng,
      p_valid_from: validFrom,
      p_valid_days: validity.days,
      p_valid_months: validity.months,
      p_valid_years: validity.years,
      p_max_uses: limitQrUses ? qrMaxUses : null,
      p_attendance_mode: qrAttendanceMode,
      p_prevent_duplicate: preventDuplicateQr,
    })
    const tokenRecord = Array.isArray(data) ? data[0] : data
    if (createError) {
      setError(createError.message)
    } else if (!tokenRecord?.token || !tokenRecord?.expires_at) {
      setError('The QR token could not be created. Apply the latest Supabase migration and try again.')
    } else {
      setGeneratedQr({
        id: tokenRecord.qr_id,
        token: tokenRecord.token,
        expiresAt: tokenRecord.expires_at,
        validFrom: tokenRecord.valid_from,
        maxUses: limitQrUses ? qrMaxUses : null,
        name: qrName.trim(),
        scope: qrScope,
        branchId: qrScope === 'SITE' ? selectedQrBranch : null,
        timezone: companyTimezone,
      })
      await loadQrManagement()
    }
    setBusy('')
  }

  async function revokeQr(qrId) {
    if (!window.confirm('Revoke this attendance QR? Existing scans will stop working immediately.')) return
    setBusy(`REVOKE_${qrId}`)
    setError('')
    const { error: revokeError } = await supabase.rpc('revoke_attendance_qr', { p_qr_id: qrId })
    if (revokeError) setError(revokeError.message)
    else {
      setSyncMessage('Attendance QR revoked.')
      await loadQrManagement()
    }
    setBusy('')
  }

  async function regenerateQr(record) {
    if (!window.confirm(`Replace "${record.name}"? The previous QR will be revoked atomically.`)) return
    setBusy(`REGENERATE_${record.id}`)
    setError('')
    const { data, error: regenerateError } = await supabase.rpc(
      'regenerate_enterprise_attendance_qr',
      { p_qr_id: record.id },
    )
    const replacement = Array.isArray(data) ? data[0] : data
    if (regenerateError) {
      setError(regenerateError.message)
    } else if (!replacement?.token || !replacement?.expires_at) {
      setError('The QR could not be replaced. The server did not return a new secure token.')
    } else {
      setGeneratedQr({
        id: replacement.qr_id,
        token: replacement.token,
        expiresAt: replacement.expires_at,
        validFrom: replacement.valid_from,
        maxUses: record.max_uses,
        name: record.name,
        scope: record.branch_id ? 'SITE' : 'COMPANY',
        branchId: record.branch_id,
        timezone: companyTimezone,
      })
      setSyncMessage('Replacement QR generated. The previous token has been revoked.')
      await loadQrManagement()
    }
    setBusy('')
  }

  async function viewQrHistory(record) {
    setQrHistory({ qrId: record.id, loading: true, events: [], employees: [] })
    const { data: history, error: historyError } = await supabase
      .from('attendance_events')
      .select('id,employee_id,event_type,occurred_at,sync_status')
      .eq('company_id', companyId)
      .contains('payload', { qr_id: record.id })
      .order('occurred_at', { ascending: false })
      .limit(100)
    if (historyError) {
      setError(historyError.message)
      setQrHistory(null)
      return
    }

    const employeeIds = [...new Set((history ?? []).map((event) => event.employee_id))]
    const employeeResult = employeeIds.length
      ? await supabase.from('employees').select('id,employee_code,full_name').eq('company_id', companyId).in('id', employeeIds)
      : { data: [], error: null }
    if (employeeResult.error) {
      setError(employeeResult.error.message)
      setQrHistory(null)
      return
    }
    setQrHistory({
      qrId: record.id,
      loading: false,
      events: history ?? [],
      employees: employeeResult.data ?? [],
    })
  }

  function downloadGeneratedQr() {
    if (!qrCanvasRef.current) return
    const link = document.createElement('a')
    link.download = `${(generatedQr?.name || 'attendance-qr').replace(/[^a-z0-9]+/gi, '-').toLowerCase()}.png`
    link.href = qrCanvasRef.current.toDataURL('image/png')
    link.click()
  }

  function printGeneratedQr() {
    if (!qrCanvasRef.current) return
    const popup = window.open('', '_blank')
    if (!popup) return
    const qrName = String(generatedQr?.name || 'Attendance QR').replace(/[&<>"']/g, (character) => ({
      '&': '&amp;',
      '<': '&lt;',
      '>': '&gt;',
      '"': '&quot;',
      "'": '&#39;',
    })[character])
    popup.document.write(`
      <html><head><title>${qrName}</title></head>
      <body style="font-family:Arial;text-align:center;padding:32px">
        <h1>${qrName}</h1>
        <img src="${qrCanvasRef.current.toDataURL('image/png')}" style="width:320px;height:320px" />
        <p>Valid: ${generatedQr?.validFrom ? new Date(generatedQr.validFrom).toLocaleString() : ''}</p>
        <p>Expires: ${generatedQr?.expiresAt ? new Date(generatedQr.expiresAt).toLocaleString() : ''}</p>
      </body></html>
    `)
    popup.document.close()
    popup.focus()
    popup.print()
  }

  async function shareGeneratedQr() {
    if (!navigator.share || !qrCanvasRef.current) return
    const blob = await new Promise((resolve) => qrCanvasRef.current.toBlob(resolve, 'image/png'))
    if (!blob) return
    const file = new File([blob], 'attendance-qr.png', { type: 'image/png' })
    await navigator.share({
      title: generatedQr?.name || 'Attendance QR',
      text: `Attendance QR valid until ${generatedQr?.expiresAt ? new Date(generatedQr.expiresAt).toLocaleString() : ''}`,
      files: [file],
    })
  }

  function stopSelfieCamera() {
    selfieStreamRef.current?.getTracks().forEach((track) => track.stop())
    selfieStreamRef.current = null
    setSelfieCameraOpen(false)
    setSelfieCameraReady(false)
  }

  async function captureSelfie(purpose = selfiePurpose, startingAttempt = false) {
    setError('')
    setSelfieCameraError('')
    if (purpose === 'ATTENDANCE' && !currentPendingAttendanceAttempt && !startingAttempt) {
      setError('Start a check-in/check-out attempt before capturing its selfie.')
      return
    }
    if (purpose === 'ATTENDANCE' && !faceEnrolled) {
      setError('Complete employee face enrollment before requesting attendance verification.')
      return
    }
    if (purpose === 'ATTENDANCE' && !consent) {
      setError('Explicit biometric consent is required.')
      return
    }
    if (purpose === 'ENROLLMENT' && !enrollmentConsent) {
      setError('Explicit employee enrollment consent is required.')
      return
    }
    if (purpose === 'ENROLLMENT' && (!faceEnrollmentAllowed || !companyFeatures.face_enrollment_enabled)) {
      setError('Face enrollment is disabled for this employee or company.')
      return
    }
    if (!navigator.mediaDevices?.getUserMedia) {
      setSelfieCameraError('Camera capture is unavailable in this browser. Use a supported browser over HTTPS.')
      return
    }

    try {
      selfieStreamRef.current?.getTracks().forEach((track) => track.stop())
      selfieStreamRef.current = await navigator.mediaDevices.getUserMedia({
        video: selectedSelfieCameraId
          ? {
              deviceId: { exact: selectedSelfieCameraId },
              width: { ideal: 1280 },
              height: { ideal: 960 },
            }
          : {
              facingMode: { ideal: 'user' },
              width: { ideal: 1280 },
              height: { ideal: 960 },
            },
        audio: false,
      })
      if (document.visibilityState === 'hidden') {
        selfieStreamRef.current.getTracks().forEach((track) => track.stop())
        selfieStreamRef.current = null
        return
      }
      const devices = await navigator.mediaDevices.enumerateDevices()
      setSelfieCameras(devices.filter((device) => device.kind === 'videoinput'))
      setSelfieCameraOpen(true)
    } catch (captureError) {
      selfieStreamRef.current?.getTracks().forEach((track) => track.stop())
      selfieStreamRef.current = null
      const errorName = captureError?.name
      if (errorName === 'NotAllowedError' || errorName === 'PermissionDeniedError') {
        setSelfieCameraError('Camera permission was denied. Allow camera access in browser settings and try again.')
      } else if (errorName === 'NotFoundError' || errorName === 'DevicesNotFoundError') {
        setSelfieCameraError('No front-facing camera is available on this device.')
      } else if (errorName === 'NotReadableError' || errorName === 'TrackStartError') {
        setSelfieCameraError('The camera is already in use by another app. Close it and retry.')
      } else if (errorName === 'SecurityError') {
        setSelfieCameraError('Camera access requires HTTPS or localhost.')
      } else {
        setSelfieCameraError(captureError.message || 'Unable to access the camera.')
      }
    }
  }

  async function takeSelfiePhoto() {
    const video = selfieVideoRef.current
    if (!video || !selfieCameraReady || !video.videoWidth || !video.videoHeight) {
      setSelfieCameraError('The camera is not ready yet. Wait for the preview and try again.')
      return
    }
    if (video.videoWidth < 320 || video.videoHeight < 320) {
      setSelfieCameraError('Camera image quality is too low. Select a higher-resolution camera and try again.')
      return
    }

    const scale = Math.min(1, 1280 / video.videoWidth)
    const canvas = document.createElement('canvas')
    canvas.width = Math.max(1, Math.round(video.videoWidth * scale))
    canvas.height = Math.max(1, Math.round(video.videoHeight * scale))
    const context = canvas.getContext('2d')
    if (!context) {
      setSelfieCameraError('Unable to prepare the selfie image.')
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
      setSelfieCameraError('The captured image is too large to upload safely. Move closer and retake it.')
      return
    }

    if (selfiePreview) URL.revokeObjectURL(selfiePreview)
    setSelfieBlob(blob)
    setSelfiePreview(URL.createObjectURL(blob))
    setSelfieCameraError('')
    stopSelfieCamera()
  }

  async function retakeSelfie(purpose = selfiePurpose) {
    if (selfiePreview) URL.revokeObjectURL(selfiePreview)
    setSelfiePreview('')
    setSelfieBlob(null)
    setSelfieCameraError('')
    await captureSelfie(purpose)
  }

  function uploadSelfieWithProgress(signedUrl, blob) {
    return new Promise((resolve, reject) => {
      const request = new XMLHttpRequest()
      request.open('PUT', signedUrl)
      request.setRequestHeader('Content-Type', 'image/jpeg')
      request.setRequestHeader('cache-control', 'max-age=3600')
      request.setRequestHeader('x-upsert', 'false')
      request.upload.addEventListener('progress', (event) => {
        if (event.lengthComputable) {
          setSelfieUploadProgress(Math.round((event.loaded / event.total) * 100))
        }
      })
      request.addEventListener('load', () => {
        if (request.status >= 200 && request.status < 300) {
          resolve()
        } else {
          reject(new Error('Selfie upload failed. Your captured photo is still available to retry.'))
        }
      })
      request.addEventListener('error', () => reject(new Error('Network error while uploading selfie. Your captured photo is still available to retry.')))
      request.addEventListener('abort', () => reject(new Error('Selfie upload was interrupted. Your captured photo is still available to retry.')))
      request.send(blob)
    })
  }

  async function cleanupSelfieUpload(storagePath, attemptId = pendingAttendanceAttempt?.id) {
    const cleanup = await supabase.functions.invoke('delete-attendance-verification', {
      body: {
        company_id: companyId,
        attendance_attempt_id: attemptId,
        storage_path: storagePath,
      },
    })
    return cleanup.error ? getSupabaseFunctionErrorMessage(cleanup.error) : undefined
  }

  async function submitSelfieVerification() {
    const pendingAttempt = currentPendingAttendanceAttempt
    if (!pendingAttempt || !companyId || (!selfieBlob && !pendingAttempt.verificationId)) {
      setError('Start an attendance attempt and capture its fresh selfie first.')
      return
    }
    if (!faceVerificationRequired && !pendingAttempt.verificationId) {
      setError('This employee has an admin-approved face-verification exemption; finalize the attempt without a selfie.')
      return
    }
    if (
      !pendingAttempt.verificationId &&
      (selfieProviderConfigured !== true || !faceEnrolled || !consent || selfiePurpose !== 'ATTENDANCE')
    ) {
      setError(getAttendanceReadinessError(true))
      return
    }
    if (faceVerificationSubmitLockRef.current) return
    faceVerificationSubmitLockRef.current = true
    setBusy('SELFIE')
    setError('')
    let verificationId = pendingAttempt.verificationId
    let storagePath = pendingAttempt.storagePath
    try {
      if (!verificationId) {
        if (storagePath) {
          const registeredVerification = await supabase
            .from('attendance_verifications')
            .select('id,photo_id')
            .eq('company_id', companyId)
            .eq('attendance_attempt_id', pendingAttempt.id)
            .maybeSingle()
          if (registeredVerification.error) throw registeredVerification.error
          if (registeredVerification.data?.photo_id) {
            const registeredPhoto = await supabase
              .from('attendance_photos')
              .select('storage_path')
              .eq('id', registeredVerification.data.photo_id)
              .maybeSingle()
            if (registeredPhoto.error) throw registeredPhoto.error
            if (registeredPhoto.data?.storage_path) {
              verificationId = registeredVerification.data.id
              storagePath = registeredPhoto.data.storage_path
            }
          }
        }
      }
      if (!verificationId) {
        if (storagePath) {
          const cleanupError = await cleanupSelfieUpload(storagePath, pendingAttempt.id)
          if (cleanupError) throw new Error(`The previous incomplete upload could not be cleaned up: ${cleanupError}`)
        }
        storagePath = `${companyId}/${pendingAttempt.id}/${crypto.randomUUID()}.jpg`
        setPendingAttendanceAttempt({ ...pendingAttempt, storagePath })
        setSelfieUploadProgress(0)
        setSelfieUploadStage('Preparing secure upload...')
        const signedUpload = await supabase.storage
          .from('attendance-verifications')
          .createSignedUploadUrl(storagePath, { upsert: false })
        if (signedUpload.error) throw new Error(signedUpload.error.message)
        setSelfieUploadStage('Uploading selfie...')
        await uploadSelfieWithProgress(signedUpload.data.signedUrl, selfieBlob)

        const consentRecord = await supabase.rpc('record_attendance_biometric', {
          p_company_id: companyId,
          p_attendance_attempt_id: pendingAttempt.id,
          p_storage_path: storagePath,
          p_consent: consent,
        })
        if (consentRecord.error) {
          const existingVerification = await supabase
            .from('attendance_verifications')
            .select('id')
            .eq('company_id', companyId)
            .eq('attendance_attempt_id', pendingAttempt.id)
            .maybeSingle()
          if (existingVerification.error) throw existingVerification.error
          if (!existingVerification.data) throw new Error(consentRecord.error.message)
          verificationId = existingVerification.data.id
        } else {
          verificationId = consentRecord.data
        }
        if (!verificationId) throw new Error('The selfie was not registered to this attendance attempt.')
        setPendingAttendanceAttempt({
          ...pendingAttempt,
          verificationId,
          storagePath,
          verificationStatus: 'PENDING',
        })
      }
      if (!verificationId || !storagePath) {
        throw new Error('Registered verification evidence is incomplete; start a new attendance attempt.')
      }

      setSelfieUploadStage('Verifying face identity and liveness...')
      const verification = await supabase.functions.invoke('verify-attendance', {
        body: {
          company_id: companyId,
          attempt_id: pendingAttempt.id,
          storage_path: storagePath,
          verification_id: verificationId,
        },
      })
      if (verification.error) {
        const verificationErrorMessage = await getSupabaseFunctionErrorMessage(verification.error)
        throw new Error(`${verificationErrorMessage} The attempt is not recorded; retry verification or start a fresh attempt.`)
      }
      if (verification.data?.verification_status !== 'VERIFIED') {
        const cleanupError = await cleanupSelfieUpload(storagePath, pendingAttempt.id)
        const failureReason = typeof verification.data?.failure_reason === 'string'
          ? `${verification.data.failure_reason}. `
          : ''
        const statusMessage = `${failureReason}Face verification ${verification.data?.verification_status ?? 'failed'}; no attendance was recorded.`
        setError(cleanupError ? `${statusMessage} Image cleanup failed: ${cleanupError}` : statusMessage)
        setSyncMessage('The attendance attempt was rejected. Start a new attempt and capture a fresh selfie.')
        setPendingAttendanceAttempt(null)
        setSelfieBlob(null)
        if (selfiePreview) URL.revokeObjectURL(selfiePreview)
        setSelfiePreview('')
        return
      }
      setPendingAttendanceAttempt({
        ...pendingAttempt,
        verificationId,
        storagePath,
        verificationStatus: 'VERIFIED',
      })

      setSelfieUploadStage('Finalizing verified attendance...')
      const finalized = await supabase.rpc(
        pendingAttempt.onDuty ? 'finalize_on_duty_attendance_attempt' : 'finalize_attendance_attempt',
        {
        p_attempt_id: pendingAttempt.id,
        },
      )
      if (finalized.error) {
        throw new Error(`Face verification passed, but attendance was not finalized: ${finalized.error.message}. Retry finalization.`)
      }
      if (!finalized.data) {
        setPendingAttendanceAttempt(null)
        setError('The verified attendance attempt expired before finalization. No attendance was recorded; start again.')
        return
      }

      if (pendingAttempt.eventType === 'CHECK_IN' || pendingAttempt.eventType === 'CHECK_OUT') {
        if (qrToken.trim()) setQrToken('')
      }
      setPendingAttendanceAttempt(null)
      setSelfieBlob(null)
      if (selfiePreview) URL.revokeObjectURL(selfiePreview)
      setSelfiePreview('')
      setSyncMessage(pendingAttempt.onDuty
        ? `${pendingAttempt.eventType.replace('_', ' ')} recorded with live GPS and verified selfie. On-duty approval is pending.`
        : `${pendingAttempt.eventType.replace('_', ' ')} recorded after face identity and liveness verification.`)
      await loadAttendance()
    } catch (verificationError) {
      setError(verificationError.message || 'Attendance verification failed; no attendance was recorded.')
    } finally {
      faceVerificationSubmitLockRef.current = false
      setBusy('')
      setSelfieUploadProgress(null)
      setSelfieUploadStage('')
    }
  }

  async function submitBiometricEnrollment() {
    if (!faceEnrollmentAllowed) {
      setError('Face enrollment has been disabled for this employee by a company admin.')
      return
    }
    if (!companyId || !selfieBlob || selfiePurpose !== 'ENROLLMENT' || !enrollmentConsent) {
      setError('Capture a selfie and provide explicit consent before enrollment.')
      return
    }
    if (selfieProviderConfigured !== true) {
      setError('Face enrollment is unavailable until a trusted provider is configured.')
      return
    }
    if (faceEnrollmentSubmitLockRef.current) return

    faceEnrollmentSubmitLockRef.current = true
    setBusy('ENROLL')
    setError('')
    try {
      const imageBase64 = await new Promise((resolve, reject) => {
        const reader = new FileReader()
        reader.onload = () => {
          const result = typeof reader.result === 'string' ? reader.result : ''
          const commaIndex = result.indexOf(',')
          if (commaIndex < 0) reject(new Error('Unable to prepare the enrollment selfie'))
          else resolve(result.slice(commaIndex + 1))
        }
        reader.onerror = () => reject(new Error('Unable to read the enrollment selfie'))
        reader.readAsDataURL(selfieBlob)
      })
      const result = await supabase.functions.invoke('manage-biometric-enrollment', {
        body: { action: 'enroll', company_id: companyId, consent: true, image_base64: imageBase64 },
      })
      if (result.error) {
        const details = await getSupabaseFunctionErrorDetails(result.error)
        if (details?.enrollment_status === 'ACTIVE') {
          setFaceEnrolled(true)
          setBiometricDeletionPending(false)
          setEnrollmentConsent(false)
          setSelfieBlob(null)
          if (selfiePreview) URL.revokeObjectURL(selfiePreview)
          setSelfiePreview('')
        }
        throw new Error(await getSupabaseFunctionErrorMessage(result.error))
      }
      if (result.data?.enrollment_status !== 'ACTIVE') {
        throw new Error('The biometric service did not confirm that enrollment is active.')
      }
      setFaceEnrolled(true)
      setBiometricDeletionPending(false)
      setEnrollmentConsent(false)
      setSelfieBlob(null)
      if (selfiePreview) URL.revokeObjectURL(selfiePreview)
      setSelfiePreview('')
      setSyncMessage('Face enrollment was verified by the configured provider.')
      if (typeof result.data.warning === 'string') setError(result.data.warning)
    } catch (enrollmentError) {
      setError(enrollmentError.message || 'Face enrollment failed.')
    } finally {
      faceEnrollmentSubmitLockRef.current = false
      setBusy('')
    }
  }

  async function withdrawBiometricEnrollment() {
    if (!companyId || (!faceEnrolled && !biometricDeletionPending)) return
    if (!window.confirm('Withdraw face enrollment consent and request deletion of the provider biometric template?')) return

    setBusy('WITHDRAW_BIOMETRIC')
    setError('')
    try {
      const result = await supabase.functions.invoke('manage-biometric-enrollment', {
        body: { action: 'withdraw', company_id: companyId },
      })
      const responseData = result.error
        ? await getSupabaseFunctionErrorDetails(result.error)
        : result.data
      if (responseData?.enrollment_status === 'REVOKED') {
        setFaceEnrolled(false)
        setBiometricDeletionPending(Boolean(responseData.deletion_pending))
        setEnrollmentConsent(false)
      } else if (responseData?.enrollment_status === 'NOT_ENROLLED') {
        setFaceEnrolled(false)
        setBiometricDeletionPending(false)
        setEnrollmentConsent(false)
      }
      if (result.error) {
        setError(await getSupabaseFunctionErrorMessage(result.error))
      } else if (responseData?.deletion_pending) {
        setError(responseData.error || 'Provider template deletion is pending. Retry when the provider is available.')
      } else {
        setEnrollmentConsent(false)
        setSyncMessage('Face enrollment consent was withdrawn and provider template deletion was confirmed.')
      }
    } catch (withdrawError) {
      setError(withdrawError.message || 'Unable to withdraw biometric consent.')
    } finally {
      setBusy('')
    }
  }

  async function withdrawSelfieConsent() {
    if (!supabase || !todayRecord || !companyId) return
    if (!window.confirm("Delete the stored selfie and verification data for today's attendance?")) return

    setBusy('DELETE_SELFIE')
    setError('')
    try {
      const result = await supabase.functions.invoke('delete-attendance-verification', {
        body: {
          company_id: companyId,
          attendance_record_id: todayRecord.id,
        },
      })
      if (result.error) {
        setError(await getSupabaseFunctionErrorMessage(result.error))
      } else {
        setSelfiePreview('')
        setSelfieBlob(null)
        setConsent(false)
        setSelfieUploadProgress(null)
        setSyncMessage('Stored selfie and verification data were deleted.')
        await loadAttendance()
      }
    } catch (deleteError) {
      setError(deleteError.message || 'Unable to delete stored selfie data.')
    } finally {
      setBusy('')
    }
  }

  return (
    <main className="min-h-[100dvh] bg-slate-950 px-4 pt-[max(2rem,env(safe-area-inset-top))] pb-[max(2rem,env(safe-area-inset-bottom))] text-slate-100">
      <OfflineStatus />
      <div className="mx-auto max-w-4xl">
        <p className="text-sm font-semibold uppercase tracking-widest text-cyan-400">My attendance</p>
        <h1 className="mt-2 text-3xl font-bold">Attendance</h1>
        {isSuperAdmin && activeCompany && (
          <p className="mt-2 text-sm text-slate-400">Managing attendance for {activeCompany.name}.</p>
        )}
        {schemaNotice && (
          <div role="alert" className="mt-5 rounded-lg border border-amber-800 bg-amber-950/40 p-4 text-sm text-amber-100">
            <p className="font-semibold">Database migration required</p>
            <p className="mt-1">{schemaNotice}</p>
          </div>
        )}

        {canManageAttendance && (
          <TeamAttendanceManager
            companyId={companyId}
            isCompanyAdmin={isCompanyAdmin}
            onFaceRequirementChanged={(changedEmployeeId, required) => {
              if (changedEmployeeId === employeeId) setFaceVerificationRequired(required)
            }}
          />
        )}

        {canManageAttendance && companyId && <SupervisorKiosk companyId={companyId} />}

        {(error || locationError || qrScannerError || selfieCameraError || syncMessage) && (
          <CenteredMessageDialog
            message={error || locationError || qrScannerError || selfieCameraError || syncMessage}
            title={error || locationError || qrScannerError || selfieCameraError
              ? 'Attendance message'
              : 'Attendance update'}
            variant={error || locationError || qrScannerError || selfieCameraError ? 'error' : 'success'}
            onClose={() => {
              if (error) setError('')
              else if (locationError) setLocationError('')
              else if (qrScannerError) setQrScannerError('')
              else if (selfieCameraError) setSelfieCameraError('')
              else setSyncMessage('')
            }}
          />
        )}

        {isCompanyAdmin && companyId && (
          <section className="mt-6 rounded-xl border border-slate-800 bg-slate-900 p-5">
            <div className="flex flex-wrap items-end justify-between gap-3">
              <div>
                <h2 className="text-xl font-semibold">Company attendance QR</h2>
                <p className="mt-1 text-sm text-slate-400">Create, download, print, revoke and regenerate authorized attendance QR codes.</p>
              </div>
              {!isSuperAdmin && memberships.filter((membership) => membership.role === 'COMPANY_ADMIN').length > 1 && (
                <label className="text-sm">Company
                  <select
                    value={companyId}
                    onChange={(event) => selectCompany(event.target.value)}
                    className="mt-1 block min-w-48 rounded-lg border border-slate-700 bg-slate-950 px-3 py-2.5"
                  >
                    {memberships.filter((membership) => membership.role === 'COMPANY_ADMIN').map((membership) => (
                      <option key={membership.company_id} value={membership.company_id}>
                        {membership.companies?.name || membership.company_id}
                      </option>
                    ))}
                  </select>
                </label>
              )}
            </div>

            <div className="mt-5 grid gap-4 sm:grid-cols-2 lg:grid-cols-3">
              <label className="text-sm">QR name
                <input value={qrName} onChange={(event) => setQrName(event.target.value)} className="mt-1 w-full rounded-lg border border-slate-700 bg-slate-950 px-3 py-2.5" />
              </label>
              <label className="text-sm">QR scope
                <select
                  value={qrScope}
                  onChange={(event) => {
                    setQrScope(event.target.value)
                    if (event.target.value === 'COMPANY') setSelectedQrBranch('')
                  }}
                  className="mt-1 w-full rounded-lg border border-slate-700 bg-slate-950 px-3 py-2.5"
                >
                  <option value="COMPANY">Company QR — all authorized sites</option>
                  <option value="SITE">Site QR — one assigned branch</option>
                </select>
              </label>
              {qrScope === 'SITE' && (
                <label className="text-sm">Assigned site
                  <select required value={selectedQrBranch} onChange={(event) => setSelectedQrBranch(event.target.value)} className="mt-1 w-full rounded-lg border border-slate-700 bg-slate-950 px-3 py-2.5">
                    <option value="">Select a site</option>
                    {qrBranches.map((branch) => <option key={branch.id} value={branch.id}>{branch.name}</option>)}
                  </select>
                </label>
              )}
              <label className="text-sm">Attendance location
                <input value={qrLocationName} onChange={(event) => setQrLocationName(event.target.value)} placeholder="Office / gate / site" className="mt-1 w-full rounded-lg border border-slate-700 bg-slate-950 px-3 py-2.5" />
              </label>
              <label className="text-sm">Latitude
                <input type="number" step="any" value={qrLocationLat} onChange={(event) => setQrLocationLat(event.target.value)} className="mt-1 w-full rounded-lg border border-slate-700 bg-slate-950 px-3 py-2.5" />
              </label>
              <label className="text-sm">Longitude
                <input type="number" step="any" value={qrLocationLng} onChange={(event) => setQrLocationLng(event.target.value)} className="mt-1 w-full rounded-lg border border-slate-700 bg-slate-950 px-3 py-2.5" />
              </label>
              <div className="flex items-end">
                <button type="button" onClick={captureQrLocation} className="w-full rounded-lg border border-slate-700 px-3 py-2.5 text-sm">
                  Use current latitude and longitude
                </button>
              </div>
              <label className="text-sm">Valid from
                <input type="datetime-local" value={qrValidFrom} onChange={(event) => {
                  qrValidFromTouched.current = true
                  setQrValidFrom(event.target.value)
                }} className="mt-1 w-full rounded-lg border border-slate-700 bg-slate-950 px-3 py-2.5" />
                <span className="mt-1 block text-xs text-slate-500">Company timezone: {companyTimezone}</span>
              </label>
              <label className="text-sm">Validity period
                <select value={qrValidityPreset} onChange={(event) => setQrValidityPreset(event.target.value)} className="mt-1 w-full rounded-lg border border-slate-700 bg-slate-950 px-3 py-2.5">
                  <option value="1_DAY">1 day</option>
                  <option value="7_DAYS">7 days</option>
                  <option value="15_DAYS">15 days</option>
                  <option value="30_DAYS">30 days</option>
                  <option value="1_MONTH">1 month</option>
                  <option value="2_MONTHS">2 months</option>
                  <option value="3_MONTHS">3 months</option>
                  <option value="6_MONTHS">6 months</option>
                  <option value="9_MONTHS">9 months</option>
                  <option value="12_MONTHS">12 months</option>
                  <option value="2_YEARS">2 years</option>
                  <option value="CUSTOM">Custom</option>
                </select>
              </label>
              {qrValidityPreset === 'CUSTOM' && (
                <div className="grid grid-cols-3 gap-2">
                  <label className="text-sm">Days
                    <input type="number" min="0" value={customQrDays} onChange={(event) => setCustomQrDays(event.target.value)} className="mt-1 w-full rounded-lg border border-slate-700 bg-slate-950 px-2 py-2.5" />
                  </label>
                  <label className="text-sm">Months
                    <input type="number" min="0" value={customQrMonths} onChange={(event) => setCustomQrMonths(event.target.value)} className="mt-1 w-full rounded-lg border border-slate-700 bg-slate-950 px-2 py-2.5" />
                  </label>
                  <label className="text-sm">Years
                    <input type="number" min="0" value={customQrYears} onChange={(event) => setCustomQrYears(event.target.value)} className="mt-1 w-full rounded-lg border border-slate-700 bg-slate-950 px-2 py-2.5" />
                  </label>
                </div>
              )}
              <div>
                <label className="flex items-center gap-2 text-sm">
                  <input type="checkbox" checked={limitQrUses} onChange={(event) => setLimitQrUses(event.target.checked)} />
                  Set maximum scan/usage limit
                </label>
                {limitQrUses && (
                  <input type="number" min="1" max="1000000" value={qrMaxUses} onChange={(event) => setQrMaxUses(Number(event.target.value) || 1)} className="mt-2 w-full rounded-lg border border-slate-700 bg-slate-950 px-3 py-2.5" />
                )}
              </div>
              <label className="text-sm">Attendance mode
                <select value={qrAttendanceMode} onChange={(event) => setQrAttendanceMode(event.target.value)} className="mt-1 w-full rounded-lg border border-slate-700 bg-slate-950 px-3 py-2.5">
                  <option value="CHECK_IN">Check-in only</option>
                  <option value="CHECK_OUT">Check-out only</option>
                  <option value="BOTH">Check-in and check-out</option>
                </select>
              </label>
              <label className="flex items-center gap-2 self-end py-2 text-sm">
                <input type="checkbox" checked={preventDuplicateQr} onChange={(event) => setPreventDuplicateQr(event.target.checked)} />
                Prevent duplicate active QR for this site
              </label>
            </div>
            <div className="mt-3 rounded-lg border border-slate-800 bg-slate-950 p-3 text-sm">
              <span className="text-slate-400">Calculated expiry ({companyTimezone}): </span>
              {qrExpiryPreview
                ? new Intl.DateTimeFormat(undefined, { dateStyle: 'medium', timeStyle: 'short', timeZone: companyTimezone }).format(new Date(qrExpiryPreview))
                : qrExpiryPreviewError}
            </div>
            <button type="button" disabled={Boolean(busy)} onClick={createQrToken} className="mt-4 rounded-lg bg-cyan-500 px-4 py-2.5 text-sm font-semibold text-slate-950 disabled:opacity-50">
              {busy === 'CREATE_QR' ? 'Creating...' : 'Generate secure QR'}
            </button>

            {generatedQr && (
              <div className="mt-5 flex flex-wrap items-start gap-5">
                <div className="rounded-xl bg-white p-3">
                  <QRCodeCanvas ref={qrCanvasRef} value={`${window.location.origin}/q/${generatedQr.token}`} size={220} level="M" includeMargin />
                </div>
                <div className="max-w-md">
                  <p className="font-semibold">{generatedQr.name}</p>
                  <p className="mt-1 text-sm text-cyan-300">{generatedQr.scope === 'SITE' ? 'SITE QR' : 'COMPANY QR'} · {generatedQr.scope === 'SITE' ? qrBranches.find((branch) => branch.id === generatedQr.branchId)?.name : 'All authorized company sites'}</p>
                  <p className="mt-2 text-sm text-slate-400">Valid from: {new Intl.DateTimeFormat(undefined, { dateStyle: 'medium', timeStyle: 'short', timeZone: generatedQr.timezone }).format(new Date(generatedQr.validFrom))}</p>
                  <p className="mt-1 text-sm text-amber-300">Expires: {new Intl.DateTimeFormat(undefined, { dateStyle: 'medium', timeStyle: 'short', timeZone: generatedQr.timezone }).format(new Date(generatedQr.expiresAt))}</p>
                  <p className="mt-1 text-sm text-slate-400">Maximum uses: {generatedQr.maxUses ?? 'Unlimited'}</p>
                  <div className="mt-3 flex flex-wrap gap-2">
                    <button type="button" onClick={downloadGeneratedQr} className="rounded-lg border border-slate-700 px-3 py-2 text-sm">Download PNG</button>
                    <button type="button" onClick={printGeneratedQr} className="rounded-lg border border-slate-700 px-3 py-2 text-sm">Print</button>
                    {navigator.share && <button type="button" onClick={shareGeneratedQr} className="rounded-lg border border-slate-700 px-3 py-2 text-sm">Share</button>}
                  </div>
                  <a href={`${window.location.origin}/q/${generatedQr.token}`} className="mt-3 block break-all rounded bg-slate-950 p-2 text-xs text-cyan-300 underline">{`${window.location.origin}/q/${generatedQr.token}`}</a>
                </div>
              </div>
            )}

            <div className="mt-7 border-t border-slate-800 pt-5">
              <h3 className="text-lg font-semibold">QR management</h3>
              <div className="mt-3 grid gap-3 sm:grid-cols-2 lg:grid-cols-4">
                <input value={qrSearch} onChange={(event) => setQrSearch(event.target.value)} placeholder="Search QR name or location" className="rounded-lg border border-slate-700 bg-slate-950 px-3 py-2.5 text-sm" />
                <select value={qrScopeFilter} onChange={(event) => setQrScopeFilter(event.target.value)} className="rounded-lg border border-slate-700 bg-slate-950 px-3 py-2.5 text-sm">
                  <option value="ALL">All QR scopes</option>
                  <option value="COMPANY">Company QR</option>
                  <option value="SITE">Site QR</option>
                </select>
                <select value={qrSiteFilter} onChange={(event) => setQrSiteFilter(event.target.value)} className="rounded-lg border border-slate-700 bg-slate-950 px-3 py-2.5 text-sm">
                  <option value="ALL">All sites</option>
                  <option value="COMPANY">Company-wide</option>
                  {qrBranches.map((branch) => <option key={branch.id} value={branch.id}>{branch.name}</option>)}
                </select>
                <select value={qrStatusFilter} onChange={(event) => setQrStatusFilter(event.target.value)} className="rounded-lg border border-slate-700 bg-slate-950 px-3 py-2.5 text-sm">
                  <option value="ALL">All statuses</option>
                  <option value="ACTIVE">Active</option>
                  <option value="EXPIRED">Expired</option>
                  <option value="REVOKED">Revoked</option>
                </select>
                <select value={qrValidityFilter} onChange={(event) => setQrValidityFilter(event.target.value)} className="rounded-lg border border-slate-700 bg-slate-950 px-3 py-2.5 text-sm">
                  <option value="ALL">All validity periods</option>
                  <option value="DAYS">Day-based</option>
                  <option value="MONTHS">Calendar months</option>
                  <option value="YEARS">Calendar years</option>
                </select>
                <input type="month" value={qrMonthFilter} onChange={(event) => setQrMonthFilter(event.target.value)} className="rounded-lg border border-slate-700 bg-slate-950 px-3 py-2.5 text-sm" />
                <input type="number" value={qrYearFilter} onChange={(event) => setQrYearFilter(event.target.value)} placeholder="Year" className="rounded-lg border border-slate-700 bg-slate-950 px-3 py-2.5 text-sm" />
              </div>
              <div className="mt-4 space-y-3">
                {qrRecords
                  .filter((record) => {
                    const search = qrSearch.toLowerCase()
                    const matchesSearch = !search || `${record.name} ${record.location_name || ''}`.toLowerCase().includes(search)
                    const effectiveStatus = record.status === 'ACTIVE' && new Date(record.expires_at) <= new Date()
                      ? 'EXPIRED'
                      : record.status
                    const matchesStatus = qrStatusFilter === 'ALL' || effectiveStatus === qrStatusFilter
                    const matchesScope = qrScopeFilter === 'ALL' || (record.branch_id ? qrScopeFilter === 'SITE' : qrScopeFilter === 'COMPANY')
                    const matchesSite = qrSiteFilter === 'ALL' || (qrSiteFilter === 'COMPANY' ? !record.branch_id : record.branch_id === qrSiteFilter)
                    const matchesValidity = qrValidityFilter === 'ALL'
                      || (qrValidityFilter === 'DAYS' && record.validity_days > 0 && record.validity_months === 0 && record.validity_years === 0)
                      || (qrValidityFilter === 'MONTHS' && record.validity_months > 0 && record.validity_years === 0)
                      || (qrValidityFilter === 'YEARS' && record.validity_years > 0)
                    const created = record.created_at ? new Date(record.created_at) : null
                    const matchesMonth = !qrMonthFilter || (created && `${created.getFullYear()}-${String(created.getMonth() + 1).padStart(2, '0')}` === qrMonthFilter)
                    const matchesYear = !qrYearFilter || (created && created.getFullYear() === Number(qrYearFilter))
                    return matchesSearch && matchesStatus && matchesScope && matchesSite && matchesValidity && matchesMonth && matchesYear
                  })
                  .map((record) => {
                    const branch = qrBranches.find((item) => item.id === record.branch_id)
                    const status = record.status === 'ACTIVE' && new Date(record.expires_at) <= new Date() ? 'EXPIRED' : record.status
                    return (
                      <article key={record.id} className="grid gap-3 rounded-lg border border-slate-800 p-4 lg:grid-cols-[1fr_auto]">
                        <div>
                          <div className="flex flex-wrap items-center gap-2">
                            <p className="font-semibold">{record.name}</p>
                            <span className={`rounded-full px-2 py-1 text-xs ${status === 'ACTIVE' ? 'bg-emerald-950 text-emerald-300' : status === 'REVOKED' ? 'bg-red-950 text-red-300' : 'bg-slate-800 text-slate-300'}`}>{status}</span>
                          </div>
                          <p className="mt-1 text-xs text-cyan-300">{record.branch_id ? `SITE QR · ${branch?.name || 'Site'}` : 'COMPANY QR · All authorized sites'}</p>
                          <p className="mt-1 text-xs text-slate-400">Location: {record.location_name || 'No location name'} · {record.attendance_mode}</p>
                          <p className="mt-1 text-xs text-slate-400">Created by: {record.qr_metadata?.created_by || 'Unknown'}</p>
                          <p className="mt-1 text-xs text-slate-400">Created: {record.created_at ? new Date(record.created_at).toLocaleString() : '-'}</p>
                          <p className="mt-1 text-xs text-slate-400">Valid: {new Intl.DateTimeFormat(undefined, { dateStyle: 'medium', timeStyle: 'short', timeZone: record.qr_metadata?.timezone || companyTimezone }).format(new Date(record.valid_from))} → {new Intl.DateTimeFormat(undefined, { dateStyle: 'medium', timeStyle: 'short', timeZone: record.qr_metadata?.timezone || companyTimezone }).format(new Date(record.expires_at))}</p>
                          <p className="mt-1 text-xs text-slate-400">Duration: {record.validity_years ? `${record.validity_years} year(s) ` : ''}{record.validity_months ? `${record.validity_months} month(s) ` : ''}{record.validity_days ? `${record.validity_days} day(s)` : ''}</p>
                          <p className="mt-1 text-xs text-slate-400">Uses: {record.use_count}/{record.max_uses ?? 'Unlimited'} · Remaining: {record.max_uses === null ? 'Unlimited' : Math.max(0, record.max_uses - record.use_count)}</p>
                        </div>
                        <div className="flex flex-wrap items-start gap-2 lg:justify-end">
                          <button type="button" disabled={busy === `REGENERATE_${record.id}`} onClick={() => regenerateQr(record)} className="rounded-lg border border-slate-700 px-3 py-2 text-xs disabled:opacity-50">{busy === `REGENERATE_${record.id}` ? 'Replacing...' : 'Regenerate'}</button>
                          <button type="button" disabled={busy === `HISTORY_${record.id}`} onClick={() => viewQrHistory(record)} className="rounded-lg border border-slate-700 px-3 py-2 text-xs">Scan history</button>
                          {status === 'ACTIVE' && (
                            <button type="button" disabled={busy === `REVOKE_${record.id}`} onClick={() => revokeQr(record.id)} className="rounded-lg border border-red-800 px-3 py-2 text-xs text-red-300 disabled:opacity-50">
                              {busy === `REVOKE_${record.id}` ? 'Revoking...' : 'Revoke'}
                            </button>
                          )}
                        </div>
                        {qrHistory?.qrId === record.id && (
                          <div className="lg:col-span-2 rounded-lg border border-slate-800 bg-slate-950 p-3">
                            <div className="flex items-center justify-between">
                              <h4 className="font-semibold">Recent QR attendance history</h4>
                              <button type="button" onClick={() => setQrHistory(null)} className="text-xs text-slate-400">Close</button>
                            </div>
                            {qrHistory.loading ? <p className="mt-3 text-sm text-slate-400">Loading history...</p> : qrHistory.events.length === 0 ? (
                              <p className="mt-3 text-sm text-slate-400">No attendance events were recorded with this QR.</p>
                            ) : (
                              <ul className="mt-3 divide-y divide-slate-800">
                                {qrHistory.events.map((event) => {
                                  const employee = qrHistory.employees.find((item) => item.id === event.employee_id)
                                  return (
                                    <li key={event.id} className="flex flex-wrap justify-between gap-2 py-2 text-sm">
                                      <span>{employee?.full_name || 'Employee'} ({employee?.employee_code || event.employee_id}) · {event.event_type}</span>
                                      <span className="text-slate-400">{new Date(event.occurred_at).toLocaleString()} · {event.sync_status}</span>
                                    </li>
                                  )
                                })}
                              </ul>
                            )}
                          </div>
                        )}
                      </article>
                    )
                  })}
                {qrRecords.length === 0 && <p className="text-sm text-slate-400">No attendance QR codes created yet.</p>}
              </div>
            </div>
          </section>
        )}

        {attendanceLoading ? (
          <section className="mt-6 rounded-xl border border-slate-800 bg-slate-900 p-5">
            <p className="text-sm text-slate-300">Loading your attendance profile...</p>
          </section>
        ) : employeeId ? (
          <>
            <EmployeeAttendanceSlip companyId={companyId} employeeId={employeeId} timeZone={companyTimezone} />
            <section className="mt-6 grid gap-4 md:grid-cols-2">
          <article className="rounded-xl border border-slate-800 bg-slate-900 p-5">
            <p className="text-sm text-slate-400">Check-in</p>
            <p className="mt-2 text-xl font-semibold">{todayRecord?.check_in_at ? new Date(todayRecord.check_in_at).toLocaleTimeString() : 'Not recorded'}</p>
          </article>
          <article className="rounded-xl border border-slate-800 bg-slate-900 p-5">
            <p className="text-sm text-slate-400">Check-out</p>
            <p className="mt-2 text-xl font-semibold">{todayRecord?.check_out_at ? new Date(todayRecord.check_out_at).toLocaleTimeString() : 'Not recorded'}</p>
          </article>
            </section>

        <section className="mt-6 rounded-xl border border-slate-800 bg-slate-900 p-5">
          <h2 className="text-xl font-semibold">Record attendance</h2>
          <div className="mt-4 flex flex-wrap gap-3">
            <button type="button" onClick={() => captureLocation(fieldMode)} className="min-h-11 rounded-lg border border-slate-700 px-4 py-2.5 text-sm">{fieldMode ? 'Capture fresh GPS' : 'Capture GPS'}</button>
            {location && <span className="self-center text-sm text-emerald-300">GPS captured</span>}
          </div>
          <label className="mt-4 flex items-start gap-3 rounded-lg border border-slate-700 p-3 text-sm">
            <input
              type="checkbox"
              checked={fieldMode}
              disabled={Boolean(currentPendingAttendanceAttempt) || attendanceMode !== 'SELFIE_GPS' || !faceVerificationRequired}
              onChange={(event) => {
                setFieldMode(event.target.checked)
                if (event.target.checked) setQrToken('')
              }}
              className="mt-1"
            />
            <span>
              <span className="font-semibold">Field / On-Duty mode</span>
              <span className="mt-1 block text-xs text-slate-400">
                Outside geofence punch ke liye current GPS + fresh verified selfie mandatory hai; QR aur face-exempt profiles supported nahi. Submission par admin/supervisor approval pending rahegi.
              </span>
            </span>
          </label>
          {fieldMode && (
            <label className="mt-3 block text-sm">
              Visit purpose / client / site note (required)
              <textarea
                value={fieldVisitNote}
                minLength={5}
                maxLength={500}
                required
                onChange={(event) => setFieldVisitNote(event.target.value)}
                className="mt-1 w-full rounded-lg border border-slate-700 bg-slate-950 px-3 py-2.5"
                placeholder="Client visit, site inspection, delivery, or on-duty reason"
              />
            </label>
          )}
          <div className="mt-4">
            <label htmlFor="qrToken" className="mb-2 block text-sm">QR token (optional)</label>
            <input id="qrToken" value={qrToken} disabled={!companyFeatures.qr_attendance_enabled || fieldMode} onChange={(event) => setQrToken(event.target.value)} className="w-full rounded-lg border border-slate-700 bg-slate-950 px-3 py-2.5 disabled:opacity-50" placeholder={fieldMode ? 'QR is disabled in Field / On-Duty mode' : companyFeatures.qr_attendance_enabled ? 'Scan or enter the company token' : 'QR attendance is disabled'} />
            <div className="mt-3 flex flex-wrap gap-3">
              <button type="button" disabled={!companyFeatures.qr_attendance_enabled || fieldMode || qrImageBusy} onClick={() => {
                setQrScannerError('')
                setQrScannerOpen((open) => !open)
              }} className="rounded-lg border border-slate-700 px-4 py-2.5 text-sm disabled:opacity-50">
                {qrScannerOpen ? 'Close scanner' : 'Scan QR with camera'}
              </button>
              <label className={`cursor-pointer rounded-lg border border-slate-700 px-4 py-2.5 text-sm ${!companyFeatures.qr_attendance_enabled || qrImageBusy ? 'opacity-50' : ''}`}>
                {qrImageBusy ? 'Reading image...' : 'Choose QR image'}
                <input
                  type="file"
                  accept="image/*"
                  disabled={!companyFeatures.qr_attendance_enabled || fieldMode || qrImageBusy}
                  onChange={scanQrImage}
                  className="sr-only"
                />
              </label>
              {qrToken && <button type="button" onClick={() => setQrToken('')} className="rounded-lg border border-slate-700 px-4 py-2.5 text-sm">Clear token</button>}
            </div>
            {qrScannerOpen && (
              <video ref={qrVideoRef} autoPlay muted playsInline className="mt-3 max-h-80 w-full rounded-lg bg-black object-contain" />
            )}
            <p className="mt-2 text-xs text-slate-500">Scan with the camera or choose a saved QR image. Image decoding runs on this device and works offline; validating attendance and recording check-in/out still requires internet, GPS, and your signed-in employee account.</p>
          </div>
          <p className="mt-3 text-xs text-slate-400">
            Attendance mode: {attendanceMode === 'GPS_ONLY' ? 'GPS Only' : attendanceMode === 'QR_GPS' ? 'QR + GPS' : 'Selfie + GPS'} · GPS {companyFeatures.gps_attendance_enabled ? (gpsAttendanceRequired ? 'required' : 'optional by employee policy') : 'disabled'} · Geofence {companyFeatures.geofencing_enabled ? (geofenceRequired ? 'required' : 'optional') : 'disabled'}
            {assignedGeofenceId ? ' · Assigned geofence required' : ''}
          </p>
          <div className="mt-5 grid grid-cols-2 gap-3 sm:grid-cols-4">
            {[
              ['CHECK_IN', 'Check in'],
              ['CHECK_OUT', 'Check out'],
              ['BREAK_START', 'Break start'],
              ['BREAK_END', 'Break end'],
            ].map(([eventType, label]) => (
              <button key={eventType} type="button" disabled={Boolean(busy) || Boolean(currentPendingAttendanceAttempt)} onClick={() => submitEvent(eventType)} className="rounded-lg bg-cyan-500 px-3 py-2.5 text-sm font-semibold text-slate-950 disabled:opacity-50">
                {busy === eventType ? 'Starting...' : label}
              </button>
            ))}
          </div>
          <p className="mt-4 text-xs text-slate-500">
            Attendance verification status: {todayRecord?.verification_status ?? 'UNAVAILABLE'}.
          </p>
          {currentPendingAttendanceAttempt && (
            <p role="status" className="mt-3 rounded-lg border border-amber-800 bg-amber-950/30 p-3 text-sm text-amber-200">
              {currentPendingAttendanceAttempt.onDuty ? 'Field / On-Duty · ' : ''}{currentPendingAttendanceAttempt.eventType.replace('_', ' ')} {faceVerificationRequired
                ? `is awaiting face verification (${currentPendingAttendanceAttempt.state || 'STARTED'}). No attendance has been recorded.`
                : attendanceMode === 'GPS_ONLY'
                  ? 'is ready for GPS-only finalization. No attendance has been recorded yet.'
                  : attendanceMode === 'QR_GPS'
                    ? 'is ready for QR + GPS finalization. No attendance has been recorded yet.'
                  : 'is ready for admin-exempt finalization. No attendance has been recorded yet.'}
            </p>
          )}
            </section>

        <section className="mt-6 rounded-xl border border-slate-800 bg-slate-900 p-5">
          <h2 className="text-xl font-semibold">Face enrollment and attendance verification</h2>
          <p className="mt-2 text-sm text-slate-400">
            {attendanceMode === 'GPS_ONLY'
              ? 'GPS-only attendance requires a current GPS location and follows your assigned company geofence or QR policy. Face verification is not required.'
              : attendanceMode === 'QR_GPS'
                ? 'QR + GPS attendance requires a valid QR token and current GPS location inside the applicable QR/site policy and geofence. Face verification is not required.'
              : 'Selfie + GPS attendance requires active enrollment, explicit selfie consent, and a fresh provider-verified identity and liveness result unless a company admin has applied an employee exemption.'}
          </p>
          <p className="mt-3 text-sm text-slate-300">
            Face enrollment status: {biometricDeletionPending ? 'Provider deletion pending' : faceEnrolled ? 'Enrolled' : 'Not enrolled'} · {faceEnrollmentAllowed ? 'Enrollment allowed' : 'Enrollment disabled by admin'}.
          </p>
          <p className="mt-1 text-sm text-slate-300">
            Face-provider configuration: {selfieProviderConfigured === null ? 'Checking' : selfieProviderConfigured ? 'Configured' : 'Unavailable or not configured'}.
          </p>
          <p className="mt-1 text-sm text-slate-300">
            Attendance face verification: {attendanceMode === 'GPS_ONLY'
              ? 'Not required for GPS Only mode'
              : attendanceMode === 'QR_GPS'
                ? 'Not required for QR + GPS mode'
              : faceVerificationRequired
                ? 'Required by company policy'
                : companyFeatures.face_verification_enabled
                  ? 'Exempted by a company admin'
                  : 'Disabled by company policy'}.
          </p>
          {!companyFeatures.face_enrollment_enabled && <p className="mt-2 text-sm text-amber-300">Face enrollment is disabled by your company admin.</p>}
          <label className="mt-4 flex items-start gap-3 text-sm text-slate-300">
            <input type="checkbox" checked={enrollmentConsent} disabled={!faceEnrollmentAllowed || !companyFeatures.face_enrollment_enabled} onChange={(event) => setEnrollmentConsent(event.target.checked)} className="mt-1" />
            <span>I explicitly consent to secure face enrollment for identity verification. I can withdraw this consent and request template deletion.</span>
          </label>
          {biometricDeletionPending && <p role="status" className="mt-3 text-sm text-amber-300">The provider has not yet confirmed template deletion. Use the retry action below when the provider is available.</p>}
          <label className="mt-4 flex items-start gap-3 text-sm text-slate-300">
            <input type="checkbox" checked={consent} onChange={(event) => setConsent(event.target.checked)} className="mt-1" />
            <span>I explicitly consent to processing this selfie for attendance verification. It may be deleted according to the company retention policy.</span>
          </label>
          {selfieProviderConfigured === false && (
            <p role="status" className="mt-3 rounded-lg border border-amber-800 bg-amber-950/30 p-3 text-sm text-amber-200">
              Face verification is not configured. Camera preview and local capture are available, but enrollment and verification uploads are disabled until a trusted provider is configured.
              {selfieProviderError && <span className="block mt-1 text-xs text-amber-300">{selfieProviderError}</span>}
            </p>
          )}
          {selfieProviderConfigured === null && <p className="mt-3 text-sm text-slate-400">Checking face verification availability...</p>}
          {selfieCameras.length > 1 && (
            <label className="mt-4 block text-sm text-slate-300">Camera
              <select
                value={selectedSelfieCameraId}
                disabled={selfieCameraOpen}
                onChange={(event) => setSelectedSelfieCameraId(event.target.value)}
                className="mt-1 block w-full rounded-lg border border-slate-700 bg-slate-950 px-3 py-2.5 disabled:opacity-50"
              >
                <option value="">Front camera (automatic)</option>
                {selfieCameras.map((camera, index) => (
                  <option key={camera.deviceId || index} value={camera.deviceId}>
                    {camera.label || `Camera ${index + 1}`}
                  </option>
                ))}
              </select>
            </label>
          )}
          {selfiePreview && <img src={selfiePreview} alt="Captured selfie preview" className="mt-4 h-48 w-full rounded-lg object-contain bg-slate-950" />}
          {selfieCameraOpen && (
            <video
              ref={selfieVideoRef}
              autoPlay
              muted
              playsInline
              onLoadedMetadata={() => setSelfieCameraReady(true)}
              className="mt-4 max-h-80 w-full rounded-lg bg-black object-contain"
            />
          )}
          <div className="mt-4 flex flex-wrap gap-3">
            {selfieCameraOpen ? (
              <>
                <button type="button" disabled={!selfieCameraReady || Boolean(busy)} onClick={takeSelfiePhoto} className="rounded-lg border border-slate-700 px-4 py-2.5 text-sm disabled:opacity-50">Take photo</button>
                <button type="button" disabled={Boolean(busy)} onClick={stopSelfieCamera} className="rounded-lg border border-slate-700 px-4 py-2.5 text-sm disabled:opacity-50">Cancel camera</button>
              </>
            ) : currentPendingAttendanceAttempt && !currentPendingAttendanceAttempt.verificationId && faceVerificationRequired ? (
              <button
                type="button"
                disabled={!faceEnrolled || !consent || Boolean(busy)}
                onClick={() => {
                  setSelfiePurpose('ATTENDANCE')
                  if (selfieBlob && selfiePurpose === 'ATTENDANCE') retakeSelfie('ATTENDANCE')
                  else captureSelfie('ATTENDANCE')
                }}
                className="rounded-lg border border-slate-700 px-4 py-2.5 text-sm disabled:opacity-50"
              >
                {selfieBlob && selfiePurpose === 'ATTENDANCE' ? 'Retake attempt selfie' : 'Capture attempt selfie'}
              </button>
            ) : currentPendingAttendanceAttempt && !faceVerificationRequired ? null : (
              <button
                type="button"
                disabled={Boolean(busy) || !enrollmentConsent || !companyFeatures.face_enrollment_enabled || !faceEnrollmentAllowed}
                onClick={() => {
                  setSelfiePurpose('ENROLLMENT')
                  if (selfieBlob && selfiePurpose === 'ENROLLMENT') retakeSelfie('ENROLLMENT')
                  else captureSelfie('ENROLLMENT')
                }}
                className="rounded-lg border border-slate-700 px-4 py-2.5 text-sm disabled:opacity-50"
              >
                {selfieBlob && selfiePurpose === 'ENROLLMENT' ? 'Retake enrollment selfie' : 'Capture enrollment selfie'}
              </button>
            )}
            <button type="button" disabled={busy === 'ENROLL' || !selfieBlob || selfiePurpose !== 'ENROLLMENT' || !enrollmentConsent || !companyFeatures.face_enrollment_enabled || !faceEnrollmentAllowed || selfieProviderConfigured !== true} onClick={submitBiometricEnrollment} className="rounded-lg bg-cyan-500 px-4 py-2.5 text-sm font-semibold text-slate-950 disabled:opacity-50">
              {busy === 'ENROLL' ? 'Enrolling...' : faceEnrolled ? 'Re-enroll face' : 'Enroll face'}
            </button>
            {currentPendingAttendanceAttempt && !faceVerificationRequired && (
              <button
                type="button"
                disabled={Boolean(busy)}
                onClick={() => finalizeExemptAttendanceAttempt(currentPendingAttendanceAttempt)}
                className="rounded-lg bg-cyan-500 px-4 py-2.5 text-sm font-semibold text-slate-950 disabled:opacity-50"
              >
                {busy === 'FINALIZE' ? 'Recording attendance...' : 'Finalize exempt attendance'}
              </button>
            )}
            {currentPendingAttendanceAttempt && faceVerificationRequired && (
              <button
                type="button"
                disabled={Boolean(busy) || (!selfieBlob && !currentPendingAttendanceAttempt.verificationId)}
                onClick={submitSelfieVerification}
                className="rounded-lg bg-cyan-500 px-4 py-2.5 text-sm font-semibold text-slate-950 disabled:opacity-50"
              >
                {busy === 'SELFIE' ? 'Verifying and finalizing...' : 'Verify face & finalize attendance'}
              </button>
            )}
            <button
              type="button"
              disabled={!faceEnrolled && !biometricDeletionPending || Boolean(busy)}
              onClick={withdrawBiometricEnrollment}
              className="rounded-lg border border-red-800 px-4 py-2.5 text-sm text-red-300 disabled:opacity-50"
            >
              {busy === 'WITHDRAW_BIOMETRIC' ? 'Withdrawing...' : biometricDeletionPending ? 'Retry provider deletion' : 'Withdraw enrollment'}
            </button>
            {todayRecord && (
              <button type="button" disabled={Boolean(busy)} onClick={withdrawSelfieConsent} className="rounded-lg border border-red-800 px-4 py-2.5 text-sm text-red-300 disabled:opacity-50">
                Delete stored selfie data
              </button>
            )}
          </div>
          {selfieUploadStage && (
            <div className="mt-4" role="status" aria-live="polite">
              <p className="mb-2 text-sm text-slate-300">
                {selfieUploadStage}
                {selfieUploadStage === 'Uploading selfie...' && selfieUploadProgress !== null
                  ? ` ${selfieUploadProgress}%`
                  : ''}
              </p>
              {selfieUploadStage === 'Uploading selfie...' && (
                <div
                  className="h-2 overflow-hidden rounded-full bg-slate-800"
                  role="progressbar"
                  aria-label="Selfie upload progress"
                  aria-valuemin={0}
                  aria-valuemax={100}
                  aria-valuenow={selfieUploadProgress ?? 0}
                >
                  <div className="h-full bg-cyan-400 transition-[width]" style={{ width: `${selfieUploadProgress ?? 0}%` }} />
                </div>
              )}
            </div>
          )}
          <p className="mt-3 text-xs text-slate-500">A selfie is marked verified only when a configured provider returns both a match and liveness result.</p>
          <p className="mt-1 text-xs text-slate-500">Face verification requires an internet connection; it is not performed offline.</p>
            </section>

        <section className="mt-6 rounded-xl border border-slate-800 bg-slate-900 p-5">
          <h2 className="text-xl font-semibold">Recent events</h2>
          {events.length === 0 ? (
            <p className="mt-4 text-sm text-slate-400">No attendance events.</p>
          ) : (
            <div className="mt-4 space-y-2">
              {events.map((event) => (
                <article key={event.id} className="flex items-center justify-between rounded-lg border border-slate-800 p-3">
                  <div>
                    <p className="font-medium">{event.event_type.replace('_', ' ')}</p>
                    <p className="text-xs text-slate-400">{new Date(event.occurred_at).toLocaleString()}</p>
                  </div>
                  <span className="text-xs text-slate-400">{event.sync_status}</span>
                </article>
              ))}
            </div>
          )}
            </section>
          </>
        ) : isCompanyAdmin ? (
          <section className="mt-6 rounded-xl border border-amber-900 bg-amber-950/20 p-5">
            <h2 className="font-semibold">Your employee profile is not linked</h2>
            <p className="mt-2 text-sm text-slate-300">Team attendance is available above. To record your own attendance, ask an admin to add your verified sign-in email as an active employee.</p>
          </section>
        ) : (
          <section className="mt-6 rounded-xl border border-amber-900 bg-amber-950/20 p-5">
            <h2 className="font-semibold">{companyId ? 'Employee profile not linked' : 'Company membership required'}</h2>
            <p className="mt-2 text-sm text-slate-300">
              {employeeLinkStatus === 'EMAIL_NOT_VERIFIED'
                ? 'Verify this sign-in email first, then ask your company admin to add it as an active employee.'
                : companyId
                  ? 'Ask your company admin to add this exact verified sign-in email as an active employee, then sign in again.'
                  : 'This account has no company access yet. Ask the company admin to add your verified sign-in email as an active employee.'}
            </p>
          </section>
        )}
      </div>
    </main>
  )
}