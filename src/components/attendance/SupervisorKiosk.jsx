import { useCallback, useEffect, useRef, useState } from 'react'
import { supabase } from '../../lib/supabase'
import { useAuth } from '../../context/useAuth'
import { isZeroLoginQrSchemaError, ZERO_LOGIN_QR_MIGRATION_NOTICE } from '../../lib/zeroLoginQrSchema'

function getKioskAttendanceError(message, code, requestId) {
  const messages = {
    ATTENDANCE_SETUP_REQUIRED: 'Attendance is temporarily unavailable due to a system configuration issue.',
    ATTENDANCE_TEMPORARY_FAILURE: 'Attendance is temporarily unavailable. Check your connection and try again.',
    ATTENDANCE_POLICY_REJECTED: 'This punch was not approved. Check the selected site, GPS and attendance rules.',
    ATTENDANCE_METHOD_DISABLED: 'Attendance is disabled for this company or employee.',
    ATTENDANCE_NOT_AUTHORIZED: 'This punch is not authorized. Check the supervisor and company settings.',
    INVALID_CODE_OR_PIN: 'Employee credentials could not be verified. Check them and try again.',
    MODE_MISMATCH: 'The current QR does not allow this attendance action.',
    EMPLOYEE_INACTIVE: 'This employee account is inactive.',
    OUTSIDE_GEOFENCE: 'The employee is outside the allowed attendance geofence.',
    GPS_REQUIRED: 'A fresh GPS location is required for this punch.',
    SITE_MISMATCH: 'You are not authorized for this branch QR.',
    FACE_VERIFICATION_FAILED: 'Face verification could not confirm this punch.',
    FACE_VERIFICATION_UNAVAILABLE: 'Face verification is temporarily unavailable.',
    EVIDENCE_STORAGE_FAILED: 'The verification photo could not be saved securely.',
    DUPLICATE_REQUEST: 'This attendance request was already processed. Check the attendance record.',
  }
  const result = messages[code] || messages[message] || message || 'The attendance punch failed.'
  return requestId && ['ATTENDANCE_SETUP_REQUIRED', 'ATTENDANCE_TEMPORARY_FAILURE', 'EVIDENCE_STORAGE_FAILED', 'FACE_VERIFICATION_UNAVAILABLE'].includes(code)
    ? `${result} Reference: ${requestId}`
    : result
}

function getLocation() {
  return new Promise((resolve) => {
    if (!navigator.geolocation) {
      resolve(null)
      return
    }
    navigator.geolocation.getCurrentPosition(
      ({ coords }) => resolve({ latitude: coords.latitude, longitude: coords.longitude }),
      () => resolve(null),
      { enableHighAccuracy: true, maximumAge: 0, timeout: 20_000 },
    )
  })
}

function playConfirmation() {
  try {
    const audio = new AudioContext()
    const oscillator = audio.createOscillator()
    const gain = audio.createGain()
    oscillator.frequency.value = 880
    gain.gain.value = 0.06
    oscillator.connect(gain)
    gain.connect(audio.destination)
    oscillator.start()
    oscillator.stop(audio.currentTime + 0.16)
    oscillator.onended = () => audio.close()
  } catch {
    // Audio feedback is optional; the visual confirmation remains authoritative.
  }
}

