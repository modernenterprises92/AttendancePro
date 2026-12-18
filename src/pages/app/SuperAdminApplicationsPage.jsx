import { useEffect, useState } from 'react'
import { Link } from 'react-router-dom'
import { supabase } from '../../lib/supabase'

export default function SuperAdminApplicationsPage() {
  const [applications, setApplications] = useState([])
  const [loading, setLoading] = useState(true)
  const [error, setError] = useState('')
  const [processingId, setProcessingId] = useState('')

  async function loadApplications() {
    setLoading(true)
    setError('')
    const { data, error: loadError } = await supabase
      .from('company_applications')
      .select('id, applicant_id, company_name, legal_name, email, phone, address, timezone, status, created_at')
      .eq('status', 'PENDING')
      .order('created_at', { ascending: true })
    if (loadError) setError(loadError.message)
    else setApplications(data ?? [])
    setLoading(false)
  }

  useEffect(() => {
    supabase
      .from('company_applications')
      .select('id, applicant_id, company_name, legal_name, email, phone, address, timezone, status, created_at')
      .eq('status', 'PENDING')
      .order('created_at', { ascending: true })
      .then(({ data, error }) => {
        if (error) setError(error.message)
        else setApplications(data ?? [])
        setLoading(false)
      })
  }, [])

  async function review(applicationId, decision) {
    setProcessingId(applicationId)
    setError('')
    let notes = ''
    if (decision === 'REJECTED') {
      notes = window.prompt('Reason for rejection')?.trim() ?? ''
      if (!notes) {
        setProcessingId('')
        setError('A rejection reason is required.')
        return
      }
    }

    const { error: reviewError } = await supabase.rpc('review_company_application', {
      p_application_id: applicationId,
      p_decision: decision,
      p_review_notes: notes || null,
    })
    if (reviewError) setError(reviewError.message)
    else await loadApplications()
    setProcessingId('')
  }

  return (
    <main className="min-h-screen min-w-0 overflow-x-clip bg-slate-950 px-4 py-6 text-slate-100 sm:px-6 sm:py-8 lg:px-8">
      <div className="mx-auto min-w-0 max-w-6xl xl:max-w-7xl">
        <p className="text-sm font-semibold uppercase tracking-widest text-cyan-400">Platform administration</p>
        <div className="mt-2 flex flex-wrap items-end justify-between gap-3">
          <div>
            <h1 className="text-3xl font-bold">Company applications</h1>
            <p className="mt-2 text-sm text-slate-400">Review applications or create a company directly.</p>
          </div>
          <Link to="/app/platform/companies" className="inline-flex min-h-11 items-center justify-center rounded-lg bg-cyan-500 px-4 py-2.5 text-sm font-semibold text-slate-950">
            Create company
          </Link>
        </div>

        {error && <div role="alert" className="mt-5 rounded-lg border border-red-800 bg-red-950/40 p-3 text-sm text-red-200">{error}</div>}
        {loading ? (
          <p className="mt-8 text-slate-400">Loading applications...</p>
        ) : applications.length === 0 ? (
          <div className="mt-8 rounded-xl border border-slate-800 bg-slate-900 p-6 text-slate-400">
            No pending company applications.
          </div>
        ) : (
          <div className="mt-8 grid gap-4">
            {applications.map((application) => (
              <article key={application.id} className="min-w-0 rounded-xl border border-slate-800 bg-slate-900 p-4 sm:p-5">
                <div className="flex flex-col justify-between gap-4 sm:flex-row">
                  <div className="min-w-0">
                    <h2 className="text-xl font-semibold">{application.company_name}</h2>
                    <p className="mt-1 text-sm text-slate-400">{application.email}</p>
                    {application.address && <p className="mt-2 text-sm text-slate-400">{application.address}</p>}
                    <p className="mt-2 text-xs text-slate-500">Timezone: {application.timezone}</p>
                  </div>
                  <div className="flex flex-wrap items-start gap-2">
                    <button type="button" disabled={processingId === application.id} onClick={() => review(application.id, 'APPROVED')} className="min-h-11 rounded-lg bg-emerald-500 px-3 py-2 text-sm font-semibold text-slate-950 disabled:opacity-50">
                      Approve
                    </button>
                    <button type="button" disabled={processingId === application.id} onClick={() => review(application.id, 'REJECTED')} className="min-h-11 rounded-lg border border-red-800 px-3 py-2 text-sm font-semibold text-red-200 disabled:opacity-50">
                      Reject
                    </button>
                  </div>
                </div>
              </article>
            ))}
          </div>
        )}
      </div>
    </main>
  )
}
