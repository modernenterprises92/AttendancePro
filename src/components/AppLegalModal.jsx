import { useEffect } from 'react'
import { createPortal } from 'react-dom'
import { APP_LEGAL_CONTENT } from '../data/appLegalContent'

export default function AppLegalModal({ legalKey, onClose }) {
  const content = APP_LEGAL_CONTENT[legalKey]

  useEffect(() => {
    if (!content) return undefined
    const previousOverflow = document.body.style.overflow
    document.body.style.overflow = 'hidden'
    function onKeyDown(event) {
      if (event.key === 'Escape') onClose()
    }
    window.addEventListener('keydown', onKeyDown)
    return () => {
      document.body.style.overflow = previousOverflow
      window.removeEventListener('keydown', onKeyDown)
    }
  }, [content, onClose])

  if (!content) return null

  return createPortal(
    <div className="fixed inset-0 z-[10000] h-[100dvh] w-screen bg-slate-950" role="presentation">
      <main role="dialog" aria-modal="true" aria-labelledby="app-legal-title" className="h-full w-full overflow-y-auto overscroll-contain bg-slate-950">
        <div className="sticky top-0 z-10 border-b border-slate-800 bg-slate-950 px-4 pb-3 pt-[calc(env(safe-area-inset-top)+0.75rem)]">
          <div className="mx-auto flex max-w-3xl items-start justify-between gap-3">
            <h1 id="app-legal-title" className="text-xl font-semibold text-slate-100 sm:text-2xl">{content.title}</h1>
            <button type="button" onClick={onClose} className="shrink-0 rounded-lg border border-slate-700 px-3 py-2 text-sm font-semibold text-slate-200">
              Close
            </button>
          </div>
        </div>
        <article className="mx-auto max-w-3xl space-y-4 px-4 py-5 pb-[calc(2rem+env(safe-area-inset-bottom))] text-sm leading-7 text-slate-300 sm:px-6 sm:py-7">
          {content.paragraphs.map((paragraph) => (
            <p key={paragraph}>{paragraph}</p>
          ))}
        </article>
      </main>
    </div>,
    document.body,
  )
}
