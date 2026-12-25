import { useEffect, useState } from 'react'
import { getHelpSections, HELP_REGISTRY } from './HELP_REGISTRY'

export default function ContextHelpButton({
  registryKey,
  context = {},
  label = '? Guide',
  buttonClassName = 'rounded-lg border border-cyan-700 px-3 py-2 text-xs font-semibold text-cyan-300',
}) {
  const [open, setOpen] = useState(false)
  const entry = HELP_REGISTRY[registryKey]
  const sections = getHelpSections(registryKey, context)

  useEffect(() => {
    if (!open) return undefined
    function onKeyDown(event) {
      if (event.key === 'Escape') setOpen(false)
    }
    window.addEventListener('keydown', onKeyDown)
    return () => window.removeEventListener('keydown', onKeyDown)
  }, [open])

  return (
    <>
      <button type="button" onClick={() => setOpen(true)} className={buttonClassName} aria-haspopup="dialog">
        {label}
      </button>
      {open && (
        <div className="fixed inset-0 z-[70] flex justify-end bg-slate-950/70" role="presentation" onMouseDown={(event) => {
          if (event.target === event.currentTarget) setOpen(false)
        }}>
          <aside role="dialog" aria-modal="true" aria-labelledby="context-help-title" className="h-full w-full max-w-md overflow-y-auto border-l border-slate-700 bg-slate-950 p-5 shadow-2xl">
            <div className="flex items-start justify-between gap-3">
              <div>
                <p className="text-xs font-semibold uppercase tracking-widest text-cyan-400">User Manual</p>
                <h2 id="context-help-title" className="mt-1 text-xl font-semibold text-slate-100">{entry?.title || 'Guide'}</h2>
              </div>
              <button type="button" onClick={() => setOpen(false)} className="rounded-md border border-slate-700 px-2 py-1 text-sm text-slate-300" aria-label="Close manual">Close</button>
            </div>
            {context?.name && <p className="mt-3 rounded-lg border border-slate-800 bg-slate-900 px-3 py-2 text-sm text-cyan-300">Context: {context.name}</p>}
            <div className="mt-5 space-y-3">
              {sections.map((section) => (
                <section key={section.id} className="rounded-lg border border-slate-800 bg-slate-900 p-3">
                  <h3 className="font-semibold text-slate-100">{section.title}</h3>
                  <p className="mt-1 text-sm leading-6 text-slate-400">{section.body}</p>
                </section>
              ))}
            </div>
          </aside>
        </div>
      )}
    </>
  )
}
