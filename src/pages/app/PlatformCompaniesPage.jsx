import { useCallback, useEffect, useState } from 'react'
import { supabase } from '../../lib/supabase'

const initialForm = {
  companyName: '',
  adminEmail: '',
  companyEmail: '',
  legalName: '',
  phone: '',
  address: '',
  timezone: 'Asia/Kolkata',
}

export default function PlatformCompaniesPage() {
  const [companies, setCompanies] = useState([])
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
    if (loadError) setError(loadError.message)
    else setCompanies(data ?? [])
    setLoading(false)
  }, [])

  useEffect(() => {
    loadCompanies()
  }, [loadCompanies])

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
    <main className="min-h-full bg-slate-950 px-4 py-8 text-slate-100 sm:px-6">
      <div className="mx-auto max-w-6xl">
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

        <div className="mt-6 grid items-start gap-6 lg:grid-cols-[0.85fr_1.15fr]">
          <section className="rounded-xl border border-slate-800 bg-slate-900 p-5">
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

          <section className="rounded-xl border border-slate-800 bg-slate-900 p-5">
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
                        {company.email && <p className="mt-1 text-sm text-slate-400">{company.email}</p>}
                        <p className="mt-1 text-xs text-slate-500">{company.timezone}</p>
                      </div>
                      <span className={`rounded-full border px-2.5 py-1 text-xs ${company.status === 'ACTIVE' ? 'border-emerald-800 text-emerald-300' : 'border-slate-700 text-slate-300'}`}>
                        {company.status}
                      </span>
                    </div>
                    <p className="mt-3 text-xs text-slate-500">Created {new Date(company.created_at).toLocaleDateString()}</p>
                  </article>
                ))}
              </div>
            )}
          </section>
        </div>
      </div>
    </main>
  )
}
