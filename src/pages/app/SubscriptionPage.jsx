import { useEffect, useState } from 'react'
import { supabase } from '../../lib/supabase'
import { useAuth } from '../../context/useAuth'

export default function SubscriptionPage() {
  const { activeMembership } = useAuth()
  const companyId = activeMembership?.company_id
  const [plans, setPlans] = useState([])
  const [usage, setUsage] = useState(null)
  const [settings, setSettings] = useState(null)
  const [payments, setPayments] = useState([])
  const [error, setError] = useState('')
  const [success, setSuccess] = useState('')

  async function loadData() {
    if (!companyId) return
    setError('')
    const [planResult, usageResult, settingsResult, paymentResult] = await Promise.all([
      supabase.from('subscription_plans').select('id,name,code,pricing_model,monthly_price_minor,currency,per_employee_price_minor,employee_limit,trial_days,features').eq('is_active', true).order('monthly_price_minor'),
      supabase.rpc('get_company_usage', { p_company_id: companyId }),
      supabase.from('company_settings').select('brand_name,logo_url,brand_color,login_tagline,white_label_enabled').eq('company_id', companyId).maybeSingle(),
      supabase.from('payments').select('id,provider,amount_minor,currency,status,paid_at,created_at').eq('company_id', companyId).order('created_at', { ascending: false }),
    ])
    setPlans(planResult.data ?? [])
    setUsage(usageResult.data ?? null)
    setSettings(settingsResult.data ?? null)
    setPayments(paymentResult.data ?? [])
  }

  useEffect(() => {
    if (!companyId) return
    Promise.all([
      supabase.from('subscription_plans').select('id,name,code,pricing_model,monthly_price_minor,currency,per_employee_price_minor,employee_limit,trial_days,features').eq('is_active', true).order('monthly_price_minor'),
      supabase.rpc('get_company_usage', { p_company_id: companyId }),
      supabase.from('company_settings').select('brand_name,logo_url,brand_color,login_tagline,white_label_enabled').eq('company_id', companyId).maybeSingle(),
      supabase.from('payments').select('id,provider,amount_minor,currency,status,paid_at,created_at').eq('company_id', companyId).order('created_at', { ascending: false }),
    ]).then(([planResult, usageResult, settingsResult, paymentResult]) => {
      setPlans(planResult.data ?? [])
      setUsage(usageResult.data ?? null)
      setSettings(settingsResult.data ?? null)
      setPayments(paymentResult.data ?? [])
    })
  }, [companyId])

  async function requestPlan(planId) {
    setError('')
    setSuccess('')
    const { error: rpcError } = await supabase.rpc('change_company_subscription', {
      p_company_id: companyId,
      p_plan_id: planId,
    })
    if (rpcError) setError(rpcError.message)
    else {
      setSuccess('Subscription change is recorded. Payment verification is required before activation.')
      await loadData()
    }
  }

  async function saveBranding(event) {
    event.preventDefault()
    setError('')
    setSuccess('')
    const form = new FormData(event.currentTarget)
    const { error: rpcError } = await supabase.rpc('update_company_branding', {
      p_company_id: companyId,
      p_brand_name: form.get('brandName')?.toString() || null,
      p_brand_color: form.get('brandColor')?.toString() || '#0891b2',
      p_logo_url: form.get('logoUrl')?.toString() || null,
      p_login_tagline: form.get('loginTagline')?.toString() || null,
    })
    if (rpcError) setError(rpcError.message)
    else {
      setSuccess('White-label settings saved.')
      await loadData()
    }
  }

  function formatMinor(amount, currency) {
    return new Intl.NumberFormat('en-IN', {
      style: 'currency',
      currency: currency || 'INR',
    }).format((amount || 0) / 100)
  }

  return (
    <main className="min-h-screen bg-slate-950 px-4 py-8 text-slate-100">
      <div className="mx-auto max-w-6xl">
        <p className="text-sm font-semibold uppercase tracking-widest text-cyan-400">Subscription and branding</p>
        <h1 className="mt-2 text-3xl font-bold">Billing and white-label</h1>

        {error && <div role="alert" className="mt-5 rounded-lg border border-red-800 bg-red-950/40 p-3 text-sm text-red-200">{error}</div>}
        {success && <div role="status" className="mt-5 rounded-lg border border-emerald-800 bg-emerald-950/40 p-3 text-sm text-emerald-200">{success}</div>}

        {usage && (
          <section className="mt-6 grid gap-4 md:grid-cols-4">
            <article className="rounded-xl border border-slate-800 bg-slate-900 p-5"><p className="text-sm text-slate-400">Plan</p><p className="mt-2 text-xl font-semibold">{usage.plan_name || 'None'}</p></article>
            <article className="rounded-xl border border-slate-800 bg-slate-900 p-5"><p className="text-sm text-slate-400">Status</p><p className="mt-2 text-xl font-semibold">{usage.subscription_status || 'None'}</p></article>
            <article className="rounded-xl border border-slate-800 bg-slate-900 p-5"><p className="text-sm text-slate-400">Employees</p><p className="mt-2 text-xl font-semibold">{usage.active_employees}{usage.employee_limit ? ` / ${usage.employee_limit}` : ''}</p></article>
            <article className="rounded-xl border border-slate-800 bg-slate-900 p-5"><p className="text-sm text-slate-400">Trial ends</p><p className="mt-2 text-xl font-semibold">{usage.trial_end_at ? new Date(usage.trial_end_at).toLocaleDateString() : 'No trial'}</p></article>
          </section>
        )}

        <section className="mt-6 rounded-xl border border-slate-800 bg-slate-900 p-5">
          <h2 className="text-xl font-semibold">Available plans</h2>
          <div className="mt-4 grid gap-4 md:grid-cols-2 lg:grid-cols-3">
            {plans.map((plan) => (
              <article key={plan.id} className="rounded-xl border border-slate-700 p-5">
                <p className="text-lg font-semibold">{plan.name}</p>
                <p className="mt-2 text-2xl font-bold">
                  {plan.pricing_model === 'PER_EMPLOYEE'
                    ? `${formatMinor(plan.per_employee_price_minor, plan.currency)} / employee`
                    : formatMinor(plan.monthly_price_minor, plan.currency)}
                </p>
                <p className="mt-2 text-sm text-slate-400">{plan.employee_limit ? `Up to ${plan.employee_limit} employees` : 'Unlimited employee pricing'}</p>
                <button type="button" onClick={() => requestPlan(plan.id)} className="mt-4 w-full rounded-lg border border-cyan-700 px-3 py-2 text-sm font-semibold text-cyan-300">Request plan change</button>
              </article>
            ))}
          </div>
          <p className="mt-4 text-xs text-slate-500">No payment is activated automatically. A configured, server-verified payment provider is required.</p>
        </section>

        <div className="mt-6 grid gap-6 lg:grid-cols-[0.75fr_1.25fr]">
          <section className="rounded-xl border border-slate-800 bg-slate-900 p-5">
            <h2 className="text-xl font-semibold">White-label settings</h2>
            <form onSubmit={saveBranding} className="mt-4 space-y-3">
              <input name="brandName" defaultValue={settings?.brand_name || ''} placeholder="Brand name" className="w-full rounded-lg border border-slate-700 bg-slate-950 px-3 py-2.5" />
              <input name="brandColor" type="color" defaultValue={settings?.brand_color || '#0891b2'} className="h-11 w-full rounded-lg border border-slate-700 bg-slate-950 px-2" />
              <input name="logoUrl" defaultValue={settings?.logo_url || ''} placeholder="Logo URL" className="w-full rounded-lg border border-slate-700 bg-slate-950 px-3 py-2.5" />
              <input name="loginTagline" defaultValue={settings?.login_tagline || ''} placeholder="Login tagline" className="w-full rounded-lg border border-slate-700 bg-slate-950 px-3 py-2.5" />
              <button type="submit" className="w-full rounded-lg bg-cyan-500 px-4 py-2.5 font-semibold text-slate-950">Save branding</button>
            </form>
          </section>

          <section className="rounded-xl border border-slate-800 bg-slate-900 p-5">
            <h2 className="text-xl font-semibold">Payment history</h2>
            {payments.length === 0 ? (
              <p className="mt-4 text-sm text-slate-400">No payments recorded.</p>
            ) : (
              <div className="mt-4 space-y-3">
                {payments.map((payment) => (
                  <article key={payment.id} className="flex items-center justify-between rounded-lg border border-slate-800 p-4">
                    <div><p className="font-semibold">{payment.provider || 'No provider'}</p><p className="text-xs text-slate-400">{new Date(payment.created_at).toLocaleString()}</p></div>
                    <div className="text-right"><p>{formatMinor(payment.amount_minor, payment.currency)}</p><p className="text-xs text-slate-400">{payment.status}</p></div>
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
