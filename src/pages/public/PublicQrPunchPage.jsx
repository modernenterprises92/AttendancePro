import { useEffect, useRef, useState } from 'react'
import { useParams, useSearchParams } from 'react-router-dom'
import { supabase } from '../../lib/supabase'

function isInAppBrowser() {
  return /WhatsApp|Instagram|FBAN|FBAV|Line\/|TikTok|Twitter/i.test(navigator.userAgent)
}

function getCurrentLocation() {
  return new Promise((resolve, reject) => {
    if (!navigator.geolocation) {
      reject(new Error('This browser does not support GPS location.'))
      return
    }
    navigator.geolocation.getCurrentPosition(
      ({ coords }) => {
        const { latitude, longitude, accuracy } = coords
        if (
          !Number.isFinite(latitude) || latitude < -90 || latitude > 90
          || !Number.isFinite(longitude) || longitude < -180 || longitude > 180
          || !Number.isFinite(accuracy) || accuracy <= 0
          || accuracy > 100
        ) {
          reject(new Error('A reliable live GPS fix is required (accuracy 100 m or better). Move outdoors and try again.'))
          return
        }
        resolve({ latitude, longitude })
      },
      (error) => reject(new Error(error.code === error.PERMISSION_DENIED
        ? 'Location permission is needed to punch attendance.'
        : 'Could not get a fresh GPS location. Move to an open area and try again.')),
      { enableHighAccuracy: true, maximumAge: 0, timeout: 20_000 },
    )
  })
}

function getPunchErrorMessage(message, code) {
  const messages = {
    OFFLINE_REQUIRED: 'Internet connection is required. Web QR attendance cannot be recorded offline.',
    INVALID_QR: 'This QR code is invalid. Ask your Company Admin for the current QR.',
    EXPIRED: 'This QR code has expired. Ask your Company Admin for a current QR.',
    REVOKED: 'This QR code has been revoked. Ask your Company Admin for a current QR.',
    NOT_YET_VALID: 'This QR code is not valid yet.',
    USAGE_LIMIT_EXCEEDED: 'This QR code has reached its usage limit.',
    ATTENDANCE_METHOD_DISABLED: 'No-Login Web QR Punch is disabled by the company.',
    INVALID_CODE_OR_PIN: 'Employee code or 4-digit PIN is incorrect. Check your details and try again.',
    OUTSIDE_GEOFENCE: 'Your GPS position did not match an active geofence authorized for this employee/QR. Check the site assignment and geofence pin/radius, then capture GPS again.',
    GPS_REQUIRED: 'A fresh GPS location is required. Allow location access and try again.',
    MODE_MISMATCH: 'This QR does not allow the next attendance punch.',
    SITE_MISMATCH: 'You are not authorized for this branch QR.',
    EMPLOYEE_INACTIVE: 'This employee account is inactive. Ask your Company Admin to check the employee profile.',
    ATTENDANCE_NOT_AUTHORIZED: 'This punch is not authorized. Ask your Company Admin to check the company or attendance settings.',
    FACE_VERIFICATION_FAILED: 'Face verification could not confirm this punch. Try again or contact your Company Admin.',
    FACE_VERIFICATION_UNAVAILABLE: 'Face verification is temporarily unavailable. Please try again later.',
    FACE_NO_FACE: 'No face was detected. Center your face in the preview and try again.',
    FACE_MULTIPLE_FACES: 'Only one face can be in the camera frame. Try again with the area clear.',
    FACE_LOW_QUALITY: 'The face image quality was too low. Improve the lighting and try again.',
    FACE_SPOOF_DETECTED: 'A photo or replay could not be used for face verification. Use a live face and try again.',
    FACE_ENROLLMENT_REQUIRED: 'Active face enrollment is required. Contact your Company Admin.',
    FACE_ENROLLMENT_UNCONFIRMED: 'The enrolled face could not be confirmed. Contact your Company Admin.',
    FACE_WRONG_SUBJECT: 'The face did not match the enrolled employee. Try again or contact your Company Admin.',
    FACE_MATCH_FAILED: 'The face did not match the enrolled employee. Try again.',
    FACE_IDENTITY_FAILED: 'The face identity could not be verified. Try again.',
    FACE_LIVENESS_FAILED: 'A live face could not be confirmed. Try again.',
    FACE_LOW_CONFIDENCE: 'The face match confidence was too low. Improve the lighting and try again.',
    FACE_PROVIDER_STATUS_INVALID: 'Face verification could not be completed securely. Please try again later.',
    FACE_INVALID_CONFIDENCE: 'Face verification returned invalid confidence evidence. Try again or contact your Company Admin.',
    FACE_INVALID_SCORE: 'Face verification returned invalid match evidence. Try again or contact your Company Admin.',
    FACE_INVALID_THRESHOLD: 'Face verification is not configured correctly. Contact your Company Admin.',
    FACE_PROVIDER_REJECTED: 'Face identity or liveness could not be verified. No attendance punch was recorded.',
    FACE_INVALID_EVIDENCE: 'The face verification evidence was invalid. Try again or contact your Company Admin.',
    EVIDENCE_STORAGE_FAILED: 'The verification photo could not be saved securely. Please try again.',
    DUPLICATE_REQUEST: 'This attendance request was already processed. Refresh the page and check your attendance record.',
    ATTENDANCE_SETUP_REQUIRED: 'Attendance is temporarily unavailable due to a system configuration issue. Contact your Company Admin.',
    ATTENDANCE_POLICY_REJECTED: 'This punch was not approved. Check the QR, GPS, site and attendance rules, then try again.',
    ATTENDANCE_TEMPORARY_FAILURE: 'Attendance is temporarily unavailable. Check your connection and try again.',
  }
  if (typeof code === 'string' && messages[code]) return messages[code]
  if (/^(unknownerror|functionsfetcherror|functionsinvokeerror)$/i.test(message || '')) {
    return 'Attendance could not be verified. Check your connection and try again.'
  }
  return messages[message] || message || 'Attendance request failed.'
}

