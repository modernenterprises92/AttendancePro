import { useState } from 'react'
import {
  coordinatesFromMapPoint,
  isValidCoordinates,
  mapPointFromCoordinates,
} from '../lib/locationCoordinates'

export default function LocationPicker({
  latitude,
  longitude,
  accuracy = null,
  onLocationChange,
}) {
  const [source, setSource] = useState('device')
  const [locating, setLocating] = useState(false)
  const [error, setError] = useState('')
  const validCoordinates = latitude !== '' && longitude !== ''
    && isValidCoordinates(Number(latitude), Number(longitude))
  const point = validCoordinates
    ? mapPointFromCoordinates(Number(latitude), Number(longitude))
    : null

  function useDeviceLocation() {
    setError('')
    if (!navigator.geolocation) {
      setError('Location access is unavailable in this browser. You can pick the site coordinates instead.')
      return
    }

    setLocating(true)
    navigator.geolocation.getCurrentPosition(
      ({ coords }) => {
        if (!isValidCoordinates(coords.latitude, coords.longitude)
          || !Number.isFinite(coords.accuracy)
          || coords.accuracy <= 0) {
          setError('The device returned invalid coordinates. Try again or pick the coordinates.')
        } else {
          onLocationChange({
            latitude: coords.latitude.toFixed(6),
            longitude: coords.longitude.toFixed(6),
            accuracy: coords.accuracy,
            source: 'device',
          })
        }
        setLocating(false)
      },
      (locationError) => {
        const message = locationError.code === locationError.PERMISSION_DENIED
          ? 'Location permission was denied. Allow location access in browser settings and try again.'
          : locationError.code === locationError.POSITION_UNAVAILABLE
            ? 'The device could not determine its location. Check GPS/location services and try again.'
            : 'Location lookup timed out. Move to an open area and try again.'
        setError(message)
        setLocating(false)
      },
      { enableHighAccuracy: true, maximumAge: 0, timeout: 20_000 },
    )
  }

  function pickMapPoint(event) {
    const bounds = event.currentTarget.getBoundingClientRect()
    if (!bounds.width || !bounds.height) return
    const coordinates = coordinatesFromMapPoint(
      (event.clientX - bounds.left) / bounds.width,
      (event.clientY - bounds.top) / bounds.height,
    )
    if (!coordinates) return
    setError('')
    onLocationChange({
      latitude: coordinates.latitude.toFixed(6),
      longitude: coordinates.longitude.toFixed(6),
      accuracy: null,
      source: 'picker',
    })
  }

  function nudgePin(event) {
    if (!point || !['ArrowUp', 'ArrowDown', 'ArrowLeft', 'ArrowRight'].includes(event.key)) return
    event.preventDefault()
    const next = {
      latitude: Number(latitude),
      longitude: Number(longitude),
    }
    if (event.key === 'ArrowUp') next.latitude = Math.min(90, next.latitude + 0.1)
    if (event.key === 'ArrowDown') next.latitude = Math.max(-90, next.latitude - 0.1)
    if (event.key === 'ArrowRight') next.longitude = Math.min(180, next.longitude + 0.1)
    if (event.key === 'ArrowLeft') next.longitude = Math.max(-180, next.longitude - 0.1)
    onLocationChange({
      latitude: next.latitude.toFixed(6),
      longitude: next.longitude.toFixed(6),
      accuracy: null,
      source: 'picker',
    })
  }

  return (
    <div className="min-w-0 rounded-lg border border-slate-800 bg-slate-950/60 p-3">
      <div className="grid grid-cols-2 gap-2" role="group" aria-label="Location source">
        <button
          type="button"
          aria-pressed={source === 'device'}
          onClick={() => { setSource('device'); setError('') }}
          className={`min-h-10 rounded-lg border px-2 py-2 text-xs font-semibold ${source === 'device' ? 'border-cyan-500 bg-cyan-950/50 text-cyan-200' : 'border-slate-700 text-slate-300'}`}
        >
          Device GPS
        </button>
        <button
          type="button"
          aria-pressed={source === 'picker'}
          onClick={() => { setSource('picker'); setError('') }}
          className={`min-h-10 rounded-lg border px-2 py-2 text-xs font-semibold ${source === 'picker' ? 'border-cyan-500 bg-cyan-950/50 text-cyan-200' : 'border-slate-700 text-slate-300'}`}
        >
          Pick on map
        </button>
      </div>

      {source === 'device' ? (
        <div className="mt-2 flex min-w-0 flex-wrap items-center gap-2">
          <button
            type="button"
            onClick={useDeviceLocation}
            disabled={locating}
            className="min-h-10 rounded-lg border border-cyan-800 px-3 py-2 text-xs font-medium text-cyan-200 disabled:opacity-50"
          >
            {locating ? 'Finding location...' : 'Use Current Device Location'}
          </button>
          {Number.isFinite(accuracy) && (
            <span className="text-xs text-slate-400">GPS accuracy ±{Math.round(accuracy)} m</span>
          )}
        </div>
      ) : (
        <div className="mt-2">
          <svg
            viewBox="0 0 360 160"
            preserveAspectRatio="none"
            role="application"
            aria-label="Offline coordinate map. Click to place pin or use arrow keys to adjust it."
            tabIndex="0"
            onPointerDown={pickMapPoint}
            onKeyDown={nudgePin}
            className="block h-36 w-full touch-none cursor-crosshair rounded-lg border border-slate-700 bg-slate-900 focus:outline-none focus:ring-2 focus:ring-cyan-500"
          >
            <defs>
              <pattern id="location-coordinate-grid" width="60" height="32" patternUnits="userSpaceOnUse">
                <path d="M 60 0 L 0 0 0 32" fill="none" stroke="#334155" strokeWidth="1" />
              </pattern>
              <linearGradient id="location-coordinate-shade" x1="0" x2="1" y1="0" y2="1">
                <stop offset="0" stopColor="#0e7490" stopOpacity="0.22" />
                <stop offset="1" stopColor="#0f172a" stopOpacity="0.2" />
              </linearGradient>
            </defs>
            <rect width="360" height="160" fill="url(#location-coordinate-shade)" />
            <rect width="360" height="160" fill="url(#location-coordinate-grid)" />
            <path d="M180 0v160M0 80h360" stroke="#64748b" strokeDasharray="4 4" strokeWidth="1" />
            {point && (
              <g transform={`translate(${point.x * 3.6} ${point.y * 1.6})`} pointerEvents="none">
                <circle r="10" fill="#0891b2" fillOpacity="0.3" />
                <path d="M0 -10v20M-7 0h14" stroke="#67e8f9" strokeWidth="2" />
                <circle r="3" fill="#ecfeff" stroke="#0891b2" strokeWidth="2" />
              </g>
            )}
          </svg>
          <p className="mt-1 text-xs text-slate-400">
            Offline coordinate grid; click to place the pin. No map tiles or location data are sent to a map provider.
          </p>
        </div>
      )}
      {error && <p role="alert" className="mt-2 break-words text-xs text-amber-300">{error}</p>}
    </div>
  )
}
