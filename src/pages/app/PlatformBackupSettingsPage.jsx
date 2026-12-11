import { useCallback, useEffect, useState } from 'react'
import { useSearchParams } from 'react-router-dom'
import { supabase } from '../../lib/supabase'
import { getSupabaseFunctionErrorDetails } from '../../lib/functionError'

const statusLabels = {
  NOT_CONNECTED: 'Not Connected',
  CONNECTED: 'Connected',
  CONNECTION_FAILED: 'Connection Failed',
  TOKEN_EXPIRED: 'Token Expired',
  DISCONNECTED: 'Disconnected',
}

const callbackMessages = {
  connected: { type: 'success', text: 'Google Drive connected and the private backup folder was verified.' },
  denied: { type: 'error', text: 'Google Drive permission was not granted.' },
  failed: { type: 'error', text: 'Google Drive connection failed. Check the server configuration and try again.' },
}

function formatDate(value) {
  if (!value) return 'Not available'
  const date = new Date(value)
  return Number.isNaN(date.getTime()) ? 'Not available' : date.toLocaleString()
}

async function getDriveFunctionErrorMessage(error, fallback) {
  const details = await getSupabaseFunctionErrorDetails(error)
  if (typeof details?.error === 'string' && details.error.trim()) {
    const code = typeof details.code === 'string' ? ` (${details.code})` : ''
    return `${details.error}${code}`
  }
  if (/non-2xx status code/i.test(error?.message ?? '')) {
    return `${fallback} Check Supabase Edge Function logs for google-drive-oauth.`
  }
  return error?.message || fallback
}

