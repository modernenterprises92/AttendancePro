import { Component } from 'react'

export default class AppErrorBoundary extends Component {
  state = { hasError: false }

  static getDerivedStateFromError() {
    return { hasError: true }
  }

  componentDidCatch(error, errorInfo) {
    console.error('Application screen failed to render', error, errorInfo)
  }

  render() {
    if (this.state.hasError) {
      return (
        <main className="flex min-h-screen items-center justify-center bg-slate-950 px-4 text-slate-100">
          <section className="max-w-md rounded-xl border border-slate-800 bg-slate-900 p-6 text-center">
            <h1 className="text-xl font-semibold">Attendance Pro could not load this screen</h1>
            <p className="mt-3 text-sm text-slate-400">
              {navigator.onLine
                ? 'Reload the app. If the problem continues, contact your administrator.'
                : 'You are offline. Reconnect and reload once to restore the app screen; saved offline break events remain on this device.'}
            </p>
            <button
              type="button"
              onClick={() => window.location.reload()}
              className="mt-5 rounded-lg bg-cyan-500 px-4 py-2.5 text-sm font-semibold text-slate-950"
            >
              Reload app
            </button>
          </section>
        </main>
      )
    }

    return this.props.children
  }
}
