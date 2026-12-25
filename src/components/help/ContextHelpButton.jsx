import { useEffect, useState } from 'react'
import { createPortal } from 'react-dom'
import { getHelpSections, HELP_REGISTRY } from './HELP_REGISTRY'
import AppLegalModal from '../AppLegalModal'
import { APP_LEGAL_KEYS } from '../../data/appLegalContent'

export default function ContextHelpButton({
  registryKey,
  context = {},
  label = '? Guide',
  buttonClassName = 'rounded-lg border border-cyan-700 px-3 py-2 text-xs font-semibold text-cyan-300',
}) {
  const [open, setOpen] = useState(false)
  const [legalKey, setLegalKey] = useState(null)
  const entry = HELP_REGISTRY[registryKey]
  const sections = getHelpSections(registryKey, context)
  const recommendation = registryKey === 'qr-card'
    ? 'First confirm whether the card needs reprinting or token rotation. If the raw token is unavailable, rotate and print a replacement instead of relying on a hash-only card.'
    : registryKey === 'org-attendance'
      ? 'Start with active attendance and QR policies, then verify kiosk access and module controls before changing employee workflows.'
      : registryKey === 'org-employees'
        ? 'Confirm the active company and employee limit before adding or changing records, then review the employee profile and assigned access.'
        : registryKey === 'org-locations'
          ? 'Verify branch/site scope and geofence coordinates first, then review employee assignments and QR/location dependencies.'
          : 'Review the context and recommended section first, then follow the manual actions for this area.'

  useEffect(() => {
    if (!open) return undefined
    const previousOverflow = document.body.style.overflow
    document.body.style.overflow = 'hidden'
    function onKeyDown(event) {
      if (event.key === 'Escape') setOpen(false)
    }
    window.addEventListener('keydown', onKeyDown)
    return () => {
      document.body.style.overflow = previousOverflow
      window.removeEventListener('keydown', onKeyDown)
    }
  }, [open])

  return (
    <>
      <button type="button" onClick={() => setOpen(true)} className={buttonClassName} aria-haspopup="dialog">
        {label}
      </button>
      {open && createPortal(
        <div className="fixed left-0 top-0 z-[9999] h-[100dvh] w-screen bg-slate-950" role="presentation">
          <main role="dialog" aria-modal="true" aria-labelledby="context-help-title" className="h-full w-full overflow-y-auto overscroll-contain bg-slate-950">
            <div className="sticky top-0 z-10 border-b border-slate-800 bg-slate-950 px-4 pb-3 pt-[calc(env(safe-area-inset-top)+0.75rem)] backdrop-blur sm:px-6">
              <div className="mx-auto flex max-w-5xl items-start justify-between gap-3">
                <div>
                  <p className="text-xs font-semibold uppercase tracking-widest text-cyan-400">User Manual</p>
                  <h2 id="context-help-title" className="mt-1 text-xl font-semibold text-slate-100 sm:text-2xl">{entry?.title || 'Guide'}</h2>
                </div>
                <button type="button" onClick={() => setOpen(false)} className="shrink-0 rounded-md border border-slate-700 px-3 py-2 text-sm text-slate-300" aria-label="Close manual">Close</button>
              </div>
            </div>
            <div className="mx-auto max-w-5xl px-4 py-5 sm:px-6 sm:py-7">
              {context?.name && <p className="rounded-lg border border-slate-800 bg-slate-900 px-3 py-2 text-sm text-cyan-300">Context: {context.name}</p>}
              <aside className="mt-4 rounded-xl border border-cyan-800 bg-cyan-950/30 p-4 sm:p-5">
                <p className="text-xs font-semibold uppercase tracking-widest text-cyan-400">Recommended</p>
                <p className="mt-2 text-sm leading-6 text-cyan-100">{recommendation}</p>
              </aside>
              <div className="mt-5 grid gap-3 md:grid-cols-2">
                {sections.map((section) => (
                  <section key={section.id} className="rounded-xl border border-slate-800 bg-slate-900 p-4 sm:p-5">
                    <h3 className="text-lg font-semibold text-slate-100">{section.title}</h3>
                    <p className="mt-2 text-sm leading-6 text-slate-400">{section.body}</p>
                  </section>
                ))}
              </div>
              <section className="mt-5 rounded-xl border border-slate-800 bg-slate-900 p-4 sm:p-5">
                <h3 className="text-lg font-semibold text-slate-100">App information</h3>
                <div className="mt-3 grid gap-2 sm:grid-cols-3">
                  {APP_LEGAL_KEYS.map((item) => (
                    <button
                      key={item.key}
                      type="button"
                      onClick={() => setLegalKey(item.key)}
                      className="rounded-lg border border-cyan-800 px-3 py-2 text-left text-sm font-semibold text-cyan-300"
                    >
                      {item.label}
                    </button>
                  ))}
                </div>
              </section>
            </div>
          </main>
        </div>,
        document.body,
      )}
      <AppLegalModal legalKey={legalKey} onClose={() => setLegalKey(null)} />
    </>
  )
}
