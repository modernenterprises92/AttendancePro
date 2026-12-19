import { useCallback, useEffect, useLayoutEffect, useRef, useState } from 'react'
import { useLocation } from 'react-router-dom'
import { supabase } from '../../lib/supabase'
import { getSupabaseFunctionErrorDetails, getSupabaseFunctionErrorMessage } from '../../lib/functionError'
import { useAuth } from '../../context/useAuth'
import CenteredMessageDialog from '../../components/CenteredMessageDialog'
import TeamAttendanceManager from '../../components/attendance/TeamAttendanceManager'
import AttendanceDayTimeline from '../../components/attendance/AttendanceDayTimeline'
import SupervisorKiosk from '../../components/attendance/SupervisorKiosk'
import EmployeeAttendanceSlip from '../../components/attendance/EmployeeAttendanceSlip'
import CompanyAttendanceQrManager from '../../components/attendance/CompanyAttendanceQrManager'
import {
  getBlockedAttendanceEvents,
  getPendingAttendanceEvents,
  markAttendanceEventBlocked,
  markAttendanceEventSynced,
  markAttendanceEventSyncFailed,
  queueOfflineAttendance,
} from '../../lib/offlineAttendanceQueue'
import {
  formatAttendanceDuration,
  formatAttendanceTime,
  loadAttendanceTimeline,
} from '../../lib/attendanceTimeline'

function getAttendanceQrToken(value) {
  const text = value.trim()
  if (/^[a-f0-9]{64}$/i.test(text)) return text
  try {
    const url = new URL(text)
    const match = url.pathname.match(/^\/q\/([a-f0-9]{64})\/?$/i)
    const queryToken = url.searchParams.get('qr')
    return match?.[1]
      ?? (queryToken && /^[a-f0-9]{64}$/i.test(queryToken) ? queryToken : null)
  } catch {
    return null
  }
}

