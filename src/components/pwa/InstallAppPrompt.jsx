import { useEffect, useState } from 'react'

function isIosDevice() {
  const { userAgent, platform, maxTouchPoints } = window.navigator
  return /iPad|iPhone|iPod/.test(userAgent) || (platform === 'MacIntel' && maxTouchPoints > 1)
}

function isRunningStandalone() {
  return window.matchMedia('(display-mode: standalone)').matches || window.navigator.standalone === true
}

export default function InstallAppPrompt() {
  const [deferredPrompt, setDeferredPrompt] = useState(null)
  const [standalone, setStandalone] = useState(isRunningStandalone)
  const [dismissed, setDismissed] = useState(false)
  const [installed, setInstalled] = useState(false)
  const showIosInstructions = isIosDevice()

  useEffect(() => {
    const displayMode = window.matchMedia('(display-mode: standalone)')
    const handleDisplayModeChange = () => setStandalone(isRunningStandalone())
    const handleBeforeInstallPrompt = (event) => {
      event.preventDefault()
      setDeferredPrompt(event)
    }
    const handleAppInstalled = () => {
      setInstalled(true)
      setDeferredPrompt(null)
    }

    displayMode.addEventListener('change', handleDisplayModeChange)
    window.addEventListener('beforeinstallprompt', handleBeforeInstallPrompt)
    window.addEventListener('appinstalled', handleAppInstalled)

    return () => {
      displayMode.removeEventListener('change', handleDisplayModeChange)
      window.removeEventListener('beforeinstallprompt', handleBeforeInstallPrompt)
      window.removeEventListener('appinstalled', handleAppInstalled)
    }
  }, [])

  if (standalone || installed || dismissed || (!deferredPrompt && !showIosInstructions)) {
    return null
  }

  const installApp = async () => {
    if (!deferredPrompt) return

    const promptEvent = deferredPrompt
    setDeferredPrompt(null)
    await promptEvent.prompt()
    await promptEvent.userChoice
  }

  return (
    <aside
      role="status"
      className="install-app-prompt fixed inset-x-3 z-[70] mx-auto flex max-w-xl items-center justify-between gap-3 rounded-xl border border-slate-700 bg-slate-900 px-4 pt-3 text-sm text-slate-100 shadow-xl"
      aria-label="Install Attendance Pro"
    >
      {showIosInstructions ? (
        <p className="min-w-0 flex-1">Install App: Tap Share ⎋ → Add to Home Screen.</p>
      ) : (
        <>
          <p className="min-w-0 flex-1">Install Attendance Pro for a full-screen app experience.</p>
          <button
            type="button"
            onClick={installApp}
            className="shrink-0 rounded-lg bg-cyan-600 px-3 py-2 font-semibold text-white hover:bg-cyan-500"
          >
            Install App
          </button>
        </>
      )}
      <button
        type="button"
        onClick={() => setDismissed(true)}
        className="shrink-0 rounded-lg px-2 py-2 text-slate-300 hover:bg-slate-800"
        aria-label="Dismiss install prompt"
      >
        ×
      </button>
    </aside>
  )
}
