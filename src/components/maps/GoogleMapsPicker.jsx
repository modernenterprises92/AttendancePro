import { useEffect, useRef, useState } from 'react'
import {
  coordinatesFromMapPoint,
  isValidCoordinates,
  mapPointFromCoordinates,
} from '../../lib/locationCoordinates'
import { supabase } from '../../lib/supabase'

const DEFAULT_CENTER = { lat: 20.5937, lng: 78.9629 }
let mapsScriptPromise

function loadGoogleMaps(apiKey) {
  if (window.google?.maps) return Promise.resolve(window.google.maps)
  if (mapsScriptPromise) return mapsScriptPromise

  mapsScriptPromise = new Promise((resolve, reject) => {
    const script = document.createElement('script')
    script.src = `https://maps.googleapis.com/maps/api/js?key=${encodeURIComponent(apiKey)}&v=weekly&loading=async`
    script.async = true
    script.onerror = () => {
      script.remove()
      reject(new Error('Google Maps could not be loaded. Check the API key, billing, and allowed website origins.'))
    }
    script.onload = () => {
      if (window.google?.maps) resolve(window.google.maps)
      else {
        script.remove()
        reject(new Error('Google Maps did not initialize. Check that the Maps JavaScript API is enabled.'))
      }
    }
    document.head.appendChild(script)
  }).catch((error) => {
    mapsScriptPromise = null
    throw error
  })

  return mapsScriptPromise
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
          <pattern id="google-coordinate-grid" width="60" height="32" patternUnits="userSpaceOnUse">
            <path d="M 60 0 L 0 0 0 32" fill="none" stroke="#334155" strokeWidth="1" />
          </pattern>
        </defs>
        <rect width="360" height="160" fill="#0f172a" />
        <rect width="360" height="160" fill="url(#google-coordinate-grid)" />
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
      <p role="status" className="mt-1 break-words text-xs text-amber-300">
        Google Maps is unavailable. Use this coordinate picker to place the pin.
      </p>
      <button type="button" onClick={onRetry} className="mt-2 min-h-9 rounded-lg border border-slate-700 px-3 py-1.5 text-xs text-slate-300">
        Retry Google Maps
      </button>
    </div>
  )
}

