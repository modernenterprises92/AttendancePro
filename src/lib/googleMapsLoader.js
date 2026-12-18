let googleMapsPromise = null
let googleMapsKeyPromise = null
let cachedKey = ''

export function loadGoogleMapsOnce(apiKey) {
  if (!apiKey) return Promise.reject(new Error('Google Maps API key is unavailable'))
  if (window.google?.maps) return Promise.resolve(window.google.maps)
  if (googleMapsPromise) return googleMapsPromise

  googleMapsPromise = new Promise((resolve, reject) => {
    const script = document.querySelector('script[data-attendance-google-maps="true"]')
    if (script) {
      script.addEventListener('load', () => {
        if (window.google?.maps) resolve(window.google.maps)
        else reject(new Error('Google Maps did not initialize'))
      }, { once: true })
      script.addEventListener('error', () => {
        googleMapsPromise = null
        reject(new Error('Google Maps could not be loaded'))
      }, { once: true })
      return
    }

    const nextScript = document.createElement('script')
    nextScript.dataset.attendanceGoogleMaps = 'true'
    nextScript.src = `https://maps.googleapis.com/maps/api/js?key=${encodeURIComponent(apiKey)}&v=weekly&loading=async`
    nextScript.async = true
    nextScript.onload = () => {
      if (window.google?.maps) resolve(window.google.maps)
      else {
        googleMapsPromise = null
        reject(new Error('Google Maps did not initialize'))
      }
    }
    nextScript.onerror = () => {
      nextScript.remove()
      googleMapsPromise = null
      reject(new Error('Google Maps could not be loaded'))
    }
    document.head.appendChild(nextScript)
  })
  return googleMapsPromise
}

export function loadGoogleMapsKeyOnce(supabase, companyId) {
  if (!supabase || !companyId) return Promise.resolve('')
  const cacheKey = `${companyId}`
  if (cachedKey && googleMapsKeyPromise?.cacheKey === cacheKey) return googleMapsKeyPromise

  const promise = supabase.functions.invoke('google-maps-config', {
    body: { company_id: companyId },
  }).then(({ data, error }) => {
    if (error) throw error
    const nextKey = typeof data?.api_key === 'string' ? data.api_key.trim() : ''
    if (!nextKey) throw new Error('Google Maps API key is not configured')
    cachedKey = nextKey
    return nextKey
  }).catch((error) => {
    googleMapsKeyPromise = null
    throw error
  })
  promise.cacheKey = cacheKey
  googleMapsKeyPromise = promise
  return promise
}
