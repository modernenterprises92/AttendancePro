function requestPosition(geolocation, timeout) {
  return new Promise((resolve, reject) => {
    geolocation.getCurrentPosition(
      (position) => {
        const { latitude, longitude, accuracy } = position.coords
        if (
          !Number.isFinite(latitude) || latitude < -90 || latitude > 90
          || !Number.isFinite(longitude) || longitude < -180 || longitude > 180
          || !Number.isFinite(accuracy) || accuracy <= 0
        ) {
          reject(new Error('The device returned invalid GPS coordinates. Capture your location again.'))
          return
        }
        resolve({ latitude, longitude, accuracy, capturedAt: Date.now() })
      },
      reject,
      { enableHighAccuracy: true, timeout, maximumAge: 0 },
    )
  })
}

function getLocationError(error) {
  if (error?.code === 1) {
    return new Error('Location permission was denied. Allow location access in browser and device settings, then retry.')
  }
  if (error?.code === 2) {
    return new Error('Your device could not determine its location. Turn on Location Services and retry outdoors.')
  }
  if (error?.code === 3) {
    return new Error('GPS timed out after retry. Move to an open area and retry; if opened inside WhatsApp, open this page in Safari or Chrome.')
  }
  return error instanceof Error ? error : new Error('Unable to access the device GPS location.')
}

export async function getFreshGpsPosition(geolocation = globalThis.navigator?.geolocation) {
  if (!geolocation) throw new Error('GPS location is not available in this browser.')

  try {
    return await requestPosition(geolocation, 12_000)
  } catch (error) {
    if (error?.code === 1) throw getLocationError(error)
    try {
      return await requestPosition(geolocation, 20_000)
    } catch (retryError) {
      throw getLocationError(retryError)
    }
  }
}
