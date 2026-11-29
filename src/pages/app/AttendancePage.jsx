import { useCallback, useEffect, useRef, useState } from 'react'
import { BrowserQRCodeReader } from '@zxing/browser'
import { QRCodeCanvas } from 'qrcode.react'
import { supabase } from '../../lib/supabase'
import { useAuth } from '../../context/useAuth'
import OfflineStatus from '../../components/pwa/OfflineStatus'
import TeamAttendanceManager from '../../components/attendance/TeamAttendanceManager'
import {
  getPendingAttendanceEvents,
  markAttendanceEventSynced,
  markAttendanceEventSyncFailed,
  queueOfflineAttendance,
} from '../../lib/offlineAttendanceQueue'

function createIdempotencyKey() {
  return typeof crypto.randomUUID === 'function'
    ? crypto.randomUUID()
    : `${Date.now()}-${Math.random().toString(36).slice(2)}`
}

export default function AttendancePage() {
  const { activeMembership, employeeLinkStatus, user, memberships, selectCompany } = useAuth()
  const companyId = activeMembership?.company_id
  const isCompanyAdmin = activeMembership?.role === 'COMPANY_ADMIN'
  const [attendanceLoading, setAttendanceLoading] = useState(true)
  const [employeeId, setEmployeeId] = useState(null)
  const [todayRecord, setTodayRecord] = useState(null)
  const [events, setEvents] = useState([])
  const [location, setLocation] = useState(null)
  const [locationError, setLocationError] = useState('')
  const [qrToken, setQrToken] = useState('')
  const [qrScannerOpen, setQrScannerOpen] = useState(false)
  const [qrScannerError, setQrScannerError] = useState('')
  const [generatedQr, setGeneratedQr] = useState(null)
  const [qrRecords, setQrRecords] = useState([])
  const [qrBranches, setQrBranches] = useState([])
  const [qrName, setQrName] = useState('Company Attendance QR')
  const [selectedQrBranch, setSelectedQrBranch] = useState('')
  const [qrLocationName, setQrLocationName] = useState('')
  const [qrLocationLat, setQrLocationLat] = useState('')
  const [qrLocationLng, setQrLocationLng] = useState('')
  const [qrValidFrom, setQrValidFrom] = useState(() => {
    const now = new Date()
    now.setSeconds(0, 0)
    return new Date(now.getTime() - now.getTimezoneOffset() * 60000)
      .toISOString()
      .slice(0, 16)
  })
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
  const [qrMaxUses, setQrMaxUses] = useState(500)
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
  const [selfieUploadProgress, setSelfieUploadProgress] = useState(null)
  const [selfieUploadStage, setSelfieUploadStage] = useState('')
  const [selfieProviderConfigured, setSelfieProviderConfigured] = useState(null)
  const [selfieProviderError, setSelfieProviderError] = useState('')
  const [syncMessage, setSyncMessage] = useState('')
  const qrVideoRef = useRef(null)
  const qrCanvasRef = useRef(null)
  const selfieVideoRef = useRef(null)
  const selfieStreamRef = useRef(null)

  const loadAttendance = useCallback(async () => {
    if (!companyId || !supabase || !user) {
      setEmployeeId(null)
      setTodayRecord(null)
      setEvents([])
      setAttendanceLoading(false)
      return
    }

    setAttendanceLoading(true)
    setError('')
    const employee = await supabase
      .from('employees')
      .select('id')
      .eq('company_id', companyId)
      .eq('user_id', user.id)
      .maybeSingle()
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

    const today = new Date().toISOString().slice(0, 10)
    const [recordResult, eventResult] = await Promise.all([
      supabase.from('attendance_records').select('*').eq('employee_id', employee.data.id).eq('attendance_date', today).maybeSingle(),
      supabase.from('attendance_events').select('id,event_type,occurred_at,sync_status,payload').eq('employee_id', employee.data.id).order('occurred_at', { ascending: false }).limit(10),
    ])
    setTodayRecord(recordResult.data)
    setEvents(eventResult.data ?? [])
    const readErrors = [recordResult.error, eventResult.error].filter(Boolean)
    if (readErrors.length) setError(readErrors.map((readError) => readError.message).join(' '))
    setAttendanceLoading(false)
  }, [companyId, user])

  const loadQrManagement = useCallback(async () => {
    if (!isCompanyAdmin || !companyId || !supabase) return
    const [branchesResult, qrResult] = await Promise.all([
      supabase
        .from('company_branches')
        .select('id,name,code,is_active')
        .eq('company_id', companyId)
        .eq('is_active', true)
        .order('name'),
      supabase
        .from('qr_tokens')
        .select('id,name,branch_id,valid_from,expires_at,max_uses,use_count,status,attendance_mode,location_name,location_lat,location_lng,revoked_at,created_at,validity_days,validity_months,validity_years')
        .eq('company_id', companyId)
        .order('created_at', { ascending: false })
        .limit(200),
    ])
    if (branchesResult.error) setError(branchesResult.error.message)
    else setQrBranches(branchesResult.data ?? [])
    if (qrResult.error) setError(qrResult.error.message)
    else setQrRecords(qrResult.data ?? [])
  }, [companyId, isCompanyAdmin])

  useEffect(() => {
    // Load the employee profile and attendance records from Supabase.
    // oxlint-disable-next-line react/set-state-in-effect
    loadAttendance()
  }, [loadAttendance])

  useEffect(() => {
    loadQrManagement()
  }, [loadQrManagement])

  useEffect(() => {
    if (!qrScannerOpen || !qrVideoRef.current) return undefined

    let active = true
    let controls
    const reader = new BrowserQRCodeReader()
    reader.decodeFromConstraints({
      video: { facingMode: { ideal: 'environment' } },
      audio: false,
    }, qrVideoRef.current, (result) => {
      if (!active || !result) return
      const scannedToken = result.getText().trim()
      if (!/^[a-f0-9]{64}$/i.test(scannedToken)) {
        setQrScannerError('This QR code is not an Attendance Pro token.')
        return
      }
      setQrToken(scannedToken)
      setQrScannerError('')
      setQrScannerOpen(false)
    }).then((scannerControls) => {
      if (active) controls = scannerControls
      else scannerControls.stop()
    }).catch((scannerError) => {
      if (active) {
        setQrScannerError(scannerError.message || 'Unable to start the QR scanner. Check camera permission and HTTPS.')
        setQrScannerOpen(false)
      }
    })

    return () => {
      active = false
      controls?.stop()
    }
  }, [qrScannerOpen])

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
      .then(({ data, error: capabilityError }) => {
        if (!active) return
        if (capabilityError) {
          setSelfieProviderError(capabilityError.message)
          setSelfieProviderConfigured(false)
          return
        }
        setSelfieProviderError('')
        setSelfieProviderConfigured(data?.provider_configured === true)
        setFaceEnrolled(data?.employee_enrolled === true)
        setBiometricDeletionPending(data?.deletion_pending === true)
      })
    return () => {
      active = false
    }
  }, [companyId, user])

  useEffect(() => () => {
    if (selfiePreview) URL.revokeObjectURL(selfiePreview)
  }, [selfiePreview])

  useEffect(() => {
    if (!selfieCameraOpen || !selfieStreamRef.current || !selfieVideoRef.current) return undefined

    const video = selfieVideoRef.current
    video.srcObject = selfieStreamRef.current
    video.play().catch(() => {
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
    if (!navigator.onLine || !supabase || !user || !companyId) return undefined
    let active = true
    const replay = async () => {
      if (!active) return
      setSyncMessage('')
      try {
        const pending = await getPendingAttendanceEvents(user.id, companyId)
        let syncedCount = 0
        let failedCount = 0
        for (const event of pending) {
          if (event.userId !== user.id || event.companyId !== companyId) continue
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
            ).catch(() => {})
            failedCount += 1
          }
        }
        if (active && syncedCount) {
          setSyncMessage(
            failedCount
              ? `${syncedCount} synchronized; ${failedCount} remain pending.`
              : `${syncedCount} offline attendance event(s) synchronized.`,
          )
          await loadAttendance()
        } else if (active && failedCount) {
          setSyncMessage(`${failedCount} offline attendance event(s) remain pending.`)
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
    if (!navigator.geolocation) {
      setLocationError('GPS location is not available in this browser.')
      return
    }
    navigator.geolocation.getCurrentPosition(
      (position) => setLocation({
        latitude: position.coords.latitude,
        longitude: position.coords.longitude,
      }),
      () => setLocationError('Unable to access your current location.'),
      { enableHighAccuracy: true, timeout: 10000, maximumAge: 30000 },
    )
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
    setBusy(eventType)
    setError('')
    const idempotencyKey = createIdempotencyKey()
    const occurredAt = new Date().toISOString()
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
        setBusy('')
        return
      }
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
      setSyncMessage('Attendance saved offline as PENDING_SYNC.')
      setBusy('')
      return
    }
    const { error: rpcError } = await supabase.rpc('record_attendance_event', payload)
    if (rpcError) setError(rpcError.message)
    else {
      if (payload.p_qr_token) setQrToken('')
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
    const validFrom = new Date(qrValidFrom)
    if (Number.isNaN(validFrom.getTime())) {
      setError('Valid-from date and time are invalid.')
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
      p_branch_id: selectedQrBranch || null,
      p_location_name: qrLocationName.trim() || null,
      p_location_lat: lat,
      p_location_lng: lng,
      p_valid_from: validFrom.toISOString(),
      p_valid_days: validity.days,
      p_valid_months: validity.months,
      p_valid_years: validity.years,
      p_max_uses: qrMaxUses,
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
        maxUses: qrMaxUses,
        name: qrName.trim(),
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
    setQrName(record.name || 'Company Attendance QR')
    setSelectedQrBranch(record.branch_id || '')
    setQrLocationName(record.location_name || '')
    setQrLocationLat(record.location_lat?.toString() || '')
    setQrLocationLng(record.location_lng?.toString() || '')
    setQrValidFrom(new Date().toISOString().slice(0, 16))
    setQrValidityPreset(record.validity_years
      ? 'CUSTOM'
      : record.validity_months
        ? 'CUSTOM'
        : record.validity_days === 1
          ? '1_DAY'
          : record.validity_days === 7
            ? '7_DAYS'
            : record.validity_days === 15
              ? '15_DAYS'
              : record.validity_days === 30
                ? '30_DAYS'
                : 'CUSTOM')
    setCustomQrDays(record.validity_days?.toString() || '')
    setCustomQrMonths(record.validity_months?.toString() || '')
    setCustomQrYears(record.validity_years?.toString() || '')
    setQrMaxUses(record.max_uses || 500)
    setQrAttendanceMode(record.attendance_mode || 'BOTH')
    setError('')
    setSyncMessage('QR configuration loaded. Review the settings, then generate a replacement QR.')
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
    const popup = window.open('', '_blank', 'noopener,noreferrer')
    if (!popup) return
    popup.document.write(`
      <html><head><title>${generatedQr?.name || 'Attendance QR'}</title></head>
      <body style="font-family:Arial;text-align:center;padding:32px">
        <h1>${generatedQr?.name || 'Attendance QR'}</h1>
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

  async function captureSelfie(purpose = selfiePurpose) {
    setError('')
    setSelfieCameraError('')
    if (purpose === 'ATTENDANCE' && !todayRecord) {
      setError('Record attendance before capturing a selfie.')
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
    if (selfieProviderConfigured !== true) {
      setError('Face enrollment and verification are unavailable until a provider is configured.')
      return
    }
    if (!navigator.mediaDevices?.getUserMedia) {
      setSelfieCameraError('Camera capture is unavailable in this browser. Use a supported browser over HTTPS.')
      return
    }

    try {
      selfieStreamRef.current?.getTracks().forEach((track) => track.stop())
      selfieStreamRef.current = await navigator.mediaDevices.getUserMedia({
        video: {
          facingMode: { ideal: 'user' },
          width: { ideal: 1280 },
          height: { ideal: 960 },
        },
        audio: false,
      })
      setSelfieCameraOpen(true)
    } catch (captureError) {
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

    setSelfieBlob(blob)
    setSelfiePreview(URL.createObjectURL(blob))
    setSelfieCameraError('')
    stopSelfieCamera()
  }

  async function retakeSelfie() {
    if (selfiePreview) URL.revokeObjectURL(selfiePreview)
    setSelfiePreview('')
    setSelfieBlob(null)
    setSelfieCameraError('')
    await captureSelfie()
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

  async function cleanupSelfieUpload(storagePath) {
    const cleanup = await supabase.functions.invoke('delete-attendance-verification', {
      body: {
        company_id: companyId,
        attendance_record_id: todayRecord.id,
        storage_path: storagePath,
      },
    })
    return cleanup.error?.message
  }

  async function submitSelfieVerification() {
    if (!todayRecord || !companyId || !selfieBlob) {
      setError('Capture a selfie and record attendance first.')
      return
    }
    if (selfieProviderConfigured !== true || !faceEnrolled || selfiePurpose !== 'ATTENDANCE') {
      setError('Selfie verification is unavailable until a face verification provider is configured.')
      return
    }
    setBusy('SELFIE')
    setError('')
    setSelfieUploadProgress(0)
    setSelfieUploadStage('Preparing secure upload...')
    const path = `${companyId}/${todayRecord.id}/${crypto.randomUUID()}.jpg`
    const signedUpload = await supabase.storage
      .from('attendance-verifications')
      .createSignedUploadUrl(path, { upsert: false })
    if (signedUpload.error) {
      setError(signedUpload.error.message)
      setBusy('')
      setSelfieUploadProgress(null)
      setSelfieUploadStage('')
      return
    }
    try {
      setSelfieUploadStage('Uploading selfie...')
      await uploadSelfieWithProgress(signedUpload.data.signedUrl, selfieBlob)
    } catch (uploadError) {
      const cleanupError = await cleanupSelfieUpload(path)
      setError(cleanupError
        ? `${uploadError.message} The upload could not be cleaned up: ${cleanupError}`
        : uploadError.message)
      setBusy('')
      setSelfieUploadProgress(null)
      setSelfieUploadStage('')
      return
    }

    const consentRecord = await supabase.rpc('record_attendance_biometric', {
      p_company_id: companyId,
      p_attendance_record_id: todayRecord.id,
      p_storage_path: path,
      p_consent: consent,
    })
    if (consentRecord.error) {
      const cleanupError = await cleanupSelfieUpload(path)
      setError(cleanupError
        ? `${consentRecord.error.message} The uploaded image could not be cleaned up: ${cleanupError}`
        : consentRecord.error.message)
      setBusy('')
      setSelfieUploadProgress(null)
      setSelfieUploadStage('')
      return
    }
    setSelfieUploadStage('Verifying with the configured provider...')
    const verification = await supabase.functions.invoke('verify-attendance', {
      body: {
        company_id: companyId,
        attendance_record_id: todayRecord.id,
        storage_path: path,
        verification_id: consentRecord.data,
      },
    })
    if (verification.error) {
      setError(`${verification.error.message} The image is retained under the configured retention policy; retry verification or delete it explicitly.`)
      await loadAttendance()
    } else if (verification.data?.verification_status === 'UNAVAILABLE') {
      const cleanupError = await cleanupSelfieUpload(path)
      setError(cleanupError
        ? `No face verification provider is available. The uploaded image could not be cleaned up: ${cleanupError}`
        : 'No face verification provider is available. The uploaded image was deleted.')
      await loadAttendance()
    } else {
      setSyncMessage(`Selfie verification result: ${verification.data?.verification_status ?? 'UNKNOWN'}.`)
      await loadAttendance()
    }
    setBusy('')
    setSelfieUploadProgress(null)
    setSelfieUploadStage('')
  }

  async function submitBiometricEnrollment() {
    if (!companyId || !selfieBlob || selfiePurpose !== 'ENROLLMENT' || !enrollmentConsent) {
      setError('Capture a selfie and provide explicit consent before enrollment.')
      return
    }
    if (selfieProviderConfigured !== true) {
      setError('Face enrollment is unavailable until a trusted provider is configured.')
      return
    }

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
      if (result.error) throw new Error(result.error.message)
      setFaceEnrolled(result.data?.enrollment_status === 'ACTIVE')
      setBiometricDeletionPending(false)
      setEnrollmentConsent(false)
      setSelfieBlob(null)
      if (selfiePreview) URL.revokeObjectURL(selfiePreview)
      setSelfiePreview('')
      setSyncMessage('Face enrollment was verified by the configured provider.')
    } catch (enrollmentError) {
      setError(enrollmentError.message || 'Face enrollment failed.')
    } finally {
      setBusy('')
    }
  }

  async function withdrawBiometricEnrollment() {
    if (!companyId || (!faceEnrolled && !biometricDeletionPending)) return
    if (!window.confirm('Withdraw face enrollment consent and request deletion of the provider biometric template?')) return

    setBusy('WITHDRAW_BIOMETRIC')
    setError('')
    const result = await supabase.functions.invoke('manage-biometric-enrollment', {
      body: { action: 'withdraw', company_id: companyId },
    })
    if (result.data?.enrollment_status === 'REVOKED') {
      setFaceEnrolled(false)
      setBiometricDeletionPending(true)
    } else if (result.data?.enrollment_status === 'NOT_ENROLLED') {
      setFaceEnrolled(false)
      setBiometricDeletionPending(false)
    }
    if (result.error) {
      setError(result.data?.error || result.error.message)
    } else if (result.data?.deletion_pending) {
      setError(result.data.error)
    } else {
      setEnrollmentConsent(false)
      setSyncMessage('Face enrollment consent was withdrawn and provider template deletion was confirmed.')
    }
    setBusy('')
  }

  async function withdrawSelfieConsent() {
    if (!supabase || !todayRecord || !companyId) return
    if (!window.confirm("Delete the stored selfie and verification data for today's attendance?")) return

    setBusy('DELETE_SELFIE')
    setError('')
    const result = await supabase.functions.invoke('delete-attendance-verification', {
      body: {
        company_id: companyId,
        attendance_record_id: todayRecord.id,
      },
    })
    if (result.error) {
      setError(result.error.message)
    } else {
      setSelfiePreview('')
      setSelfieBlob(null)
      setConsent(false)
      setSelfieUploadProgress(null)
      setSyncMessage('Stored selfie and verification data were deleted.')
      await loadAttendance()
    }
    setBusy('')
  }

  return (
    <main className="min-h-screen bg-slate-950 px-4 py-8 text-slate-100">
      <OfflineStatus />
      <div className="mx-auto max-w-4xl">
        <p className="text-sm font-semibold uppercase tracking-widest text-cyan-400">My attendance</p>
        <h1 className="mt-2 text-3xl font-bold">Attendance</h1>

        {isCompanyAdmin && <TeamAttendanceManager companyId={companyId} />}

        {error && <div role="alert" className="mt-5 rounded-lg border border-red-800 bg-red-950/40 p-3 text-sm text-red-200">{error}</div>}
        {syncMessage && <div role="status" className="mt-5 rounded-lg border border-slate-700 bg-slate-900 p-3 text-sm text-slate-300">{syncMessage}</div>}

        {isCompanyAdmin && companyId && (
          <section className="mt-6 rounded-xl border border-slate-800 bg-slate-900 p-5">
            <div className="flex flex-wrap items-end justify-between gap-3">
              <div>
                <h2 className="text-xl font-semibold">Company attendance QR</h2>
                <p className="mt-1 text-sm text-slate-400">Create, download, print, revoke and regenerate authorized attendance QR codes.</p>
              </div>
              {memberships.length > 1 && (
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
              <label className="text-sm">Site / branch
                <select value={selectedQrBranch} onChange={(event) => setSelectedQrBranch(event.target.value)} className="mt-1 w-full rounded-lg border border-slate-700 bg-slate-950 px-3 py-2.5">
                  <option value="">Company-wide</option>
                  {qrBranches.map((branch) => <option key={branch.id} value={branch.id}>{branch.name}</option>)}
                </select>
              </label>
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
                <input type="datetime-local" value={qrValidFrom} onChange={(event) => setQrValidFrom(event.target.value)} className="mt-1 w-full rounded-lg border border-slate-700 bg-slate-950 px-3 py-2.5" />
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
                  <option value="1_YEAR">1 year</option>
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
              <label className="text-sm">Maximum uses
                <input type="number" min="1" max="1000000" value={qrMaxUses} onChange={(event) => setQrMaxUses(Number(event.target.value) || 1)} className="mt-1 w-full rounded-lg border border-slate-700 bg-slate-950 px-3 py-2.5" />
              </label>
              <label className="text-sm">Attendance mode
                <select value={qrAttendanceMode} onChange={(event) => setQrAttendanceMode(event.target.value)} className="mt-1 w-full rounded-lg border border-slate-700 bg-slate-950 px-3 py-2.5">
                  <option value="CHECK_IN">Check-in only</option>
                  <option value="CHECK_OUT">Check-out only</option>
                  <option value="BOTH">Check-in and check-out</option>
                </select>
              </label>
              <label className="flex items-center gap-2 self-end py-2 text-sm">
                <input type="checkbox" checked={preventDuplicateQr} onChange={(event) => setPreventDuplicateQr(event.target.checked)} />
                Prevent duplicate active branch QR
              </label>
            </div>
            <button type="button" disabled={Boolean(busy)} onClick={createQrToken} className="mt-4 rounded-lg bg-cyan-500 px-4 py-2.5 text-sm font-semibold text-slate-950 disabled:opacity-50">
              {busy === 'CREATE_QR' ? 'Creating...' : 'Generate secure QR'}
            </button>

            {generatedQr && (
              <div className="mt-5 flex flex-wrap items-start gap-5">
                <div className="rounded-xl bg-white p-3">
                  <QRCodeCanvas ref={qrCanvasRef} value={generatedQr.token} size={220} level="M" includeMargin />
                </div>
                <div className="max-w-md">
                  <p className="font-semibold">{generatedQr.name}</p>
                  <p className="mt-2 text-sm text-slate-400">Valid from: {new Date(generatedQr.validFrom).toLocaleString()}</p>
                  <p className="mt-1 text-sm text-amber-300">Expires: {new Date(generatedQr.expiresAt).toLocaleString()}</p>
                  <p className="mt-1 text-sm text-slate-400">Maximum uses: {generatedQr.maxUses}</p>
                  <div className="mt-3 flex flex-wrap gap-2">
                    <button type="button" onClick={downloadGeneratedQr} className="rounded-lg border border-slate-700 px-3 py-2 text-sm">Download PNG</button>
                    <button type="button" onClick={printGeneratedQr} className="rounded-lg border border-slate-700 px-3 py-2 text-sm">Print</button>
                    {navigator.share && <button type="button" onClick={shareGeneratedQr} className="rounded-lg border border-slate-700 px-3 py-2 text-sm">Share</button>}
                  </div>
                  <code className="mt-3 block break-all rounded bg-slate-950 p-2 text-xs text-slate-300">{generatedQr.token}</code>
                </div>
              </div>
            )}

            <div className="mt-7 border-t border-slate-800 pt-5">
              <h3 className="text-lg font-semibold">QR management</h3>
              <div className="mt-3 grid gap-3 sm:grid-cols-2 lg:grid-cols-4">
                <input value={qrSearch} onChange={(event) => setQrSearch(event.target.value)} placeholder="Search QR name or location" className="rounded-lg border border-slate-700 bg-slate-950 px-3 py-2.5 text-sm" />
                <select value={qrStatusFilter} onChange={(event) => setQrStatusFilter(event.target.value)} className="rounded-lg border border-slate-700 bg-slate-950 px-3 py-2.5 text-sm">
                  <option value="ALL">All statuses</option>
                  <option value="ACTIVE">Active</option>
                  <option value="EXPIRED">Expired</option>
                  <option value="REVOKED">Revoked</option>
                </select>
                <input type="month" value={qrMonthFilter} onChange={(event) => setQrMonthFilter(event.target.value)} className="rounded-lg border border-slate-700 bg-slate-950 px-3 py-2.5 text-sm" />
                <input type="number" value={qrYearFilter} onChange={(event) => setQrYearFilter(event.target.value)} placeholder="Year" className="rounded-lg border border-slate-700 bg-slate-950 px-3 py-2.5 text-sm" />
              </div>
              <div className="mt-4 space-y-3">
                {qrRecords
                  .filter((record) => {
                    const search = qrSearch.toLowerCase()
                    const matchesSearch = !search || `${record.name} ${record.location_name || ''}`.toLowerCase().includes(search)
                    const matchesStatus = qrStatusFilter === 'ALL' || record.status === qrStatusFilter
                    const created = record.created_at ? new Date(record.created_at) : null
                    const matchesMonth = !qrMonthFilter || (created && `${created.getFullYear()}-${String(created.getMonth() + 1).padStart(2, '0')}` === qrMonthFilter)
                    const matchesYear = !qrYearFilter || (created && created.getFullYear() === Number(qrYearFilter))
                    return matchesSearch && matchesStatus && matchesMonth && matchesYear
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
                          <p className="mt-1 text-xs text-slate-400">Site: {branch?.name || 'Company-wide'} · {record.location_name || 'No location name'} · {record.attendance_mode}</p>
                          <p className="mt-1 text-xs text-slate-400">Created: {record.created_at ? new Date(record.created_at).toLocaleString() : '-'}</p>
                          <p className="mt-1 text-xs text-slate-400">Valid: {new Date(record.valid_from).toLocaleString()} → {new Date(record.expires_at).toLocaleString()}</p>
                          <p className="mt-1 text-xs text-slate-400">Uses: {record.use_count}/{record.max_uses} · Remaining: {Math.max(0, record.max_uses - record.use_count)}</p>
                        </div>
                        <div className="flex flex-wrap items-start gap-2 lg:justify-end">
                          <button type="button" onClick={() => regenerateQr(record)} className="rounded-lg border border-slate-700 px-3 py-2 text-xs">Regenerate</button>
                          {status === 'ACTIVE' && (
                            <button type="button" disabled={busy === `REVOKE_${record.id}`} onClick={() => revokeQr(record.id)} className="rounded-lg border border-red-800 px-3 py-2 text-xs text-red-300 disabled:opacity-50">
                              {busy === `REVOKE_${record.id}` ? 'Revoking...' : 'Revoke'}
                            </button>
                          )}
                        </div>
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
            <button type="button" onClick={captureLocation} className="rounded-lg border border-slate-700 px-4 py-2.5 text-sm">Capture GPS</button>
            {location && <span className="self-center text-sm text-emerald-300">GPS captured</span>}
          </div>
          {locationError && <p role="alert" className="mt-2 text-sm text-red-300">{locationError}</p>}
          <div className="mt-4">
            <label htmlFor="qrToken" className="mb-2 block text-sm">QR token (optional)</label>
            <input id="qrToken" value={qrToken} onChange={(event) => setQrToken(event.target.value)} className="w-full rounded-lg border border-slate-700 bg-slate-950 px-3 py-2.5" placeholder="Scan or enter the company token" />
            <div className="mt-3 flex flex-wrap gap-3">
              <button type="button" onClick={() => {
                setQrScannerError('')
                setQrScannerOpen((open) => !open)
              }} className="rounded-lg border border-slate-700 px-4 py-2.5 text-sm">
                {qrScannerOpen ? 'Close scanner' : 'Scan QR with camera'}
              </button>
              {qrToken && <button type="button" onClick={() => setQrToken('')} className="rounded-lg border border-slate-700 px-4 py-2.5 text-sm">Clear token</button>}
            </div>
            {qrScannerOpen && (
              <video ref={qrVideoRef} autoPlay muted playsInline className="mt-3 max-h-80 w-full rounded-lg bg-black object-contain" />
            )}
            {qrScannerError && <p role="alert" className="mt-2 text-sm text-red-300">{qrScannerError}</p>}
            <p className="mt-2 text-xs text-slate-500">Scan a current QR from another screen or enter its token. Camera access requires HTTPS and browser permission; attendance still uses your signed-in employee account.</p>
          </div>
          <div className="mt-5 grid grid-cols-2 gap-3 sm:grid-cols-4">
            {[
              ['CHECK_IN', 'Check in'],
              ['CHECK_OUT', 'Check out'],
              ['BREAK_START', 'Break start'],
              ['BREAK_END', 'Break end'],
            ].map(([eventType, label]) => (
              <button key={eventType} type="button" disabled={Boolean(busy)} onClick={() => submitEvent(eventType)} className="rounded-lg bg-cyan-500 px-3 py-2.5 text-sm font-semibold text-slate-950 disabled:opacity-50">
                {busy === eventType ? 'Saving...' : label}
              </button>
            ))}
          </div>
          <p className="mt-4 text-xs text-slate-500">
            Attendance verification status: {todayRecord?.verification_status ?? 'UNAVAILABLE'}.
          </p>
            </section>

        <section className="mt-6 rounded-xl border border-slate-800 bg-slate-900 p-5">
          <h2 className="text-xl font-semibold">Optional face enrollment and selfie verification</h2>
          <p className="mt-2 text-sm text-slate-400">
            Enrollment is optional. Attendance continues to work without it; a photo alone never counts as verified.
          </p>
          <p className="mt-3 text-sm text-slate-300">
            Face enrollment status: {biometricDeletionPending ? 'Provider deletion pending' : faceEnrolled ? 'Enrolled' : 'Not enrolled'}.
          </p>
          <label className="mt-4 flex items-start gap-3 text-sm text-slate-300">
            <input type="checkbox" checked={enrollmentConsent} onChange={(event) => setEnrollmentConsent(event.target.checked)} className="mt-1" />
            <span>I explicitly consent to secure face enrollment for identity verification. I can withdraw this consent and request template deletion.</span>
          </label>
          {biometricDeletionPending && <p role="status" className="mt-3 text-sm text-amber-300">The provider has not yet confirmed template deletion. Use the retry action below when the provider is available.</p>}
          <label className="mt-4 flex items-start gap-3 text-sm text-slate-300">
            <input type="checkbox" checked={consent} onChange={(event) => setConsent(event.target.checked)} className="mt-1" />
            <span>I explicitly consent to processing this selfie for attendance verification. It may be deleted according to the company retention policy.</span>
          </label>
          {selfieProviderConfigured === false && (
            <p role="status" className="mt-3 rounded-lg border border-amber-800 bg-amber-950/30 p-3 text-sm text-amber-200">
              Face verification is not configured. Selfie capture and upload are disabled so personal images are not stored without a verifier.
              {selfieProviderError && <span className="block mt-1 text-xs text-amber-300">{selfieProviderError}</span>}
            </p>
          )}
          {selfieProviderConfigured === null && <p className="mt-3 text-sm text-slate-400">Checking face verification availability...</p>}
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
          {selfieCameraError && <p role="alert" className="mt-3 text-sm text-red-300">{selfieCameraError}</p>}
          <div className="mt-4 flex flex-wrap gap-3">
            {selfieCameraOpen ? (
              <>
                <button type="button" disabled={!selfieCameraReady || Boolean(busy)} onClick={takeSelfiePhoto} className="rounded-lg border border-slate-700 px-4 py-2.5 text-sm disabled:opacity-50">Take photo</button>
                <button type="button" disabled={Boolean(busy)} onClick={stopSelfieCamera} className="rounded-lg border border-slate-700 px-4 py-2.5 text-sm disabled:opacity-50">Cancel camera</button>
              </>
            ) : (
              <button
                type="button"
                disabled={selfieProviderConfigured !== true || Boolean(busy)}
                onClick={() => {
                  setSelfiePurpose('ENROLLMENT')
                  if (selfieBlob && selfiePurpose === 'ENROLLMENT') retakeSelfie()
                  else captureSelfie('ENROLLMENT')
                }}
                className="rounded-lg border border-slate-700 px-4 py-2.5 text-sm disabled:opacity-50"
              >
                {selfieBlob && selfiePurpose === 'ENROLLMENT' ? 'Retake enrollment selfie' : 'Capture enrollment selfie'}
              </button>
            )}
            <button type="button" disabled={busy === 'ENROLL' || !selfieBlob || selfiePurpose !== 'ENROLLMENT' || !enrollmentConsent || selfieProviderConfigured !== true} onClick={submitBiometricEnrollment} className="rounded-lg bg-cyan-500 px-4 py-2.5 text-sm font-semibold text-slate-950 disabled:opacity-50">
              {busy === 'ENROLL' ? 'Enrolling...' : faceEnrolled ? 'Re-enroll face' : 'Enroll face'}
            </button>
            <button
              type="button"
              disabled={!faceEnrolled && !biometricDeletionPending || Boolean(busy)}
              onClick={withdrawBiometricEnrollment}
              className="rounded-lg border border-red-800 px-4 py-2.5 text-sm text-red-300 disabled:opacity-50"
            >
              {busy === 'WITHDRAW_BIOMETRIC' ? 'Withdrawing...' : biometricDeletionPending ? 'Retry provider deletion' : 'Withdraw enrollment'}
            </button>
            {todayRecord && (
              <>
                <button
                  type="button"
                  disabled={!todayRecord || !faceEnrolled || selfieProviderConfigured !== true || Boolean(busy)}
                  onClick={() => {
                    setSelfiePurpose('ATTENDANCE')
                    captureSelfie('ATTENDANCE')
                  }}
                  className="rounded-lg border border-slate-700 px-4 py-2.5 text-sm disabled:opacity-50"
                >
                  Capture attendance selfie
                </button>
                <button type="button" disabled={busy === 'SELFIE' || !selfieBlob || selfiePurpose !== 'ATTENDANCE' || !faceEnrolled || selfieProviderConfigured !== true} onClick={submitSelfieVerification} className="rounded-lg bg-cyan-500 px-4 py-2.5 text-sm font-semibold text-slate-950 disabled:opacity-50">
              {busy === 'SELFIE' ? 'Submitting...' : 'Submit verification'}
                </button>
                <button type="button" disabled={Boolean(busy)} onClick={withdrawSelfieConsent} className="rounded-lg border border-red-800 px-4 py-2.5 text-sm text-red-300 disabled:opacity-50">
                  Delete stored selfie data
                </button>
              </>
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