function formatQrCoordinates(info) {
  return Number.isFinite(info?.site_gps_lat) && Number.isFinite(info?.site_gps_lng)
    ? `${info.site_gps_lat.toFixed(6)}, ${info.site_gps_lng.toFixed(6)}`
    : 'Coordinates unavailable'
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

function createIdempotencyKey() {
  return typeof crypto.randomUUID === 'function'
    ? crypto.randomUUID()
    : `${Date.now()}-${Math.random().toString(36).slice(2)}`
}

function hasFreshGpsCapture(location) {
  const age = Date.now() - location?.capturedAt
  return Number.isFinite(age)
    && age >= 0
    && age <= 60_000
    && Number.isFinite(location?.accuracy)
    && location.accuracy > 0
    && location.accuracy <= 100
}

export default function AttendancePage() {
  const routeLocation = useLocation()
  const { activeMembership, activeCompany, activeCompanyId, isSuperAdmin, employeeLinkStatus, user } = useAuth()
  const companyId = activeCompanyId
  const userId = user?.id
  const role = activeMembership?.role
  const isCompanyAdmin = isSuperAdmin || ['COMPANY_ADMIN', 'OWNER', 'ADMIN'].includes(role)
  const canManageAttendance = isSuperAdmin || ['COMPANY_ADMIN', 'MANAGER', 'OWNER', 'ADMIN'].includes(role)
  useEffect(() => {
    const targetId = routeLocation.hash.slice(1)
    if (!targetId) return undefined
    const frame = window.requestAnimationFrame(() => {
      const target = document.getElementById(targetId)
      if (target instanceof HTMLDetailsElement) target.open = true
      target?.scrollIntoView({ behavior: 'smooth', block: 'start' })
    })
    return () => window.cancelAnimationFrame(frame)
  }, [routeLocation.hash])

  const [attendanceLoading, setAttendanceLoading] = useState(true)
  const [employeeId, setEmployeeId] = useState(null)
  const [todayRecord, setTodayRecord] = useState(null)
  const [todayBreaks, setTodayBreaks] = useState([])
  const [todaySiteVisits, setTodaySiteVisits] = useState([])
  const [events, setEvents] = useState([])
  const [authorizedSites, setAuthorizedSites] = useState([])
  const [location, setLocation] = useState(null)
  const [locationError, setLocationError] = useState('')
  const [qrToken, setQrToken] = useState('')
  const [qrSiteInfoResult, setQrSiteInfoResult] = useState({
    token: '',
    info: null,
    error: '',
    unavailable: false,
    loading: false,
  })
  const [qrSiteInfoRetry, setQrSiteInfoRetry] = useState(0)
  const [qrScannerOpen, setQrScannerOpen] = useState(false)
  const [qrScannerError, setQrScannerError] = useState('')
  const [qrImageBusy, setQrImageBusy] = useState(false)
  const [companyTimezone, setCompanyTimezone] = useState('Asia/Kolkata')
  const [attendanceMode, setAttendanceMode] = useState('SELFIE_GPS')
  const [geofenceRequired, setGeofenceRequired] = useState(true)
  const [assignedGeofenceId, setAssignedGeofenceId] = useState(null)
  const [assignedGeofenceIds, setAssignedGeofenceIds] = useState([])
  const [companyFeatures, setCompanyFeatures] = useState({
    face_verification_enabled: true,
    face_enrollment_enabled: true,
    gps_attendance_enabled: true,
    geofencing_enabled: true,
    qr_attendance_enabled: true,
    remote_attendance_enabled: false,
  })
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
  const [remoteMode, setRemoteMode] = useState(false)
  const [remoteNote, setRemoteNote] = useState('')
  const [siteVisitNote, setSiteVisitNote] = useState('')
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
  const todayActiveBreak = todayBreaks.find((attendanceBreak) => !attendanceBreak.ended_at)
  const qrSiteInfoToken = getAttendanceQrToken(qrToken)?.toLowerCase() ?? null
  const currentQrSiteInfoResult = qrSiteInfoResult.token === qrSiteInfoToken
    ? qrSiteInfoResult
    : null
  const qrSiteInfoLoading = Boolean(
    qrSiteInfoToken && supabase && (!currentQrSiteInfoResult || currentQrSiteInfoResult.loading),
  )
  const attendanceErrorMessages = [...new Set([
    error,
    locationError,
    qrScannerError,
    selfieCameraError,
    currentQrSiteInfoResult?.error,
  ].filter(Boolean))]
  const attendanceErrorText = attendanceErrorMessages.join(' ')
  const hasGeofenceError = /geofence|outside.*(site|area|fence)/i.test(attendanceErrorText)
  const hasGpsError = Boolean(locationError) || /\bGPS\b|location|geofence|outside/i.test(attendanceErrorText)
  const hasCameraError = Boolean(qrScannerError || selfieCameraError)
  const retryAttendanceIssueLabel = qrScannerError
    ? 'Retry QR scanner'
    : selfieCameraError
      ? 'Retry camera'
      : hasGpsError
        ? 'Capture fresh GPS'
        : currentQrSiteInfoResult?.error
          ? 'Retry site details'
          : ''
  const attendanceErrorGuidance = hasGeofenceError
    ? 'Stand inside an active site assigned to your employee profile, allow precise Location, then capture GPS again. A Company Admin should check the site assignment if this continues.'
    : hasGpsError
      ? 'Allow precise Location and device GPS, use the app over HTTPS, and capture a fresh fix. If opened inside WhatsApp or another app, open this page in Chrome or Safari.'
      : hasCameraError
        ? 'Allow Camera access, use HTTPS, and close other apps using the camera. If an in-app browser blocks access, open the page in Chrome or Safari.'
        : currentQrSiteInfoResult?.error
          ? 'Site details could not be loaded. Retry the lookup or scan the QR again; attendance is still validated by the server.'
          : 'Review the message and confirm Recent events before repeating a punch request.'
  const qrVideoRef = useRef(null)
  const selfieVideoRef = useRef(null)
  const selfieStreamRef = useRef(null)
  const attendanceAttemptSubmitLockRef = useRef(false)
  const faceVerificationSubmitLockRef = useRef(false)
  const faceEnrollmentSubmitLockRef = useRef(false)
  const siteVisitSubmitLockRef = useRef(false)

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
      setTodayBreaks([])
      setTodaySiteVisits([])
      setEvents([])
      setAuthorizedSites([])
      setPendingAttendanceAttempt(null)
      setAttendanceLoading(false)
      return
    }

    setAttendanceLoading(true)
    setError('')
    const employee = await supabase
      .from('employees')
      .select('id,attendance_mode,geofence_required,assigned_geofence_id,assigned_geofence_ids,attendance_face_verification_required,gps_attendance_required,face_enrollment_allowed')
      .eq('company_id', companyId)
      .eq('user_id', user.id)
      .maybeSingle()
    if (!isCurrentRequest()) return
    if (employee.error) {
      setError(employee.error.message)
      setEmployeeId(null)
      setTodayRecord(null)
      setEvents([])
      setAuthorizedSites([])
      setAttendanceLoading(false)
      return
    }
    if (!employee.data) {
      setEmployeeId(null)
      setTodayRecord(null)
      setEvents([])
      setAuthorizedSites([])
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
    const assignedGeofenceIds = Array.isArray(employee.data.assigned_geofence_ids)
      ? employee.data.assigned_geofence_ids
      : employee.data.assigned_geofence_id
        ? [employee.data.assigned_geofence_id]
        : []
    setAssignedGeofenceIds(assignedGeofenceIds)
    if (assignedGeofenceIds.length) {
      const geofenceResult = await supabase
        .from('geofences')
        .select('id,name')
        .eq('company_id', companyId)
        .eq('is_active', true)
        .in('id', assignedGeofenceIds)
        .order('name')
      if (!isCurrentRequest()) return
      if (geofenceResult.error) setError(geofenceResult.error.message)
      setAuthorizedSites(geofenceResult.data ?? [])
    } else {
      setAuthorizedSites([])
    }
    setGpsAttendanceRequired(employee.data.gps_attendance_required !== false)
    setFaceEnrollmentAllowed(employee.data.face_enrollment_allowed !== false)

    const activeAttemptResult = await supabase
      .from('attendance_attempts')
      .select('id,event_type,idempotency_key,state,expires_at,on_duty_note,remote_mode,remote_note')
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
        remote: activeAttemptResult.data.remote_mode === true,
        visitNote: activeAttemptResult.data.remote_note ?? activeAttemptResult.data.on_duty_note ?? null,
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
      supabase.from('attendance_records').select('*').eq('company_id', companyId).eq('employee_id', employee.data.id).eq('attendance_date', attendanceDate).maybeSingle(),
      supabase.from('attendance_events').select('id,event_type,occurred_at,sync_status,payload').eq('company_id', companyId).eq('employee_id', employee.data.id).order('occurred_at', { ascending: false }).limit(10),
    ])
    if (!isCurrentRequest()) return
    setTodayRecord(recordResult.data)
    setEvents(eventResult.data ?? [])
    let timeline = { breaks: [], siteVisits: [] }
    let timelineError = null
    try {
      timeline = await loadAttendanceTimeline(
        supabase,
        companyId,
        recordResult.data?.id ? [recordResult.data.id] : [],
        {
          employeeIds: [employee.data.id],
          startDate: attendanceDate,
          endDate: attendanceDate,
        },
      )
    } catch (loadError) {
      timelineError = loadError
    }
    if (!isCurrentRequest()) return
    setTodayBreaks(timeline.breaks)
    setTodaySiteVisits(timeline.siteVisits)
    const readErrors = [recordResult.error, eventResult.error, timelineError].filter(Boolean)
    if (readErrors.length) setError(readErrors.map((readError) => readError.message).join(' '))
    setAttendanceLoading(false)
  }, [companyId, user, userId])

  useEffect(() => {
    attendanceLoadSequenceRef.current += 1
    setEmployeeId(null)
    setTodayRecord(null)
    setTodayBreaks([])
    setTodaySiteVisits([])
    setEvents([])
    setPendingAttendanceAttempt(null)
    setLocation(null)
    setLocationError('')
    setQrToken('')
    setQrScannerOpen(false)
    setQrScannerError('')
    setQrImageBusy(false)
    setAttendanceMode('SELFIE_GPS')
    setGeofenceRequired(true)
    setAssignedGeofenceId(null)
    setAssignedGeofenceIds([])
    setFaceVerificationRequired(true)
    setFieldMode(false)
    setFieldVisitNote('')
    setRemoteMode(false)
    setRemoteNote('')
    setSiteVisitNote('')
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
    siteVisitSubmitLockRef.current = false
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
    if (!supabase || !qrSiteInfoToken) return undefined

    let active = true
    supabase.functions.invoke('web-qr-punch', {
      body: { action: 'info', qr_token: qrSiteInfoToken },
    }).then(({ data, error: infoError }) => {
      if (!active) return
      if (infoError) {
        setQrSiteInfoResult({
          token: qrSiteInfoToken,
          info: null,
          error: infoError.message || 'Unable to load site QR details.',
          unavailable: false,
          loading: false,
        })
      } else if (data?.available === true) {
        setQrSiteInfoResult({
          token: qrSiteInfoToken,
          info: data,
          error: '',
          unavailable: false,
          loading: false,
        })
      } else {
        setQrSiteInfoResult({
          token: qrSiteInfoToken,
          info: null,
          error: '',
          unavailable: true,
          loading: false,
        })
      }
    }).catch((infoError) => {
      if (!active) return
      setQrSiteInfoResult({
        token: qrSiteInfoToken,
        info: null,
        error: infoError.message || 'Unable to load site QR details.',
        unavailable: false,
        loading: false,
      })
    })

    return () => { active = false }
  }, [qrSiteInfoRetry, qrSiteInfoToken])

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

  function captureLocation() {
    setLocationError('')
    setLocation(null)
    if (!navigator.geolocation) {
      setLocationError('GPS location is not available in this browser.')
      return
    }

    navigator.geolocation.getCurrentPosition(
      (position) => {
        const { latitude, longitude, accuracy } = position.coords
        if (
          !Number.isFinite(latitude) || latitude < -90 || latitude > 90
          || !Number.isFinite(longitude) || longitude < -180 || longitude > 180
          || !Number.isFinite(accuracy) || accuracy <= 0
          || accuracy > 100
        ) {
          setLocationError('A reliable live GPS fix is required (accuracy 100 m or better). Capture it again outdoors.')
          return
        }
        setLocation({ latitude, longitude, accuracy, capturedAt: Date.now() })
      },
      () => setLocationError('Unable to access your current location.'),
      { enableHighAccuracy: true, timeout: 10000, maximumAge: 0 },
    )
  }

  function retryAttendanceIssue() {
    if (qrScannerError) {
      setQrScannerError('')
      setQrScannerOpen(true)
    } else if (selfieCameraError) {
      setSelfieCameraError('')
      setError('')
      void captureSelfie(selfiePurpose)
    } else if (hasGpsError) {
      setError('')
      setLocationError('')
      captureLocation()
    } else if (currentQrSiteInfoResult?.error) {
      setQrSiteInfoResult({
        token: qrSiteInfoToken,
        info: null,
        error: '',
        unavailable: false,
        loading: true,
      })
      setQrSiteInfoRetry((retryCount) => retryCount + 1)
    }
  }

  function dismissAttendanceErrors() {
    setError('')
    setLocationError('')
    setQrScannerError('')
    setSelfieCameraError('')
    if (qrSiteInfoToken && currentQrSiteInfoResult?.error) {
      setQrSiteInfoResult({
        token: qrSiteInfoToken,
        info: null,
        error: '',
        unavailable: true,
        loading: false,
      })
    }
  }

  async function finalizeExemptAttendanceAttempt(attempt) {
    setBusy('FINALIZE')
    setError('')
    const finalizeFunction = attempt.remote
      ? 'finalize_remote_attendance_attempt'
      : attempt.onDuty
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
    setSyncMessage(attempt.remote
      ? `${attempt.eventType.replace('_', ' ')} recorded as REMOTE with GPS${attempt.visitNote ? ' and a field note' : ''}.`
      : attendanceMode === 'GPS_ONLY'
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
      if (remoteMode && companyFeatures.remote_attendance_enabled !== true) {
        setError('Remote attendance is disabled by your company admin.')
        setBusy('')
        attendanceAttemptSubmitLockRef.current = false
        return
      }
      if (remoteMode && attendanceMode === 'QR_GPS') {
        setError('QR + GPS profiles must use their assigned QR attendance method; remote attendance cannot bypass it.')
        setBusy('')
        attendanceAttemptSubmitLockRef.current = false
        return
      }
      if (remoteMode && fieldMode) {
        setError('Choose either Remote / Field attendance or the separate On-Duty approval workflow.')
        setBusy('')
        attendanceAttemptSubmitLockRef.current = false
        return
      }
      if (remoteMode && !hasFreshGpsCapture(location)) {
        setError('Capture a fresh live GPS fix within one minute before using Remote / Field attendance.')
        setBusy('')
        attendanceAttemptSubmitLockRef.current = false
        return
      }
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
      if (fieldMode && !hasFreshGpsCapture(location)) {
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
        || assignedGeofenceIds.length > 0
        || fieldMode
        || remoteMode
        || attendanceMode === 'QR_GPS'
        || companyFeatures.geofencing_enabled === true
      if (locationRequired && (location?.latitude == null || location?.longitude == null)) {
        setError('Capture your GPS location before checking in or out.')
        setBusy('')
        attendanceAttemptSubmitLockRef.current = false
        return
      }
      if (locationRequired && !hasFreshGpsCapture(location)) {
        setError('Your GPS capture is older than one minute. Capture a fresh location before punching.')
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
        const result = await supabase.rpc(
          remoteMode
            ? 'begin_remote_attendance_attempt'
            : fieldMode
              ? 'begin_on_duty_attendance_attempt'
              : 'begin_attendance_attempt',
          {
            p_company_id: companyId,
            p_event_type: eventType,
            p_idempotency_key: idempotencyKey,
            p_latitude: locationRequired ? location?.latitude ?? null : null,
            p_longitude: locationRequired ? location?.longitude ?? null : null,
            ...(remoteMode
              ? { p_qr_token: null, p_remote_note: remoteNote.trim() || null }
              : fieldMode
                ? { p_visit_note: fieldVisitNote.trim() }
                : { p_qr_token: qrToken.trim() || null }),
          },
        )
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
        remote: remoteMode,
        visitNote: remoteMode ? remoteNote.trim() || null : fieldMode ? fieldVisitNote.trim() : null,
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

  async function submitSiteVisit(action) {
    if (siteVisitSubmitLockRef.current) return
    if (!companyId || !employeeId) {
      setError(!companyId
        ? 'No active company membership.'
        : 'Your account is not linked to an employee record.')
      return
    }
    if (!navigator.onLine) {
      setError('Site visit check-in/out requires an internet connection; nothing was saved.')
      return
    }
    if (!hasFreshGpsCapture(location)) {
      setError('Capture a fresh live GPS fix within one minute before recording a site visit.')
      return
    }

    siteVisitSubmitLockRef.current = true
    setBusy(action)
    setError('')
    try {
      const { data: visit, error: visitError } = await supabase.rpc('record_attendance_site_visit', {
        p_company_id: companyId,
        p_action: action,
        p_qr_token: qrToken.trim() || null,
        p_latitude: location.latitude,
        p_longitude: location.longitude,
        p_note: siteVisitNote.trim() || null,
      })
      if (visitError) throw visitError
      if (!visit?.id) throw new Error('The server did not confirm the site visit.')

      setSyncMessage(action === 'SITE_CHECK_IN'
        ? `Site visit started at ${visit.site_name || 'the verified site'}. Payroll attendance was not changed.`
        : `Site visit closed after ${formatAttendanceDuration(visit.duration_minutes)}. Payroll attendance was not changed.`)
      if (action === 'SITE_CHECK_IN') setQrToken('')
      setSiteVisitNote('')
      await loadAttendance()
    } catch (visitError) {
      setError(visitError.message || 'Unable to record the site visit.')
    } finally {
      siteVisitSubmitLockRef.current = false
      setBusy('')
    }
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
        pendingAttempt.remote
          ? 'finalize_remote_attendance_attempt'
          : pendingAttempt.onDuty
            ? 'finalize_on_duty_attendance_attempt'
            : 'finalize_attendance_attempt',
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
      setSyncMessage(pendingAttempt.remote
        ? `${pendingAttempt.eventType.replace('_', ' ')} recorded as REMOTE with GPS${pendingAttempt.visitNote ? ' and a field note' : ''}.`
        : pendingAttempt.onDuty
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
    <main className="min-h-[100dvh] min-w-0 overflow-x-clip bg-slate-950 px-4 pt-[max(2rem,env(safe-area-inset-top))] pb-[max(2rem,env(safe-area-inset-bottom))] text-slate-100 sm:px-6 lg:px-8">
      <div className="mx-auto min-w-0 max-w-6xl xl:max-w-7xl">
        <p className="text-sm font-semibold uppercase tracking-widest text-cyan-400">My attendance</p>
        <h1 className="mt-2 text-3xl font-bold">Attendance</h1>
        <p className="mt-2 text-sm text-slate-400">Record your workday, review attendance status, and manage approved attendance methods.</p>
        {isSuperAdmin && activeCompany && (
          <p className="mt-1 text-xs text-slate-500">Managing attendance for {activeCompany.name}.</p>
        )}
        <nav className="sticky top-[9rem] z-20 mt-5 flex gap-2 overflow-x-auto rounded-xl border border-slate-800 bg-slate-950/95 p-2 backdrop-blur md:static md:w-fit" aria-label="Attendance sections">
          <a href="#record-attendance" className="shrink-0 rounded-lg border border-slate-700 px-3 py-2 text-sm text-slate-300">Record attendance</a>
          {canManageAttendance && <a href="#team-attendance" className="shrink-0 rounded-lg border border-slate-700 px-3 py-2 text-sm text-slate-300">Team</a>}
          {canManageAttendance && companyId && <a href="#supervisor-kiosk" className="shrink-0 rounded-lg border border-slate-700 px-3 py-2 text-sm text-slate-300">Supervisor kiosk</a>}
          {employeeId && <a href="#attendance-history" className="shrink-0 rounded-lg border border-slate-700 px-3 py-2 text-sm text-slate-300">History</a>}
          {employeeId && <a href="#face-enrollment" className="shrink-0 rounded-lg border border-slate-700 px-3 py-2 text-sm text-slate-300">Face &amp; selfie</a>}
          {employeeId && <a href="#recent-events" className="shrink-0 rounded-lg border border-slate-700 px-3 py-2 text-sm text-slate-300">Recent</a>}
          {isCompanyAdmin && <a href="#company-attendance-qr" className="shrink-0 rounded-lg border border-slate-700 px-3 py-2 text-sm text-slate-300">Company QR</a>}
        </nav>

        {syncMessage && (
          <CenteredMessageDialog
            message={syncMessage}
            title="Attendance update"
            variant="success"
            onClose={() => setSyncMessage('')}
          />
        )}
        {attendanceErrorMessages.length > 0 && (
          <section aria-label="Attendance error and retry options" className="mt-4 min-w-0 rounded-xl border border-red-800 bg-red-950/40 p-4 text-sm text-red-200">
            <div className="flex min-w-0 flex-wrap items-start justify-between gap-3">
              <div className="min-w-0 flex-1">
                <h2 className="font-semibold text-red-300">Attendance needs attention</h2>
                <ul role="alert" aria-live="assertive" className="mt-2 space-y-1">
                  {attendanceErrorMessages.map((message) => <li key={message} className="break-words">{message}</li>)}
                </ul>
                <p className="mt-2 break-words text-xs text-red-100/80">{attendanceErrorGuidance}</p>
              </div>
              <div className="flex shrink-0 flex-wrap gap-2">
                {retryAttendanceIssueLabel && (
                  <button type="button" onClick={retryAttendanceIssue} className="min-h-10 rounded-lg border border-red-300/50 px-3 py-2 text-xs font-semibold text-red-100">
                    {retryAttendanceIssueLabel}
                  </button>
                )}
                <button type="button" onClick={dismissAttendanceErrors} className="min-h-10 rounded-lg border border-red-300/30 px-3 py-2 text-xs text-red-100">
                  Dismiss
                </button>
              </div>
            </div>
          </section>
        )}

        {canManageAttendance && (
          <details id="team-attendance" className="mt-4 min-w-0 scroll-mt-40">
            <summary className="cursor-pointer rounded-xl border border-slate-800 bg-slate-900 p-3 text-sm font-semibold">
              Team attendance and adjustments
              <span className="mt-1 block text-xs font-normal text-slate-400">Open team records, manual punches, and audit controls.</span>
            </summary>
            <TeamAttendanceManager
              companyId={companyId}
              isCompanyAdmin={isCompanyAdmin}
              timeZone={companyTimezone}
              onFaceRequirementChanged={(changedEmployeeId, required) => {
                if (changedEmployeeId === employeeId) setFaceVerificationRequired(required)
              }}
            />
          </details>
        )}

        {canManageAttendance && companyId && (
          <details id="supervisor-kiosk" className="mt-4 min-w-0 scroll-mt-40">
            <summary className="cursor-pointer rounded-xl border border-slate-800 bg-slate-900 p-3 text-sm font-semibold">
              Supervisor kiosk
              <span className="mt-1 block text-xs font-normal text-slate-400">Open the supervisor-assisted attendance tools.</span>
            </summary>
            <SupervisorKiosk companyId={companyId} />
          </details>
        )}

        {isCompanyAdmin && companyId && (
          <details id="company-attendance-qr" className="mt-4 min-w-0 scroll-mt-40">
            <summary className="cursor-pointer rounded-xl border border-slate-800 bg-slate-900 p-3 text-sm font-semibold">
              Company Site QR settings
              <span className="mt-1 block text-xs font-normal text-slate-400">Generate and manage branch QR codes.</span>
            </summary>
            <CompanyAttendanceQrManager />
          </details>
        )}

        {attendanceLoading ? (
          <section id="record-attendance" className="mt-6 scroll-mt-40 rounded-xl border border-slate-800 bg-slate-900 p-5 md:scroll-mt-6">
            <p className="text-sm text-slate-300">Loading your attendance profile...</p>
          </section>
        ) : employeeId ? (
          <>
            <details id="attendance-history" className="mt-4 min-w-0 scroll-mt-40">
              <summary className="cursor-pointer rounded-xl border border-slate-800 bg-slate-900 p-3 text-sm font-semibold">
                Monthly attendance statement and history
                <span className="mt-1 block text-xs font-normal text-slate-400">Open past attendance details or download a PDF.</span>
              </summary>
              <EmployeeAttendanceSlip companyId={companyId} employeeId={employeeId} timeZone={companyTimezone} />
            </details>
            <div id="today-attendance-summary" className="scroll-mt-40">
              <AttendanceDayTimeline
                record={todayRecord}
                breaks={todayBreaks}
                siteVisits={todaySiteVisits}
                timeZone={companyTimezone}
              />
            </div>

        <section id="record-attendance" className="mt-6 scroll-mt-40 rounded-xl border border-slate-800 bg-slate-900 p-5 md:scroll-mt-6">
          <h2 className="text-xl font-semibold">Record attendance</h2>
          <div className="mt-4 flex flex-wrap gap-3">
            <button type="button" onClick={captureLocation} className="min-h-11 rounded-lg border border-slate-700 px-4 py-2.5 text-sm">Capture fresh GPS</button>
            {location && <span className="self-center text-sm text-emerald-300">GPS captured · ±{Math.round(location.accuracy)} m</span>}
          </div>
          {companyFeatures.remote_attendance_enabled && (
            <>
              <label className="mt-4 flex items-start gap-3 rounded-lg border border-cyan-900 p-3 text-sm">
                <input
                  type="checkbox"
                  checked={remoteMode}
                  disabled={Boolean(currentPendingAttendanceAttempt) || attendanceMode === 'QR_GPS' || fieldMode || companyFeatures.gps_attendance_enabled !== true}
                  onChange={(event) => {
                    setRemoteMode(event.target.checked)
                    if (event.target.checked) {
                      setFieldMode(false)
                      setQrToken('')
                      setLocation(null)
                    }
                  }}
                  className="mt-1"
                />
                <span>
                  <span className="font-semibold">Remote / Field Check-In / Check-Out</span>
                  <span className="mt-1 block text-xs text-slate-400">
                    GPS capture aur optional note ke saath attendance REMOTE mark hogi. Aapki assigned/required geofence aur face-verification policy phir bhi lagu rahegi.
                    {attendanceMode === 'QR_GPS' ? ' QR + GPS profile ke liye yeh option available nahi hai.' : ''}
                    {companyFeatures.gps_attendance_enabled !== true ? ' Company mein GPS attendance enabled hona zaroori hai.' : ''}
                  </span>
                </span>
              </label>
              {remoteMode && (
                <label className="mt-3 block text-sm">
                  Field location / work reason (optional)
                  <textarea
                    value={remoteNote}
                    maxLength={500}
                    onChange={(event) => setRemoteNote(event.target.value)}
                    className="mt-1 w-full rounded-lg border border-slate-700 bg-slate-950 px-3 py-2.5"
                    placeholder="Client visit, work-from-home, site inspection, or reason"
                  />
                </label>
              )}
            </>
          )}
          <label className="mt-4 flex items-start gap-3 rounded-lg border border-slate-700 p-3 text-sm">
            <input
              type="checkbox"
              checked={fieldMode}
              disabled={Boolean(currentPendingAttendanceAttempt) || attendanceMode !== 'SELFIE_GPS' || !faceVerificationRequired || remoteMode}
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
            <input id="qrToken" value={qrToken} disabled={!companyFeatures.qr_attendance_enabled} onChange={(event) => setQrToken(getAttendanceQrToken(event.target.value) ?? event.target.value)} className="w-full rounded-lg border border-slate-700 bg-slate-950 px-3 py-2.5 disabled:opacity-50" placeholder={companyFeatures.qr_attendance_enabled ? 'Scan or enter an attendance / site QR token' : 'QR attendance is disabled'} />
            <div className="mt-3 flex flex-wrap gap-3">
              <button type="button" disabled={!companyFeatures.qr_attendance_enabled || qrImageBusy} onClick={() => {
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
                  disabled={!companyFeatures.qr_attendance_enabled || qrImageBusy}
                  onChange={scanQrImage}
                  className="sr-only"
                />
              </label>
              {qrToken && <button type="button" onClick={() => setQrToken('')} className="rounded-lg border border-slate-700 px-4 py-2.5 text-sm">Clear token</button>}
            </div>
            {qrScannerOpen && (
              <video ref={qrVideoRef} autoPlay muted playsInline className="mt-3 max-h-80 w-full rounded-lg bg-black object-contain" />
            )}
            {qrSiteInfoToken && (
              <div aria-live="polite" className="mt-3 flex min-w-0 flex-wrap items-center justify-between gap-2 rounded-lg border border-cyan-900/70 bg-cyan-950/20 px-3 py-2 text-xs">
                {qrSiteInfoLoading ? (
                  <p role="status" className="text-slate-300">Loading Site QR details...</p>
                ) : currentQrSiteInfoResult?.info ? (
                  <>
                    <div className="min-w-0">
                      <p className="font-semibold text-cyan-200">Site QR · {currentQrSiteInfoResult.info.site_name || 'Site'}</p>
                      <p className="mt-0.5 break-words text-slate-300">
                        Site GPS: {formatQrCoordinates(currentQrSiteInfoResult.info)}
                      </p>
                    </div>
                    <span className="shrink-0 rounded-full border border-cyan-800 px-2 py-1 text-slate-300">
                      {currentQrSiteInfoResult.info.attendance_mode || 'QR'}
                    </span>
                  </>
                ) : (
                  <p className="break-words text-slate-300">
                    {currentQrSiteInfoResult?.unavailable
                      ? 'Site QR details are unavailable for this token; the server will validate it when you punch.'
                      : currentQrSiteInfoResult?.error
                        ? 'Site QR details could not be loaded. Use the retry card above.'
                        : 'Site QR details are unavailable.'}
                  </p>
                )}
              </div>
            )}
            <p className="mt-2 text-xs text-slate-500">Scan with the camera or choose a saved QR image. Image decoding runs on this device and works offline; validating attendance and recording check-in/out still requires internet, GPS, and your signed-in employee account.</p>
          </div>
          <p className="mt-3 text-xs text-slate-400">
            Attendance mode: {attendanceMode === 'GPS_ONLY' ? 'GPS Only' : attendanceMode === 'QR_GPS' ? 'QR + GPS' : 'Selfie + GPS'} · GPS {companyFeatures.gps_attendance_enabled ? (gpsAttendanceRequired ? 'required' : 'optional by employee policy') : 'disabled'} · Geofence {companyFeatures.geofencing_enabled ? (geofenceRequired ? 'required' : 'optional') : 'disabled'}
            {assignedGeofenceId ? ' · Assigned geofence required' : ''}
          </p>
          {authorizedSites.length > 0 && (
            <p className="mt-2 text-xs text-slate-400">
              Authorized sites: {authorizedSites.map((site) => site.name).join(', ')}
            </p>
          )}
          <div className="mt-5 grid min-w-0 gap-3 md:grid-cols-2">
            <section className="min-w-0 rounded-lg border border-slate-800 bg-slate-950/60 p-3">
              <h3 className="text-sm font-semibold">Workday punches</h3>
              <div className="mt-2 grid grid-cols-2 gap-2">
                <div className="min-w-0 rounded-lg border border-slate-800 p-2">
                  <p className="text-xs text-slate-400">First Check-In</p>
                  <p className="mt-1 truncate text-sm font-medium">
                    {todayRecord?.check_in_at
                      ? formatAttendanceTime(todayRecord.check_in_at, companyTimezone)
                      : 'Not recorded'}
                  </p>
                  <button type="button" disabled={Boolean(busy) || Boolean(currentPendingAttendanceAttempt)} onClick={() => submitEvent('CHECK_IN')} className="mt-2 min-h-11 w-full rounded-lg bg-cyan-500 px-2 py-2 text-xs font-semibold text-slate-950 disabled:opacity-50">
                    {busy === 'CHECK_IN' ? 'Starting...' : remoteMode ? 'Remote In' : 'First Check-In'}
                  </button>
                </div>
                <div className="min-w-0 rounded-lg border border-slate-800 p-2">
                  <p className="text-xs text-slate-400">Last Check-Out</p>
                  <p className="mt-1 truncate text-sm font-medium">
                    {todayRecord?.check_out_at
                      ? formatAttendanceTime(todayRecord.check_out_at, companyTimezone)
                      : 'Not recorded'}
                  </p>
                  <button type="button" disabled={Boolean(busy) || Boolean(currentPendingAttendanceAttempt)} onClick={() => submitEvent('CHECK_OUT')} className="mt-2 min-h-11 w-full rounded-lg border border-amber-700 px-2 py-2 text-xs font-semibold text-amber-200 disabled:opacity-50">
                    {busy === 'CHECK_OUT' ? 'Starting...' : remoteMode ? 'Remote Out' : 'Last Check-Out'}
                  </button>
                </div>
              </div>
            </section>
            <section className="min-w-0 rounded-lg border border-slate-800 bg-slate-950/60 p-3">
              <h3 className="text-sm font-semibold">Break Start / End</h3>
              <p className="mt-2 text-xs text-slate-400">
                {todayActiveBreak
                  ? `Break in progress since ${formatAttendanceTime(todayActiveBreak.started_at, companyTimezone)}`
                  : todayBreaks.length
                    ? `${todayBreaks.length} break(s) recorded`
                    : 'No break recorded yet'}
              </p>
              <div className="mt-2 grid grid-cols-2 gap-2">
                <button type="button" disabled={Boolean(busy) || Boolean(currentPendingAttendanceAttempt)} onClick={() => submitEvent('BREAK_START')} className="min-h-11 rounded-lg border border-cyan-700 px-2 py-2 text-xs font-semibold text-cyan-200 disabled:opacity-50">
                  {busy === 'BREAK_START' ? 'Starting...' : 'Break Start'}
                </button>
                <button type="button" disabled={Boolean(busy) || Boolean(currentPendingAttendanceAttempt)} onClick={() => submitEvent('BREAK_END')} className="min-h-11 rounded-lg border border-amber-700 px-2 py-2 text-xs font-semibold text-amber-200 disabled:opacity-50">
                  {busy === 'BREAK_END' ? 'Ending...' : 'Break End'}
                </button>
              </div>
            </section>
          </div>
          <section className="mt-3 min-w-0 rounded-lg border border-slate-800 bg-slate-950/60 p-3">
            <h3 className="text-sm font-semibold">Branch visit check-in / check-out</h3>
            <p className="mt-1 text-xs text-slate-400">
              Site visits are recorded separately and do not create or change a payroll attendance day. Capture a fresh GPS fix; scan the destination site QR when required by company policy.
            </p>
            <label className="mt-3 block text-sm">
              Optional visit note
              <textarea
                value={siteVisitNote}
                maxLength={500}
                onChange={(event) => setSiteVisitNote(event.target.value)}
                className="mt-1 w-full rounded-lg border border-slate-700 bg-slate-950 px-3 py-2.5"
                placeholder="Branch visit, client meeting, or site inspection"
              />
            </label>
            <div className="mt-3 grid grid-cols-2 gap-3">
              <button
                type="button"
                disabled={Boolean(busy) || Boolean(currentPendingAttendanceAttempt) || !location || !hasFreshGpsCapture(location)}
                onClick={() => submitSiteVisit('SITE_CHECK_IN')}
                className="min-h-11 rounded-lg border border-cyan-700 px-2 py-2 text-xs font-semibold text-cyan-200 disabled:opacity-50 sm:px-3 sm:py-2.5 sm:text-sm"
              >
                {busy === 'SITE_CHECK_IN' ? 'Recording...' : 'Branch Visit In'}
              </button>
              <button
                type="button"
                disabled={Boolean(busy) || Boolean(currentPendingAttendanceAttempt) || !location || !hasFreshGpsCapture(location)}
                onClick={() => submitSiteVisit('SITE_CHECK_OUT')}
                className="min-h-11 rounded-lg border border-amber-700 px-2 py-2 text-xs font-semibold text-amber-200 disabled:opacity-50 sm:px-3 sm:py-2.5 sm:text-sm"
              >
                {busy === 'SITE_CHECK_OUT' ? 'Recording...' : 'Branch Visit Out'}
              </button>
            </div>
          </section>
          <p className="mt-4 text-xs text-slate-500">
            Attendance verification status: {todayRecord?.verification_status ?? 'UNAVAILABLE'}.
          </p>
          {currentPendingAttendanceAttempt && (
            <p role="status" className="mt-3 rounded-lg border border-amber-800 bg-amber-950/30 p-3 text-sm text-amber-200">
              {currentPendingAttendanceAttempt.remote ? 'Remote / Field · ' : currentPendingAttendanceAttempt.onDuty ? 'Field / On-Duty · ' : ''}{currentPendingAttendanceAttempt.eventType.replace('_', ' ')} {faceVerificationRequired
                ? `is awaiting face verification (${currentPendingAttendanceAttempt.state || 'STARTED'}). No attendance has been recorded.`
                : attendanceMode === 'GPS_ONLY'
                  ? 'is ready for GPS-only finalization. No attendance has been recorded yet.'
                  : attendanceMode === 'QR_GPS'
                    ? 'is ready for QR + GPS finalization. No attendance has been recorded yet.'
                  : 'is ready for admin-exempt finalization. No attendance has been recorded yet.'}
            </p>
          )}
            </section>

        <details
          id="face-enrollment"
          open={Boolean(currentPendingAttendanceAttempt || selfieCameraOpen || selfieUploadStage)}
          className="mt-4 min-w-0 scroll-mt-40"
        >
          <summary className="cursor-pointer rounded-xl border border-slate-800 bg-slate-900 p-3 text-sm font-semibold">
            Face enrollment and verification
            <span className="mt-1 block text-xs font-normal text-slate-400">
              {faceEnrolled ? 'Face enrolled' : 'Face not enrolled'}
              {' · '}
              {faceVerificationRequired ? 'Verification required' : 'Verification not required'}
            </span>
          </summary>
        <section className="mt-3 rounded-xl border border-slate-800 bg-slate-900 p-5">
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
        </details>

        <details id="recent-events" className="mt-4 min-w-0 scroll-mt-40">
          <summary className="cursor-pointer rounded-xl border border-slate-800 bg-slate-900 p-3 text-sm font-semibold">
            Recent events · {events.length}
            <span className="mt-1 block text-xs font-normal text-slate-400">View recent punch and sync activity.</span>
          </summary>
        <section className="mt-3 rounded-xl border border-slate-800 bg-slate-900 p-5">
          <h2 className="text-xl font-semibold">Recent events</h2>
          {events.length === 0 ? (
            <p className="mt-4 text-sm text-slate-400">No attendance events.</p>
          ) : (
            <div className="mt-4 space-y-2">
              {events.map((event) => (
                <article key={event.id} className="flex min-w-0 flex-wrap items-center justify-between gap-3 rounded-lg border border-slate-800 p-3">
                  <div className="min-w-0">
                    <p className="font-medium">{event.event_type.replace('_', ' ')}</p>
                    <p className="text-xs text-slate-400">{new Date(event.occurred_at).toLocaleString()}</p>
                    {event.payload?.site_name && <p className="mt-1 text-xs text-cyan-300">Matched site: {event.payload.site_name}</p>}
                  </div>
                  <span className="text-xs text-slate-400">{event.sync_status}</span>
                </article>
              ))}
            </div>
          )}
        </section>
        </details>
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