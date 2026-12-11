import { Navigate, Outlet, useLocation } from 'react-router-dom'
import { useAuth } from '../../context/useAuth'

export function ProtectedRoute({ roles = null, superAdmin = false }) {
  const {
    loading,
    user,
    isSuperAdmin,
    activeMembership,
  } = useAuth()
  const location = useLocation()

  if (loading) {
    return (
      <div className="flex min-h-screen items-center justify-center bg-slate-950">
        <div className="h-9 w-9 animate-spin rounded-full border-2 border-slate-700 border-t-cyan-400" />
        <span className="sr-only">Loading authenticated session</span>
      </div>
    )
  }

  if (!user) {
    return <Navigate to="/login" replace state={{ from: location.pathname }} />
  }

  if (superAdmin && !isSuperAdmin) {
    return <Navigate to="/app" replace />
  }

  if (roles?.length && !isSuperAdmin) {
    const membershipRole = ['OWNER', 'ADMIN'].includes(activeMembership?.role)
      ? 'COMPANY_ADMIN'
      : activeMembership?.role
    if (!roles.includes(membershipRole)) {
      return <Navigate to="/app" replace />
    }
  }

  return <Outlet />
}