export default function SupervisorKiosk({ companyId }) {
  const { activeMembership, isSuperAdmin } = useAuth()
  const authorizedRole = isSuperAdmin || ['COMPANY_ADMIN', 'MANAGER', 'OWNER', 'ADMIN'].includes(activeMembership?.role)
  const [enabled, setEnabled] = useState(false)
  const [settingsCompanyId, setSettingsCompanyId] = useState('')
  const [branches, setBranches] = useState([])
  const [siteId, setSiteId] = useState('')
  const [open, setOpen] = useState(false)
  const [scannerOpen, setScannerOpen] = useState(false)
  const [entryMode, setEntryMode] = useState('badge')
  const [employeeCode, setEmployeeCode] = useState('')
  const [pin, setPin] = useState('')
  const [pendingAttempt, setPendingAttempt] = useState(null)
  const [cameraReady, setCameraReady] = useState(false)
  const [consent, setConsent] = useState(false)
  const [busy, setBusy] = useState(false)
  const [message, setMessage] = useState('')
  const [error, setError] = useState('')
  const scannerVideoRef = useRef(null)
  const selfieVideoRef = useRef(null)
  const scannerControlsRef = useRef(null)
  const selfieStreamRef = useRef(null)
  const processingRef = useRef(false)
  const resetTimerRef = useRef(null)

  useEffect(() => {
    let active = true
    if (!companyId || !authorizedRole || !supabase) return undefined
    Promise.all([
      supabase.from('company_settings')
        .select('allow_supervisor_kiosk_mode')
        .eq('company_id', companyId)
        .maybeSingle(),
      supabase.from('company_branches')
        .select('id,name,is_active')
        .eq('company_id', companyId)
        .eq('is_active', true)
        .order('name'),
    ]).then(([featureResult, branchResult]) => {
      if (!active) return
      setSettingsCompanyId(companyId)
      setError('')
      if (featureResult.error) {
        setEnabled(false)
        setError(isZeroLoginQrSchemaError(featureResult.error)
          ? ZERO_LOGIN_QR_MIGRATION_NOTICE
          : featureResult.error.message)
      } else if (!featureResult.data) {
        setError(ZERO_LOGIN_QR_MIGRATION_NOTICE)
      } else if (typeof featureResult.data.allow_supervisor_kiosk_mode !== 'boolean') {
        setError(ZERO_LOGIN_QR_MIGRATION_NOTICE)
      } else {
        setEnabled(featureResult.data.allow_supervisor_kiosk_mode === true)
      }
      if (branchResult.error) setError(branchResult.error.message)
      else {
        setBranches(branchResult.data ?? [])
        if (branchResult.data?.length) setSiteId((current) => current || branchResult.data[0].id)
      }
    })
    return () => { active = false }
  }, [authorizedRole, companyId])

  const clearResult = useCallback(() => {
    setMessage('')
    setError('')
    setEmployeeCode('')
    setPin('')
    setPendingAttempt(null)
    setConsent(false)
    processingRef.current = false
  }, [])

  const submitPunch = useCallback(async (credentials) => {
    if (!siteId) {
      processingRef.current = false
      setError('Select an active site before accepting attendance.')
      return
    }
    setError('')
    setMessage('')
    setBusy(true)
    try {
      const location = await getLocation()
      const { data, error: requestError } = await supabase.functions.invoke('web-qr-punch', {
        body: {
          action: 'prepare',
          mode: credentials.mode,
          site_id: siteId,
          employee_code: credentials.employee_code,
          pin: credentials.pin,
          badge_token: credentials.badge_token,
          latitude: location?.latitude ?? null,
          longitude: location?.longitude ?? null,
          request_id: crypto.randomUUID(),
        },
      })
      if (requestError) {
        let responseError = requestError.message
        let responseCode
        let requestId
        try {
          const details = await requestError.context?.json()
          if (details?.error) responseError = details.error
          responseCode = details?.code
          requestId = details?.request_id
        } catch {
          // Use the function error message when no JSON response is available.
        }
        throw new Error(getKioskAttendanceError(responseError, responseCode, requestId))
      }
      if (data?.error) throw new Error(getKioskAttendanceError(data.error))
      setPin('')
      setEmployeeCode('')
      if (data?.requires_face) {
        setConsent(false)
        setPendingAttempt(data)
      } else {
        setMessage(`${data.employee_name} · ${data.event_type?.replace('_', ' ')} · ${data.site_name || 'Selected site'}`)
        playConfirmation()
        resetTimerRef.current = window.setTimeout(() => {
          clearResult()
          if (open && entryMode === 'badge') setScannerOpen(true)
        }, 2200)
      }
    } catch (requestError) {
      setError(requestError.message || 'The attendance punch failed.')
      processingRef.current = false
    } finally {
      setBusy(false)
    }
  }, [clearResult, entryMode, open, siteId])

  useEffect(() => () => {
    scannerControlsRef.current?.stop()
    selfieStreamRef.current?.getTracks().forEach((track) => track.stop())
    if (resetTimerRef.current) window.clearTimeout(resetTimerRef.current)
  }, [])

  useEffect(() => {
    if (!scannerOpen || !scannerVideoRef.current) return undefined
    let active = true
    let controls
    async function startScanner() {
      try {
        const { BrowserQRCodeReader } = await import('@zxing/browser')
        if (!active || !scannerVideoRef.current) return
        const reader = new BrowserQRCodeReader()
        controls = await reader.decodeFromConstraints({
          video: { facingMode: { ideal: 'environment' } },
          audio: false,
        }, scannerVideoRef.current, (result) => {
          if (!active || !result || processingRef.current) return
          const token = result.getText().trim()
          if (!/^[a-f0-9]{64}$/i.test(token)) {
            setError('This is not a valid employee QR badge.')
            return
          }
          processingRef.current = true
          setScannerOpen(false)
          void submitPunch({ mode: 'kiosk_badge', badge_token: token })
        })
        scannerControlsRef.current = controls
        if (!active) controls.stop()
      } catch {
        if (active) {
          setError('Unable to open the kiosk camera. Check camera permission and HTTPS.')
          setScannerOpen(false)
        }
      }
    }
    void startScanner()
    return () => {
      active = false
      controls?.stop()
      scannerControlsRef.current = null
    }
  }, [scannerOpen, submitPunch])

  useEffect(() => {
    let active = true
    if (!pendingAttempt?.requires_face || !selfieVideoRef.current) return undefined
    async function startSelfieCamera() {
      try {
        const stream = await navigator.mediaDevices.getUserMedia({
          video: { facingMode: 'user', width: { ideal: 720 }, height: { ideal: 720 } },
          audio: false,
        })
        if (!active) {
          stream.getTracks().forEach((track) => track.stop())
          return
        }
        selfieStreamRef.current = stream
        selfieVideoRef.current.srcObject = stream
        await selfieVideoRef.current.play()
        setCameraReady(true)
      } catch {
        if (active) setError('This employee requires face verification. Allow camera permission to continue.')
      }
    }
    void startSelfieCamera()
    return () => {
      active = false
      selfieStreamRef.current?.getTracks().forEach((track) => track.stop())
      selfieStreamRef.current = null
      setCameraReady(false)
    }
  }, [pendingAttempt?.attempt_id, pendingAttempt?.requires_face])

  async function submitManualPunch(event) {
    event.preventDefault()
    if (!/^[0-9]{4}$/.test(pin)) {
      setError('Enter the employee four-digit PIN.')
      return
    }
    processingRef.current = true
    await submitPunch({
      mode: 'kiosk_pin',
      employee_code: employeeCode.trim(),
      pin,
    })
  }

  async function verifyAndPunch() {
    setError('')
    setBusy(true)
    try {
      if (!consent) throw new Error('The employee must confirm consent for face verification.')
      const video = selfieVideoRef.current
      if (!cameraReady || !video) throw new Error('Wait for the camera preview before continuing.')
      const canvas = document.createElement('canvas')
      canvas.width = video.videoWidth
      canvas.height = video.videoHeight
      const context = canvas.getContext('2d')
      if (!context || !canvas.width || !canvas.height) throw new Error('The camera image is not ready.')
      context.drawImage(video, 0, 0, canvas.width, canvas.height)
      const { data, error: requestError } = await supabase.functions.invoke('web-qr-punch', {
        body: {
          action: 'complete',
          attempt_id: pendingAttempt.attempt_id,
          consent: true,
          image: canvas.toDataURL('image/jpeg', 0.82),
        },
      })
      if (requestError) {
        let responseError = requestError.message
        let responseCode
        let requestId
        try {
          const details = await requestError.context?.json()
          if (details?.error) responseError = details.error
          responseCode = details?.code
          requestId = details?.request_id
        } catch {
          // Use the function error message when no JSON response is available.
        }
        throw new Error(getKioskAttendanceError(responseError, responseCode, requestId))
      }
      if (data?.error) throw new Error(getKioskAttendanceError(data.error))
      setMessage(`${data.employee_name} · ${data.event_type?.replace('_', ' ')} · ${data.site_name || 'Selected site'}`)
      setPendingAttempt(null)
      playConfirmation()
      resetTimerRef.current = window.setTimeout(() => {
        clearResult()
        if (open && entryMode === 'badge') setScannerOpen(true)
      }, 2200)
    } catch (requestError) {
      setError(requestError.message || 'Face verification failed.')
      processingRef.current = false
    } finally {
      setBusy(false)
    }
  }

  if (!authorizedRole || !companyId) return null
  if (settingsCompanyId !== companyId) {
    return (
      <section role="status" className="mt-4 rounded-xl border border-slate-800 bg-slate-900 p-4 text-sm text-slate-300">
        <h2 className="font-semibold">Supervisor Kiosk Scanner</h2>
        <p className="mt-1 text-slate-400">Checking supervisor kiosk availability...</p>
      </section>
    )
  }
  if (!enabled) {
    return (
      <section className="mt-4 rounded-xl border border-amber-800 bg-amber-950/30 p-4 text-sm text-amber-100">
        <h2 className="font-semibold">Supervisor Kiosk Scanner unavailable</h2>
        <p role={error ? 'alert' : undefined} className="mt-1">
          {error || 'Supervisor Kiosk is disabled for this company. A company admin can enable it in Organization settings.'}
        </p>
        <a href="/app/company/organization" className="mt-3 inline-flex min-h-10 items-center rounded-lg border border-amber-700 px-3 py-2 text-xs font-semibold text-amber-100">
          Open Organization settings
        </a>
      </section>
    )
  }

  return (
    <section className="mt-6 rounded-xl border border-slate-800 bg-slate-900 p-5">
      <div className="flex flex-wrap items-center justify-between gap-3">
        <div>
          <h2 className="text-xl font-semibold">Supervisor Kiosk Scanner</h2>
          <p className="mt-1 text-sm text-slate-400">Scan employee badges or use Code + PIN. Site and employee company scope are checked on the server.</p>
        </div>
        {!open && (
          <button type="button" onClick={() => { setOpen(true); setError(''); setMessage('') }} className="rounded-lg bg-cyan-500 px-4 py-2.5 font-semibold text-slate-950">
            Open Kiosk Mode
          </button>
        )}
      </div>
      {open && (
        <div className="mt-5 space-y-4">
          <div className="flex flex-wrap items-end gap-3">
            <label className="min-w-60 flex-1 text-sm">Active site
              <select value={siteId} onChange={(event) => setSiteId(event.target.value)} disabled={busy || Boolean(pendingAttempt)} className="mt-1 w-full rounded-lg border border-slate-700 bg-slate-950 px-3 py-2.5">
                <option value="">Select a site</option>
                {branches.map((branch) => <option key={branch.id} value={branch.id}>{branch.name}</option>)}
              </select>
            </label>
            <button type="button" onClick={() => {
              if (resetTimerRef.current) window.clearTimeout(resetTimerRef.current)
              scannerControlsRef.current?.stop()
              setScannerOpen(false)
              setOpen(false)
              setPendingAttempt(null)
            }} className="rounded-lg border border-slate-700 px-4 py-2.5 text-sm">
              Close Kiosk
            </button>
          </div>
          <div className="flex gap-2">
            <button type="button" disabled={busy || Boolean(pendingAttempt)} onClick={() => { setEntryMode('badge'); setError(''); setScannerOpen((value) => !value) }} className={`rounded-lg px-4 py-2 text-sm ${entryMode === 'badge' ? 'bg-cyan-500 font-semibold text-slate-950' : 'border border-slate-700'}`}>
              Scan Badge
            </button>
            <button type="button" disabled={busy || Boolean(pendingAttempt)} onClick={() => { setEntryMode('pin'); setScannerOpen(false); setError('') }} className={`rounded-lg px-4 py-2 text-sm ${entryMode === 'pin' ? 'bg-cyan-500 font-semibold text-slate-950' : 'border border-slate-700'}`}>
              Code + PIN
            </button>
          </div>
          {entryMode === 'badge' && (
            <div>
              <video ref={scannerVideoRef} playsInline muted className={`${scannerOpen ? 'block' : 'hidden'} max-h-[60vh] w-full rounded-xl bg-black object-cover`} />
              {!scannerOpen && !pendingAttempt && !message && (
                <button type="button" disabled={busy || !siteId} onClick={() => { processingRef.current = false; setScannerOpen(true) }} className="min-h-12 w-full rounded-lg border border-cyan-800 px-4 py-3 text-sm text-cyan-200 disabled:opacity-50">
                  Start continuous badge scanner
                </button>
              )}
            </div>
          )}
          {entryMode === 'pin' && !pendingAttempt && !message && (
            <form onSubmit={submitManualPunch} className="grid gap-3 sm:grid-cols-[1fr_1fr_auto]">
              <label className="text-sm">Employee code
                <input value={employeeCode} onChange={(event) => setEmployeeCode(event.target.value)} autoComplete="off" maxLength={50} required className="mt-1 min-h-11 w-full rounded-lg border border-slate-700 bg-slate-950 px-3 py-2 text-base" />
              </label>
              <label className="text-sm">4-digit PIN
                <input value={pin} onChange={(event) => setPin(event.target.value.replace(/\D/g, '').slice(0, 4))} type="password" inputMode="numeric" autoComplete="off" pattern="[0-9]{4}" required className="mt-1 min-h-11 w-full rounded-lg border border-slate-700 bg-slate-950 px-3 py-2 text-center text-lg tracking-[0.4em]" />
              </label>
              <button type="submit" disabled={busy || !siteId} className="self-end rounded-lg bg-cyan-500 px-4 py-3 font-semibold text-slate-950 disabled:opacity-50">{busy ? 'Checking...' : 'Punch'}</button>
            </form>
          )}
          {pendingAttempt && (
            <div className="rounded-xl border border-amber-800 bg-amber-950/20 p-4">
              <p className="text-sm text-amber-100">{pendingAttempt.employee_name}: verified face identity and liveness are required for this punch.</p>
              <div className="relative mt-3 aspect-[4/3] w-full overflow-hidden rounded-xl border border-slate-700 bg-black" aria-label="Live employee face verification preview">
                <video ref={selfieVideoRef} playsInline muted onCanPlay={() => setCameraReady(true)} className="h-full w-full object-contain" />
                <div aria-hidden="true" className="pointer-events-none absolute left-1/2 top-1/2 h-[78%] w-[54%] -translate-x-1/2 -translate-y-1/2 rounded-[50%] border-2 border-dashed border-cyan-300/90 shadow-[0_0_0_999px_rgba(2,6,23,0.16)]" />
                <span className="pointer-events-none absolute bottom-2 left-1/2 -translate-x-1/2 rounded-full bg-slate-950/75 px-3 py-1 text-xs text-white">Align one face inside oval</span>
              </div>
              <label className="mt-3 flex items-start gap-2 rounded-lg border border-slate-700 bg-slate-900/70 p-3 text-xs leading-relaxed text-slate-200">
                <input type="checkbox" checked={consent} onChange={(event) => setConsent(event.target.checked)} className="mt-0.5" />
                <span><strong>Employee face verification consent:</strong> The employee agrees to capture and process this selfie with the configured provider to verify identity and liveness for this attendance punch, under the company biometric policy.</span>
              </label>
              <button type="button" disabled={busy || !cameraReady || !consent} onClick={verifyAndPunch} className="mt-3 min-h-11 w-full rounded-lg bg-cyan-500 px-4 py-2.5 font-semibold text-slate-950 disabled:opacity-50">
                {busy ? 'Verifying...' : cameraReady ? 'Verify and punch' : 'Starting camera...'}
              </button>
              <button type="button" disabled={busy} onClick={() => { setPendingAttempt(null); processingRef.current = false }} className="mt-2 w-full rounded-lg border border-slate-700 px-4 py-2 text-sm">Cancel selfie</button>
            </div>
          )}
          {message && <div role="status" className="rounded-xl border border-emerald-700 bg-emerald-950/40 p-4 text-center text-lg font-semibold text-emerald-200">{message}</div>}
          {error && <p role="alert" className="rounded-lg border border-red-900 bg-red-950/40 p-3 text-sm text-red-200">{error}</p>}
        </div>
      )}
    </section>
  )
}