export default function GoogleMapsPicker({
  companyId,
  latitude,
  longitude,
  radiusMeters = null,
  onLocationChange,
}) {
  const mapElementRef = useRef(null)
  const mapObjectsRef = useRef(null)
  const onLocationChangeRef = useRef(onLocationChange)
  const selectedPointRef = useRef(null)
  const circleRadiusRef = useRef(null)
  const [config, setConfig] = useState(null)
  const [configAttempt, setConfigAttempt] = useState(0)
  const [mapReady, setMapReady] = useState(false)
  const [mapError, setMapError] = useState('')
  const [mapAttempt, setMapAttempt] = useState(0)
  const hasCoordinates = latitude !== '' && longitude !== ''
    && isValidCoordinates(Number(latitude), Number(longitude))
  const point = hasCoordinates
    ? { lat: Number(latitude), lng: Number(longitude) }
    : null
  const circleRadius = Number.isFinite(radiusMeters) && radiusMeters > 0
    ? Math.min(radiusMeters, 100000)
    : null
  const pointLatitude = point?.lat ?? null
  const pointLongitude = point?.lng ?? null
  const configMatchesCurrentRequest = config?.companyId === companyId
    && config?.attempt === configAttempt
  const apiKey = configMatchesCurrentRequest ? config.apiKey : ''
  const configError = configMatchesCurrentRequest ? config.error : ''
  const configLoading = !configMatchesCurrentRequest
  const effectiveMapError = mapError || configError || (configLoading ? 'Loading Google Maps settings...' : '')

  useEffect(() => {
    onLocationChangeRef.current = onLocationChange
  }, [onLocationChange])

  useEffect(() => {
    selectedPointRef.current = pointLatitude === null
      ? null
      : { lat: pointLatitude, lng: pointLongitude }
    circleRadiusRef.current = circleRadius
  }, [circleRadius, pointLatitude, pointLongitude])

  useEffect(() => {
    let active = true
    async function loadApiKey() {
      if (!companyId || !supabase) {
        await Promise.resolve()
        if (active) {
          setConfig({
            companyId,
            attempt: configAttempt,
            apiKey: '',
            error: 'An active Supabase company session is required to load Google Maps.',
          })
        }
        return
      }

      try {
        const { data, error } = await supabase.functions.invoke('google-maps-config', {
          body: { company_id: companyId },
        })
        if (!active) return
        if (error) {
          setConfig({
            companyId,
            attempt: configAttempt,
            apiKey: '',
            error: error.message || 'Unable to load Google Maps settings.',
          })
        } else if (typeof data?.api_key !== 'string' || !data.api_key.trim()) {
          setConfig({
            companyId,
            attempt: configAttempt,
            apiKey: '',
            error: data?.error || 'Google Maps API key is not configured in Supabase.',
          })
        } else {
          setConfig({
            companyId,
            attempt: configAttempt,
            apiKey: data.api_key.trim(),
            error: '',
          })
        }
      } catch (error) {
        if (active) {
          setConfig({
            companyId,
            attempt: configAttempt,
            apiKey: '',
            error: error.message || 'Unable to load Google Maps settings.',
          })
        }
      }
    }

    void loadApiKey()
    return () => { active = false }
  }, [companyId, configAttempt])

  useEffect(() => {
    let active = true
    let tileLoadTimer
    let listeners = []
    if (!apiKey) return () => { active = false }

    loadGoogleMaps(apiKey).then((maps) => {
      if (!active || !mapElementRef.current) return
      setMapError('')
      const currentPoint = selectedPointRef.current
      const initialCenter = currentPoint ?? DEFAULT_CENTER
      const map = new maps.Map(mapElementRef.current, {
        center: initialCenter,
        zoom: currentPoint ? 15 : 4,
        clickableIcons: false,
        fullscreenControl: false,
        mapTypeControl: false,
        streetViewControl: false,
        gestureHandling: 'greedy',
      })
      const marker = new maps.Marker({
        map,
        position: currentPoint,
        visible: Boolean(currentPoint),
        draggable: true,
        title: 'Drag to set the site location',
      })
      const circle = new maps.Circle({
        map,
        center: currentPoint,
        radius: circleRadiusRef.current ?? 0,
        visible: Boolean(currentPoint && circleRadiusRef.current),
        clickable: false,
        strokeColor: '#06b6d4',
        strokeOpacity: 0.9,
        strokeWeight: 2,
        fillColor: '#06b6d4',
        fillOpacity: 0.16,
      })
      const select = (nextLatitude, nextLongitude) => {
        if (!isValidCoordinates(nextLatitude, nextLongitude)) return
        onLocationChangeRef.current({
          latitude: nextLatitude.toFixed(6),
          longitude: nextLongitude.toFixed(6),
          accuracy: null,
          source: 'picker',
        })
      }

      listeners.push(map.addListener('click', (event) => {
        if (event.latLng) select(event.latLng.lat(), event.latLng.lng())
      }))
      listeners.push(marker.addListener('dragend', (event) => {
        if (event.latLng) select(event.latLng.lat(), event.latLng.lng())
      }))
      let tilesLoaded = false
      listeners.push(map.addListener('tilesloaded', () => {
        tilesLoaded = true
        window.clearTimeout(tileLoadTimer)
      }))
      tileLoadTimer = window.setTimeout(() => {
        if (active && !tilesLoaded) {
          setMapReady(false)
          setMapError('Google map tiles did not load. Check network access and your restricted API key.')
        }
      }, 12000)
      mapObjectsRef.current = { map, marker, circle }
      setMapReady(true)
    }).catch((error) => {
      if (active) {
        setMapReady(false)
        setMapError(error.message)
      }
    })

    return () => {
      active = false
      window.clearTimeout(tileLoadTimer)
      listeners.forEach((listener) => listener.remove())
      mapObjectsRef.current = null
    }
  }, [apiKey, mapAttempt])

  useEffect(() => {
    const objects = mapObjectsRef.current
    if (!mapReady || !objects) return
    const { map, marker, circle } = objects
    const currentPoint = pointLatitude === null
      ? null
      : { lat: pointLatitude, lng: pointLongitude }
    marker.setPosition(currentPoint)
    marker.setVisible(Boolean(currentPoint))
    circle.setCenter(currentPoint)
    circle.setRadius(circleRadius ?? 0)
    circle.setVisible(Boolean(currentPoint && circleRadius))
    if (currentPoint) map.panTo(currentPoint)
  }, [circleRadius, mapReady, pointLatitude, pointLongitude])

  function retryMap() {
    setMapError('')
    setMapReady(false)
    setMapAttempt((attempt) => attempt + 1)
    setConfigAttempt((attempt) => attempt + 1)
  }

  return (
    <div className="min-w-0">
      {mapReady && !mapError ? (
        <>
          <div
            ref={mapElementRef}
            role="application"
            aria-label="Google Map location picker. Click to place a pin or drag the pin to adjust."
            className="attendance-google-map h-56 w-full overflow-hidden rounded-lg border border-slate-700"
          />
          <div className="mt-1 flex min-w-0 flex-wrap items-center justify-between gap-1 text-xs text-slate-400">
            <span>Click map or drag pin to set location.</span>
            {circleRadius && <span>Radius preview: {Math.round(circleRadius)} m</span>}
          </div>
        </>
      ) : (
        <CoordinateFallback
          latitude={latitude}
          longitude={longitude}
          radiusMeters={circleRadius}
          onSelect={(nextLatitude, nextLongitude) => onLocationChange({
            latitude: nextLatitude.toFixed(6),
            longitude: nextLongitude.toFixed(6),
            accuracy: null,
            source: 'picker',
          })}
          onRetry={retryMap}
        />
      )}
      {effectiveMapError && !mapReady && (
        <p role="status" className="mt-1 break-words text-xs text-amber-300">{effectiveMapError}</p>
      )}
    </div>
  )
}
