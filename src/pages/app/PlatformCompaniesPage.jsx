import { useCallback, useEffect, useState } from 'react'
import { supabase } from '../../lib/supabase'

export default function PlatformCompaniesPage() {
  const [companies, setCompanies] = useState([])
  const [plans, setPlans] = useState([])
  const [subscriptions, setSubscriptions] = useState({})
  const [subscriptionEditor, setSubscriptionEditor] = useState(null)
  const [subscriptionBusy, setSubscriptionBusy] = useState(false)
  const [loading, setLoading] = useState(true)
  const [saving, setSaving] = useState(false)
  const [error, setError] = useState('')
  const [success, setSuccess] = useState('')

  const loadCompanies = useCallback(async () => {
    if (!supabase) {
      setError('Supabase is not configured.')
      setLoading(false)
      return
    }

    setError('')
    const { data, error: loadError } = await supabase
      .from('companies')
      .select('id,name,slug,email,timezone,status,created_at')
      .order('created_at', { ascending: false })
    if (loadError) {
      setError(loadError.message)
      setLoading(false)
      return
    }

    const companyRows = data ?? []
    setCompanies(companyRows)
    const [planResult, ...usageResults] = await Promise.all([
      supabase.from('subscription_plans').select('id,name,code,is_active').eq('is_active', true).order('name'),
      ...companyRows.map((company) => supabase.rpc('get_company_usage', { p_company_id: company.id })),
    ])
    if (planResult.error) setError(planResult.error.message)
    setPlans(planResult.data ?? [])
    setSubscriptions(Object.fromEntries(companyRows.map((company, index) => [company.id, usageResults[index]?.data ?? null])))
    setLoading(false)
  }, [])

  useEffect(() => {
    loadCompanies()
  }, [loadCompanies])

  function toDateTimeLocal(value) {
    if (!value) return ''
    const date = new Date(value)
    if (Number.isNaN(date.getTime())) return ''
    const offset = date.getTimezoneOffset()
    return new Date(date.getTime() - offset * 60000).toISOString().slice(0, 16)
  }

  function openSubscriptionEditor(company) {
    const usage = subscriptions[company.id]
    setSubscriptionEditor({
      companyId: company.id,
      companyName: company.name,
      planId: usage?.current_plan?.id || plans[0]?.id || '',
      status: usage?.subscription_status || 'SUSPENDED',
      startAt: toDateTimeLocal(usage?.subscription_start_at),
      endAt: toDateTimeLocal(usage?.subscription_end_at),
      trialEndAt: toDateTimeLocal(usage?.trial_end_at),
    })
  }

  async function saveSubscription(event) {
    event.preventDefault()
    if (!subscriptionEditor?.planId) {
      setError('Select a subscription plan.')
      return
    }
    setSubscriptionBusy(true)
    setError('')
    setSuccess('')
    const { error: saveError } = await supabase.rpc('change_company_subscription', {
      p_company_id: subscriptionEditor.companyId,
      p_plan_id: subscriptionEditor.planId,
      p_status: subscriptionEditor.status,
      p_start_at: subscriptionEditor.startAt ? new Date(subscriptionEditor.startAt).toISOString() : null,
      p_end_at: subscriptionEditor.endAt ? new Date(subscriptionEditor.endAt).toISOString() : null,
      p_trial_end_at: subscriptionEditor.trialEndAt ? new Date(subscriptionEditor.trialEndAt).toISOString() : null,
    })
    setSubscriptionBusy(false)
    if (saveError) {
      setError(saveError.message)
      return
    }
    setSuccess(`Subscription updated for ${subscriptionEditor.companyName}.`)
    setSubscriptionEditor(null)
    await loadCompanies()
  }

  async function createCompany(event) {
    event.preventDefault()
    const formElement = event.currentTarget
    const values = new FormData(formElement)
    setError('')
    setSuccess('')
    setSaving(true)

    const { data, error: createError } = await supabase.rpc('create_company_as_super_admin', {
      p_company_name: values.get('companyName')?.toString().trim(),
      p_admin_email: values.get('adminEmail')?.toString().trim(),
      p_company_email: values.get('companyEmail')?.toString().trim() || null,
      p_legal_name: values.get('legalName')?.toString().trim() || null,
      p_phone: values.get('phone')?.toString().trim() || null,
      p_address: values.get('address')?.toString().trim() || null,
      p_timezone: values.get('timezone')?.toString().trim() || 'Asia/Kolkata',
    })

    setSaving(false)
    if (createError) {
      setError(createError.message)
      return
    }
    if (!data) {
      setError('Company creation did not return a company ID.')
      return
    }

    formElement.reset()
    setSuccess('Company created. The selected verified user is now its Company Admin with a trial subscription.')
    await loadCompanies()
  }

  return (
    <main className="min-h-full min-w-0 overflow-x-clip bg-slate-950 px-4 py-6 text-slate-100 sm:px-6 sm:py-8 lg:px-8">
      <div className="mx-auto min-w-0 max-w-6xl xl:max-w-7xl">
        <p className="text-sm font-semibold uppercase tracking-widest text-cyan-400">Platform administration</p>
        <div className="mt-2 flex flex-wrap items-end justify-between gap-3">
          <div>
            <h1 className="text-3xl font-bold">Companies</h1>
            <p className="mt-2 text-sm text-slate-400">Create companies, assign a verified account as Company Admin, and review the company directory.</p>
          </div>
          <span className="rounded-full border border-slate-700 px-3 py-1.5 text-sm text-slate-300">
            {companies.length} {companies.length === 1 ? 'company' : 'companies'}
          </span>
        </div>

        {error && <div role="alert" className="mt-5 rounded-lg border border-red-800 bg-red-950/40 p-3 text-sm text-red-200">{error}</div>}
        {success && <div role="status" className="mt-5 rounded-lg border border-emerald-800 bg-emerald-950/40 p-3 text-sm text-emerald-200">{success}</div>}

        <div className="mt-6 grid min-w-0 items-start gap-6 lg:grid-cols-[0.85fr_1.15fr]">
          <section className="min-w-0 rounded-xl border border-slate-800 bg-slate-900 p-4 sm:p-5">
            <h2 className="text-xl font-semibold">Create company</h2>
            <p className="mt-2 text-sm text-slate-400">
              Admin login email must already exist in Supabase Auth and be verified. This form does not create user accounts or send invitations.
            </p>
            <form onSubmit={createCompany} className="mt-5 space-y-3">
              <label className="block text-sm">Company name
                <input name="companyName" required minLength="2" maxLength="160" className="mt-1 w-full rounded-lg border border-slate-700 bg-slate-950 px-3 py-2.5" />
              </label>
              <label className="block text-sm">Company Admin login email
                <input name="adminEmail" type="email" required autoComplete="email" className="mt-1 w-full rounded-lg border border-slate-700 bg-slate-950 px-3 py-2.5" />
              </label>
              <label className="block text-sm">Company contact email <span className="text-slate-500">(optional)</span>
                <input name="companyEmail" type="email" className="mt-1 w-full rounded-lg border border-slate-700 bg-slate-950 px-3 py-2.5" />
              </label>
              <label className="block text-sm">Legal name <span className="text-slate-500">(optional)</span>
                <input name="legalName" className="mt-1 w-full rounded-lg border border-slate-700 bg-slate-950 px-3 py-2.5" />
              </label>
              <label className="block text-sm">Phone <span className="text-slate-500">(optional)</span>
                <input name="phone" type="tel" className="mt-1 w-full rounded-lg border border-slate-700 bg-slate-950 px-3 py-2.5" />
              </label>
              <label className="block text-sm">Address <span className="text-slate-500">(optional)</span>
                <textarea name="address" rows="2" className="mt-1 w-full rounded-lg border border-slate-700 bg-slate-950 px-3 py-2.5" />
              </label>
              <label className="block text-sm">Timezone
                <input name="timezone" required defaultValue="Asia/Kolkata" className="mt-1 w-full rounded-lg border border-slate-700 bg-slate-950 px-3 py-2.5" />
              </label>
              <button type="submit" disabled={saving} className="w-full rounded-lg bg-cyan-500 px-4 py-2.5 font-semibold text-slate-950 disabled:opacity-50">
                {saving ? 'Creating company...' : 'Create company'}
              </button>
            </form>
          </section>

          <section className="min-w-0 rounded-xl border border-slate-800 bg-slate-900 p-4 sm:p-5">
            <h2 className="text-xl font-semibold">Company directory</h2>
            {loading ? (
              <p className="mt-4 text-sm text-slate-400">Loading companies...</p>
            ) : companies.length === 0 ? (
              <p className="mt-4 rounded-lg border border-slate-800 p-4 text-sm text-slate-400">No companies have been created yet.</p>
            ) : (
              <div className="mt-4 space-y-3">
                {companies.map((company) => (
                  <article key={company.id} className="rounded-lg border border-slate-800 p-4">
                    <div className="flex flex-wrap items-start justify-between gap-3">
                      <div className="min-w-0">
                        <h3 className="truncate font-semibold">{company.name}</h3>
                        <p className="mt-1 break-all text-xs text-slate-400">{company.slug}</p>
                        {company.email && <p className="mt-1 break-all text-sm text-slate-400">{company.email}</p>}
                        <p className="mt-1 text-xs text-slate-500">{company.timezone}</p>
                      </div>
                      <span className={`rounded-full border px-2.5 py-1 text-xs ${company.status === 'ACTIVE' ? 'border-emerald-800 text-emerald-300' : 'border-slate-700 text-slate-300'}`}>
                        {company.status}
                      </span>
                    </div>
                    {subscriptions[company.id] && (
                      <div className="mt-3 rounded-lg border border-slate-800 bg-slate-950/40 p-3">
                        <p className="text-xs uppercase tracking-wide text-slate-500">Subscription</p>
                        <p className="mt-1 font-semibold">
                          {subscriptions[company.id]?.current_plan?.name || 'No plan assigned'}
                          <span className="ml-2 text-sm font-normal text-cyan-300">
                            {subscriptions[company.id]?.subscription_status || 'No status'}
                          </span>
                        </p>
                        <p className="mt-1 text-xs text-slate-400">
                          Start {subscriptions[company.id]?.subscription_start_at ? new Date(subscriptions[company.id].subscription_start_at).toLocaleString() : 'Not set'}
                          {' · '}End {subscriptions[company.id]?.subscription_end_at ? new Date(subscriptions[company.id].subscription_end_at).toLocaleString() : 'Not set'}
                        </p>
                        {subscriptions[company.id]?.trial_end_at && (
                          <p className="mt-1 text-xs text-slate-400">
                            Trial end {new Date(subscriptions[company.id].trial_end_at).toLocaleString()}
                          </p>
                        )}
                      </div>
                    )}
                    <button type="button" onClick={() => openSubscriptionEditor(company)} className="mt-3 rounded-lg border border-cyan-700 px-3 py-2 text-sm font-semibold text-cyan-300">
                      Manage subscription
                    </button>
                    <p className="mt-3 text-xs text-slate-500">Created {new Date(company.created_at).toLocaleDateString()}</p>
                  </article>
                ))}
              </div>
            )}
          </section>
        </div>
        {subscriptionEditor && (
          <div className="fixed inset-0 z-[70] flex items-center justify-center bg-slate-950/80 p-4" role="presentation" onMouseDown={(event) => {
            if (event.target === event.currentTarget && !subscriptionBusy) setSubscriptionEditor(null)
          }}>
            <form onSubmit={saveSubscription} role="dialog" aria-modal="true" aria-label="Manage company subscription" className="w-full max-w-lg rounded-xl border border-slate-700 bg-slate-900 p-5 shadow-2xl">
              <div className="flex items-start justify-between gap-3">
                <div>
                  <p className="text-xs font-semibold uppercase tracking-widest text-cyan-400">Subscription management</p>
                  <h2 className="mt-1 text-xl font-semibold">{subscriptionEditor.companyName}</h2>
                </div>
                <button type="button" disabled={subscriptionBusy} onClick={() => setSubscriptionEditor(null)} className="rounded-md border border-slate-700 px-2 py-1 text-sm">Close</button>
              </div>
              <div className="mt-5 grid gap-3 sm:grid-cols-2">
                <label className="block text-sm sm:col-span-2">Plan
                  <select required value={subscriptionEditor.planId} onChange={(event) => setSubscriptionEditor((current) => ({ ...current, planId: event.target.value }))} className="mt-1 w-full rounded-lg border border-slate-700 bg-slate-950 px-3 py-2.5">
                    <option value="">Select plan</option>
                    {plans.map((plan) => <option key={plan.id} value={plan.id}>{plan.name} ({plan.code})</option>)}
                  </select>
                </label>
                <label className="block text-sm sm:col-span-2">Status
                  <select value={subscriptionEditor.status} onChange={(event) => setSubscriptionEditor((current) => ({ ...current, status: event.target.value }))} className="mt-1 w-full rounded-lg border border-slate-700 bg-slate-950 px-3 py-2.5">
                    {['TRIAL', 'ACTIVE', 'EXPIRED', 'SUSPENDED', 'CANCELLED'].map((status) => <option key={status} value={status}>{status}</option>)}
                  </select>
                </label>
                <label className="block text-sm">Start
                  <input type="datetime-local" value={subscriptionEditor.startAt} onChange={(event) => setSubscriptionEditor((current) => ({ ...current, startAt: event.target.value }))} className="mt-1 w-full rounded-lg border border-slate-700 bg-slate-950 px-3 py-2.5" />
                </label>
                <label className="block text-sm">End
                  <input type="datetime-local" value={subscriptionEditor.endAt} onChange={(event) => setSubscriptionEditor((current) => ({ ...current, endAt: event.target.value }))} className="mt-1 w-full rounded-lg border border-slate-700 bg-slate-950 px-3 py-2.5" />
                </label>
                <label className="block text-sm sm:col-span-2">Trial end
                  <input type="datetime-local" value={subscriptionEditor.trialEndAt} onChange={(event) => setSubscriptionEditor((current) => ({ ...current, trialEndAt: event.target.value }))} className="mt-1 w-full rounded-lg border border-slate-700 bg-slate-950 px-3 py-2.5" />
                </label>
              </div>
              <button type="submit" disabled={subscriptionBusy} className="mt-5 w-full rounded-lg bg-cyan-500 px-4 py-2.5 font-semibold text-slate-950 disabled:opacity-50">
                {subscriptionBusy ? 'Saving...' : 'Save subscription'}
              </button>
            </form>
          </div>
        )}
      </div>
    </main>
  )
}
