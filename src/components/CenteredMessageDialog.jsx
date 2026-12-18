import { useEffect } from 'react'

export default function CenteredMessageDialog({ message, title, variant = 'error', onClose }) {
  const isError = variant === 'error'

  useEffect(() => {
    if (!message) return undefined
    if (!isError) {
      const timeout = window.setTimeout(() => onClose?.(), 4500)
      return () => window.clearTimeout(timeout)
    }

    const handleKeyDown = (event) => {
      if (event.key === 'Escape') onClose?.()
    }
    window.addEventListener('keydown', handleKeyDown)
    return () => window.removeEventListener('keydown', handleKeyDown)
  }, [isError, message, onClose])

  if (!message) return null

  if (!isError) {
    return (
      <div
        role="status"
        aria-live="polite"
        className="print-hidden fixed right-4 top-[calc(1rem+env(safe-area-inset-top))] z-[70] w-[calc(100%-2rem)] max-w-md rounded-xl border border-emerald-700 bg-slate-900 p-4 text-slate-100 shadow-2xl"
      >
        <div className="flex items-start justify-between gap-3">
          <div className="min-w-0">
            <h2 className="font-semibold text-emerald-300">{title || 'Success'}</h2>
            <p className="mt-1 break-words text-sm text-slate-200">{message}</p>
          </div>
          <button type="button" aria-label="Dismiss notification" onClick={onClose} className="min-h-10 shrink-0 rounded-md border border-slate-700 px-2 py-1 text-sm">
            ✕
          </button>
        </div>
      </div>
    )
  }

  return (
    <div
      className="fixed inset-0 z-[70] flex items-center justify-center overflow-y-auto bg-black/70 p-4"
      onMouseDown={(event) => {
        if (event.target === event.currentTarget) onClose?.()
      }}
    >
      <section
        role={isError ? 'alertdialog' : 'dialog'}
        aria-modal="true"
        aria-labelledby="centered-message-title"
        aria-describedby="centered-message-content"
        aria-live={isError ? 'assertive' : 'polite'}
        className={`my-auto max-h-[calc(100dvh-2rem)] w-full max-w-md overflow-y-auto rounded-xl border bg-slate-900 p-5 shadow-2xl ${isError ? 'border-red-800' : 'border-emerald-800'}`}
      >
        <div className="sticky top-0 flex items-start justify-between gap-3 bg-slate-900">
          <h2 id="centered-message-title" className={`text-lg font-semibold ${isError ? 'text-red-300' : 'text-emerald-300'}`}>
            {title || 'Error'}
          </h2>
          <button type="button" aria-label="Close dialog" onClick={onClose} className="min-h-10 shrink-0 rounded-md border border-slate-700 px-2 py-1 text-sm">
            ✕
          </button>
        </div>
        <p id="centered-message-content" className="mt-3 break-words text-sm text-slate-200">{message}</p>
        <button
          type="button"
          autoFocus
          onClick={onClose}
          className={`mt-5 min-h-11 rounded-lg px-4 py-2 text-sm font-semibold text-white ${isError ? 'bg-red-700 hover:bg-red-600' : 'bg-emerald-700 hover:bg-emerald-600'}`}
        >
          Close
        </button>
      </section>
    </div>
  )
}
