const STARTUP_TIMEOUT_MS = 15000

function showStartupError(error) {
  console.error('Unable to start Attendance Pro', error)

  const root = document.getElementById('root')
  const status = root?.querySelector('[data-app-loading]')
  const message = status?.querySelector('p')

  if (!status || !message) return

  status.setAttribute('role', 'alert')
  status.querySelector('h1').textContent = 'Attendance Pro could not load'

  const updateMessage = () => {
    message.textContent = navigator.onLine
      ? 'The app files could not be loaded. Check your connection and try again.'
      : 'You are offline and the app files are not cached yet. Reconnect, then try again.'
  }

  updateMessage()
  window.addEventListener('online', updateMessage)
  window.addEventListener('offline', updateMessage)

  const retryButton = document.createElement('button')
  retryButton.type = 'button'
  retryButton.textContent = 'Try again'
  retryButton.style.cssText =
    'margin:1.25rem auto 0;padding:0.7rem 1.2rem;border:0;border-radius:0.5rem;background:#22d3ee;color:#0b1120;font:600 0.95rem system-ui,sans-serif;cursor:pointer'
  retryButton.addEventListener('click', () => window.location.reload())
  status.append(retryButton)
}

let timeoutId
const startupTimeout = new Promise((_, reject) => {
  timeoutId = window.setTimeout(
    () => reject(new Error('Application startup timed out')),
    STARTUP_TIMEOUT_MS,
  )
})

Promise.race([import('./main.jsx'), startupTimeout])
  .then(({ startApp }) => {
    window.clearTimeout(timeoutId)
    startApp()
  })
  .catch((error) => {
    window.clearTimeout(timeoutId)
    showStartupError(error)
  })
