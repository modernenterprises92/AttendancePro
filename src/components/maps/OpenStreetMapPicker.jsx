import { useEffect, useState } from 'react'
import L from 'leaflet'
import { Circle, MapContainer, Marker, TileLayer, useMap, useMapEvents } from 'react-leaflet'
import {
  coordinatesFromMapPoint,
  isValidCoordinates,
  mapPointFromCoordinates,
} from '../../lib/locationCoordinates'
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

function MapCenterSync({ position }) {
  const map = useMap()

  useEffect(() => {
    if (position) map.setView(position, Math.max(map.getZoom(), 15), { animate: false })
    const frame = window.requestAnimationFrame(() => map.invalidateSize())
    return () => window.cancelAnimationFrame(frame)
  }, [map, position?.[0], position?.[1]])

  return null
}

function CoordinateFallback({ latitude, longitude, radiusMeters, onSelect, onRetry }) {
  const point = isValidCoordinates(Number(latitude), Number(longitude))
    ? mapPointFromCoordinates(Number(latitude), Number(longitude))
    : null

  function selectPoint(event) {
    const bounds = event.currentTarget.getBoundingClientRect()
    if (!bounds.width || !bounds.height) return
    const coordinates = coordinatesFromMapPoint(
      (event.clientX - bounds.left) / bounds.width,
      (event.clientY - bounds.top) / bounds.height,
    )
    if (coordinates) onSelect(coordinates.latitude, coordinates.longitude)
  }

  function movePoint(event) {
    if (!point || !['ArrowUp', 'ArrowDown', 'ArrowLeft', 'ArrowRight'].includes(event.key)) return
    event.preventDefault()
    const nextLatitude = Number(latitude) + (event.key === 'ArrowUp' ? 0.1 : event.key === 'ArrowDown' ? -0.1 : 0)
    const nextLongitude = Number(longitude) + (event.key === 'ArrowRight' ? 0.1 : event.key === 'ArrowLeft' ? -0.1 : 0)
    onSelect(
      Math.min(90, Math.max(-90, nextLatitude)),
      Math.min(180, Math.max(-180, nextLongitude)),
    )
  }

  return (
    <div>
      <svg
        viewBox="0 0 360 160"
        preserveAspectRatio="none"
        role="application"
        aria-label="Coordinate picker fallback. Click to place the pin or use arrow keys to adjust it."
        tabIndex="0"
        onPointerDown={selectPoint}
        onKeyDown={movePoint}
        className="block h-56 w-full touch-none cursor-crosshair rounded-lg border border-slate-700 bg-slate-900 focus:outline-none focus:ring-2 focus:ring-cyan-500"
      >
        <defs>
          <pattern id="osm-coordinate-grid" width="60" height="32" patternUnits="userSpaceOnUse">
            <path d="M 60 0 L 0 0 0 32" fill="none" stroke="#334155" strokeWidth="1" />
          </pattern>
        </defs>
        <rect width="360" height="160" fill="#0f172a" />
        <rect width="360" height="160" fill="url(#osm-coordinate-grid)" />
        <path d="M180 0v160M0 80h360" stroke="#64748b" strokeDasharray="4 4" strokeWidth="1" />
        {point && (
          <g transform={`translate(${point.x * 3.6} ${point.y * 1.6})`} pointerEvents="none">
            <circle r="10" fill="#0891b2" fillOpacity="0.3" />
            <path d="M0 -10v20M-7 0h14" stroke="#67e8f9" strokeWidth="2" />
            <circle r="3" fill="#ecfeff" stroke="#0891b2" strokeWidth="2" />
          </g>
        )}
      </svg>
      {Number.isFinite(radiusMeters) && radiusMeters > 0 && (
        <p className="mt-1 text-xs text-slate-400">Geofence radius preview: {Math.round(radiusMeters)} m</p>
      )}
      <p className="mt-1 text-xs text-amber-300">Map tiles are unavailable. Use this coordinate grid to place the pin.</p>
      <button type="button" onClick={onRetry} className="mt-2 min-h-9 rounded-lg border border-slate-700 px-3 py-1.5 text-xs text-slate-300">
        Retry OpenStreetMap
      </button>
    </div>
  )
}

export default function OpenStreetMapPicker({
  latitude,
  longitude,
  radiusMeters = null,
  onLocationChange,
}) {
  const [tileError, setTileError] = useState(false)
  const [mapAttempt, setMapAttempt] = useState(0)
  const validPoint = isValidCoordinates(Number(latitude), Number(longitude))
    && latitude !== ''
    && longitude !== ''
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

  function retryMap() {
    setTileError(false)
    setMapAttempt((attempt) => attempt + 1)
  }

  return (
    <div className="min-w-0">
      {tileError ? (
        <CoordinateFallback
          latitude={latitude}
          longitude={longitude}
          radiusMeters={circleRadius}
          onSelect={selectPoint}
          onRetry={retryMap}
        />
      ) : (
        <>
          <MapContainer
            key={mapAttempt}
            center={position ?? DEFAULT_CENTER}
            zoom={position ? 15 : 4}
            scrollWheelZoom
            className="attendance-osm-map z-0 h-56 w-full overflow-hidden rounded-lg border border-slate-700"
          >
            <TileLayer
              attribution='&copy; <a href="https://www.openstreetmap.org/copyright">OpenStreetMap</a> contributors'
              url="https://{s}.tile.openstreetmap.org/{z}/{x}/{y}.png"
              eventHandlers={{ tileerror: () => setTileError(true) }}
            />
            <MapClickHandler onSelect={selectPoint} />
            <MapCenterSync position={position} />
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
                {circleRadius && <Circle center={position} radius={circleRadius} pathOptions={{ color: '#06b6d4', fillColor: '#06b6d4', fillOpacity: 0.16 }} />}
              </>
            )}
          </MapContainer>
          <div className="mt-1 flex min-w-0 flex-wrap items-center justify-between gap-1 text-xs text-slate-400">
            <span>Click map or drag pin to set location.</span>
            {circleRadius && <span>Radius preview: {Math.round(circleRadius)} m</span>}
            <span>&copy; OpenStreetMap contributors</span>
          </div>
        </>
      )}
    </div>
  )
}
