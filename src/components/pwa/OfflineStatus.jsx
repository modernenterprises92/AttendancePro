import { useEffect, useState } from 'react'
import { useAuth } from '../../context/useAuth'
import { getPendingAttendanceEvents } from '../../lib/offlineAttendanceQueue'

export default function OfflineStatus() {
  const { activeMembership, user } = useAuth()
  const companyId = activeMembership?.company_id
  const [online, setOnline] = useState(navigator.onLine)
  const [pendingCount, setPendingCount] = useState(0)
  const [queueError, setQueueError] = useState('')

  useEffect(() => {
    let active = true
    const handleOnline = () => setOnline(true)
    const handleOffline = () => setOnline(false)
    window.addEventListener('online', handleOnline)
    window.addEventListener('offline', handleOffline)
    const pendingEvents = user && companyId
      ? getPendingAttendanceEvents(user.id, companyId)
      : Promise.resolve([])
    pendingEvents
      .then((events) => {
        if (!active) return
        setPendingCount(events.length)
        setQueueError('')
      })
      .catch((error) => {
        if (active) setQueueError(error.message || 'Unable to read offline attendance queue.')
      })
    return () => {
      active = false
      window.removeEventListener('online', handleOnline)
      window.removeEventListener('offline', handleOffline)
    }
  }, [user, companyId])

  return (
    <div
      role="status"
      className={`print-hidden fixed bottom-[calc(1rem+env(safe-area-inset-bottom))] left-1/2 z-50 -translate-x-1/2 rounded-full border px-4 py-2 text-xs font-semibold shadow-xl ${
        online
          ? 'border-emerald-800 bg-slate-950 text-emerald-300'
          : 'border-amber-800 bg-amber-950 text-amber-200'
      }`}
    >
      {online ? 'Online' : 'Offline'}{pendingCount ? ` · ${pendingCount} pending sync` : ''}
      {queueError ? ` · ${queueError}` : ''}
    </div>
  )
}
