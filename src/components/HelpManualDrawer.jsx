import { useEffect, useMemo, useState } from 'react'
import { getManualEntry, manualRegistry } from '../help/manualRegistry'

const metadataLabels = {
  qrName: 'QR name',
  qrId: 'QR ID',
  status: 'Status',
  scope: 'Scope',
  location: 'Location / mode',
  gps: 'GPS',
  validFrom: 'Valid from',
  validUntil: 'Valid until',
  usage: 'Usage',
}

function entrySearchText(entry) {
  return [
    entry.title,
    entry.summary,
    ...entry.sections.flatMap((section) => [section.title, ...section.items.flatMap((item) => [item.name, item.description])]),
    ...entry.notes,
    ...entry.troubleshooting,
  ].join(' ').toLowerCase()
}

export function HelpManualDrawer({ isOpen, contextKey, metadata, onClose, onSelectContext }) {
  const [query, setQuery] = useState('')
  const activeEntry = getManualEntry(contextKey)
  const filteredEntries = useMemo(() => {
    const searchTerm = query.trim().toLowerCase()
    return searchTerm
      ? manualRegistry.filter((entry) => entrySearchText(entry).includes(searchTerm))
      : manualRegistry
  }, [query])

  useEffect(() => {
    if (!isOpen) return undefined
    function onKeyDown(event) {
      if (event.key === 'Escape') onClose()
    }
    window.addEventListener('keydown', onKeyDown)
    return () => window.removeEventListener('keydown', onKeyDown)
  }, [isOpen, onClose])

  useEffect(() => {
    if (isOpen) setQuery('')
  }, [contextKey, isOpen])

  if (!isOpen) return null

  return (
    <div className="print-hidden fixed inset-0 z-[70] flex justify-end">
      <button type="button" aria-label="Close user manual" onClick={onClose} className="absolute inset-0 cursor-default bg-slate-950/65 backdrop-blur-[1px]" />
      <aside
        role="dialog"
        aria-modal="true"
        aria-labelledby="help-manual-title"
        className="relative flex h-full w-full max-w-xl flex-col border-l border-slate-700 bg-slate-950 text-slate-100 shadow-2xl"
      >
        <header className="flex items-start justify-between gap-4 border-b border-slate-800 px-5 py-4">
          <div>
            <p className="text-xs font-semibold uppercase tracking-widest text-cyan-400">Attendance Pro</p>
            <h2 id="help-manual-title" className="mt-1 text-xl font-bold">Help &amp; guide</h2>
          </div>
          <button type="button" onClick={onClose} className="rounded-lg border border-slate-700 px-3 py-1.5 text-sm text-slate-300 hover:bg-slate-900">Close</button>
        </header>

        <div className="border-b border-slate-800 p-4">
          <label className="block text-xs font-semibold uppercase tracking-wide text-slate-400" htmlFor="manual-search">Find an answer</label>
          <input
            id="manual-search"
            type="search"
            value={query}
            onChange={(event) => setQuery(event.target.value)}
            placeholder="Try “QR”, “GPS”, “employee email” or “face check”"
            className="mt-2 w-full rounded-lg border border-slate-700 bg-slate-900 px-3 py-2.5 text-sm text-slate-100 placeholder:text-slate-500 focus:border-cyan-500 focus:outline-none"
          />
          <div className="mt-3 flex flex-wrap gap-2" aria-label="Manual sections">
            {filteredEntries.map((entry) => (
              <button
                key={entry.key}
                type="button"
                onClick={() => onSelectContext(entry.key)}
                aria-current={contextKey === entry.key ? 'page' : undefined}
                className={`rounded-full border px-3 py-1.5 text-xs font-medium ${contextKey === entry.key ? 'border-cyan-500 bg-cyan-950 text-cyan-200' : 'border-slate-700 text-slate-300 hover:bg-slate-900'}`}
              >
                {entry.title}
              </button>
            ))}
            {filteredEntries.length === 0 && <p className="text-sm text-slate-400">No guide sections match this search.</p>}
          </div>
        </div>

        <div className="min-h-0 flex-1 overflow-y-auto p-5">
          {!activeEntry ? (
            <div className="rounded-xl border border-slate-800 bg-slate-900/60 p-4">
              <h3 className="font-semibold">Choose a guide</h3>
              <p className="mt-2 text-sm text-slate-400">Search the manual or select a guide above to view page-specific steps and troubleshooting.</p>
            </div>
          ) : (
            <article>
              <p className="text-xs font-semibold uppercase tracking-widest text-cyan-400">For this page or card</p>
              <h3 className="mt-1 text-2xl font-bold">{activeEntry.title}</h3>
              <p className="mt-2 text-sm leading-6 text-slate-300">{activeEntry.summary}</p>

              {metadata && (
                <section aria-label="Live non-sensitive card details" className="mt-5 rounded-xl border border-cyan-900 bg-cyan-950/20 p-4">
                  <h4 className="text-sm font-semibold text-cyan-200">Live card details</h4>
                  <dl className="mt-3 grid gap-x-4 gap-y-2 sm:grid-cols-2">
                    {Object.entries(metadata).map(([field, value]) => (
                      <div key={field} className="min-w-0">
                        <dt className="text-xs text-slate-500">{metadataLabels[field] || field}</dt>
                        <dd className="break-words text-sm text-slate-200">{value || '—'}</dd>
                      </div>
                    ))}
                  </dl>
                </section>
              )}

              {activeEntry.sections.map((section) => (
                <section key={section.title} className="mt-6">
                  <h4 className="text-lg font-semibold">{section.title}</h4>
                  <dl className="mt-3 space-y-3">
                    {section.items.map((item) => (
                      <div key={item.name} className="rounded-lg border border-slate-800 bg-slate-900/50 p-3">
                        <dt className="font-semibold text-slate-100">{item.name}</dt>
                        <dd className="mt-1 text-sm leading-5 text-slate-400">{item.description}</dd>
                      </div>
                    ))}
                  </dl>
                </section>
              ))}

              <section className="mt-6">
                <h4 className="text-lg font-semibold">Helpful reminders</h4>
                <ul className="mt-2 list-disc space-y-2 pl-5 text-sm leading-5 text-slate-300">
                  {activeEntry.notes.map((note) => <li key={note}>{note}</li>)}
                </ul>
              </section>

              <section className="mt-6 rounded-xl border border-amber-900/70 bg-amber-950/20 p-4">
                <h4 className="font-semibold text-amber-200">If something goes wrong</h4>
                <ul className="mt-2 list-disc space-y-2 pl-5 text-sm leading-5 text-amber-100/80">
                  {activeEntry.troubleshooting.map((note) => <li key={note}>{note}</li>)}
                </ul>
              </section>
            </article>
          )}
        </div>
      </aside>
    </div>
  )
}