async function invokePunch(body) {
  if (!supabase) throw new Error('Attendance service is not configured.')
  if (!navigator.onLine) throw new Error('OFFLINE_REQUIRED')
  const { data, error } = await supabase.functions.invoke('web-qr-punch', { body })
  if (error) {
    let message = error.message || 'Attendance request failed.'
    try {
      const details = await error.context?.json()
      if (typeof details?.error === 'string') {
        message = getPunchErrorMessage(details.error, details.code)
        if (
          typeof details?.request_id === 'string'
          && ['ATTENDANCE_SETUP_REQUIRED', 'ATTENDANCE_TEMPORARY_FAILURE', 'EVIDENCE_STORAGE_FAILED', 'FACE_VERIFICATION_UNAVAILABLE'].includes(details.code)
        ) {
          message = `${message} Reference: ${details.request_id}`
        }
      }
    } catch {
      // The response can already have been consumed by the Supabase client.
    }
    throw new Error(message)
  }
  if (data?.error) throw new Error(getPunchErrorMessage(data.error, data.code))
  return data
}

export default function PublicQrPunchPage() {
  const { qrToken: pathQrToken = '' } = useParams()
  const [searchParams, setSearchParams] = useSearchParams()
  const qrToken = pathQrToken || searchParams.get('qr') || ''
  const qrBranchId = searchParams.get('branch_id') || ''
  const videoRef = useRef(null)
  const streamRef = useRef(null)
  const [manualQrToken, setManualQrToken] = useState(qrToken)
  const [rememberedCode] = useState(() => window.localStorage.getItem('attendance_employee_code') || '')
  const [qrInfo, setQrInfo] = useState(null)
  const [qrInfoToken, setQrInfoToken] = useState('')
  const loadingInfo = qrInfoToken !== qrToken
  const visibleQrInfo = qrInfoToken === qrToken ? qrInfo : null
  const [employeeCode, setEmployeeCode] = useState(rememberedCode)
  const [pin, setPin] = useState('')
  const [rememberCode, setRememberCode] = useState(Boolean(rememberedCode))
  const [pendingAttempt, setPendingAttempt] = useState(null)
  const [cameraReady, setCameraReady] = useState(false)
  const [consent, setConsent] = useState(false)
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState('')
  const [success, setSuccess] = useState(null)
  const inAppBrowser = isInAppBrowser()

  useEffect(() => {
    setManualQrToken(qrToken)
  }, [qrToken, qrBranchId])

  useEffect(() => {
    let active = true
    if (!qrToken) {
      setQrInfo(null)
      setQrInfoToken('')
      setError('')
      return () => { active = false }
    }
    invokePunch({ action: 'info', qr_token: qrToken, branch_id: qrBranchId || undefined })
      .then((data) => {
        if (active) {
          setQrInfo(data?.available ? data : null)
          setQrInfoToken(qrToken)
          setError(data?.available ? '' : getPunchErrorMessage(data?.error || 'INVALID_QR'))
        }
      })
      .catch((loadError) => {
        if (active) {
          setError(getPunchErrorMessage(loadError.message))
          setQrInfo(null)
          setQrInfoToken(qrToken)
        }
      })
    return () => { active = false }
  }, [qrToken])

  useEffect(() => {
    let active = true
    if (!pendingAttempt?.requires_face || !videoRef.current) return undefined

    async function startCamera() {
      try {
        const stream = await navigator.mediaDevices.getUserMedia({
          video: { facingMode: 'user', width: { ideal: 720 }, height: { ideal: 720 } },
          audio: false,
        })
        if (!active) {
          stream.getTracks().forEach((track) => track.stop())
          return
        }
        streamRef.current = stream
        videoRef.current.srcObject = stream
        await videoRef.current.play()
        setCameraReady(true)
      } catch {
        if (active) setError('Camera access is required for this employee. Allow camera permission and try again.')
      }
    }

    startCamera()
    return () => {
      active = false
      streamRef.current?.getTracks().forEach((track) => track.stop())
      streamRef.current = null
      setCameraReady(false)
    }
  }, [pendingAttempt?.attempt_id, pendingAttempt?.requires_face])

  function rememberEmployeeCode(enabled, value = employeeCode) {
    setRememberCode(enabled)
    if (enabled && value.trim()) window.localStorage.setItem('attendance_employee_code', value.trim())
    else window.localStorage.removeItem('attendance_employee_code')
  }

  function submitQrToken(event) {
    event.preventDefault()
    const token = manualQrToken.trim().toLowerCase()
    if (!/^[a-f0-9]{64}$/.test(token)) {
      setError('Enter the complete 64-character QR token.')
      return
    }
    setError('')
    setSearchParams({ qr: token })
  }

  async function preparePunch(event) {
    event.preventDefault()
    setError('')
    setSuccess(null)
    if (!navigator.onLine) {
      setError(getPunchErrorMessage('OFFLINE_REQUIRED'))
      return
    }
    if (!/^[0-9]{4}$/.test(pin)) {
      setError('Enter your four-digit attendance PIN.')
      return
    }
    if (rememberCode && employeeCode.trim()) {
      window.localStorage.setItem('attendance_employee_code', employeeCode.trim())
    } else {
      window.localStorage.removeItem('attendance_employee_code')
    }
    setBusy(true)
    try {
      const location = await getCurrentLocation()
      const data = await invokePunch({
        action: 'prepare',
        mode: 'web_pin',
        qr_token: qrToken,
        branch_id: qrBranchId || undefined,
        employee_code: employeeCode.trim(),
        pin,
        latitude: location.latitude,
        longitude: location.longitude,
        request_id: crypto.randomUUID(),
      })
      setPin('')
      if (data.requires_face) {
        setConsent(false)
        setPendingAttempt(data)
      } else {
        setSuccess(data)
      }
    } catch (requestError) {
      setError(getPunchErrorMessage(requestError.message))
    } finally {
      setBusy(false)
    }
  }

  async function captureAndComplete() {
    setError('')
    setBusy(true)
    try {
      if (!consent) throw new Error('Confirm consent before taking a face verification photo.')
      if (!cameraReady || !videoRef.current) throw new Error('Wait for the camera preview before continuing.')
      const canvas = document.createElement('canvas')
      canvas.width = videoRef.current.videoWidth
      canvas.height = videoRef.current.videoHeight
      const context = canvas.getContext('2d')
      if (!context || canvas.width === 0 || canvas.height === 0) {
        throw new Error('The camera image is not ready. Try again.')
      }
      context.drawImage(videoRef.current, 0, 0, canvas.width, canvas.height)
      const image = canvas.toDataURL('image/jpeg', 0.82)
      const data = await invokePunch({
        action: 'complete',
        attempt_id: pendingAttempt.attempt_id,
        consent: true,
        image,
      })
      setSuccess(data)
      setPendingAttempt(null)
      setConsent(false)
    } catch (requestError) {
      setError(getPunchErrorMessage(requestError.message))
    } finally {
      setBusy(false)
    }
  }

  return (
    <main className="min-h-[100dvh] bg-slate-950 px-3 py-2 text-slate-100 sm:px-4 sm:py-8">
      <section className="mx-auto w-full max-w-md rounded-2xl border border-slate-800 bg-slate-900 p-3 shadow-xl sm:p-5">
        <p className="text-xs font-semibold uppercase tracking-widest text-cyan-400">Attendance Pro · Web QR</p>
        <h1 className="mt-1 text-xl font-bold sm:mt-2 sm:text-2xl">Attendance punch</h1>
        {loadingInfo ? (
          <p className="mt-5 text-sm text-slate-400">Checking QR and site...</p>
        ) : !visibleQrInfo ? (
          <div className="mt-5">
            {error && <p role="alert" className="rounded-lg border border-red-900 bg-red-950/40 p-4 text-sm text-red-200">{error}</p>}
            {!error && <p className="text-sm text-slate-400">Scan an attendance QR or enter its token to continue without signing in.</p>}
            <form onSubmit={submitQrToken} className="mt-4 space-y-3">
              <label className="block text-sm">Attendance QR token
                <input value={manualQrToken} onChange={(event) => setManualQrToken(event.target.value)} autoComplete="off" maxLength={64} className="mt-1 min-h-12 w-full rounded-lg border border-slate-700 bg-slate-950 px-3 py-2 text-sm" />
              </label>
              <button type="submit" className="min-h-12 w-full rounded-lg bg-cyan-500 px-4 py-3 font-semibold text-slate-950">Open QR punch</button>
            </form>
          </div>
        ) : (
          <>
            <div className="mt-3 rounded-lg border border-slate-800 bg-slate-950 p-3">
              <p className="font-semibold">{visibleQrInfo.company_name}</p>
              <p className="mt-1 text-sm text-slate-400">{visibleQrInfo.site_name}</p>
              <div className="mt-2 grid grid-cols-2 gap-2">
                <div className="min-w-0 rounded-md border border-slate-800 bg-slate-900 px-2 py-2">
                  <p className="text-[11px] font-semibold uppercase tracking-wide text-slate-400">Site GPS</p>
                  {Number.isFinite(visibleQrInfo.site_gps_lat)
                    && Number.isFinite(visibleQrInfo.site_gps_lng) ? (
                    <p className="mt-1 break-all font-mono text-xs text-slate-100">
                      {visibleQrInfo.site_gps_lat.toFixed(6)}, {visibleQrInfo.site_gps_lng.toFixed(6)}
                    </p>
                  ) : (
                    <p className="mt-1 text-xs text-slate-500">Not available</p>
                  )}
                </div>
                <div className="min-w-0 rounded-md border border-slate-800 bg-slate-900 px-2 py-2">
                  <p className="text-[11px] font-semibold uppercase tracking-wide text-slate-400">Punch action</p>
                  <p className="mt-1 text-xs text-cyan-300">
                    {visibleQrInfo.attendance_mode === 'CHECK_IN'
                      ? 'Check In'
                      : visibleQrInfo.attendance_mode === 'CHECK_OUT'
                        ? 'Check Out'
                        : 'Check In / Check Out'}
                  </p>
                </div>
              </div>
            </div>
            {inAppBrowser && (
              <aside className="mt-4 rounded-lg border border-amber-800 bg-amber-950/40 p-3 text-sm text-amber-100">
                Camera/GPS permission may be limited inside this app. Open the menu and choose <strong>Open in Chrome</strong> or <strong>Open in Safari</strong>, then try again.
              </aside>
            )}
            {error && <p role="alert" className="mt-4 rounded-lg border border-red-900 bg-red-950/40 p-3 text-sm text-red-200">{error}</p>}
            {success ? (
              <div role="status" className="mt-5 rounded-lg border border-emerald-800 bg-emerald-950/40 p-4">
                <h2 className="font-semibold text-emerald-300">Punch recorded</h2>
                <p className="mt-2 text-sm">{success.employee_name} · {success.event_type?.replace('_', ' ')}</p>
                <p className="mt-1 text-sm text-slate-300">{success.site_name || visibleQrInfo.site_name}</p>
                {success.occurred_at && <p className="mt-1 text-xs text-slate-400">{new Date(success.occurred_at).toLocaleString()}</p>}
              </div>
            ) : pendingAttempt ? (
              <div className="mt-5">
                <p className="text-sm text-slate-300">
                  {pendingAttempt.employee_name}: {pendingAttempt.event_type?.replace('_', ' ')} requires face identity and liveness verification.
                </p>
                <div className="relative mx-auto mt-3 aspect-[4/3] w-full max-w-sm overflow-hidden rounded-xl border border-slate-700 bg-black sm:mt-4" aria-label="Live face verification preview">
                  <video ref={videoRef} playsInline muted onCanPlay={() => setCameraReady(true)} className="h-full w-full object-contain" />
                  <div aria-hidden="true" className="pointer-events-none absolute left-1/2 top-1/2 h-[78%] w-[54%] -translate-x-1/2 -translate-y-1/2 rounded-[50%] border-2 border-dashed border-cyan-300/90 shadow-[0_0_0_999px_rgba(2,6,23,0.16)]" />
                  <span className="pointer-events-none absolute bottom-2 left-1/2 -translate-x-1/2 rounded-full bg-slate-950/75 px-3 py-1 text-xs text-white">Align face inside oval</span>
                </div>
                <label className="mt-4 flex items-start gap-2 rounded-lg border border-slate-700 bg-slate-900/70 p-3 text-xs leading-relaxed text-slate-200">
                  <input type="checkbox" checked={consent} onChange={(event) => setConsent(event.target.checked)} className="mt-0.5" />
                  <span><strong>Face verification consent:</strong> I agree to capture and process my selfie with the company’s configured provider to verify my identity and liveness for this attendance punch, under the company biometric policy.</span>
                </label>
                <button type="button" disabled={busy || !cameraReady || !consent} onClick={captureAndComplete} className="mt-4 min-h-12 w-full rounded-lg bg-cyan-500 px-4 py-3 font-semibold text-slate-950 disabled:opacity-50">
                  {busy ? 'Verifying...' : cameraReady ? 'Verify face and punch' : 'Starting camera...'}
                </button>
                <button type="button" disabled={busy} onClick={() => setPendingAttempt(null)} className="mt-2 min-h-11 w-full rounded-lg border border-slate-700 px-4 py-2 text-sm">
                  Cancel
                </button>
              </div>
            ) : (
              <form onSubmit={preparePunch} className="mt-3 space-y-2 sm:mt-5 sm:space-y-4">
                <div className="grid grid-cols-1 gap-3 min-[360px]:grid-cols-2">
                  <label className="block text-sm">Employee code or full name
                    <input value={employeeCode} onChange={(event) => {
                      setEmployeeCode(event.target.value)
                      if (rememberCode) rememberEmployeeCode(true, event.target.value)
                    }} autoComplete="username" required maxLength={100} className="mt-1 min-h-11 w-full rounded-lg border border-slate-700 bg-slate-950 px-3 py-2 text-base" />
                    <span className="mt-1 block text-xs text-slate-400">Exact code or name; list stays private.</span>
                  </label>
                  <label className="block text-sm">4-digit attendance PIN
                    <input value={pin} onChange={(event) => setPin(event.target.value.replace(/\D/g, '').slice(0, 4))} type="password" inputMode="numeric" autoComplete="off" pattern="[0-9]{4}" maxLength={4} required className="mt-1 min-h-11 w-full rounded-lg border border-slate-700 bg-slate-950 px-3 py-2 text-center text-2xl tracking-[0.5em]" />
                  </label>
                </div>
                <label className="flex items-center gap-2 text-sm text-slate-300">
                  <input type="checkbox" checked={rememberCode} onChange={(event) => rememberEmployeeCode(event.target.checked)} />
                  Remember employee code/name on this device (PIN is never saved)
                </label>
                <p className="text-xs text-slate-400">Fresh GPS is checked when you submit.</p>
                <button type="submit" disabled={busy} className="min-h-12 w-full rounded-lg bg-cyan-500 px-4 py-3 font-semibold text-slate-950 disabled:opacity-50">
                  {busy ? 'Checking attendance...' : visibleQrInfo.attendance_mode === 'CHECK_IN'
                    ? 'Check In'
                    : visibleQrInfo.attendance_mode === 'CHECK_OUT'
                      ? 'Check Out'
                      : 'Check In / Check Out'}
                </button>
              </form>
            )}
          </>
        )}
      </section>
    </main>
  )
}
