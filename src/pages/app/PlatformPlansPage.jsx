import { useEffect, useState } from 'react'
import { supabase } from '../../lib/supabase'

const emptyForm = {
  name: '',
  code: '',
  pricingModel: 'FIXED',
  monthlyPrice: '0',
  currency: 'INR',
  perEmployeePrice: '0',
  employeeLimit: '',
  trialDays: '14',
  isActive: true,
  features: '{}',
}

function formatPlanPrice(amountMinor, currency) {
  return new Intl.NumberFormat('en-IN', {
    style: 'currency',
    currency: currency || 'INR',
  }).format((amountMinor || 0) / 100)
}

function formatFeatureName(name) {
  return name.replace(/[_-]+/g, ' ').replace(/\b\w/g, (letter) => letter.toUpperCase())
}

function formatFeatureValue(value) {
  if (typeof value === 'boolean') return value ? 'Included' : 'Not included'
  if (value == null) return 'Not configured'
  return typeof value === 'object' ? JSON.stringify(value) : String(value)
}

export default function PlatformPlansPage() {
  const [plans, setPlans] = useState([])
  const [form, setForm] = useState(emptyForm)
  const [editingPlan, setEditingPlan] = useState(null)
  const [error, setError] = useState('')
  const [success, setSuccess] = useState('')
  const [saving, setSaving] = useState(false)

  async function loadPlans() {
    setError('')
    const { data, error: loadError } = await supabase
      .from('subscription_plans')
      .select('id,name,code,pricing_model,monthly_price_minor,currency,per_employee_price_minor,employee_limit,trial_days,is_active,features')
      .order('created_at')
    if (loadError) setError(loadError.message)
    else setPlans(data ?? [])
  }

  useEffect(() => {
    loadPlans()
  }, [])

  function startEditing(plan) {
    setEditingPlan(plan)
    setForm({
      name: plan.name,
      code: plan.code,
      pricingModel: plan.pricing_model,
      monthlyPrice: String(plan.monthly_price_minor / 100),
      currency: plan.currency,
      perEmployeePrice: String(plan.per_employee_price_minor / 100),
      employeeLimit: plan.employee_limit == null ? '' : String(plan.employee_limit),
      trialDays: String(plan.trial_days),
      isActive: plan.is_active,
      features: JSON.stringify(plan.features ?? {}, null, 2),
    })
    setError('')
    setSuccess('')
  }

  async function savePlan(event) {
    event.preventDefault()
    setError('')
    setSuccess('')
    let features
    try {
      features = JSON.parse(form.features)
    } catch {
      setError('Features must contain valid JSON.')
      return
    }
    if (!features || Array.isArray(features) || typeof features !== 'object') {
      setError('Features must be a JSON object.')
      return
    }

    setSaving(true)
    const { error: saveError } = await supabase.rpc('save_subscription_plan', {
      p_plan_id: editingPlan?.id ?? null,
      p_name: form.name.trim(),
      p_code: form.code.trim().toUpperCase(),
      p_pricing_model: form.pricingModel,
      p_monthly_price_minor: Math.round(Number(form.monthlyPrice || 0) * 100),
      p_currency: form.currency.trim().toUpperCase(),
      p_per_employee_price_minor: Math.round(Number(form.perEmployeePrice || 0) * 100),
      p_employee_limit: form.employeeLimit ? Number(form.employeeLimit) : null,
      p_trial_days: Number(form.trialDays || 0),
      p_is_active: form.isActive,
      p_features: features,
    })
    setSaving(false)
    if (saveError) {
      setError(saveError.message)
      return
    }

    setSuccess(editingPlan ? 'Subscription plan updated.' : 'Subscription plan created.')
    setEditingPlan(null)
    setForm(emptyForm)
    await loadPlans()
  }

  async function deletePlan(plan) {
    if (!window.confirm(`Permanently delete plan "${plan.name}"? Plans with subscription history cannot be deleted.`)) return
    setError('')
    setSuccess('')
    const { error: deleteError } = await supabase.rpc('delete_subscription_plan_if_unused', {
      p_plan_id: plan.id,
    })
    if (deleteError) setError(deleteError.message)
    else {
      setSuccess('Subscription plan permanently deleted.')
      if (editingPlan?.id === plan.id) {
        setEditingPlan(null)
        setForm(emptyForm)
      }
      await loadPlans()
    }
  }

  function updateForm(field, value) {
    setForm((current) => ({ ...current, [field]: value }))
  }

  return (
    <main className="min-h-screen min-w-0 overflow-x-clip bg-slate-950 px-4 py-6 text-slate-100 sm:px-6 sm:py-8 lg:px-8">
      <div className="mx-auto min-w-0 max-w-6xl xl:max-w-7xl">
        <p className="text-sm font-semibold uppercase tracking-widest text-cyan-400">Platform administration</p>
        <h1 className="mt-2 text-3xl font-bold">Subscription plans</h1>
        <p className="mt-2 text-sm text-slate-400">Manage platform plans. Plans linked to subscription history are protected from permanent deletion.</p>

        {error && <div role="alert" className="mt-5 rounded-lg border border-red-800 bg-red-950/40 p-3 text-sm text-red-200">{error}</div>}
        {success && <div role="status" className="mt-5 rounded-lg border border-emerald-800 bg-emerald-950/40 p-3 text-sm text-emerald-200">{success}</div>}

        <div className="mt-6 grid gap-6 lg:grid-cols-[0.8fr_1.2fr]">
          <section className="h-fit min-w-0 rounded-xl border border-slate-800 bg-slate-900 p-4 sm:p-5">
            <h2 className="text-xl font-semibold">{editingPlan ? 'Edit plan' : 'Create plan'}</h2>
            <form onSubmit={savePlan} className="mt-4 space-y-3">
              <label className="block text-sm">Plan name
                <input required minLength="2" value={form.name} onChange={(event) => updateForm('name', event.target.value)} className="mt-1 w-full rounded-lg border border-slate-700 bg-slate-950 px-3 py-2.5" />
              </label>
              <label className="block text-sm">Plan code
                <input required pattern="[A-Za-z0-9_]{2,40}" value={form.code} onChange={(event) => updateForm('code', event.target.value.toUpperCase())} className="mt-1 w-full rounded-lg border border-slate-700 bg-slate-950 px-3 py-2.5" />
              </label>
              <label className="block text-sm">Pricing model
                <select value={form.pricingModel} onChange={(event) => updateForm('pricingModel', event.target.value)} className="mt-1 w-full rounded-lg border border-slate-700 bg-slate-950 px-3 py-2.5">
                  <option value="FIXED">Fixed</option>
                  <option value="PER_EMPLOYEE">Per employee</option>
                </select>
              </label>
              <div className="grid gap-3 sm:grid-cols-2">
                <label className="block text-sm">Fixed monthly price
                  <input type="number" min="0" step="0.01" value={form.monthlyPrice} onChange={(event) => updateForm('monthlyPrice', event.target.value)} className="mt-1 w-full rounded-lg border border-slate-700 bg-slate-950 px-3 py-2.5" />
                </label>
                <label className="block text-sm">Currency
                  <input required minLength="3" maxLength="3" value={form.currency} onChange={(event) => updateForm('currency', event.target.value.toUpperCase())} className="mt-1 w-full rounded-lg border border-slate-700 bg-slate-950 px-3 py-2.5" />
                </label>
              </div>
              <div className="grid gap-3 sm:grid-cols-2">
                <label className="block text-sm">Per-employee price per month
                  <input type="number" min="0" step="0.01" value={form.perEmployeePrice} onChange={(event) => updateForm('perEmployeePrice', event.target.value)} className="mt-1 w-full rounded-lg border border-slate-700 bg-slate-950 px-3 py-2.5" />
                </label>
                <label className="block text-sm">Employee limit
                  <input type="number" min="1" value={form.employeeLimit} onChange={(event) => updateForm('employeeLimit', event.target.value)} placeholder="Unlimited" className="mt-1 w-full rounded-lg border border-slate-700 bg-slate-950 px-3 py-2.5" />
                </label>
              </div>
              <label className="block text-sm">Trial duration (days)
                <input type="number" min="0" value={form.trialDays} onChange={(event) => updateForm('trialDays', event.target.value)} className="mt-1 w-full rounded-lg border border-slate-700 bg-slate-950 px-3 py-2.5" />
              </label>
              <label className="block text-sm">Features (JSON)
                <textarea required rows="5" value={form.features} onChange={(event) => updateForm('features', event.target.value)} className="mt-1 w-full rounded-lg border border-slate-700 bg-slate-950 px-3 py-2.5 font-mono text-xs" />
              </label>
              <label className="flex items-center gap-2 text-sm">
                <input type="checkbox" checked={form.isActive} onChange={(event) => updateForm('isActive', event.target.checked)} />
                Active and available for subscription
              </label>
              <button type="submit" disabled={saving} className="w-full rounded-lg bg-cyan-500 px-4 py-2.5 font-semibold text-slate-950 disabled:opacity-50">
                {saving ? 'Saving...' : editingPlan ? 'Save changes' : 'Create plan'}
              </button>
              {editingPlan && <button type="button" onClick={() => { setEditingPlan(null); setForm(emptyForm) }} className="w-full rounded-lg border border-slate-700 px-4 py-2.5 text-sm">Cancel edit</button>}
            </form>
          </section>

          <section className="min-w-0 rounded-xl border border-slate-800 bg-slate-900 p-4 sm:p-5">
            <h2 className="text-xl font-semibold">Available plans</h2>
            {plans.length === 0 ? <p className="mt-4 text-sm text-slate-400">No plans found.</p> : (
              <div className="mt-4 space-y-3">
                {plans.map((plan) => (
                  <article key={plan.id} className="rounded-lg border border-slate-800 p-4">
                    <div className="flex flex-wrap items-start justify-between gap-3">
                      <div>
                        <div className="flex min-w-0 flex-wrap items-center gap-2">
                          <h3 className="font-semibold">{plan.name}</h3>
                          <span className="rounded-full border border-slate-700 px-2 py-0.5 text-xs">{plan.is_active ? 'Active' : 'Inactive'}</span>
                        </div>
                        <p className="mt-1 text-xs text-slate-400">{plan.code} · {plan.pricing_model}</p>
                        <p className="mt-2 text-sm">
                          {plan.pricing_model === 'PER_EMPLOYEE'
                            ? `${formatPlanPrice(plan.per_employee_price_minor, plan.currency)} / employee / month`
                            : `${formatPlanPrice(plan.monthly_price_minor, plan.currency)} / month`}
                        </p>
                        <p className="mt-1 text-xs text-slate-400">
                          One calendar month · {plan.employee_limit ? `Limit ${plan.employee_limit} employees` : 'No employee limit'} · {plan.trial_days} trial days
                        </p>
                        <ul className="mt-2 space-y-1 text-xs text-slate-400">
                          {Object.entries(plan.features ?? {}).map(([feature, enabled]) => (
                            <li key={feature}>
                              {formatFeatureName(feature)}: {formatFeatureValue(enabled)}
                            </li>
                          ))}
                          {Object.keys(plan.features ?? {}).length === 0 && <li>No feature details listed.</li>}
                        </ul>
                      </div>
                      <div className="flex flex-wrap gap-2">
                        <button type="button" onClick={() => startEditing(plan)} className="min-h-10 rounded-lg border border-slate-700 px-3 py-2 text-xs">Edit</button>
                        <button type="button" onClick={() => deletePlan(plan)} className="min-h-10 rounded-lg border border-red-800 px-3 py-2 text-xs text-red-300">Delete</button>
                      </div>
                    </div>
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
