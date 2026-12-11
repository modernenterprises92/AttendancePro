import { useEffect, useRef, useState } from 'react'
import { useParams } from 'react-router-dom'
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
      ({ coords }) => resolve({ latitude: coords.latitude, longitude: coords.longitude }),
      (error) => reject(new Error(error.code === error.PERMISSION_DENIED
        ? 'Location permission is needed to punch attendance.'
        : 'Could not get a fresh GPS location. Move to an open area and try again.')),
      { enableHighAccuracy: true, maximumAge: 0, timeout: 20_000 },
    )
  })
}

async function invokePunch(body) {
  if (!supabase) throw new Error('Attendance service is not configured.')
  const { data, error } = await supabase.functions.invoke('web-qr-punch', { body })
  if (error) {
    let message = error.message || 'Attendance request failed.'
    try {
      const details = await error.context?.json()
      if (typeof details?.error === 'string') message = details.error
    } catch {
      // The response can already have been consumed by the Supabase client.
    }
    throw new Error(message)
  }
  if (data?.error) throw new Error(data.error)
  return data
}

export default function PublicQrPunchPage() {
  const { qrToken = '' } = useParams()
  const videoRef = useRef(null)
  const streamRef = useRef(null)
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
    let active = true
    invokePunch({ action: 'info', qr_token: qrToken })
      .then((data) => {
        if (active) {
          setQrInfo(data?.available ? data : null)
          setQrInfoToken(qrToken)
        }
      })
      .catch((loadError) => {
        if (active) {
          setError(loadError.message)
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

  async function preparePunch(event) {
    event.preventDefault()
    setError('')
    setSuccess(null)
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
      setError(requestError.message)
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
      setError(requestError.message)
    } finally {
      setBusy(false)
    }
  }

  return (
    <main className="min-h-[100dvh] bg-slate-950 px-4 py-8 text-slate-100">
      <section className="mx-auto w-full max-w-md rounded-2xl border border-slate-800 bg-slate-900 p-5 shadow-xl">
        <p className="text-xs font-semibold uppercase tracking-widest text-cyan-400">Attendance Pro · Web QR</p>
        <h1 className="mt-2 text-2xl font-bold">Attendance punch</h1>
        {loadingInfo ? (
          <p className="mt-5 text-sm text-slate-400">Checking QR and site...</p>
        ) : !visibleQrInfo ? (
          <div className="mt-5 rounded-lg border border-red-900 bg-red-950/40 p-4 text-sm text-red-200">
            {error || 'This attendance QR is unavailable. Ask your Company Admin for a current QR.'}
          </div>
        ) : (
          <>
            <div className="mt-4 rounded-lg border border-slate-800 bg-slate-950 p-3">
              <p className="font-semibold">{visibleQrInfo.company_name}</p>
              <p className="mt-1 text-sm text-slate-400">{visibleQrInfo.site_name}</p>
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
                <video ref={videoRef} playsInline muted className="mt-4 aspect-square w-full rounded-xl bg-black object-cover" />
                <label className="mt-4 flex items-start gap-2 text-xs text-slate-300">
                  <input type="checkbox" checked={consent} onChange={(event) => setConsent(event.target.checked)} />
                  I agree to capture and verify a selfie for this attendance punch under my company biometric policy.
                </label>
                <button type="button" disabled={busy || !cameraReady || !consent} onClick={captureAndComplete} className="mt-4 min-h-12 w-full rounded-lg bg-cyan-500 px-4 py-3 font-semibold text-slate-950 disabled:opacity-50">
                  {busy ? 'Verifying...' : cameraReady ? 'Verify face and punch' : 'Starting camera...'}
                </button>
                <button type="button" disabled={busy} onClick={() => setPendingAttempt(null)} className="mt-2 min-h-11 w-full rounded-lg border border-slate-700 px-4 py-2 text-sm">
                  Cancel
                </button>
              </div>
            ) : (
              <form onSubmit={preparePunch} className="mt-5 space-y-4">
                <label className="block text-sm">Employee code
                  <input value={employeeCode} onChange={(event) => {
                    setEmployeeCode(event.target.value)
                    if (rememberCode) rememberEmployeeCode(true, event.target.value)
                  }} autoComplete="username" required maxLength={50} className="mt-1 min-h-12 w-full rounded-lg border border-slate-700 bg-slate-950 px-3 py-2 text-base" />
                </label>
                <label className="block text-sm">4-digit attendance PIN
                  <input value={pin} onChange={(event) => setPin(event.target.value.replace(/\D/g, '').slice(0, 4))} type="password" inputMode="numeric" autoComplete="off" pattern="[0-9]{4}" maxLength={4} required className="mt-1 min-h-12 w-full rounded-lg border border-slate-700 bg-slate-950 px-3 py-2 text-center text-2xl tracking-[0.5em]" />
                </label>
                <label className="flex items-center gap-2 text-sm text-slate-300">
                  <input type="checkbox" checked={rememberCode} onChange={(event) => rememberEmployeeCode(event.target.checked)} />
                  Remember employee code on this device (PIN is never saved)
                </label>
                <p className="text-xs text-slate-400">Your current GPS location is checked when you submit. Keep this page open until your punch is confirmed.</p>
                <button type="submit" disabled={busy} className="min-h-12 w-full rounded-lg bg-cyan-500 px-4 py-3 font-semibold text-slate-950 disabled:opacity-50">
                  {busy ? 'Checking attendance...' : 'Continue'}
                </button>
              </form>
            )}
          </>
        )}
      </section>
    </main>
  )
}
