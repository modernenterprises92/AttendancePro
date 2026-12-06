import { Link, NavLink, Outlet } from 'react-router-dom'
import { useAuth } from '../context/useAuth'
import { useTheme } from '../context/ThemeContext'
import AppIcon from '../components/AppIcon'

export default function AppLayout() {
  const {
    profile,
    activeMembership,
    memberships,
    selectCompany,
    isSuperAdmin,
    authorizationError,
    retryAuthorization,
    user,
    signOut,
  } = useAuth()
  const { theme, toggleTheme } = useTheme()
  const navigation = [
    { to: '/app', label: 'Overview', end: true, icon: 'overview' },
    ...(activeMembership ? [
      { to: '/app/attendance', label: 'Attendance', icon: 'attendance' },
      { to: '/app/leave', label: 'Leave & shifts', icon: 'leave' },
      { to: '/app/my-payslips', label: 'My payslips', icon: 'payroll' },
    ] : []),
    ...(!activeMembership && !isSuperAdmin
      ? [{ to: '/app/company/application', label: 'Company application', icon: 'application' }]
      : []),
    ...(activeMembership?.role === 'COMPANY_ADMIN' ? [
      { to: '/app/company/organization', label: 'Organization', icon: 'organization' },
      { to: '/app/payroll', label: 'Payroll', icon: 'payroll' },
      { to: '/app/subscription', label: 'Subscription', icon: 'subscription' },
    ] : []),
    ...(isSuperAdmin ? [
      { to: '/app/platform/companies', label: 'Companies', icon: 'company' },
      { to: '/app/platform/applications', label: 'Applications', icon: 'application' },
      { to: '/app/platform/plans', label: 'Subscription plans', icon: 'plan' },
    ] : []),
  ]

  const navClass = ({ isActive }) =>
    `flex shrink-0 items-center gap-2 rounded-lg px-3 py-2.5 text-sm font-medium ${
      isActive
        ? 'bg-blue-50 text-blue-700 dark:bg-slate-800 dark:text-cyan-300'
        : 'text-slate-500 hover:bg-slate-100 dark:text-slate-400 dark:hover:bg-slate-800'
    }`

  return (
    <div className="min-h-screen bg-slate-50 text-slate-900 dark:bg-slate-950 dark:text-slate-100 md:flex">
      <aside className="hidden w-64 shrink-0 border-r border-slate-200 bg-white px-5 py-6 dark:border-slate-800 dark:bg-slate-900 md:flex md:flex-col">
        <Link to="/app" className="flex items-center gap-3">
          <span className="grid h-10 w-10 place-items-center rounded-xl bg-cyan-500 text-sm font-bold">AP</span>
          <span>
            <span className="block font-bold tracking-tight">Attendance Pro</span>
            <span className="block text-xs text-slate-400">Enterprise workspace</span>
          </span>
        </Link>
        {memberships.length > 1 && (
          <label className="mt-7 block text-xs font-semibold uppercase tracking-wide text-slate-400">
            Active company
            <select
              value={activeMembership?.company_id ?? ''}
              onChange={(event) => selectCompany(event.target.value)}
              className="mt-2 block w-full rounded-lg border border-slate-200 bg-slate-50 px-3 py-2 text-sm font-medium text-slate-700 dark:border-slate-700 dark:bg-slate-950 dark:text-slate-200"
            >
              {memberships.map((membership) => (
                <option key={membership.company_id} value={membership.company_id}>
                  {membership.companies?.name ?? membership.company_id}
                </option>
              ))}
            </select>
          </label>
        )}
        <nav className="mt-8 space-y-1" aria-label="Primary navigation">
          {navigation.map((item) => (
            <NavLink key={item.to} to={item.to} end={item.end} className={navClass}>
              <AppIcon name={item.icon} className="h-4 w-4" />
              <span>{item.label}</span>
            </NavLink>
          ))}
        </nav>
        <div className="mt-auto border-t border-slate-200 pt-5 dark:border-slate-800">
          <p className="truncate text-sm font-semibold">{profile?.full_name || 'Account'}</p>
          <p className="mt-1 truncate text-xs text-slate-400">{user?.email}</p>
          <button
            type="button"
            onClick={toggleTheme}
            className="mt-4 w-full rounded-lg border border-slate-200 px-3 py-2 text-left text-sm hover:bg-slate-50 dark:border-slate-700 dark:hover:bg-slate-800"
          >
            Switch to {theme === 'light' ? 'dark' : 'light'} mode
          </button>
          <button
            type="button"
            onClick={() => signOut()}
            className="mt-2 w-full rounded-lg border border-slate-200 px-3 py-2 text-left text-sm hover:bg-slate-50 dark:border-slate-700 dark:hover:bg-slate-800"
          >
            Sign out
          </button>
        </div>
      </aside>
      <div className="min-w-0 flex-1">
        <header className="border-b border-slate-200 bg-white px-4 py-3 dark:border-slate-800 dark:bg-slate-900 md:hidden">
          <div className="flex items-center justify-between gap-3">
            <Link to="/app" className="flex min-w-0 items-center gap-2">
              <span className="grid h-9 w-9 shrink-0 place-items-center rounded-lg bg-cyan-500 text-xs font-bold">AP</span>
              <span className="truncate font-bold">Attendance Pro</span>
            </Link>
            <div className="flex shrink-0 gap-2">
              <button type="button" onClick={toggleTheme} className="rounded-lg border border-slate-200 px-3 py-2 text-sm dark:border-slate-700">
                {theme === 'light' ? 'Dark' : 'Light'}
              </button>
              <button type="button" onClick={() => signOut()} className="rounded-lg border border-slate-200 px-3 py-2 text-sm dark:border-slate-700">
                Sign out
              </button>
            </div>
          </div>
          {memberships.length > 1 && (
            <select
              aria-label="Active company"
              value={activeMembership?.company_id ?? ''}
              onChange={(event) => selectCompany(event.target.value)}
              className="mt-3 block w-full rounded-lg border border-slate-200 bg-slate-50 px-3 py-2 text-sm dark:border-slate-700 dark:bg-slate-950"
            >
              {memberships.map((membership) => (
                <option key={membership.company_id} value={membership.company_id}>
                  {membership.companies?.name ?? membership.company_id}
                </option>
              ))}
            </select>
          )}
          <nav className="mt-3 flex gap-1 overflow-x-auto pb-1" aria-label="Primary navigation">
            {navigation.map((item) => (
              <NavLink key={item.to} to={item.to} end={item.end} className={navClass}>
                <AppIcon name={item.icon} className="h-4 w-4" />
                <span>{item.label}</span>
              </NavLink>
            ))}
          </nav>
        </header>
        {authorizationError && (
          <div role="status" className="flex flex-wrap items-center justify-between gap-3 border-b border-amber-800 bg-amber-950/40 px-4 py-3 text-sm text-amber-200">
            <p>Account details may be out of date. {authorizationError}</p>
            <button
              type="button"
              onClick={() => void retryAuthorization()}
              className="shrink-0 rounded-lg border border-amber-700 px-3 py-1.5 font-medium hover:bg-amber-900/50"
            >
              Retry refresh
            </button>
          </div>
        )}
        <Outlet />
      </div>
    </div>
  )
}
