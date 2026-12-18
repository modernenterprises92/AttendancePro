import { Link, NavLink, Outlet, useLocation } from 'react-router-dom'
import { useEffect, useRef } from 'react'
import { useAuth } from '../context/useAuth'
import { useTheme } from '../context/ThemeContext'
import AppIcon from '../components/AppIcon'
import BrandLogo from '../components/BrandLogo'
import OfflineStatus from '../components/pwa/OfflineStatus'

export default function AppLayout() {
  const location = useLocation()
  const mobileNavRef = useRef(null)
  const {
    profile,
    activeMembership,
    activeCompanyId,
    companies,
    selectCompany,
    isSuperAdmin,
    authorizationError,
    retryAuthorization,
    user,
    signOut,
  } = useAuth()
  const { theme, toggleTheme } = useTheme()
  const activeCompanyName = activeMembership?.companies?.name
    || companies.find((company) => company.id === activeCompanyId)?.name
    || (isSuperAdmin ? 'Platform administration' : 'Workspace')
  const canManageActiveCompany = Boolean(
    activeCompanyId && (isSuperAdmin || ['COMPANY_ADMIN', 'OWNER', 'ADMIN'].includes(activeMembership?.role)),
  )
  const showCompanySelector = companies.length > 1 || (isSuperAdmin && !activeCompanyId && companies.length > 0)
  const navigation = [
    { to: '/app', label: 'Overview', end: true, icon: 'overview' },
    ...(activeMembership || (isSuperAdmin && activeCompanyId) ? [
      { to: '/app/attendance', label: 'Attendance', icon: 'attendance' },
    ] : []),
    ...(activeMembership ? [
      { to: '/app/leave', label: 'Leave & shifts', icon: 'leave' },
      { to: '/app/my-payslips', label: 'My payslips', icon: 'payroll' },
    ] : []),
    ...(!activeMembership && !isSuperAdmin
      ? [{ to: '/app/company/application', label: 'Company application', icon: 'application' }]
      : []),
    ...(canManageActiveCompany ? [
      { to: '/app/company/organization', label: 'Organization', icon: 'organization' },
      ...(['COMPANY_ADMIN', 'OWNER', 'ADMIN'].includes(activeMembership?.role) ? [
        { to: '/app/payroll', label: 'Payroll', icon: 'payroll' },
        { to: '/app/reports', label: 'Reports', icon: 'payroll' },
        { to: '/app/subscription', label: 'Subscription', icon: 'subscription' },
      ] : []),
    ] : []),
    ...(isSuperAdmin ? [
      { to: '/app/platform/companies', label: 'Companies', icon: 'company' },
      { to: '/app/platform/applications', label: 'Applications', icon: 'application' },
      { to: '/app/platform/plans', label: 'Subscription plans', icon: 'plan' },
      { to: '/app/platform/backup', label: 'Backup settings', icon: 'shield' },
    ] : []),
  ]

  const navClass = ({ isActive }) =>
    `flex shrink-0 items-center gap-2 rounded-lg border px-3 py-2.5 text-sm transition-colors ${
      isActive
        ? 'border-blue-700 border-b-2 border-b-cyan-300 bg-blue-700 font-bold text-white shadow-sm dark:border-cyan-400 dark:border-b-cyan-200 dark:bg-cyan-500 dark:text-slate-950'
        : 'border-transparent font-medium text-slate-600 hover:border-slate-300 hover:bg-slate-100 dark:text-slate-400 dark:hover:border-slate-700 dark:hover:bg-slate-800'
    }`

  useEffect(() => {
    const frame = window.requestAnimationFrame(() => {
      mobileNavRef.current
        ?.querySelector('a[aria-current="page"]')
        ?.scrollIntoView({ behavior: 'smooth', block: 'nearest', inline: 'center' })
    })
    return () => window.cancelAnimationFrame(frame)
  }, [location.pathname])

  function revealActionTarget(event) {
    if (!(event.target instanceof Element)) return
    const trigger = event.target.closest('a[href^="#"], [data-feedback-target]')
    if (!trigger) return
    const targetId = trigger.dataset.feedbackTarget || trigger.getAttribute('href')?.slice(1)
    if (!targetId) return

    const revealTarget = (attempt = 0) => {
      const target = document.getElementById(targetId)
      if (!target) {
        if (trigger.dataset.feedbackTarget && attempt < 20) window.setTimeout(() => revealTarget(attempt + 1), 100)
        return
      }
      target.scrollIntoView({ behavior: 'smooth', block: 'nearest' })
      target.classList.add('app-feedback-highlight')
      window.setTimeout(() => target.classList.remove('app-feedback-highlight'), 1400)
    }
    window.setTimeout(() => revealTarget(), trigger.dataset.feedbackTarget ? 60 : 0)
  }

  return (
    <div onClickCapture={revealActionTarget} className="min-h-screen min-w-0 overflow-x-clip bg-slate-50 pb-[calc(6rem+env(safe-area-inset-bottom))] text-slate-900 dark:bg-slate-950 dark:text-slate-100 md:flex print:pb-0">
      <aside className="print-hidden hidden w-64 shrink-0 border-r border-slate-200 bg-white px-5 py-6 dark:border-slate-800 dark:bg-slate-900 md:flex md:flex-col">
        <Link to="/app">
          <BrandLogo tone={theme === 'light' ? 'dark' : 'light'} iconClassName="h-10 w-10" />
        </Link>
        <p className="mt-4 truncate rounded-lg bg-slate-50 px-3 py-2 text-xs font-semibold uppercase tracking-wide text-slate-500 dark:bg-slate-950 dark:text-slate-400" title={activeCompanyName}>
          {activeCompanyName}
        </p>
        {showCompanySelector && (
          <label className="mt-7 block text-xs font-semibold uppercase tracking-wide text-slate-400">
            Active company
            <select
              value={activeCompanyId ?? ''}
              onChange={(event) => selectCompany(event.target.value)}
              className="mt-2 block w-full rounded-lg border border-slate-200 bg-slate-50 px-3 py-2 text-sm font-medium text-slate-700 dark:border-slate-700 dark:bg-slate-950 dark:text-slate-200"
            >
              {!activeCompanyId && <option value="">Select a company</option>}
              {companies.map((company) => (
                <option key={company.id} value={company.id}>
                  {company.name ?? company.id}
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
        <header className="print-hidden sticky top-0 z-30 min-h-14 border-b border-slate-200 bg-white px-3 pt-[env(safe-area-inset-top)] pb-3 dark:border-slate-800 dark:bg-slate-900 sm:px-4 md:hidden">
          <div className="flex items-center justify-between gap-3 pt-3">
            <Link to="/app" className="min-w-0">
              <BrandLogo tone={theme === 'light' ? 'dark' : 'light'} iconClassName="h-9 w-9" />
            </Link>
            <div className="flex shrink-0 gap-1.5">
              <button type="button" onClick={toggleTheme} className="shrink-0 whitespace-nowrap rounded-lg border border-slate-200 px-2.5 py-1.5 text-xs dark:border-slate-700">
                {theme === 'light' ? 'Dark' : 'Light'}
              </button>
              <button type="button" onClick={() => signOut()} className="shrink-0 whitespace-nowrap rounded-lg border border-slate-200 px-2.5 py-1.5 text-xs dark:border-slate-700">
                Sign out
              </button>
            </div>
          </div>
          <p className="mt-2 truncate text-[11px] font-semibold uppercase tracking-wide text-slate-500 dark:text-slate-400" title={activeCompanyName}>
            {activeCompanyName}
          </p>
          {showCompanySelector && (
            <select
              aria-label="Active company"
              value={activeCompanyId ?? ''}
              onChange={(event) => selectCompany(event.target.value)}
              className="mt-3 block w-full rounded-lg border border-slate-200 bg-slate-50 px-3 py-2 text-sm dark:border-slate-700 dark:bg-slate-950"
            >
              {!activeCompanyId && <option value="">Select a company</option>}
              {companies.map((company) => (
                <option key={company.id} value={company.id}>
                  {company.name ?? company.id}
                </option>
              ))}
            </select>
          )}
          <nav ref={mobileNavRef} className="mt-3 flex items-center gap-2 overflow-x-auto whitespace-nowrap pb-1 [scrollbar-width:none] [&::-webkit-scrollbar]:hidden" aria-label="Primary navigation">
            {navigation.map((item) => (
              <NavLink key={item.to} to={item.to} end={item.end} className={navClass}>
                <AppIcon name={item.icon} className="h-4 w-4" />
                <span>{item.label}</span>
              </NavLink>
            ))}
          </nav>
        </header>
        {authorizationError && (
          <div role="status" className="print-hidden flex flex-wrap items-center justify-between gap-3 border-b border-amber-800 bg-amber-950/40 px-4 py-3 text-sm text-amber-200">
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
        <OfflineStatus />
      </div>
    </div>
  )
}
