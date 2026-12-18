import { useState } from 'react'
import GoogleMapsPicker from './maps/GoogleMapsPicker'
import { isValidCoordinates } from '../lib/locationCoordinates'

export default function LocationPicker({
  companyId,
  latitude,
  longitude,
  accuracy = null,
  radiusMeters = null,
  onLocationChange,
}) {
  const [source, setSource] = useState('device')
  const [locating, setLocating] = useState(false)
  const [error, setError] = useState('')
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
          <GoogleMapsPicker
            companyId={companyId}
            latitude={latitude}
            longitude={longitude}
            radiusMeters={radiusMeters}
            onUseDeviceLocation={useDeviceLocation}
            onLocationChange={(nextLocation) => {
              setError('')
              onLocationChange(nextLocation)
            }}
          />
        </div>
      )}
      {error && <p role="alert" className="mt-2 break-words text-xs text-amber-300">{error}</p>}
    </div>
  )
}