export default function PlatformBackupSettingsPage() {
  const [searchParams] = useSearchParams()
  const [connection, setConnection] = useState(null)
  const [error, setError] = useState('')
  const [notice, setNotice] = useState('')
  const [busyAction, setBusyAction] = useState('')

  const loadConnection = useCallback(async () => {
    setError('')
    const { data, error: invokeError } = await supabase.functions.invoke('google-drive-oauth', {
      body: { action: 'status' },
    })
    if (invokeError) {
      setError(await getDriveFunctionErrorMessage(
        invokeError,
        'Unable to load Google Drive connection status.',
      ))
      return
    }
    if (data?.error) {
      setError(data.error)
      return
    }
    setConnection(data?.connection ?? { status: 'NOT_CONNECTED' })
  }, [])

  useEffect(() => {
    const callbackResult = searchParams.get('google_drive')
    if (callbackResult && callbackMessages[callbackResult]) {
      const callbackMessage = callbackMessages[callbackResult]
      if (callbackMessage.type === 'success') setNotice(callbackMessage.text)
      else setError(callbackMessage.text)
    }
    void loadConnection()
  }, [loadConnection, searchParams])

  async function runAction(action) {
    setBusyAction(action)
    setError('')
    setNotice('')
    const { data, error: invokeError } = await supabase.functions.invoke('google-drive-oauth', {
      body: { action },
    })
    setBusyAction('')

    if (invokeError) {
      setError(await getDriveFunctionErrorMessage(
        invokeError,
        `Unable to ${action} Google Drive.`,
      ))
      return
    }
    if (data?.error) {
      setError(data.error)
      return
    }

    if (action === 'start') {
      if (typeof data?.authorization_url !== 'string') {
        setError('The server did not return a Google authorization URL.')
        return
      }
      window.location.assign(data.authorization_url)
      return
    }
    if (action === 'test') {
      setNotice('Connection verified. The private folder was accessible and the temporary test file was removed.')
    }
    if (action === 'disconnect') {
      setNotice(data?.warning || 'Google Drive was disconnected and local credentials were removed.')
    }
    await loadConnection()
  }

  async function disconnect() {
    if (!window.confirm('Disconnect the platform Google Drive account? This revokes access and removes the stored local token.')) return
    await runAction('disconnect')
  }

  const currentStatus = connection?.status ?? 'NOT_CONNECTED'
  const connected = currentStatus === 'CONNECTED'
  const statusLabel = busyAction === 'start' ? 'Connecting' : (statusLabels[currentStatus] ?? 'Connection Failed')

  return (
    <main className="min-h-screen bg-slate-950 px-4 py-8 text-slate-100">
      <div className="mx-auto max-w-4xl">
        <p className="text-sm font-semibold uppercase tracking-widest text-cyan-400">Platform administration</p>
        <h1 className="mt-2 text-3xl font-bold">Backup settings</h1>
        <p className="mt-2 text-sm text-slate-400">
          Manage the platform Google Drive connection. This setting does not schedule or run backups.
        </p>

        {error && <div role="alert" className="mt-5 rounded-lg border border-red-800 bg-red-950/40 p-3 text-sm text-red-200">{error}</div>}
        {notice && <div role="status" className="mt-5 rounded-lg border border-emerald-800 bg-emerald-950/40 p-3 text-sm text-emerald-200">{notice}</div>}

        <section className="mt-6 rounded-xl border border-slate-800 bg-slate-900 p-5 sm:p-6">
          <div className="flex flex-wrap items-start justify-between gap-4">
            <div>
              <h2 className="text-xl font-semibold">Google Drive</h2>
              <p className="mt-1 text-sm text-slate-400">Private app folder: AttendancePro_Backups</p>
            </div>
            <span className={`rounded-full px-3 py-1 text-sm font-semibold ${
              connected
                ? 'bg-emerald-950 text-emerald-300'
                : currentStatus === 'TOKEN_EXPIRED' || currentStatus === 'CONNECTION_FAILED'
                  ? 'bg-amber-950 text-amber-300'
                  : 'bg-slate-800 text-slate-300'
            }`}>
              {statusLabel}
            </span>
          </div>

          <dl className="mt-6 grid gap-4 border-t border-slate-800 pt-5 sm:grid-cols-2">
            <div>
              <dt className="text-xs font-semibold uppercase tracking-wide text-slate-500">Connected account</dt>
              <dd className="mt-1 break-all text-sm">{connected ? connection?.connected_email : '—'}</dd>
            </div>
            <div>
              <dt className="text-xs font-semibold uppercase tracking-wide text-slate-500">Backup folder</dt>
              <dd className="mt-1 text-sm">{connected ? connection?.folder_name : '—'}</dd>
            </div>
            <div>
              <dt className="text-xs font-semibold uppercase tracking-wide text-slate-500">Connection date</dt>
              <dd className="mt-1 text-sm">{connected ? formatDate(connection?.connected_at) : '—'}</dd>
            </div>
            <div>
              <dt className="text-xs font-semibold uppercase tracking-wide text-slate-500">Last verification</dt>
              <dd className="mt-1 text-sm">{connected ? formatDate(connection?.last_verified_at) : '—'}</dd>
            </div>
          </dl>

          <div className="mt-6 flex flex-wrap gap-3 border-t border-slate-800 pt-5">
            <button
              type="button"
              onClick={() => void runAction('start')}
              disabled={Boolean(busyAction)}
              className="rounded-lg bg-cyan-500 px-4 py-2.5 text-sm font-semibold text-slate-950 hover:bg-cyan-400 disabled:cursor-not-allowed disabled:opacity-50"
            >
              {connected || currentStatus === 'TOKEN_EXPIRED' ? 'Reconnect Google Drive' : 'Connect Google Drive'}
            </button>
            <button
              type="button"
              onClick={() => void runAction('test')}
              disabled={Boolean(busyAction) || !connected}
              className="rounded-lg border border-slate-700 px-4 py-2.5 text-sm font-semibold hover:bg-slate-800 disabled:cursor-not-allowed disabled:opacity-50"
            >
              {busyAction === 'test' ? 'Testing…' : 'Test Connection'}
            </button>
            <button
              type="button"
              onClick={() => void disconnect()}
              disabled={Boolean(busyAction) || !connected}
              className="rounded-lg border border-red-900 px-4 py-2.5 text-sm font-semibold text-red-300 hover:bg-red-950/60 disabled:cursor-not-allowed disabled:opacity-50"
            >
              Disconnect Google Drive
            </button>
          </div>
        </section>
      </div>
    </main>
  )
}
