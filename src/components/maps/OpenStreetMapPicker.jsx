import { useEffect, useState } from 'react'
import L from 'leaflet'
import { Circle, MapContainer, Marker, TileLayer, useMap, useMapEvents } from 'react-leaflet'
import { isValidCoordinates } from '../../lib/locationCoordinates'
import 'leaflet/dist/leaflet.css'

const DEFAULT_CENTER = [20.5937, 78.9629]

const locationPinIcon = L.divIcon({
  className: 'attendance-location-pin',
  html: '<span></span>',
  iconSize: [24, 32],
  iconAnchor: [12, 30],
})

function MapClickHandler({ onSelect }) {
  useMapEvents({
    click(event) {
      onSelect(event.latlng.lat, event.latlng.lng)
    },
  })
  return null
}

function MapCenterSync({ latitude, longitude }) {
  const map = useMap()
  useEffect(() => {
    if (latitude !== null && longitude !== null) {
      map.setView([latitude, longitude], Math.max(map.getZoom(), 15), { animate: false })
    }
    const frame = window.requestAnimationFrame(() => map.invalidateSize())
    return () => window.cancelAnimationFrame(frame)
  }, [map, latitude, longitude])
  return null
}

export default function OpenStreetMapPicker({
  latitude,
  longitude,
  radiusMeters = null,
  onLocationChange,
  onUseDeviceLocation,
}) {
  const [tileError, setTileError] = useState(false)
  const [retryKey, setRetryKey] = useState(0)
  const validPoint = latitude !== ''
    && longitude !== ''
    && isValidCoordinates(Number(latitude), Number(longitude))
  const position = validPoint ? [Number(latitude), Number(longitude)] : null
  const circleRadius = Number.isFinite(radiusMeters) && radiusMeters > 0
    ? Math.min(radiusMeters, 100000)
    : null

  function selectPoint(nextLatitude, nextLongitude) {
    if (!isValidCoordinates(nextLatitude, nextLongitude)) return
    onLocationChange({
      latitude: nextLatitude.toFixed(6),
      longitude: nextLongitude.toFixed(6),
      accuracy: null,
      source: 'picker',
    })
  }

  function retryTiles() {
    setTileError(false)
    setRetryKey((value) => value + 1)
  }

  function fallbackSelect(event) {
    const bounds = event.currentTarget.getBoundingClientRect()
    if (!bounds.width || !bounds.height) return
    const x = Math.min(1, Math.max(0, (event.clientX - bounds.left) / bounds.width))
    const y = Math.min(1, Math.max(0, (event.clientY - bounds.top) / bounds.height))
    selectPoint(90 - y * 180, x * 360 - 180)
  }

  if (tileError) {
    return (
      <div className="min-w-0">
        <svg
          viewBox="0 0 360 160"
          preserveAspectRatio="none"
          role="application"
          aria-label="Live map unavailable coordinate fallback"
          tabIndex="0"
          onPointerDown={fallbackSelect}
          className="block h-56 w-full touch-none cursor-crosshair rounded-lg border border-slate-700 bg-slate-900"
        >
          <rect width="360" height="160" fill="#0f172a" />
          <path d="M180 0v160M0 80h360" stroke="#475569" strokeDasharray="4 4" />
          {position && (
            <g transform={`translate(${((position[1] + 180) / 360) * 360} ${(90 - position[0]) / 180 * 160})`} pointerEvents="none">
              <circle r="9" fill="#0891b2" fillOpacity="0.35" />
              <circle r="3" fill="#ecfeff" stroke="#0891b2" strokeWidth="2" />
            </g>
          )}
        </svg>
        <p className="mt-2 text-xs text-amber-300">
          OpenStreetMap tiles unavailable. Use coordinate fields or current live GPS.
        </p>
        {circleRadius && (
          <p className="mt-1 text-xs text-slate-400">Geofence radius preview: {Math.round(circleRadius)} m</p>
        )}
        <button type="button" onClick={retryTiles} className="mt-2 min-h-10 rounded-lg border border-slate-700 px-3 py-2 text-xs">
          Retry map tiles
        </button>
        {onUseDeviceLocation && (
          <button type="button" onClick={onUseDeviceLocation} className="ml-2 mt-2 min-h-10 rounded-lg border border-cyan-800 px-3 py-2 text-xs text-cyan-200">
            Use Current Device Location
          </button>
        )}
      </div>
    )
  }

  return (
    <div className="min-w-0" key={retryKey}>
      <MapContainer
        center={position ?? DEFAULT_CENTER}
        zoom={position ? 15 : 4}
        scrollWheelZoom
        className="attendance-osm-map z-0 h-56 w-full overflow-hidden rounded-lg border border-slate-700"
      >
        <TileLayer
          attribution='&copy; <a href="https://www.openstreetmap.org/copyright">OpenStreetMap</a> contributors'
          url="https://{s}.tile.openstreetmap.org/{z}/{x}/{y}.png"
          eventHandlers={{
            tileerror: () => setTileError(true),
          }}
        />
        <MapClickHandler onSelect={selectPoint} />
        <MapCenterSync
          latitude={position?.[0] ?? null}
          longitude={position?.[1] ?? null}
        />
        {position && (
          <>
            <Marker
              position={position}
              icon={locationPinIcon}
              draggable
              eventHandlers={{
                dragend(event) {
                  const next = event.target.getLatLng()
                  selectPoint(next.lat, next.lng)
                },
              }}
            />
            {circleRadius && (
              <Circle
                center={position}
                radius={circleRadius}
                pathOptions={{ color: '#06b6d4', fillColor: '#06b6d4', fillOpacity: 0.16 }}
              />
            )}
          </>
        )}
      </MapContainer>
      <div className="mt-1 flex min-w-0 flex-wrap justify-between gap-1 text-xs text-slate-400">
        <span>Click or drag pin</span>
        {circleRadius && <span>Radius: {Math.round(circleRadius)} m</span>}
      </div>
    </div>
  )
}
