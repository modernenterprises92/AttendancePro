import { useEffect, useState } from 'react'
import { useAuth } from '../../context/useAuth'
import { getPendingAttendanceEvents } from '../../lib/offlineAttendanceQueue'

export default function OfflineStatus({ compact = false }) {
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
      className={compact
        ? `print-hidden h-2.5 w-2.5 shrink-0 rounded-full ${online ? 'bg-emerald-400' : 'bg-amber-400'}`
        : `print-hidden shrink-0 whitespace-nowrap rounded-full border px-3 py-1.5 text-xs font-semibold ${
        online
          ? 'border-emerald-300 bg-emerald-50 text-emerald-700 dark:border-emerald-800 dark:bg-slate-950 dark:text-emerald-300'
          : 'border-amber-300 bg-amber-50 text-amber-700 dark:border-amber-800 dark:bg-amber-950 dark:text-amber-200'
      }`}
    >
      {compact ? <span className="sr-only">{online ? 'Online' : 'Offline'}</span> : (
        <>
          {online ? 'Online' : 'Offline'}{pendingCount ? ` · ${pendingCount} pending sync` : ''}
          {queueError ? ` · ${queueError}` : ''}
        </>
      )}
    </div>
  )
}
