export function isValidCoordinates(latitude, longitude) {
  return Number.isFinite(latitude)
    && latitude >= -90
    && latitude <= 90
    && Number.isFinite(longitude)
    && longitude >= -180
    && longitude <= 180
}

export function coordinatesFromMapPoint(x, y) {
  if (!Number.isFinite(x) || !Number.isFinite(y)) return null
  const clampedX = Math.min(1, Math.max(0, x))
  const clampedY = Math.min(1, Math.max(0, y))
  return {
    latitude: Number((90 - clampedY * 180).toFixed(6)),
    longitude: Number((clampedX * 360 - 180).toFixed(6)),
  }
}

export function mapPointFromCoordinates(latitude, longitude) {
  if (!isValidCoordinates(latitude, longitude)) return null
  return {
    x: ((longitude + 180) / 360) * 100,
    y: ((90 - latitude) / 180) * 100,
  }
}
