import { useCallback, useEffect, useRef, useState } from 'react'
import { BrowserQRCodeReader } from '@zxing/browser'
import { QRCodeSVG } from 'qrcode.react'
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

const MAX_QR_SECONDS = 2592000 // 30 days
const MIN_QR_SECONDS = 30

const UNIT_MULTIPLIERS = {
  seconds: 1,
  minutes: 60,
  hours: 3600,
  days: 86400,
}

function createIdempotencyKey() {
  return typeof crypto.randomUUID === 'function'
    ? crypto.randomUUID()
    : `${Date.now()}-${Math.random().toString(36).slice(2)}`
}

export default function AttendancePage() {
  const { activeMembership, employeeLinkStatus, user } = useAuth()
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
  const [qrValidityMode, setQrValidityMode] = useState('120')
  const [customQrValue, setCustomQrValue] = useState('180')
  const [customQrUnit, setCustomQrUnit] = useState('seconds')
  const [qrMaxUses, setQrMaxUses] = useState(500)
  const [qrSecondsRemaining, setQrSecondsRemaining] = useState(0)
  const [error, setError] = useState('')
  const [busy, setBusy] = useState('')
  const [consent, setConsent] = useState(false)
  const [selfiePreview, setSelfiePreview] = useState('')
  const [selfieBlob, setSelfieBlob] = useState(null)
  const [selfieProviderConfigured, setSelfieProviderConfigured] = useState(null)
  const [selfieProviderError, setSelfieProviderError] = useState('')
  const [syncMessage, setSyncMessage] = useState('')
  const qrVideoRef = useRef(null)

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

  useEffect(() => {
    // Load the employee profile and attendance records from Supabase.
    // oxlint-disable-next-line react/set-state-in-effect
    loadAttendance()
  }, [loadAttendance])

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
    if (!generatedQr) return undefined
    const updateRemaining = () => {
      const remaining = Math.max(0, Math.ceil((new Date(generatedQr.expiresAt).getTime() - Date.now()) / 1000))
      setQrSecondsRemaining(remaining)
      if (remaining === 0) setGeneratedQr(null)
    }
    updateRemaining()
    const timer = window.setInterval(updateRemaining, 1000)
    return () => window.clearInterval(timer)
  }, [generatedQr])

  useEffect(() => {
    if (!supabase || !user) return undefined
    let active = true
    supabase.functions.invoke('verify-attendance', { body: { action: 'capability' } })
      .then(({ data, error: capabilityError }) => {
        if (!active) return
        if (capabilityError) {
          setSelfieProviderError(capabilityError.message)
          setSelfieProviderConfigured(false)
          return
        }
        setSelfieProviderError('')
        setSelfieProviderConfigured(data?.provider_configured === true)
      })
    return () => {
      active = false
    }
  }, [user])

  useEffect(() => () => {
    if (selfiePreview) URL.revokeObjectURL(selfiePreview)
  }, [selfiePreview])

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
    if (qrValidityMode !== 'custom') {
      return Number(qrValidityMode)
    }
    const trimmed = String(customQrValue).trim()
    if (!/^\d+$/.test(trimmed)) return null
    const parsed = Number(trimmed)
    const multiplier = UNIT_MULTIPLIERS[customQrUnit] ?? 1
    const totalSeconds = parsed * multiplier
    if (
      !Number.isSafeInteger(totalSeconds)
      || totalSeconds < MIN_QR_SECONDS
      || totalSeconds > MAX_QR_SECONDS
    ) {
      return null
    }
    return totalSeconds
  }

  async function createQrToken() {
    if (!supabase || !companyId) return
    const validSeconds = resolveQrValiditySeconds()
    if (!validSeconds) {
      setError('Custom QR validity must be between 30 seconds and 30 days (max 2,592,000 seconds).')
      return
    }

    setBusy('CREATE_QR')
    setError('')
    const { data, error: createError } = await supabase.rpc('create_attendance_qr_token', {
      p_company_id: companyId,
      p_valid_for_seconds: validSeconds,
      p_max_uses: qrMaxUses,
    })
    const tokenRecord = Array.isArray(data) ? data[0] : data
    if (createError) {
      setError(createError.message)
    } else if (!tokenRecord?.token || !tokenRecord?.expires_at) {
      setError('The QR token could not be created. Apply the latest Supabase migration and try again.')
    } else {
      setGeneratedQr({ token: tokenRecord.token, expiresAt: tokenRecord.expires_at, maxUses: qrMaxUses })
    }
    setBusy('')
  }

  async function captureSelfie() {
    setError('')
    if (!todayRecord) {
      setError('Record attendance before capturing a selfie.')
      return
    }
    if (!consent) {
      setError('Explicit biometric consent is required.')
      return
    }
    if (selfieProviderConfigured !== true) {
      setError('Selfie verification is unavailable until your administrator configures a face verification provider.')
      return
    }
    if (!navigator.mediaDevices?.getUserMedia) {
      setError('Camera capture is not supported by this browser.')
      return
    }
    let stream
    try {
      stream = await navigator.mediaDevices.getUserMedia({
        video: { facingMode: 'user' },
        audio: false,
      })
      const video = document.createElement('video')
      video.srcObject = stream
      video.muted = true
      video.playsInline = true
      await video.play()
      await new Promise((resolve) => setTimeout(resolve, 600))
      const canvas = document.createElement('canvas')
      canvas.width = video.videoWidth || 640
      canvas.height = video.videoHeight || 480
      canvas.getContext('2d')?.drawImage(video, 0, 0, canvas.width, canvas.height)
      const blob = await new Promise((resolve) => canvas.toBlob(resolve, 'image/jpeg', 0.85))
      if (!blob) {
        setError('Unable to capture selfie.')
        return
      }
      setSelfieBlob(blob)
      setSelfiePreview(URL.createObjectURL(blob))
    } catch (captureError) {
      setError(captureError.message || 'Unable to access the camera.')
    } finally {
      stream?.getTracks().forEach((track) => track.stop())
    }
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
    if (selfieProviderConfigured !== true) {
      setError('Selfie verification is unavailable until a face verification provider is configured.')
      return
    }
    setBusy('SELFIE')
    setError('')
    const path = `${companyId}/${todayRecord.id}/${crypto.randomUUID()}.jpg`
    const upload = await supabase.storage
      .from('attendance-verifications')
      .upload(path, selfieBlob, { contentType: 'image/jpeg', upsert: false })
    if (upload.error) {
      setError(upload.error.message)
      setBusy('')
      return
    }
    const consentRecord = await supabase.rpc('record_attendance_biometric', {
      p_company_id: companyId,
      p_attendance_record_id: todayRecord.id,
      p_storage_path: upload.data.path,
      p_consent: consent,
    })
    if (consentRecord.error) {
      const cleanupError = await cleanupSelfieUpload(upload.data.path)
      setError(cleanupError
        ? `${consentRecord.error.message} The uploaded image could not be cleaned up: ${cleanupError}`
        : consentRecord.error.message)
      setBusy('')
      return
    }
    const verification = await supabase.functions.invoke('verify-attendance', {
      body: {
        company_id: companyId,
        attendance_record_id: todayRecord.id,
        storage_path: upload.data.path,
      },
    })
    if (verification.error) {
      const cleanupError = await cleanupSelfieUpload(upload.data.path)
      setError(cleanupError
        ? `${verification.error.message} The uploaded image could not be cleaned up: ${cleanupError}`
        : verification.error.message)
    } else if (verification.data?.verification_status === 'UNAVAILABLE') {
      const cleanupError = await cleanupSelfieUpload(upload.data.path)
      setError(cleanupError
        ? `No face verification provider is available. The uploaded image could not be cleaned up: ${cleanupError}`
        : 'No face verification provider is available. The uploaded image was deleted.')
      await loadAttendance()
    } else {
      setSyncMessage(`Selfie verification result: ${verification.data?.verification_status ?? 'UNKNOWN'}.`)
      await loadAttendance()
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
            <h2 className="text-xl font-semibold">Company attendance QR</h2>
            <p className="mt-2 text-sm text-slate-400">Create a QR token for your team. It expires automatically when time runs out or after its usage limit is reached.</p>
            <div className="mt-4 flex flex-wrap items-end gap-3">
              <label className="text-sm">
                Token validity
                <select
                  value={qrValidityMode}
                  onChange={(event) => {
                    setError('')
                    setQrValidityMode(event.target.value)
                  }}
                  className="mt-1 block rounded-lg border border-slate-700 bg-slate-950 px-3 py-2.5"
                >
                  <option value="60">1 minute</option>
                  <option value="120">2 minutes</option>
                  <option value="300">5 minutes</option>
                  <option value="900">15 minutes</option>
                  <option value="1296000">15 days</option>
                  <option value="2592000">30 days</option>
                  <option value="custom">Custom</option>
                </select>
              </label>

              {qrValidityMode === 'custom' && (
                <>
                  <label className="text-sm">
                    Custom duration
                    <input
                      type="number"
                      min={1}
                      max={MAX_QR_SECONDS}
                      step={1}
                      value={customQrValue}
                      onChange={(event) => setCustomQrValue(event.target.value)}
                      placeholder="e.g. 7"
                      className="mt-1 block w-28 rounded-lg border border-slate-700 bg-slate-950 px-3 py-2.5"
                    />
                  </label>
                  <label className="text-sm">
                    Unit
                    <select
                      value={customQrUnit}
                      onChange={(event) => setCustomQrUnit(event.target.value)}
                      className="mt-1 block rounded-lg border border-slate-700 bg-slate-950 px-3 py-2.5"
                    >
                      <option value="seconds">Seconds</option>
                      <option value="minutes">Minutes</option>
                      <option value="hours">Hours</option>
                      <option value="days">Days (max 30)</option>
                    </select>
                  </label>
                </>
              )}

              <label className="text-sm">
                Maximum scans
                <select value={qrMaxUses} onChange={(event) => setQrMaxUses(Number(event.target.value))} className="mt-1 block rounded-lg border border-slate-700 bg-slate-950 px-3 py-2.5">
                  <option value={1}>1 scan</option>
                  <option value={100}>100 scans</option>
                  <option value={500}>500 scans</option>
                  <option value={1000}>1,000 scans</option>
                </select>
              </label>
              <button type="button" disabled={Boolean(busy)} onClick={createQrToken} className="rounded-lg bg-cyan-500 px-4 py-2.5 text-sm font-semibold text-slate-950 disabled:opacity-50">
                {busy === 'CREATE_QR' ? 'Creating...' : 'Generate QR'}
              </button>
            </div>
            {generatedQr && (
              <div className="mt-5 flex flex-col items-start gap-3">
                <div className="rounded-xl bg-white p-3">
                  <QRCodeSVG value={generatedQr.token} size={220} level="M" includeMargin />
                </div>
                <p className="text-sm text-amber-300">Expires in {qrSecondsRemaining} seconds or after {generatedQr.maxUses} attendance submissions. Keep this QR private and show it only to employees marking attendance.</p>
                <code className="break-all rounded bg-slate-950 p-2 text-xs text-slate-300">{generatedQr.token}</code>
              </div>
            )}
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
          <h2 className="text-xl font-semibold">Optional selfie verification</h2>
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
          <div className="mt-4 flex flex-wrap gap-3">
            <button type="button" disabled={!todayRecord || selfieProviderConfigured !== true || Boolean(busy)} onClick={captureSelfie} className="rounded-lg border border-slate-700 px-4 py-2.5 text-sm disabled:opacity-50">Capture selfie</button>
            <button type="button" disabled={busy === 'SELFIE' || !selfieBlob || selfieProviderConfigured !== true} onClick={submitSelfieVerification} className="rounded-lg bg-cyan-500 px-4 py-2.5 text-sm font-semibold text-slate-950 disabled:opacity-50">
              {busy === 'SELFIE' ? 'Submitting...' : 'Submit verification'}
            </button>
            {todayRecord && (
              <button type="button" disabled={Boolean(busy)} onClick={withdrawSelfieConsent} className="rounded-lg border border-red-800 px-4 py-2.5 text-sm text-red-300 disabled:opacity-50">
                Delete stored selfie data
              </button>
            )}
          </div>
          <p className="mt-3 text-xs text-slate-500">A selfie is marked verified only when a configured provider returns both a match and liveness result.</p>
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