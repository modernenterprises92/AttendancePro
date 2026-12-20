import { useEffect, useRef, useState } from 'react'
import { isValidCoordinates } from '../lib/locationCoordinates'

let leafletLoadPromise = null

function loadLeaflet() {
  if (window.L) return Promise.resolve(window.L)
  if (leafletLoadPromise) return leafletLoadPromise

  leafletLoadPromise = new Promise((resolve, reject) => {
    if (!document.getElementById('attendance-leaflet-css')) {
      const css = document.createElement('link')
      css.id = 'attendance-leaflet-css'
      css.rel = 'stylesheet'
      css.href = 'https://unpkg.com/leaflet@1.9.4/dist/leaflet.css'
      document.head.appendChild(css)
    }

    const existing = document.getElementById('attendance-leaflet-script')
    if (existing) {
      existing.addEventListener('load', () => window.L
        ? resolve(window.L)
        : reject(new Error('OpenStreetMap failed to initialize')), { once: true })
      existing.addEventListener('error', () => reject(new Error('OpenStreetMap failed to load')), { once: true })
      return
    }

    const script = document.createElement('script')
    script.id = 'attendance-leaflet-script'
    script.async = true
    script.src = 'https://unpkg.com/leaflet@1.9.4/dist/leaflet.js'
    script.onload = () => window.L
      ? resolve(window.L)
      : reject(new Error('OpenStreetMap failed to initialize'))
    script.onerror = () => reject(new Error('OpenStreetMap failed to load'))
    document.head.appendChild(script)
  }).catch((error) => {
    leafletLoadPromise = null
    throw error
  })

  return leafletLoadPromise
}

export function OpenStreetMapPicker({
  latitude,
  longitude,
  radiusMeters = null,
  onLocationChange,
}) {
  const containerRef = useRef(null)
  const mapRef = useRef(null)
  const markerRef = useRef(null)
  const circleRef = useRef(null)
  const [tileError, setTileError] = useState(false)
  const [mapError, setMapError] = useState('')

  useEffect(() => {
    let active = true
    loadLeaflet().then((leaflet) => {
      if (!active || !containerRef.current) return
      const latitudeText = String(latitude ?? '').trim()
      const longitudeText = String(longitude ?? '').trim()
      const parsedLatitude = latitudeText === '' ? NaN : Number(latitudeText)
      const parsedLongitude = longitudeText === '' ? NaN : Number(longitudeText)
      const lat = isValidCoordinates(parsedLatitude, parsedLongitude) ? parsedLatitude : 20.593684
      const lng = isValidCoordinates(parsedLatitude, parsedLongitude) ? parsedLongitude : 78.96288
      const position = [lat, lng]

      if (!mapRef.current) {
        mapRef.current = leaflet.map(containerRef.current, {
          zoomControl: true,
          scrollWheelZoom: true,
        }).setView(position, 13)

        const tileLayer = leaflet.tileLayer('https://{s}.tile.openstreetmap.org/{z}/{x}/{y}.png', {
          maxZoom: 19,
          attribution: '&copy; OpenStreetMap contributors',
        })
        tileLayer.on('tileerror', () => setTileError(true))
        tileLayer.on('tileload', () => setTileError(false))
        tileLayer.addTo(mapRef.current)

        mapRef.current.on('click', (event) => {
          const next = {
            latitude: event.latlng.lat.toFixed(6),
            longitude: event.latlng.lng.toFixed(6),
            accuracy: null,
            source: 'osm',
          }
          onLocationChange(next)
          markerRef.current?.setLatLng(event.latlng)
          circleRef.current?.setLatLng(event.latlng)
        })

        markerRef.current = leaflet.marker(position, { draggable: true }).addTo(mapRef.current)
        markerRef.current.on('dragend', (event) => {
          const nextPosition = event.target.getLatLng()
          const next = {
            latitude: nextPosition.lat.toFixed(6),
            longitude: nextPosition.lng.toFixed(6),
            accuracy: null,
            source: 'osm',
          }
          onLocationChange(next)
          circleRef.current?.setLatLng(nextPosition)
        })
      } else {
        markerRef.current?.setLatLng(position)
        circleRef.current?.setLatLng(position)
        mapRef.current.setView(position, mapRef.current.getZoom())
      }

      if (Number.isFinite(radiusMeters) && radiusMeters > 0) {
        if (!circleRef.current) {
          circleRef.current = leaflet.circle(position, {
            radius: radiusMeters,
            color: '#22d3ee',
            fillColor: '#0891b2',
            fillOpacity: 0.12,
            weight: 2,
          }).addTo(mapRef.current)
        } else {
          circleRef.current.setLatLng(position)
          circleRef.current.setRadius(radiusMeters)
        }
      } else if (circleRef.current) {
        circleRef.current.remove()
        circleRef.current = null
      }

      window.requestAnimationFrame(() => mapRef.current?.invalidateSize())
    }).catch((error) => {
      if (active) setMapError(error.message || 'OpenStreetMap failed to load.')
    })

    return () => { active = false }
  }, [latitude, longitude, onLocationChange, radiusMeters])

  useEffect(() => () => {
    mapRef.current?.remove()
    mapRef.current = null
    markerRef.current = null
    circleRef.current = null
  }, [])

  return (
    <div>
      <div
        ref={containerRef}
        aria-label="OpenStreetMap location picker"
        className="h-44 w-full touch-none overflow-hidden rounded-lg border border-slate-700 bg-slate-900"
      />
      {(tileError || mapError) && (
        <p role="status" className="mt-2 rounded-lg border border-amber-800 bg-amber-950/30 px-3 py-2 text-xs text-amber-200">
          Map tiles unavailable. Use <strong>Use Current Device Location</strong> or enter latitude/longitude manually.
        </p>
      )}
    </div>
  )
}

export default function LocationPicker({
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
      setError('Location access is unavailable. Use the map or enter latitude/longitude manually.')
      return
    }

    setLocating(true)
    navigator.geolocation.getCurrentPosition(
      ({ coords }) => {
        if (!isValidCoordinates(coords.latitude, coords.longitude)
          || !Number.isFinite(coords.accuracy)
          || coords.accuracy <= 0) {
          setError('The device returned invalid coordinates. Try again or enter them manually.')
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
        setError(locationError.code === locationError.PERMISSION_DENIED
          ? 'Location permission was denied. Allow location access or enter coordinates manually.'
          : 'Unable to determine your location. Check GPS/services or enter coordinates manually.')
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
          onClick={() => setSource('picker')}
          className={`min-h-10 rounded-lg border px-2 py-2 text-xs font-semibold ${source === 'picker' ? 'border-cyan-500 bg-cyan-950/50 text-cyan-200' : 'border-slate-700 text-slate-300'}`}
        >
          OpenStreetMap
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
          <OpenStreetMapPicker
            latitude={latitude}
            longitude={longitude}
            radiusMeters={radiusMeters}
            onLocationChange={onLocationChange}
          />
        </div>
      )}
      {error && <p role="alert" className="mt-2 break-words text-xs text-amber-300">{error}</p>}
    </div>
  )
}
