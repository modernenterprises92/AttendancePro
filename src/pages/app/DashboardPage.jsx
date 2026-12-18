import { useEffect, useState } from 'react'
import { Link } from 'react-router-dom'
import { useAuth } from '../../context/useAuth'
import { supabase } from '../../lib/supabase'
import AppIcon from '../../components/AppIcon'

export default function DashboardPage() {
  const {
    profile,
    activeMembership,
    memberships,
    selectCompany,
    isSuperAdmin,
    employeeLinkStatus,
    authorizationError,
    user,
  } = useAuth()
  const [applications, setApplications] = useState([])
  const [applicationError, setApplicationError] = useState('')
  const [applicationsLoading, setApplicationsLoading] = useState(true)
  const [platformStats, setPlatformStats] = useState(null)
  const [platformStatsError, setPlatformStatsError] = useState('')

  useEffect(() => {
    if (!user || activeMembership || isSuperAdmin) {
      // Application status is irrelevant when the membership card is hidden.
      // oxlint-disable-next-line react/set-state-in-effect
      setApplicationsLoading(false)
      return undefined
    }
    if (!supabase) {
      setApplicationError('Supabase is not configured.')
      setApplicationsLoading(false)
      return undefined
    }

    let active = true
    setApplicationError('')
    setApplicationsLoading(true)
    supabase
      .from('company_applications')
      .select('company_name,status,review_notes,created_at')
      .eq('applicant_id', user.id)
      .order('created_at', { ascending: false })
      .then(({ data, error }) => {
        if (!active) return
        if (error) setApplicationError(error.message)
        else setApplications(data ?? [])
        setApplicationsLoading(false)
      })

    return () => {
      active = false
    }
  }, [activeMembership, isSuperAdmin, user])

  useEffect(() => {
    if (!isSuperAdmin || !supabase) return undefined

    let active = true
    Promise.all([
      supabase.from('companies').select('id', { count: 'exact', head: true }).eq('status', 'ACTIVE'),
      supabase.from('company_applications').select('id', { count: 'exact', head: true }).eq('status', 'PENDING'),
    ]).then(([companiesResult, applicationsResult]) => {
      if (!active) return
      const readErrors = [companiesResult.error, applicationsResult.error].filter(Boolean)
      if (readErrors.length) {
        setPlatformStatsError(readErrors.map((readError) => readError.message).join(' '))
        return
      }
      setPlatformStats({
        activeCompanies: companiesResult.count ?? 0,
        pendingApplications: applicationsResult.count ?? 0,
      })
    })

    return () => {
      active = false
    }
  }, [isSuperAdmin])

  const hasApprovedApplication = applications.some((application) => application.status === 'APPROVED')
  const hasPendingApplication = applications.some((application) => application.status === 'PENDING')

  const quickLinks = []
  if (activeMembership) {
    quickLinks.push(
      { to: '/app/attendance', title: 'Attendance', description: 'Check in, check out, and view recent activity', icon: 'attendance' },
      { to: '/app/leave', title: 'Shifts and leave', description: 'View shifts and manage leave requests', icon: 'leave' },
    )
  }
  if (activeMembership?.role === 'COMPANY_ADMIN') {
    quickLinks.push(
      { to: '/app/company/organization', title: 'Employees', description: 'Manage employees, branches, and departments', icon: 'users' },
      { to: '/app/payroll', title: 'Payroll', description: 'Manage payroll and payslips', icon: 'payroll' },
      { to: '/app/subscription', title: 'Subscription', description: 'Manage billing and company branding', icon: 'subscription' },
    )
  }
  if (isSuperAdmin) {
    quickLinks.push({
      to: '/app/platform/companies',
      title: 'Companies',
      description: 'Create a company and assign its verified Company Admin',
      icon: 'company',
    })
    quickLinks.push({
      to: '/app/platform/applications',
      title: 'Company applications',
      description: 'Review and approve company registrations',
      icon: 'application',
    })
    quickLinks.push({
      to: '/app/platform/plans',
      title: 'Subscription plans',
      description: 'Configure plans and subscription features',
      icon: 'plan',
    })
  }

  return (
    <main className="min-h-full min-w-0 overflow-x-clip bg-slate-950 text-slate-100">
      <div className="mx-auto min-w-0 max-w-6xl px-4 py-7 sm:px-6 md:py-9 lg:px-8 xl:max-w-7xl">
        <div className="flex flex-wrap items-end justify-between gap-4">
          <div className="min-w-0">
            <p className="text-sm font-semibold uppercase tracking-[0.16em] text-cyan-400">
              {activeMembership?.companies?.name || (isSuperAdmin ? 'Platform' : 'Workspace')}
            </p>
            <h1 className="mt-2 text-3xl font-bold tracking-tight">
              {profile?.full_name ? `Welcome back, ${profile.full_name.split(' ')[0]}` : 'Workspace'}
            </h1>
            <p className="mt-2 text-sm text-slate-400">Here is an overview of your workspace.</p>
          </div>
        </div>
        {authorizationError && (
          <div role="alert" className="mt-5 rounded-lg border border-red-800 bg-red-950/40 p-3 text-sm text-red-200">
            Access details could not be loaded: {authorizationError}
          </div>
        )}
        {!isSuperAdmin && !activeMembership && employeeLinkStatus && employeeLinkStatus !== 'LINKED' && (
          <div role="alert" className="mt-5 rounded-lg border border-amber-700 bg-amber-950/40 p-4 text-sm text-amber-200">
            <p className="font-semibold">Employee account is not linked to a company yet.</p>
            {employeeLinkStatus === 'EMAIL_NOT_VERIFIED' && (
              <p className="mt-1">Verify this login email first. Open the confirmation email, then sign out and sign in again.</p>
            )}
            {employeeLinkStatus === 'NO_MATCH' && (
              <p className="mt-1">Your verified login email must exactly match the employee Sign-in email in Organization → Employees. Ask the Company Admin to verify or correct the employee email.</p>
            )}
            {employeeLinkStatus.startsWith('ERROR:') && (
              <p className="mt-1">Employee linking could not complete: {employeeLinkStatus.replace(/^ERROR:\s*/, '')}</p>
            )}
            {employeeLinkStatus === 'ALREADY_LINKED' && (
              <p className="mt-1">The employee record is linked, but no active company role is available. Contact the Company Admin to reactivate employee access.</p>
            )}
          </div>
        )}
        {memberships.length > 1 && (
          <label className="mt-5 block max-w-md text-sm text-slate-300">
            Active company
            <select
              value={activeMembership?.company_id ?? ''}
              onChange={(event) => selectCompany(event.target.value)}
              className="mt-1 block w-full rounded-lg border border-slate-700 bg-slate-900 px-3 py-2.5"
            >
              {memberships.map((membership) => (
                <option key={membership.company_id} value={membership.company_id}>
                  {membership.companies?.name ?? membership.company_id} — {membership.role}
                </option>
              ))}
            </select>
          </label>
        )}
        <div className="mt-6 grid gap-4 md:grid-cols-3">
          <section className="rounded-xl border border-slate-800 bg-slate-900 p-5">
            <div className="flex items-start justify-between gap-3">
              <div className="min-w-0">
                <p className="text-sm text-slate-400">Access level</p>
                <p className="mt-2 text-xl font-semibold">
                  {isSuperAdmin ? 'SUPER ADMIN' : activeMembership?.role ?? 'NO COMPANY ROLE'}
                </p>
              </div>
              <span className="grid h-10 w-10 shrink-0 place-items-center rounded-xl bg-cyan-950/40 text-cyan-400">
                <AppIcon name="shield" className="h-5 w-5" />
              </span>
            </div>
          </section>
          <section className="rounded-xl border border-slate-800 bg-slate-900 p-5">
            <div className="flex items-start justify-between gap-3">
              <div className="min-w-0">
                <p className="text-sm text-slate-400">{isSuperAdmin ? 'Platform scope' : 'Company'}</p>
                <p className="mt-2 text-xl font-semibold">{isSuperAdmin ? 'All companies' : activeMembership?.companies?.name ?? 'Not assigned'}</p>
              </div>
              <span className="grid h-10 w-10 shrink-0 place-items-center rounded-xl bg-cyan-950/40 text-cyan-400">
                <AppIcon name={isSuperAdmin ? 'company' : 'organization'} className="h-5 w-5" />
              </span>
            </div>
          </section>
          <section className="min-w-0 rounded-xl border border-slate-800 bg-slate-900 p-5">
            <div className="flex items-start justify-between gap-3">
              <div className="min-w-0">
                <p className="text-sm text-slate-400">{isSuperAdmin ? 'Pending applications' : 'Session'}</p>
                <p className={`mt-2 text-xl font-semibold ${isSuperAdmin ? 'text-amber-300' : 'text-emerald-400'}`}>
                  {isSuperAdmin ? platformStats?.pendingApplications ?? (platformStatsError ? 'Unavailable' : 'Loading...') : 'Authenticated'}
                </p>
              </div>
              <span className="grid h-10 w-10 shrink-0 place-items-center rounded-xl bg-cyan-950/40 text-cyan-400">
                <AppIcon name={isSuperAdmin ? 'application' : 'attendance'} className="h-5 w-5" />
              </span>
            </div>
          </section>
        </div>
        {isSuperAdmin && (
          <section className="mt-4 rounded-xl border border-slate-800 bg-slate-900 px-5 py-4">
            <p className="text-sm text-slate-400">Active companies</p>
            <p className="mt-1 text-2xl font-semibold">{platformStats?.activeCompanies ?? (platformStatsError ? 'Unavailable' : 'Loading...')}</p>
            {platformStatsError && <p role="alert" className="mt-2 text-sm text-red-300">Platform summary could not be loaded: {platformStatsError}</p>}
          </section>
        )}

        {quickLinks.length > 0 && (
          <section className="mt-8">
            <h2 className="text-xl font-semibold">Quick access</h2>
            <div className="mt-4 grid gap-4 sm:grid-cols-2 lg:grid-cols-3">
              {quickLinks.map((item) => (
                <Link
                  key={item.to}
                  to={item.to}
                  className="group min-w-0 rounded-xl border border-slate-800 bg-slate-900 p-5 transition hover:border-cyan-700 hover:bg-slate-800 active:scale-[0.98] focus-visible:outline focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-cyan-400"
                >
                  <div className="flex items-start justify-between gap-4">
                    <div className="grid h-11 w-11 shrink-0 place-items-center rounded-xl border border-cyan-900/60 bg-cyan-950/20 text-cyan-400 transition group-hover:border-cyan-700">
                      <AppIcon name={item.icon} className="h-5 w-5" />
                    </div>
                    <span className="mt-1 text-slate-500 transition group-hover:translate-x-1 group-hover:text-cyan-400">→</span>
                  </div>
                  <h3 className="mt-4 text-lg font-semibold text-slate-100 group-hover:text-cyan-300">{item.title}</h3>
                  <p className="mt-2 text-sm leading-6 text-slate-400">{item.description}</p>
                  <span className="mt-4 inline-block text-sm font-semibold text-cyan-400">Open</span>
                </Link>
              ))}
            </div>
          </section>
        )}

        {isSuperAdmin && (
          <section className="mt-6 rounded-xl border border-cyan-900 bg-cyan-950/20 p-5">
            <h2 className="text-lg font-semibold">Platform administration</h2>
            <p className="mt-2 text-sm text-slate-300">Create and manage companies, review applications, and manage subscription plans from Quick access.</p>
          </section>
        )}
        {!isSuperAdmin && !activeMembership && (
          <section className="mt-6 rounded-xl border border-amber-900 bg-amber-950/20 p-5">
            <h2 className="text-lg font-semibold">Company membership required</h2>
            {applicationError && (
              <p role="alert" className="mt-2 text-sm text-red-300">Could not load your company applications: {applicationError}</p>
            )}
            {applicationsLoading && <p className="mt-2 text-sm text-slate-300">Checking company application status...</p>}
            {!applicationsLoading && !applicationError && hasApprovedApplication && (
              <p className="mt-2 text-sm text-slate-300">
                Your company application is approved, but company access is not attached to this account yet. Do not submit another application; sign in again or contact the platform administrator.
              </p>
            )}
            {!applicationsLoading && !applicationError && !hasApprovedApplication && hasPendingApplication && (
              <p className="mt-2 text-sm text-slate-300">Your company application is waiting for review. Please do not submit a duplicate.</p>
            )}
            {!applicationsLoading && !applicationError && !hasApprovedApplication && !hasPendingApplication && employeeLinkStatus === 'NO_MATCH' && (
              <p className="mt-2 text-sm text-slate-300">
                No active employee record matches this verified email. If you are an employee, ask your company admin to add this exact email.
              </p>
            )}
            {employeeLinkStatus === 'NO_MATCH' && !hasApprovedApplication && !hasPendingApplication && (
              <p className="mt-2 text-sm text-slate-300">After the employee record is added, sign in again to link it.</p>
            )}
            {employeeLinkStatus === 'EMAIL_NOT_VERIFIED' && (
              <p className="mt-2 text-sm text-slate-300">
                Verify your email address before using it to link an employee record.
              </p>
            )}
            {!applicationsLoading && !applicationError && !hasApprovedApplication && !hasPendingApplication && (
              <Link to="/app/company/application" className="mt-3 inline-flex min-h-11 items-center rounded-lg bg-cyan-500 px-4 py-2 text-sm font-semibold text-slate-950">
                Submit company application
              </Link>
            )}
            {employeeLinkStatus.startsWith('ERROR:') && (
              <p role="alert" className="mt-2 text-sm text-red-300">
                Employee account linking failed: {employeeLinkStatus.slice(6)}
              </p>
            )}
          </section>
        )}
        {!isSuperAdmin && activeMembership?.role === 'COMPANY_ADMIN' && (
          <section className="mt-6 rounded-xl border border-slate-800 bg-slate-900 p-5">
            <h2 className="text-lg font-semibold">Organization management</h2>
            <div className="mt-3 flex flex-wrap gap-3">
              <Link to="/app/company/organization" className="inline-flex min-h-11 items-center rounded-lg bg-cyan-500 px-4 py-2 text-sm font-semibold text-slate-950">
                Manage employees and branches
              </Link>
              <Link to="/app/payroll" className="inline-flex min-h-11 items-center rounded-lg border border-slate-700 px-4 py-2 text-sm font-semibold">
                Manage payroll
              </Link>
              <Link to="/app/subscription" className="inline-flex min-h-11 items-center rounded-lg border border-slate-700 px-4 py-2 text-sm font-semibold">
                Billing and branding
              </Link>
            </div>
          </section>
        )}
      </div>
    </main>
  )
}
