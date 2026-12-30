import { Link, NavLink, Outlet, useLocation, useNavigate } from 'react-router-dom'
import { useEffect, useRef, useState } from 'react'
import { useAuth } from '../context/useAuth'
import { useTheme } from '../context/ThemeContext'
import { supabase } from '../lib/supabase'
import AppIcon from '../components/AppIcon'
import BrandLogo from '../components/BrandLogo'
import OfflineStatus from '../components/pwa/OfflineStatus'
import ContextHelpButton from '../components/help/ContextHelpButton'
import AppLegalModal from '../components/AppLegalModal'
import { APP_LEGAL_KEYS } from '../data/appLegalContent'

export default function AppLayout() {
  const location = useLocation()
  const navigate = useNavigate()
  const mobileNavRef = useRef(null)
  const {
    profile,
    activeMembership,
    activeCompanyId,
    companies,
    selectCompany,
    isSuperAdmin,
    isPlatformAdmin,
    clearSelectedCompany,
    authorizationError,
    retryAuthorization,
    user,
    signOut,
  } = useAuth()
  const platformAdmin = isPlatformAdmin ?? isSuperAdmin
  const { theme, toggleTheme } = useTheme()
  const [usage, setUsage] = useState(null)
  const [branding, setBranding] = useState(null)
  const [mobileMenuOpen, setMobileMenuOpen] = useState(false)
  const [legalKey, setLegalKey] = useState(null)
  useEffect(() => {
    let active = true
    async function loadWorkspaceSettings() {
      if (!activeCompanyId || !supabase || platformAdmin) {
        if (active) {
          setUsage(null)
          setBranding(null)
        }
        return
      }
      const [usageResult, brandingResult] = await Promise.all([
        supabase.rpc('get_company_usage', { p_company_id: activeCompanyId }),
        supabase.from('company_settings')
          .select('brand_name,logo_url,brand_color,login_tagline,white_label_enabled')
          .eq('company_id', activeCompanyId)
          .maybeSingle(),
      ])
      if (active) {
        setUsage(usageResult.error ? null : usageResult.data)
        setBranding(brandingResult.error ? null : brandingResult.data)
      }
    }
    void loadWorkspaceSettings()
    return () => { active = false }
  }, [activeCompanyId, platformAdmin])
  useEffect(() => {
    if (!branding?.brand_color) return
    document.documentElement.style.setProperty('--company-brand-color', branding.brand_color)
  }, [branding?.brand_color])
  const planFeatures = usage?.current_plan?.features ?? {}
  const subscriptionAllowsModules = Boolean(usage?.subscription_status)
    && ['ACTIVE', 'TRIAL'].includes(usage.subscription_status)
  const featureEnabled = (feature) => platformAdmin
    || (subscriptionAllowsModules && planFeatures[feature] === true)
  const activeCompanyName = activeMembership?.companies?.name
    || companies.find((company) => company.id === activeCompanyId)?.name
    || (platformAdmin ? 'Platform administration' : 'Workspace')
  const canManageActiveCompany = Boolean(
    activeCompanyId && (platformAdmin || ['COMPANY_ADMIN', 'OWNER', 'ADMIN'].includes(activeMembership?.role)),
  )
  const showCompanySelector = companies.length > 0 && (
    !platformAdmin
      ? companies.length > 1
      : true
  )
  const navigation = [
    { to: '/app', label: 'Overview', end: true, icon: 'overview' },
    ...(activeMembership || (platformAdmin && activeCompanyId) ? [
      { to: '/app/attendance', label: 'Attendance', icon: 'attendance', entitlement: 'attendance' },
    ] : []),
    ...(activeMembership ? [
      { to: '/app/leave', label: 'Leave & shifts', icon: 'leave', entitlement: 'leaves' },
      { to: '/app/my-payslips', label: 'My payslips', icon: 'payroll', entitlement: 'payroll' },
    ] : []),
    ...(!activeMembership && !platformAdmin
      ? [{ to: '/app/company/application', label: 'Company application', icon: 'application' }]
      : []),
    ...(canManageActiveCompany ? [
      { to: '/app/company/organization', label: 'Organization', icon: 'organization' },
      ...(['COMPANY_ADMIN', 'OWNER', 'ADMIN'].includes(activeMembership?.role) ? [
        { to: '/app/payroll', label: 'Payroll', icon: 'payroll', entitlement: 'payroll' },
        { to: '/app/reports', label: 'Reports', icon: 'payroll' },
        { to: '/app/subscription', label: 'Subscription', icon: 'subscription' },
      ] : []),
    ] : []),
    ...(platformAdmin ? [
      { to: '/app/platform/companies', label: 'Companies', icon: 'company' },
      { to: '/app/platform/applications', label: 'Applications', icon: 'application' },
      { to: '/app/platform/plans', label: 'Subscription plans', icon: 'plan' },
      { to: '/app/platform/backup', label: 'Backup settings', icon: 'shield' },
    ] : []),
  ]

  function exitCompany() {
    clearSelectedCompany?.()
    navigate('/app')
  }

  function handleCompanySelection(event) {
    if (platformAdmin && event.target.value === '__platform_admin_console__') {
      exitCompany()
      return
    }
    selectCompany(event.target.value)
  }

  const navClass = ({ isActive }) =>
    `flex shrink-0 items-center gap-2 rounded-lg border px-3 py-2.5 text-sm transition-colors ${
      isActive
        ? 'border-blue-700 border-b-2 border-b-cyan-300 bg-blue-700 font-bold text-white shadow-sm dark:border-cyan-400 dark:border-b-cyan-200 dark:bg-cyan-500 dark:text-slate-950'
        : 'border-transparent font-medium text-slate-600 hover:border-slate-300 hover:bg-slate-100 dark:text-slate-400 dark:hover:border-slate-700 dark:hover:bg-slate-800'
    }`
  const mobileNavClass = ({ isActive }) =>
    `flex shrink-0 items-center gap-1.5 rounded-lg border px-2.5 py-2 text-sm transition-colors ${
        isActive
          ? 'border-blue-700 bg-blue-700 font-bold text-white shadow-sm dark:border-cyan-400 dark:bg-cyan-500 dark:text-slate-950'
          : 'border-transparent font-medium text-slate-600 hover:border-slate-300 hover:bg-slate-100 dark:text-slate-400 dark:hover:border-slate-700 dark:hover:bg-slate-800'
    }`

  function isItemEnabled(item) {
    return !item.entitlement || featureEnabled(item.entitlement)
  }

  function renderNavigationItem(item, mobile = false) {
    if (!isItemEnabled(item)) {
      const disabledClass = mobile
        ? 'flex shrink-0 items-center gap-2 rounded-lg border border-slate-700/70 px-3 py-2.5 text-sm text-slate-500 opacity-70'
        : 'flex items-center gap-2 rounded-lg border border-slate-700/70 px-3 py-2.5 text-sm text-slate-500 opacity-70'
      return (
        <span key={item.to} className={disabledClass} title="Plan feature not included. Upgrade the subscription.">
          <AppIcon name={item.icon} className="h-4 w-4" />
          <span>{item.label}</span>
          <span className="text-[10px] uppercase">Upgrade</span>
        </span>
      )
    }
    return (
      <NavLink key={item.to} to={item.to} end={item.end} className={mobile ? mobileNavClass : navClass}>
        <AppIcon name={item.icon} className="h-4 w-4" />
        <span>{item.label}</span>
      </NavLink>
    )
  }

  useEffect(() => {
    setMobileMenuOpen(false)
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
      <aside className="print-hidden hidden w-60 shrink-0 border-r border-slate-200 bg-white px-4 py-5 dark:border-slate-800 dark:bg-slate-900 md:flex md:flex-col">
        <Link to="/app">
          <BrandLogo tone={theme === 'light' ? 'dark' : 'light'} iconClassName="h-10 w-10" brandName={branding?.brand_name} logoUrl={branding?.logo_url} subtitle={branding?.login_tagline} brandColor={branding?.brand_color} />
        </Link>
        <p className="mt-4 truncate rounded-lg bg-slate-50 px-3 py-2 text-xs font-semibold uppercase tracking-wide text-slate-500 dark:bg-slate-950 dark:text-slate-400" title={activeCompanyName}>
          {activeCompanyName}
        </p>
        {platformAdmin && activeCompanyId && (
          <button type="button" onClick={exitCompany} className="mt-3 w-full rounded-lg border border-cyan-700 px-3 py-2 text-left text-sm font-semibold text-cyan-300">
            ← Platform Admin (Exit Company)
          </button>
        )}
        {showCompanySelector && (
          <label className="mt-7 block text-xs font-semibold uppercase tracking-wide text-slate-400">
            Active company
            <select
              value={activeCompanyId ?? (platformAdmin ? '__platform_admin_console__' : '')}
              onChange={handleCompanySelection}
              className="mt-2 block w-full rounded-lg border border-slate-200 bg-slate-50 px-3 py-2 text-sm font-medium text-slate-700 dark:border-slate-700 dark:bg-slate-950 dark:text-slate-200"
            >
              {platformAdmin && (
                <option value="__platform_admin_console__">Platform Admin Console</option>
              )}
              {!activeCompanyId && !platformAdmin && <option value="">Select a company</option>}
              {companies.map((company) => (
                <option key={company.id} value={company.id}>
                  {company.name ?? company.id}
                </option>
              ))}
            </select>
          </label>
        )}
        <nav className="mt-8 space-y-1" aria-label="Primary navigation">
          {navigation.map((item) => renderNavigationItem(item))}
        </nav>
        <div className="mt-auto border-t border-slate-200 pt-5 dark:border-slate-800">
          <OfflineStatus />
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
          <div className="mt-4 border-t border-slate-200 pt-3 dark:border-slate-800">
            <p className="mb-2 text-xs font-semibold uppercase tracking-wide text-slate-400">Menu</p>
            {APP_LEGAL_KEYS.map((item) => (
              <button key={item.key} type="button" onClick={() => setLegalKey(item.key)} className="block w-full py-1.5 text-left text-sm text-slate-500 hover:text-cyan-600 dark:text-slate-400">
                {item.label}
              </button>
            ))}
          </div>
        </div>
      </aside>
      <div className="min-w-0 max-w-full flex-1">
        <header className="print-hidden sticky top-0 z-30 border-b border-slate-200 bg-white pt-[env(safe-area-inset-top)] dark:border-slate-800 dark:bg-slate-900 md:hidden">
          <div className="relative flex h-[52px] min-w-0 items-center gap-2 px-2">
            <Link to="/app" className="min-w-0 shrink overflow-hidden">
              <BrandLogo tone={theme === 'light' ? 'dark' : 'light'} iconClassName="h-8 w-8" className="gap-2" brandName={branding?.brand_name} logoUrl={branding?.logo_url} subtitle={branding?.login_tagline} brandColor={branding?.brand_color} />
            </Link>
            <div className="ml-auto flex shrink-0 items-center gap-1.5">
              <OfflineStatus compact />
              <ContextHelpButton
                registryKey="app-general"
                context={{ name: activeCompanyName }}
                label="?"
                buttonClassName="grid h-8 w-8 place-items-center rounded-full border border-slate-300 text-sm font-bold text-slate-600 dark:border-slate-700 dark:text-slate-300"
              />
              <button type="button" onClick={() => setMobileMenuOpen((open) => !open)} aria-expanded={mobileMenuOpen} className="h-8 rounded-lg border border-slate-300 px-2 text-xs font-semibold dark:border-slate-700">
                Menu
              </button>
            </div>
            {mobileMenuOpen && (
              <div className="absolute right-2 top-[48px] z-50 w-[min(280px,calc(100vw-1rem))] rounded-xl border border-slate-700 bg-white p-3 shadow-2xl dark:bg-slate-900">
                <p className="text-xs font-semibold uppercase tracking-wide text-slate-500 dark:text-slate-400">
                  {platformAdmin ? 'SUPER ADMIN · Platform Admin' : activeMembership?.role || 'Account'}
                </p>
                {showCompanySelector && (
                  <label className="mt-2 block text-xs text-slate-500">Active company
                    <select
                      aria-label="Active company"
                      value={activeCompanyId ?? (platformAdmin ? '__platform_admin_console__' : '')}
                      onChange={handleCompanySelection}
                      className="mt-1 block w-full rounded-lg border border-slate-200 bg-slate-50 px-2 py-2 text-sm text-slate-900 dark:border-slate-700 dark:bg-slate-950 dark:text-slate-100"
                    >
                      {platformAdmin && <option value="__platform_admin_console__">Platform Admin Console</option>}
                      {!activeCompanyId && !platformAdmin && <option value="">Select a company</option>}
                      {companies.map((company) => (
                        <option key={company.id} value={company.id}>{company.name ?? company.id}</option>
                      ))}
                    </select>
                  </label>
                )}
                {platformAdmin && activeCompanyId && (
                  <button type="button" onClick={exitCompany} className="mt-3 w-full rounded-lg border border-cyan-700 px-3 py-2 text-left text-sm font-semibold text-cyan-600 dark:text-cyan-300">
                    ← Platform Admin (Exit Company)
                  </button>
                )}
                <button type="button" onClick={toggleTheme} className="mt-3 w-full rounded-lg border border-slate-300 px-3 py-2 text-left text-sm dark:border-slate-700">
                  Switch to {theme === 'light' ? 'Dark' : 'Light'} mode
                </button>
                <button type="button" onClick={() => signOut()} className="mt-2 w-full rounded-lg border border-slate-300 px-3 py-2 text-left text-sm dark:border-slate-700">
                  Sign out
                </button>
                <div className="mt-3 border-t border-slate-200 pt-3 dark:border-slate-800">
                  {APP_LEGAL_KEYS.map((item) => (
                    <button
                      key={item.key}
                      type="button"
                      onClick={() => {
                        setMobileMenuOpen(false)
                        setLegalKey(item.key)
                      }}
                      className="block w-full py-2 text-left text-sm text-slate-600 dark:text-slate-300"
                    >
                      {item.label}
                    </button>
                  ))}
                </div>
              </div>
            )}
          </div>
          <nav ref={mobileNavRef} className="flex items-center gap-2 overflow-x-auto whitespace-nowrap px-2 pb-2 [scrollbar-width:none] [&::-webkit-scrollbar]:hidden" aria-label="Primary navigation">
            {navigation.map((item) => renderNavigationItem(item, true))}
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
        {(() => {
          const entitlementByPath = [
            ['/app/attendance', 'attendance'],
            ['/app/leave', 'leaves'],
            ['/app/payroll', 'payroll'],
            ['/app/my-payslips', 'payroll'],
          ]
          const requiredFeature = entitlementByPath.find(([path]) => location.pathname === path)?.[1]
          if (activeCompanyId && !platformAdmin && requiredFeature && !featureEnabled(requiredFeature)) {
            return (
              <section className="m-4 rounded-xl border border-amber-800 bg-amber-950/30 p-5 text-amber-100">
                <h1 className="text-xl font-semibold">Plan feature unavailable</h1>
                <p className="mt-2 text-sm text-amber-200">This module is not enabled by the active subscription plan.</p>
                <Link to="/app/subscription" className="mt-4 inline-block rounded-lg bg-cyan-500 px-4 py-2 font-semibold text-slate-950">
                  Review subscription
                </Link>
              </section>
            )
          }
          return <Outlet />
        })()}
      </div>
      <AppLegalModal legalKey={legalKey} onClose={() => setLegalKey(null)} />
    </div>
  )
}
