import { useAuth } from '../../context/useAuth'
import { Link } from 'react-router-dom'

export default function DashboardPage() {
  const { profile, activeMembership, isSuperAdmin, employeeLinkStatus, user, signOut } = useAuth()

  async function handleSignOut() {
    await signOut()
  }

  return (
    <main className="min-h-screen bg-slate-950 text-slate-100">
      <header className="border-b border-slate-800 bg-slate-900">
        <div className="mx-auto flex max-w-6xl items-center justify-between px-4 py-4">
          <div>
            <p className="text-xs font-semibold uppercase tracking-widest text-cyan-400">Attendance Pro</p>
            <p className="mt-1 text-sm text-slate-400">{profile?.full_name || user?.email}</p>
          </div>
          <button type="button" onClick={handleSignOut} className="rounded-lg border border-slate-700 px-3 py-2 text-sm hover:bg-slate-800">
            Sign out
          </button>
        </div>
      </header>

      <div className="mx-auto max-w-6xl px-4 py-8">
        <h1 className="text-3xl font-bold">Workspace</h1>
        {activeMembership && (
          <div className="mt-4 flex gap-3">
            <Link to="/app/attendance" className="inline-block rounded-lg bg-cyan-500 px-4 py-2 text-sm font-semibold text-slate-950">
              Open attendance
            </Link>
            <Link to="/app/leave" className="inline-block rounded-lg border border-slate-700 px-4 py-2 text-sm font-semibold">
              Shifts and leave
            </Link>
          </div>
        )}
        <div className="mt-6 grid gap-4 md:grid-cols-3">
          <section className="rounded-xl border border-slate-800 bg-slate-900 p-5">
            <p className="text-sm text-slate-400">Access level</p>
            <p className="mt-2 text-xl font-semibold">
              {isSuperAdmin ? 'SUPER ADMIN' : activeMembership?.role ?? 'NO COMPANY ROLE'}
            </p>
          </section>
          <section className="rounded-xl border border-slate-800 bg-slate-900 p-5">
            <p className="text-sm text-slate-400">Company</p>
            <p className="mt-2 text-xl font-semibold">{activeMembership?.companies?.name ?? 'Not assigned'}</p>
          </section>
          <section className="rounded-xl border border-slate-800 bg-slate-900 p-5">
            <p className="text-sm text-slate-400">Session</p>
            <p className="mt-2 text-xl font-semibold text-emerald-400">Authenticated</p>
          </section>
        </div>

        {isSuperAdmin && (
          <section className="mt-6 rounded-xl border border-cyan-900 bg-cyan-950/20 p-5">
            <h2 className="text-lg font-semibold">Platform administration</h2>
            <Link to="/app/platform/applications" className="mt-3 inline-block rounded-lg bg-cyan-500 px-4 py-2 text-sm font-semibold text-slate-950">
              Review company applications
            </Link>
          </section>
        )}
        {!isSuperAdmin && !activeMembership && (
          <section className="mt-6 rounded-xl border border-amber-900 bg-amber-950/20 p-5">
            <h2 className="text-lg font-semibold">Company membership required</h2>
            {employeeLinkStatus === 'NO_MATCH' && (
              <p className="mt-2 text-sm text-slate-300">
                No active employee record matches this verified email. Ask your company admin to add this exact email, then sign in again.
              </p>
            )}
            {employeeLinkStatus === 'EMAIL_NOT_VERIFIED' && (
              <p className="mt-2 text-sm text-slate-300">
                Verify your email address before using it to link an employee record.
              </p>
            )}
            {employeeLinkStatus.startsWith('ERROR:') && (
              <p role="alert" className="mt-2 text-sm text-red-300">
                Employee account linking failed: {employeeLinkStatus.slice(6)}
              </p>
            )}
            <Link to="/app/company/application" className="mt-3 inline-block rounded-lg bg-cyan-500 px-4 py-2 text-sm font-semibold text-slate-950">
              Submit company application
            </Link>
          </section>
        )}
        {!isSuperAdmin && activeMembership?.role === 'COMPANY_ADMIN' && (
          <section className="mt-6 rounded-xl border border-slate-800 bg-slate-900 p-5">
            <h2 className="text-lg font-semibold">Organization management</h2>
            <div className="mt-3 flex flex-wrap gap-3">
              <Link to="/app/company/organization" className="inline-block rounded-lg bg-cyan-500 px-4 py-2 text-sm font-semibold text-slate-950">
                Manage employees and branches
              </Link>
              <Link to="/app/payroll" className="inline-block rounded-lg border border-slate-700 px-4 py-2 text-sm font-semibold">
                Manage payroll
              </Link>
              <Link to="/app/subscription" className="inline-block rounded-lg border border-slate-700 px-4 py-2 text-sm font-semibold">
                Billing and branding
              </Link>
            </div>
          </section>
        )}
      </div>
    </main>
  )
}
