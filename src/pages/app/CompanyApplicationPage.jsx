import { useEffect, useState } from 'react'
import { useForm } from 'react-hook-form'
import { zodResolver } from '@hookform/resolvers/zod'
import { z } from 'zod'
import { supabase } from '../../lib/supabase'
import { useAuth } from '../../context/useAuth'

const schema = z.object({
  companyName: z.string().trim().min(2, 'Company name is required'),
  legalName: z.string().trim().optional(),
  email: z.string().trim().email('Enter a valid company email'),
  phone: z.string().trim().optional(),
  address: z.string().trim().optional(),
  timezone: z.string().trim().min(1).default('Asia/Kolkata'),
})

export default function CompanyApplicationPage() {
  const { user, profile, activeMembership, signOut } = useAuth()
  const [applications, setApplications] = useState([])
  const [applicationsLoading, setApplicationsLoading] = useState(true)
  const [loadError, setLoadError] = useState('')
  const [submitError, setSubmitError] = useState('')
  const [success, setSuccess] = useState('')
  const [registerAnother, setRegisterAnother] = useState(false)
  const [editingApplication, setEditingApplication] = useState(null)

  async function handleSignOut() {
    await signOut()
  }

  const { register, handleSubmit, reset, formState: { errors, isSubmitting } } =
    useForm({
      resolver: zodResolver(schema),
      defaultValues: {
        email: user?.email ?? '',
        timezone: 'Asia/Kolkata',
      },
    })

  async function loadApplications() {
    setApplicationsLoading(true)
    setLoadError('')
    const { data, error } = await supabase
      .from('company_applications')
      .select('id, company_name, legal_name, email, phone, address, timezone, status, review_notes, created_at')
      .order('created_at', { ascending: false })
    if (error) setLoadError(error.message)
    else setApplications(data ?? [])
    setApplicationsLoading(false)
  }

  useEffect(() => {
    if (!user) return
    supabase
      .from('company_applications')
      .select('id, company_name, legal_name, email, phone, address, timezone, status, review_notes, created_at')
      .order('created_at', { ascending: false })
      .then(({ data, error }) => {
        if (error) setLoadError(error.message)
        else setApplications(data ?? [])
        setApplicationsLoading(false)
      })
  }, [user])

  const hasApprovedApplication = applications.some((application) => application.status === 'APPROVED')
  const hasPendingApplication = applications.some((application) => application.status === 'PENDING')
  const showApplicationForm = !applicationsLoading
    && !loadError
    && (!hasPendingApplication || Boolean(editingApplication))
    && (!hasApprovedApplication || (activeMembership && registerAnother))

  async function onSubmit(values) {
    setSubmitError('')
    setSuccess('')
    if (!showApplicationForm) {
      setSubmitError('An application is already pending or approved. Do not submit a duplicate.')
      return
    }
    const args = {
      p_company_name: values.companyName,
      p_legal_name: values.legalName || null,
      p_email: values.email,
      p_phone: values.phone || null,
      p_address: values.address || null,
      p_timezone: values.timezone,
    }
    const { error } = editingApplication
      ? await supabase.rpc('update_company_application', {
          p_application_id: editingApplication.id,
          ...args,
        })
      : await supabase.rpc('submit_company_application', args)
    if (error) {
      setSubmitError(error.message)
      return
    }
    setSuccess(editingApplication ? 'Company application updated.' : 'Company application submitted successfully.')
    setEditingApplication(null)
    reset({ email: user?.email ?? '', timezone: 'Asia/Kolkata' })
    await loadApplications()
  }

  function editApplication(application) {
    setEditingApplication(application)
    setSubmitError('')
    setSuccess('')
    reset({
      companyName: application.company_name,
      legalName: application.legal_name ?? '',
      email: application.email,
      phone: application.phone ?? '',
      address: application.address ?? '',
      timezone: application.timezone || 'Asia/Kolkata',
    })
  }

  async function deleteApplication(application) {
    if (!window.confirm(`Permanently delete the pending application for "${application.company_name}"?`)) return
    setSubmitError('')
    setSuccess('')
    const { error } = await supabase.rpc('delete_company_application', {
      p_application_id: application.id,
    })
    if (error) {
      setSubmitError(error.message)
      return
    }
    if (editingApplication?.id === application.id) {
      setEditingApplication(null)
      reset({ email: user?.email ?? '', timezone: 'Asia/Kolkata' })
    }
    setSuccess('Pending company application permanently deleted.')
    await loadApplications()
  }

  return (
    <main className="min-h-screen min-w-0 overflow-x-clip bg-slate-950 px-4 py-6 text-slate-100 sm:px-6 sm:py-8 lg:px-8">
      <header className="mx-auto mb-8 flex min-w-0 max-w-6xl flex-wrap items-center justify-between gap-3 border-b border-slate-800 pb-4 xl:max-w-7xl">
        <div className="min-w-0 break-words">
          <p className="text-xs font-semibold uppercase tracking-widest text-cyan-400">Attendance Pro</p>
          <p className="mt-1 text-sm text-slate-400">{profile?.full_name || user?.email}</p>
        </div>
        <button type="button" onClick={handleSignOut} className="min-h-11 shrink-0 rounded-lg border border-slate-700 px-3 py-2 text-sm hover:bg-slate-800">
          Sign out
        </button>
      </header>
      <div className="mx-auto min-w-0 max-w-6xl xl:max-w-7xl">
        <p className="text-sm font-semibold uppercase tracking-widest text-cyan-400">Company registration</p>
        <h1 className="mt-2 text-3xl font-bold">Register a company</h1>
        <p className="mt-2 text-slate-400">
          Applicant: {profile?.full_name || user?.email}
        </p>

        <div className="mt-8 grid gap-6 lg:grid-cols-[1fr_0.8fr]">
          <section className="min-w-0 rounded-xl border border-slate-800 bg-slate-900 p-4 sm:p-5">
            <h2 className="text-xl font-semibold">{editingApplication ? 'Edit application' : 'Application details'}</h2>
            {submitError && <div role="alert" className="mt-4 rounded-lg border border-red-800 bg-red-950/40 p-3 text-sm text-red-200">{submitError}</div>}
            {success && <div role="status" className="mt-4 rounded-lg border border-emerald-800 bg-emerald-950/40 p-3 text-sm text-emerald-200">{success}</div>}

            {applicationsLoading ? (
              <p className="mt-4 text-sm text-slate-400">Checking existing applications...</p>
            ) : loadError ? (
              <p role="alert" className="mt-4 text-sm text-red-300">Applications could not be checked, so a new one cannot be submitted: {loadError}</p>
            ) : hasPendingApplication && !editingApplication ? (
              <p className="mt-4 text-sm text-slate-300">An application is already pending. Wait for review instead of submitting another.</p>
            ) : hasApprovedApplication && !activeMembership ? (
              <p className="mt-4 text-sm text-slate-300">Your application is already approved. Company access is not attached yet; do not submit another application. Sign in again or contact the platform administrator.</p>
            ) : hasApprovedApplication && activeMembership && !registerAnother ? (
              <div className="mt-4">
                <p className="text-sm text-slate-300">This account already has approved company access.</p>
                <button type="button" onClick={() => setRegisterAnother(true)} className="mt-3 rounded-lg border border-slate-700 px-4 py-2 text-sm">
                  Register another company
                </button>
              </div>
            ) : (
            <form key={editingApplication?.id ?? 'new-application'} onSubmit={handleSubmit(onSubmit)} className="mt-5 grid gap-4 sm:grid-cols-2" noValidate>
              <div className="sm:col-span-2">
                <label htmlFor="companyName" className="mb-2 block text-sm font-medium">Company name</label>
                <input id="companyName" className="w-full rounded-lg border border-slate-700 bg-slate-950 px-3 py-2.5" {...register('companyName')} />
                {errors.companyName && <p className="mt-1 text-sm text-red-300">{errors.companyName.message}</p>}
              </div>
              <div>
                <label htmlFor="legalName" className="mb-2 block text-sm font-medium">Legal name</label>
                <input id="legalName" className="w-full rounded-lg border border-slate-700 bg-slate-950 px-3 py-2.5" {...register('legalName')} />
              </div>
              <div>
                <label htmlFor="email" className="mb-2 block text-sm font-medium">Company email</label>
                <input id="email" type="email" className="w-full rounded-lg border border-slate-700 bg-slate-950 px-3 py-2.5" {...register('email')} />
                {errors.email && <p className="mt-1 text-sm text-red-300">{errors.email.message}</p>}
              </div>
              <div>
                <label htmlFor="phone" className="mb-2 block text-sm font-medium">Phone</label>
                <input id="phone" className="w-full rounded-lg border border-slate-700 bg-slate-950 px-3 py-2.5" {...register('phone')} />
              </div>
              <div>
                <label htmlFor="timezone" className="mb-2 block text-sm font-medium">Timezone</label>
                <input id="timezone" className="w-full rounded-lg border border-slate-700 bg-slate-950 px-3 py-2.5" {...register('timezone')} />
              </div>
              <div className="sm:col-span-2">
                <label htmlFor="address" className="mb-2 block text-sm font-medium">Address</label>
                <textarea id="address" rows="3" className="w-full rounded-lg border border-slate-700 bg-slate-950 px-3 py-2.5" {...register('address')} />
              </div>
              <button type="submit" disabled={isSubmitting} className="rounded-lg bg-cyan-500 px-4 py-2.5 font-semibold text-slate-950 disabled:opacity-50 sm:col-span-2">
                {isSubmitting ? 'Saving...' : editingApplication ? 'Save changes' : 'Submit application'}
              </button>
              {editingApplication && (
                <button type="button" onClick={() => {
                  setEditingApplication(null)
                  reset({ email: user?.email ?? '', timezone: 'Asia/Kolkata' })
                }} className="rounded-lg border border-slate-700 px-4 py-2.5 text-sm sm:col-span-2">
                  Cancel edit
                </button>
              )}
            </form>
            )}
          </section>

          <section className="min-w-0 rounded-xl border border-slate-800 bg-slate-900 p-4 sm:p-5">
            <h2 className="text-xl font-semibold">My applications</h2>
            {loadError && <div role="alert" className="mt-4 rounded-lg border border-red-800 p-3 text-sm text-red-200">{loadError}</div>}
            {applications.length === 0 ? (
              <p className="mt-4 text-sm text-slate-400">No applications submitted.</p>
            ) : (
              <div className="mt-4 space-y-3">
                {applications.map((application) => (
                  <article key={application.id} className="rounded-lg border border-slate-800 p-4">
                    <div className="flex min-w-0 flex-wrap items-start justify-between gap-3">
                      <h3 className="min-w-0 break-words font-semibold">{application.company_name}</h3>
                      <span className="rounded-full border border-slate-700 px-2 py-1 text-xs">{application.status}</span>
                    </div>
                    {application.review_notes && <p className="mt-2 text-sm text-slate-400">{application.review_notes}</p>}
                    {application.status === 'PENDING' && (
                      <div className="mt-3 flex flex-wrap gap-2">
                        <button type="button" onClick={() => editApplication(application)} className="min-h-10 rounded-lg border border-slate-700 px-3 py-2 text-xs">Edit</button>
                        <button type="button" onClick={() => deleteApplication(application)} className="min-h-10 rounded-lg border border-red-800 px-3 py-2 text-xs text-red-300">Delete</button>
                      </div>
                    )}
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
