import { useEffect, useRef, useState } from 'react'
import { isValidCoordinates } from '../../lib/locationCoordinates'
import { loadGoogleMapsOnce, loadGoogleMapsKeyOnce } from '../../lib/googleMapsLoader'
import { supabase } from '../../lib/supabase'
import OpenStreetMapPicker from './OpenStreetMapPicker'

const DEFAULT_CENTER = { lat: 20.5937, lng: 78.9629 }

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
  const mapPointRef = useRef(null)
  const mapCircleRadiusRef = useRef(null)
  const [loading, setLoading] = useState(true)
  const [fallback, setFallback] = useState(false)
  const [mapError, setMapError] = useState('')
  const hasPoint = latitude !== '' && longitude !== ''
    && isValidCoordinates(Number(latitude), Number(longitude))
  const point = hasPoint ? { lat: Number(latitude), lng: Number(longitude) } : null
  const circleRadius = Number.isFinite(radiusMeters) && radiusMeters > 0
    ? Math.min(radiusMeters, 100000)
    : null

  useEffect(() => {
    onLocationChangeRef.current = onLocationChange
  }, [onLocationChange])

  useEffect(() => {
    mapPointRef.current = point
    mapCircleRadiusRef.current = circleRadius
  }, [point?.lat, point?.lng, circleRadius])

  useEffect(() => {
    let active = true
    setLoading(true)
    setMapError('')

    loadGoogleMapsKeyOnce(supabase, companyId)
      .then(loadGoogleMapsOnce)
      .then((maps) => {
        if (!active || !mapElementRef.current) return
        const initialPoint = mapPointRef.current
        const initialCircleRadius = mapCircleRadiusRef.current
        const map = new maps.Map(mapElementRef.current, {
          center: initialPoint ?? DEFAULT_CENTER,
          zoom: initialPoint ? 15 : 4,
          clickableIcons: false,
          fullscreenControl: false,
          mapTypeControl: false,
          streetViewControl: false,
          gestureHandling: 'greedy',
        })
        const marker = new maps.Marker({
          map,
          position: initialPoint,
          visible: Boolean(initialPoint),
          draggable: true,
          title: 'Drag to set location',
        })
        const circle = new maps.Circle({
          map,
          center: initialPoint,
          radius: initialCircleRadius ?? 0,
          visible: Boolean(initialPoint && initialCircleRadius),
          clickable: false,
          strokeColor: '#06b6d4',
          strokeOpacity: 0.9,
          strokeWeight: 2,
          fillColor: '#06b6d4',
          fillOpacity: 0.16,
        })
        const listeners = [
          map.addListener('click', (event) => {
            if (!event.latLng) return
            const nextLatitude = event.latLng.lat()
            const nextLongitude = event.latLng.lng()
            if (!isValidCoordinates(nextLatitude, nextLongitude)) return
            onLocationChangeRef.current({
              latitude: nextLatitude.toFixed(6),
              longitude: nextLongitude.toFixed(6),
              accuracy: null,
              source: 'picker',
            })
          }),
          marker.addListener('dragend', (event) => {
            if (!event.latLng) return
            const nextLatitude = event.latLng.lat()
            const nextLongitude = event.latLng.lng()
            if (!isValidCoordinates(nextLatitude, nextLongitude)) return
            onLocationChangeRef.current({
              latitude: nextLatitude.toFixed(6),
              longitude: nextLongitude.toFixed(6),
              accuracy: null,
              source: 'picker',
            })
          }),
        ]
        mapObjectsRef.current = { map, marker, circle, listeners }
        setLoading(false)
      })
      .catch((error) => {
        if (!active) return
        setLoading(false)
        setMapError(error.message || 'Google Maps unavailable')
        setFallback(true)
      })

    return () => {
      active = false
      const objects = mapObjectsRef.current
      if (objects) {
        objects.listeners.forEach((listener) => listener.remove())
        objects.marker.setMap(null)
        objects.circle.setMap(null)
        objects.map = null
      }
      mapObjectsRef.current = null
    }
  }, [companyId])

  useEffect(() => {
    const objects = mapObjectsRef.current
    if (!objects) return
    const currentPoint = mapPointRef.current
    const currentCircleRadius = mapCircleRadiusRef.current
    objects.marker.setPosition(currentPoint)
    objects.marker.setVisible(Boolean(currentPoint))
    objects.circle.setCenter(currentPoint)
    objects.circle.setRadius(currentCircleRadius ?? 0)
    objects.circle.setVisible(Boolean(currentPoint && currentCircleRadius))
    if (currentPoint) objects.map.panTo(currentPoint)
  }, [latitude, longitude, circleRadius])

  if (fallback) {
    return (
      <div className="min-w-0">
        <p role="status" className="mb-2 text-xs text-amber-300">{mapError}. Using OpenStreetMap.</p>
        <OpenStreetMapPicker
          latitude={latitude}
          longitude={longitude}
          radiusMeters={radiusMeters}
          onLocationChange={onLocationChange}
          onUseDeviceLocation={null}
        />
      </div>
    )
  }

  return (
    <div className="min-w-0">
      {loading && <p role="status" className="mb-2 text-xs text-slate-400">Loading Google Maps...</p>}
      <div
        ref={mapElementRef}
        role="application"
        aria-label="Google Map location picker"
        className="attendance-google-map h-56 w-full overflow-hidden rounded-lg border border-slate-700"
      />
      <div className="mt-1 flex min-w-0 flex-wrap justify-between gap-1 text-xs text-slate-400">
        <span>Click or drag pin</span>
        {circleRadius && <span>Radius: {Math.round(circleRadius)} m</span>}
      </div>
    </div>
  )
}
