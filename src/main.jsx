import { StrictMode } from 'react'
import { createRoot } from 'react-dom/client'
import './index.css'
import App from './App.jsx'
import AppErrorBoundary from './components/pwa/AppErrorBoundary.jsx'
import { registerSW } from 'virtual:pwa-register'

let updateSW = () => Promise.resolve()

updateSW = registerSW({
  immediate: true,
  onNeedRefresh() {
    if (window.confirm('A new Attendance Pro update is ready. Reload now to install it?')) {
      void updateSW(true)
    }
  },
  onOfflineReady() {
    window.dispatchEvent(new CustomEvent('attendance-pro-offline-ready'))
  },
})

export function startApp() {
  createRoot(document.getElementById('root')).render(
    <StrictMode>
      <AppErrorBoundary>
        <App />
      </AppErrorBoundary>
    </StrictMode>,
  )
}
