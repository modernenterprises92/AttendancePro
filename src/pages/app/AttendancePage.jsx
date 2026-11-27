import { useCallback, useEffect, useState } from 'react'
import { supabase } from '../../lib/supabase'
import { useAuth } from '../../context/useAuth'
import OfflineStatus from '../../components/pwa/OfflineStatus'
import TeamAttendanceManager from '../../components/attendance/TeamAttendanceManager'
import {
  getPendingAttendanceEvents,
  markAttendanceEventSynced,
  queueOfflineAttendance,
} from '../../lib/offlineAttendanceQueue'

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
  const [error, setError] = useState('')
  const [busy, setBusy] = useState('')
  const [consent, setConsent] = useState(false)
  const [selfiePreview, setSelfiePreview] = useState('')
  const [selfieBlob, setSelfieBlob] = useState(null)
  const [syncMessage, setSyncMessage] = useState('')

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
    if (!navigator.onLine || !supabase || !user || !companyId) return undefined
    let active = true
    const replay = async () => {
      if (!active) return
      setSyncMessage('')
      try {
        const pending = await getPendingAttendanceEvents(user.id, companyId)
        for (const event of pending) {
          if (event.userId !== user.id || event.companyId !== companyId) continue
          const { error: rpcError } = await supabase.rpc('record_attendance_event', {
            p_company_id: event.companyId,
            p_event_type: event.eventType,
            p_idempotency_key: event.idempotencyKey,
            p_latitude: event.latitude,
            p_longitude: event.longitude,
            p_qr_token: event.qrToken,
          })
          if (rpcError) throw rpcError
          await markAttendanceEventSynced(event.idempotencyKey, user.id, companyId)
        }
        if (pending.length && active) setSyncMessage(`${pending.length} offline attendance event(s) synchronized.`)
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
  }, [companyId, user])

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
    const payload = {
      p_company_id: companyId,
      p_event_type: eventType,
      p_idempotency_key: idempotencyKey,
      p_latitude: location?.latitude ?? null,
      p_longitude: location?.longitude ?? null,
      p_qr_token: qrToken.trim() || null,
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
      }, user.id)
      setSyncMessage('Attendance saved offline as PENDING_SYNC.')
      setBusy('')
      return
    }
    const { error: rpcError } = await supabase.rpc('record_attendance_event', payload)
    if (rpcError) setError(rpcError.message)
    else await loadAttendance()
    setBusy('')
  }

  async function captureSelfie() {
    setError('')
    if (!consent) {
      setError('Explicit biometric consent is required.')
      return
    }
    if (!navigator.mediaDevices?.getUserMedia) {
      setError('Camera capture is not supported by this browser.')
      return
    }
    const stream = await navigator.mediaDevices.getUserMedia({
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
    stream.getTracks().forEach((track) => track.stop())
    const blob = await new Promise((resolve) => canvas.toBlob(resolve, 'image/jpeg', 0.85))
    if (!blob) {
      setError('Unable to capture selfie.')
      return
    }
    setSelfieBlob(blob)
    setSelfiePreview(URL.createObjectURL(blob))
  }

  async function submitSelfieVerification() {
    if (!todayRecord || !companyId || !selfieBlob) {
      setError('Capture a selfie and record attendance first.')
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
      setError(consentRecord.error.message)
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
    if (verification.error) setError(verification.error.message)
    else await loadAttendance()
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
      if (selfiePreview) URL.revokeObjectURL(selfiePreview)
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
            <input id="qrToken" value={qrToken} onChange={(event) => setQrToken(event.target.value)} className="w-full rounded-lg border border-slate-700 bg-slate-950 px-3 py-2.5" placeholder="Enter scanned QR token" />
            <p className="mt-2 text-xs text-slate-500">Your signed-in account identifies your employee profile; no employee ID entry is needed. QR scanning is not enabled here; this field accepts a token provided by your company.</p>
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
            Verification status: unavailable until a genuine GPS/QR/face provider is configured and validated.
          </p>
            </section>

        <section className="mt-6 rounded-xl border border-slate-800 bg-slate-900 p-5">
          <h2 className="text-xl font-semibold">Optional selfie verification</h2>
          <label className="mt-4 flex items-start gap-3 text-sm text-slate-300">
            <input type="checkbox" checked={consent} onChange={(event) => setConsent(event.target.checked)} className="mt-1" />
            <span>I explicitly consent to processing this selfie for attendance verification. It may be deleted according to the company retention policy.</span>
          </label>
          {selfiePreview && <img src={selfiePreview} alt="Captured selfie preview" className="mt-4 h-48 w-full rounded-lg object-contain bg-slate-950" />}
          <div className="mt-4 flex flex-wrap gap-3">
            <button type="button" onClick={captureSelfie} className="rounded-lg border border-slate-700 px-4 py-2.5 text-sm">Capture selfie</button>
            <button type="button" disabled={busy === 'SELFIE' || !selfieBlob} onClick={submitSelfieVerification} className="rounded-lg bg-cyan-500 px-4 py-2.5 text-sm font-semibold text-slate-950 disabled:opacity-50">
              {busy === 'SELFIE' ? 'Submitting...' : 'Submit verification'}
            </button>
            {todayRecord && (
              <button type="button" disabled={Boolean(busy)} onClick={withdrawSelfieConsent} className="rounded-lg border border-red-800 px-4 py-2.5 text-sm text-red-300 disabled:opacity-50">
                Delete stored selfie data
              </button>
            )}
          </div>
          <p className="mt-3 text-xs text-slate-500">No image is marked verified until a configured provider returns verified and liveness results.</p>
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
