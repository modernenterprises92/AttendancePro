import { createContext, useCallback, useContext, useEffect, useMemo, useState } from 'react'
import { useLocation } from 'react-router-dom'
import { HelpManualDrawer } from './HelpManualDrawer'

const HelpManualContext = createContext(null)

function routeContext(pathname) {
  if (pathname === '/app/company/organization') return 'employees'
  if (pathname === '/app/attendance') return 'face-enrollment'
  if (pathname === '/qr-punch' || pathname.startsWith('/q/')) return 'public-punch'
  return null
}

function sanitizeMetadata(metadata) {
  if (!metadata || typeof metadata !== 'object') return null
  const allowedFields = ['qrName', 'qrId', 'status', 'scope', 'location', 'gps', 'validFrom', 'validUntil', 'usage']
  const safeMetadata = {}
  allowedFields.forEach((field) => {
    const value = metadata[field]
    if (typeof value === 'string' || typeof value === 'number') {
      safeMetadata[field] = String(value).slice(0, 180)
    }
  })
  return Object.keys(safeMetadata).length ? safeMetadata : null
}

export function HelpManualProvider({ children }) {
  const location = useLocation()
  const [contextKey, setContextKey] = useState(() => routeContext(location.pathname))
  const [metadata, setMetadata] = useState(null)
  const [isOpen, setIsOpen] = useState(false)

  useEffect(() => {
    setContextKey(routeContext(location.pathname))
    setMetadata(null)
  }, [location.pathname])

  const setActiveContext = useCallback((nextContextKey, nextMetadata = null) => {
    setContextKey(nextContextKey)
    setMetadata(sanitizeMetadata(nextMetadata))
  }, [])

  const openManual = useCallback((nextContextKey = contextKey, nextMetadata = null) => {
    setContextKey(nextContextKey)
    setMetadata(sanitizeMetadata(nextMetadata))
    setIsOpen(true)
  }, [contextKey])

  const closeManual = useCallback(() => setIsOpen(false), [])

  const value = useMemo(() => ({
    contextKey,
    setActiveContext,
    openManual,
    closeManual,
  }), [closeManual, contextKey, openManual, setActiveContext])

  return (
    <HelpManualContext.Provider value={value}>
      {children}
      <button
        type="button"
        onClick={() => openManual()}
        aria-label="Open user manual"
        className="print-hidden fixed bottom-[max(1rem,env(safe-area-inset-bottom))] right-4 z-[60] inline-flex items-center gap-2 rounded-full border border-cyan-700 bg-slate-950 px-4 py-2.5 text-sm font-semibold text-cyan-200 shadow-xl transition hover:bg-slate-900 focus:outline-none focus:ring-2 focus:ring-cyan-400"
      >
        <span aria-hidden="true" className="flex h-5 w-5 items-center justify-center rounded-full border border-cyan-400 font-bold">?</span>
        Help
      </button>
      <HelpManualDrawer
        isOpen={isOpen}
        contextKey={contextKey}
        metadata={metadata}
        onClose={closeManual}
        onSelectContext={openManual}
      />
    </HelpManualContext.Provider>
  )
}

export function useHelpManual() {
  const context = useContext(HelpManualContext)
  if (!context) throw new Error('useHelpManual must be used within HelpManualProvider')
  return context
}

export function ManualHelpButton({ contextKey, metadata, className = '' }) {
  const { openManual } = useHelpManual()
  return (
    <button
      type="button"
      onClick={() => openManual(contextKey, metadata)}
      aria-label="Open help for this section"
      title="Open help for this section"
      className={`inline-flex min-h-8 items-center gap-1.5 rounded-lg border border-cyan-800 px-2.5 py-1.5 text-xs font-semibold text-cyan-300 transition hover:bg-cyan-950/50 focus:outline-none focus:ring-2 focus:ring-cyan-400 ${className}`}
    >
      <span aria-hidden="true" className="flex h-4 w-4 items-center justify-center rounded-full border border-cyan-500 font-bold">?</span>
      Help
    </button>
  )
}
