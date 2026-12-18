import { Navigate, Outlet } from 'react-router-dom'
import { useAuth } from '../../context/useAuth'

export function PublicOnlyRoute() {
  const { loading, user } = useAuth()

  if (loading) {
    return (
      <div className="flex min-h-screen items-center justify-center bg-slate-950">
        <div className="h-9 w-9 animate-spin rounded-full border-2 border-slate-700 border-t-cyan-400" />
      </div>
    )
  }

  return user ? <Navigate to="/app" replace /> : <Outlet />
}
