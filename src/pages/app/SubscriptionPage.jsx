import { useCallback, useEffect, useState } from 'react'
import { supabase } from '../../lib/supabase'
import { getSupabaseFunctionErrorDetails } from '../../lib/functionError'
import { useAuth } from '../../context/useAuth'

let checkoutScriptPromise

async function getBillingFunctionErrorMessage(error, fallback) {
  const details = await getSupabaseFunctionErrorDetails(error)
  if (typeof details?.error === 'string' && details.error.trim()) return details.error
  if (typeof details?.message === 'string' && details.message.trim()) return details.message
  return typeof error?.message === 'string' && error.message.trim()
    ? error.message
    : fallback
}

function formatPlanFeatureName(name) {
  return name.replace(/[_-]+/g, ' ').replace(/\b\w/g, (letter) => letter.toUpperCase())
}

function formatPlanFeatureValue(value) {
  if (typeof value === 'boolean') return value ? 'Configured: Yes' : 'Configured: No'
  if (value == null) return 'Not configured'
  return typeof value === 'object' ? JSON.stringify(value) : String(value)
}

function PlanFeatures({ features }) {
  const entries = Object.entries(features ?? {})
  if (entries.length === 0) return <p className="text-sm text-slate-400">No feature details listed.</p>

  return (
    <ul className="mt-2 space-y-1 text-sm">
      {entries.map(([name, value]) => (
        <li key={name} className="flex flex-wrap justify-between gap-2">
          <span className="text-slate-300">{formatPlanFeatureName(name)}</span>
          <span className="text-slate-400">{formatPlanFeatureValue(value)}</span>
        </li>
      ))}
    </ul>
  )
}

function formatSubscriptionDate(value) {
  if (!value) return 'Not set'
  const date = new Date(value)
  return Number.isNaN(date.getTime())
    ? 'Not set'
    : date.toLocaleDateString('en-IN', { day: 'numeric', month: 'short', year: 'numeric' })
}

function getDaysRemaining(value) {
  if (!value) return null
  const endTime = new Date(value).getTime()
  if (!Number.isFinite(endTime)) return null
  return Math.max(0, Math.ceil((endTime - Date.now()) / 86400000))
}

function formatSubscriptionStatus(status) {
  if (!status) return 'No subscription'
  return status.toLowerCase().replace(/_/g, ' ').replace(/\b\w/g, (letter) => letter.toUpperCase())
}

function loadRazorpayCheckout() {
  if (window.Razorpay) return Promise.resolve()
  if (checkoutScriptPromise) return checkoutScriptPromise

  checkoutScriptPromise = new Promise((resolve, reject) => {
    const script = document.createElement('script')
    script.src = 'https://checkout.razorpay.com/v1/checkout.js'
    script.async = true
    script.onload = () => resolve()
    script.onerror = () => {
      checkoutScriptPromise = undefined
      reject(new Error('Razorpay Checkout could not be loaded. Check your connection and try again.'))
    }
    document.head.appendChild(script)
  })
  return checkoutScriptPromise
}

export default function SubscriptionPage() {
  const { activeMembership } = useAuth()
  const companyId = activeMembership?.company_id
  const isCompanyAdmin = activeMembership?.role === 'COMPANY_ADMIN'
  const [plans, setPlans] = useState([])
  const [usage, setUsage] = useState(null)
  const [settings, setSettings] = useState(null)
  const [payments, setPayments] = useState([])
  const [error, setError] = useState('')
  const [success, setSuccess] = useState('')
  const [checkoutMessage, setCheckoutMessage] = useState('')
  const [busyPlanCode, setBusyPlanCode] = useState('')
  const [isLoading, setIsLoading] = useState(true)

  const loadData = useCallback(async () => {
    if (!companyId) {
      setPlans([])
      setUsage(null)
      setSettings(null)
      setPayments([])
      setError('')
      setIsLoading(false)
      return
    }
    setError('')
    setIsLoading(true)
    try {
      const [planResult, usageResult, settingsResult, paymentResult] = await Promise.all([
        supabase.from('subscription_plans').select('id,name,code,pricing_model,monthly_price_minor,currency,per_employee_price_minor,employee_limit,trial_days,features').eq('is_active', true),
        supabase.rpc('get_company_usage', { p_company_id: companyId }),
        supabase.from('company_settings').select('brand_name,logo_url,brand_color,login_tagline,white_label_enabled').eq('company_id', companyId).maybeSingle(),
        supabase.from('subscription_payment_orders').select('id,plan_code,amount_paise,currency,status,razorpay_order_id,subscription_id,created_at').eq('company_id', companyId).order('created_at', { ascending: false }),
      ])
      const resultError = planResult.error || usageResult.error || settingsResult.error || paymentResult.error
      if (resultError) throw resultError
      setPlans(planResult.data ?? [])
      setUsage(usageResult.data ?? null)
      setSettings(settingsResult.data ?? null)
      setPayments(paymentResult.data ?? [])
    } catch (loadError) {
      setError(loadError instanceof Error ? loadError.message : 'Unable to load subscription details.')
    } finally {
      setIsLoading(false)
    }
  }, [companyId])

  useEffect(() => {
    void loadData()
  }, [loadData])

  async function startCheckout(plan) {
    setError('')
    setSuccess('')
    setCheckoutMessage('')
    setBusyPlanCode(plan.code)
    let verificationInProgress = false
    let paymentFailed = false
    try {
      const publicKeyId = import.meta.env.VITE_RAZORPAY_KEY_ID
      if (!publicKeyId) throw new Error('Checkout is not configured. Set VITE_RAZORPAY_KEY_ID and reload the app.')
      await loadRazorpayCheckout()

      const { data: order, error: orderError } = await supabase.functions.invoke('create-razorpay-order', {
        body: { company_id: companyId, plan_code: plan.code },
      })
      if (orderError) {
        throw new Error(await getBillingFunctionErrorMessage(orderError, 'Could not create the payment order.'))
      }
      if (!order?.order_id || !order?.amount || !order?.currency || !order?.key_id) {
        throw new Error('The server returned an incomplete Razorpay order.')
      }
      if (order.key_id !== publicKeyId) {
        throw new Error('The configured Razorpay public key does not match the billing server.')
      }

      const checkout = new window.Razorpay({
        key: publicKeyId,
        order_id: order.order_id,
        amount: order.amount,
        currency: order.currency,
        name: 'Attendance Pro Enterprise',
        description: `${plan.name} subscription`,
        handler: async (response) => {
          verificationInProgress = true
          setCheckoutMessage('Payment received. Verifying securely...')
          try {
            const { error: verifyError } = await supabase.functions.invoke('verify-razorpay-payment', {
              body: {
                company_id: companyId,
                razorpay_order_id: response.razorpay_order_id,
                razorpay_payment_id: response.razorpay_payment_id,
                razorpay_signature: response.razorpay_signature,
              },
            })
            if (verifyError) {
              throw new Error(await getBillingFunctionErrorMessage(verifyError, 'Payment verification did not complete.'))
            }
            setSuccess('Payment verified. Your subscription is now active.')
            setCheckoutMessage('')
            await loadData()
          } catch (verificationError) {
            setError(verificationError instanceof Error
              ? verificationError.message
              : 'Payment verification did not complete. The webhook will also update your subscription after capture.')
            setCheckoutMessage('')
          } finally {
            verificationInProgress = false
            setBusyPlanCode('')
          }
        },
        modal: {
          ondismiss: () => {
            if (!verificationInProgress && !paymentFailed) {
              setCheckoutMessage('Checkout was closed before payment completion.')
              setBusyPlanCode('')
            }
          },
        },
        theme: { color: '#06b6d4' },
      })
      checkout.on('payment.failed', (response) => {
        paymentFailed = true
        setError(response?.error?.description || 'Payment was not completed. You can try again.')
        setCheckoutMessage('')
        setBusyPlanCode('')
      })
      checkout.open()
      setCheckoutMessage('Complete your payment in the secure Razorpay window.')
    } catch (checkoutError) {
      setError(checkoutError instanceof Error ? checkoutError.message : 'Unable to start checkout. Please try again.')
      setCheckoutMessage('')
      setBusyPlanCode('')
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

  const activeEmployeeCount = Number(usage?.active_employees ?? 0)
  const currentPlan = usage?.current_plan ?? null
  const currentPlanPayment = payments.find((payment) =>
    payment.subscription_id === usage?.subscription_id && payment.status === 'PAID')
  const availablePlans = [...plans].sort((left, right) => {
    const approvedOrder = ['FREE_TRIAL', 'STARTER_FIXED', 'GROWTH_PER_EMPLOYEE', 'ENTERPRISE_CUSTOM']
    const leftOrder = approvedOrder.indexOf(left.code)
    const rightOrder = approvedOrder.indexOf(right.code)
    if (leftOrder !== -1 || rightOrder !== -1) {
      return (leftOrder === -1 ? approvedOrder.length : leftOrder) - (rightOrder === -1 ? approvedOrder.length : rightOrder)
    }
    const leftTotal = left.pricing_model === 'PER_EMPLOYEE'
      ? left.per_employee_price_minor * activeEmployeeCount
      : left.monthly_price_minor
    const rightTotal = right.pricing_model === 'PER_EMPLOYEE'
      ? right.per_employee_price_minor * activeEmployeeCount
      : right.monthly_price_minor
    return leftTotal - rightTotal || left.name.localeCompare(right.name)
  })
  const currentPeriodEnd = usage?.subscription_status === 'TRIAL'
    ? usage.trial_end_at || usage.subscription_end_at
    : usage?.subscription_end_at
  const currentPeriodDaysRemaining = getDaysRemaining(currentPeriodEnd)
  const employeeLimit = Number(currentPlan?.employee_limit ?? usage?.employee_limit ?? 0)
  const employeeCapacityPercent = employeeLimit > 0
    ? Math.min(100, Math.round((activeEmployeeCount / employeeLimit) * 100))
    : 0
  const billableEmployeeCount = (plan) => plan?.pricing_model === 'PER_EMPLOYEE'
    ? Math.max(1, activeEmployeeCount)
    : activeEmployeeCount
  const whiteLabelEnabled = ['ACTIVE', 'TRIAL'].includes(usage?.subscription_status)
    && currentPlan?.features?.white_label === true

  return (
    <main className="min-h-screen min-w-0 overflow-x-clip bg-slate-950 px-3 py-4 text-slate-100 sm:px-5 sm:py-5 lg:px-6">
      <div className="mx-auto min-w-0 max-w-7xl">
        <section className="overflow-hidden rounded-2xl border border-cyan-900/70 bg-gradient-to-br from-slate-900 via-slate-900 to-cyan-950/40">
          <div className="flex flex-col gap-3 p-4 sm:p-5 lg:flex-row lg:items-center lg:justify-between">
            <div>
              <p className="text-xs font-semibold uppercase tracking-[0.24em] text-cyan-400">Subscription center</p>
              <h1 className="mt-1 text-2xl font-bold sm:text-3xl">Billing and workspace plan</h1>
              <p className="mt-1 max-w-2xl text-sm leading-5 text-slate-400">
                Manage the active plan, employee capacity, billing period, payments, and company white-label settings.
              </p>
            </div>
            <div className="grid grid-cols-2 gap-2 sm:min-w-[250px]">
              <div className="rounded-xl border border-slate-700/80 bg-slate-950/60 p-3">
                <p className="text-xs text-slate-400">Plan status</p>
                <p className="mt-1 font-semibold text-cyan-200">{formatSubscriptionStatus(usage?.subscription_status)}</p>
              </div>
              <div className="rounded-xl border border-slate-700/80 bg-slate-950/60 p-3">
                <p className="text-xs text-slate-400">Active employees</p>
                <p className="mt-1 font-semibold">{activeEmployeeCount}</p>
              </div>
            </div>
          </div>
        </section>

        {error && <div role="alert" className="mt-5 rounded-lg border border-red-800 bg-red-950/40 p-3 text-sm text-red-200">{error}</div>}
        {success && <div role="status" className="mt-5 rounded-lg border border-emerald-800 bg-emerald-950/40 p-3 text-sm text-emerald-200">{success}</div>}
        {checkoutMessage && <div role="status" aria-live="polite" className="mt-5 rounded-lg border border-cyan-800 bg-cyan-950/40 p-3 text-sm text-cyan-200">{checkoutMessage}</div>}

        <div className="mt-4 rounded-xl border border-amber-800/70 bg-amber-950/25 p-3 text-xs leading-5 text-amber-200">
          Plan feature flags are configuration metadata. They should not be read as a guarantee that Attendance, Leaves, Payroll, or white-label access is enforced for every module.
        </div>

        {!isLoading && (
          <section className="mt-4 overflow-hidden rounded-2xl border border-slate-800 bg-slate-900">
            <div className="flex flex-wrap items-start justify-between gap-3">
              <div className="p-4 sm:px-5 sm:py-4">
                <p className="text-xs font-semibold uppercase tracking-widest text-slate-500">Current subscription</p>
                <h2 className="mt-1 text-2xl font-semibold">{currentPlan?.name || 'Plan overview'}</h2>
                <p className="mt-1 text-sm text-slate-400">Active or most recent subscription details for this company.</p>
              </div>
              <span className="m-5 rounded-full border border-cyan-800 bg-cyan-950/40 px-3 py-1 text-sm text-cyan-200">
                {formatSubscriptionStatus(usage?.subscription_status)}
              </span>
            </div>
            {!usage ? (
              <p className="mt-4 text-sm text-slate-400">
                {companyId ? 'Current plan details could not be loaded. Check the message above and try again.' : 'Select an active company to view subscription details.'}
              </p>
            ) : currentPlan ? (
              <>
                <div className="grid gap-3 px-5 pb-5 sm:grid-cols-2 xl:grid-cols-4">
                  <article className="rounded-lg border border-slate-800 p-4">
                    <p className="text-xs text-slate-400">Plan</p>
                    <p className="mt-1 break-words font-semibold">{currentPlan.name}</p>
                    <p className="mt-1 text-xs text-slate-500">{currentPlan.code}</p>
                  </article>
                  <article className="rounded-lg border border-slate-800 p-4">
                    <p className="text-xs text-slate-400">Configured rate</p>
                    <p className="mt-1 font-semibold">
                      {currentPlan.pricing_model === 'PER_EMPLOYEE'
                        ? `${formatMinor(currentPlan.per_employee_price_minor, currentPlan.currency)} / employee / month`
                        : `${formatMinor(currentPlan.monthly_price_minor, currentPlan.currency)} / month`}
                    </p>
                    {currentPlan.pricing_model === 'PER_EMPLOYEE' && (
                      <p className="mt-1 text-xs text-slate-400">
                        Current estimate: {formatMinor(currentPlan.per_employee_price_minor * billableEmployeeCount(currentPlan), currentPlan.currency)} for {billableEmployeeCount(currentPlan)} billable employee{billableEmployeeCount(currentPlan) === 1 ? '' : 's'} (minimum 1)
                      </p>
                    )}
                    {currentPlanPayment && (
                      <p className="mt-2 text-xs text-emerald-300">
                        Paid for this subscription: {formatMinor(currentPlanPayment.amount_paise, currentPlanPayment.currency)}
                      </p>
                    )}
                  </article>
                  <article className="rounded-lg border border-slate-800 p-4">
                    <p className="text-xs text-slate-400">Employees</p>
                    <p className="mt-1 font-semibold">
                      {activeEmployeeCount}{currentPlan.employee_limit ? ` / ${currentPlan.employee_limit}` : ' / Unlimited'}
                    </p>
                    {employeeLimit > 0 && (
                      <div className="mt-3 h-1.5 overflow-hidden rounded-full bg-slate-800">
                        <div className="h-full rounded-full bg-cyan-400" style={{ width: `${employeeCapacityPercent}%` }} />
                      </div>
                    )}
                  </article>
                  <article className="rounded-lg border border-slate-800 p-4">
                    <p className="text-xs text-slate-400">Configured trial</p>
                    <p className="mt-1 font-semibold">{currentPlan.trial_days} days</p>
                    {usage?.trial_end_at && (
                      <p className="mt-1 text-xs text-slate-400">Current trial ends {formatSubscriptionDate(usage.trial_end_at)}</p>
                    )}
                  </article>
                </div>
                <div className="grid gap-4 px-5 pb-5 lg:grid-cols-2">
                  <article className="rounded-lg border border-slate-800 p-4">
                    <h3 className="font-semibold">Billing period</h3>
                    <dl className="mt-2 grid grid-cols-[auto_1fr] gap-x-4 gap-y-2 text-sm">
                      <dt className="text-slate-400">Duration</dt><dd className="text-right">One calendar month per payment</dd>
                      <dt className="text-slate-400">Started</dt><dd className="text-right">{formatSubscriptionDate(usage?.subscription_start_at)}</dd>
                      <dt className="text-slate-400">{usage?.subscription_status === 'TRIAL' ? 'Trial ends' : 'Period ends'}</dt>
                      <dd className="text-right">{formatSubscriptionDate(currentPeriodEnd)}</dd>
                      <dt className="text-slate-400">Days remaining</dt>
                      <dd className="text-right">{currentPeriodDaysRemaining == null ? 'Not available' : `${currentPeriodDaysRemaining} days`}</dd>
                    </dl>
                  </article>
                  <article className="rounded-lg border border-slate-800 p-4">
                    <h3 className="font-semibold">Configured plan features</h3>
                    <p className="mt-1 text-xs text-slate-500">Plan configuration metadata; module-level enforcement may differ.</p>
                    <PlanFeatures features={currentPlan.features} />
                  </article>
                </div>
              </>
            ) : (
              <p className="mt-4 text-sm text-slate-400">
                {usage?.plan_name
                  ? `Current plan: ${usage.plan_name}. Detailed plan information is not available.`
                  : 'No current subscription is assigned to this company.'}
              </p>
            )}
          </section>
        )}

        <section className="mt-4 rounded-2xl border border-slate-800 bg-slate-900 p-4 sm:p-5">
          <div className="flex flex-wrap items-end justify-between gap-3">
            <div>
              <p className="text-xs font-semibold uppercase tracking-widest text-slate-500">Choose a workspace plan</p>
              <h2 className="mt-1 text-2xl font-semibold">Available plans</h2>
            </div>
            <p className="text-xs text-slate-500">Monthly billing · Secure Razorpay checkout</p>
          </div>
          {isLoading ? (
            <p role="status" className="mt-4 text-sm text-slate-400">Loading subscription details...</p>
          ) : plans.length === 0 ? (
            <p className="mt-4 text-sm text-slate-400">No active plans are available.</p>
          ) : (
            <div className="mt-4 grid gap-4 md:grid-cols-2 lg:grid-cols-3">
              {availablePlans.map((plan) => (
                <article key={plan.id} className={`flex flex-col rounded-2xl border p-5 shadow-lg shadow-black/10 ${currentPlan?.code === plan.code ? 'border-cyan-500 bg-cyan-950/20 ring-1 ring-cyan-500/30' : 'border-slate-700 bg-slate-950/30'}`}>
                  <div className="flex flex-wrap items-start justify-between gap-2">
                    <h3 className="text-lg font-semibold">{plan.name}</h3>
                    {currentPlan?.code === plan.code && <span className="rounded-full border border-cyan-700 px-2 py-1 text-xs text-cyan-200">Current plan</span>}
                  </div>
                  <p className="mt-1 text-xs text-slate-500">{plan.code}</p>
                  <p className="mt-3 text-2xl font-bold">
                    {plan.code === 'ENTERPRISE_CUSTOM' || plan.pricing_model === 'CUSTOM'
                      ? 'Custom quote'
                      : plan.pricing_model === 'PER_EMPLOYEE'
                      ? `${formatMinor(plan.per_employee_price_minor, plan.currency)} / employee / month`
                      : `${formatMinor(plan.monthly_price_minor, plan.currency)} / month`}
                  </p>
                  {plan.pricing_model === 'PER_EMPLOYEE' && (
                    <p className="mt-1 text-xs text-slate-400">
                      Estimated total for {billableEmployeeCount(plan)} billable employee{billableEmployeeCount(plan) === 1 ? '' : 's'}: {formatMinor(plan.per_employee_price_minor * billableEmployeeCount(plan), plan.currency)} / month (minimum 1)
                    </p>
                  )}
                  <dl className="mt-3 grid grid-cols-[auto_1fr] gap-x-3 gap-y-1 text-sm">
                    <dt className="text-slate-400">Billing duration</dt><dd className="text-right">One calendar month</dd>
                    <dt className="text-slate-400">Trial</dt><dd className="text-right">{plan.trial_days} days</dd>
                    <dt className="text-slate-400">Employee limit</dt>
                    <dd className="text-right">{plan.code === 'FREE_TRIAL' && plan.employee_limit ? `${plan.employee_limit} employees (cap)` : plan.code === 'ENTERPRISE_CUSTOM' ? '250+ employees' : plan.employee_limit ? `Up to ${plan.employee_limit}` : 'Unlimited'}</dd>
                  </dl>
                  <div className="mt-4 border-t border-slate-800 pt-3">
                    <p className="text-sm font-semibold">Configured features</p>
                    <p className="mt-1 text-xs text-slate-500">Plan metadata; module-level enforcement may differ.</p>
                    <PlanFeatures features={plan.features} />
                  </div>
                  {plan.code === 'ENTERPRISE_CUSTOM' || plan.pricing_model === 'CUSTOM' ? (
                    <a
                      href="tel:7021330886"
                      className="mt-auto w-full rounded-lg bg-cyan-500 px-3 py-2.5 text-center text-sm font-semibold text-slate-950"
                    >
                      Contact Sales / Request Quote
                      <span className="mt-1 block text-xs font-normal">Modern Enterprises · 7021330886</span>
                    </a>
                  ) : plan.code === 'FREE_TRIAL' ? (
                    <button type="button" disabled className="mt-auto w-full rounded-lg border border-slate-700 px-3 py-2.5 text-sm font-semibold text-slate-400 opacity-70">
                      Free Trial · No checkout
                    </button>
                  ) : (
                    <button
                      type="button"
                      onClick={() => startCheckout(plan)}
                      disabled={!isCompanyAdmin || Boolean(busyPlanCode)}
                      className={`mt-auto w-full rounded-lg px-3 py-2.5 text-sm font-semibold disabled:cursor-not-allowed disabled:opacity-50 ${currentPlan?.code === plan.code ? 'border border-cyan-700 text-cyan-300' : 'bg-cyan-500 text-slate-950'}`}
                    >
                      {busyPlanCode === plan.code ? 'Opening secure checkout...' : 'Subscribe and pay'}
                    </button>
                  )}
                </article>
              ))}
            </div>
          )}
          {!isCompanyAdmin && <p className="mt-4 text-xs text-amber-300">Only an active company administrator can purchase a subscription.</p>}
          <p className="mt-4 text-xs text-slate-500">Plans bill monthly. Per-employee totals use your current active employee count; checkout calculates the final amount on the server. A purchase activates only after Razorpay confirms payment.</p>
        </section>

        <div className="mt-4 grid gap-4 lg:grid-cols-[0.75fr_1.25fr]">
          <section className="rounded-xl border border-slate-800 bg-slate-900 p-5">
            <h2 className="text-xl font-semibold">White-label settings</h2>
            <form onSubmit={saveBranding} className="mt-4 space-y-3">
              <input name="brandName" defaultValue={settings?.brand_name || ''} placeholder="Brand name" className="w-full rounded-lg border border-slate-700 bg-slate-950 px-3 py-2.5" />
              <input name="brandColor" type="color" defaultValue={settings?.brand_color || '#0891b2'} className="h-11 w-full rounded-lg border border-slate-700 bg-slate-950 px-2" />
              <input name="logoUrl" defaultValue={settings?.logo_url || ''} placeholder="Logo URL" className="w-full rounded-lg border border-slate-700 bg-slate-950 px-3 py-2.5" />
              <input name="loginTagline" defaultValue={settings?.login_tagline || ''} placeholder="Login tagline" className="w-full rounded-lg border border-slate-700 bg-slate-950 px-3 py-2.5" />
              {!whiteLabelEnabled && (
                <p className="rounded-lg border border-amber-800 bg-amber-950/30 p-3 text-sm text-amber-200">
                  White-label is unavailable. Status: {usage?.subscription_status || 'None'}; plan: {currentPlan?.name || 'None'}; plan feature: {String(currentPlan?.features?.white_label ?? false)}. The subscription must be ACTIVE/TRIAL and the plan must include white_label=true.
                </p>
              )}
              <button type="submit" disabled={!isCompanyAdmin || !whiteLabelEnabled} className="w-full rounded-lg bg-cyan-500 px-4 py-2.5 font-semibold text-slate-950 disabled:cursor-not-allowed disabled:opacity-50">
                {whiteLabelEnabled ? 'Save branding' : 'White-label unavailable'}
              </button>
            </form>
          </section>

          <section className="rounded-xl border border-slate-800 bg-slate-900 p-5">
            <h2 className="text-xl font-semibold">Payment history</h2>
            {isLoading ? (
              <p role="status" className="mt-4 text-sm text-slate-400">Loading payment history...</p>
            ) : payments.length === 0 ? (
              <p className="mt-4 text-sm text-slate-400">No payments recorded.</p>
            ) : (
              <div className="mt-4 overflow-x-auto rounded-xl border border-slate-800">
                <table className="w-full min-w-[560px] text-left text-sm">
                  <thead className="bg-slate-950 text-xs uppercase tracking-wide text-slate-500">
                    <tr>
                      <th className="px-4 py-3 font-semibold">Plan</th>
                      <th className="px-4 py-3 font-semibold">Date</th>
                      <th className="px-4 py-3 font-semibold">Amount</th>
                      <th className="px-4 py-3 font-semibold">Status</th>
                    </tr>
                  </thead>
                  <tbody className="divide-y divide-slate-800">
                    {payments.map((payment) => (
                      <tr key={payment.id}>
                        <td className="px-4 py-3 font-semibold">{payment.plan_code}</td>
                        <td className="px-4 py-3 text-slate-400">{new Date(payment.created_at).toLocaleString()}</td>
                        <td className="px-4 py-3">{formatMinor(payment.amount_paise, payment.currency)}</td>
                        <td className="px-4 py-3">
                          <span className="rounded-full border border-slate-700 px-2 py-1 text-xs text-slate-300">{payment.status}</span>
                        </td>
                      </tr>
                    ))}
                  </tbody>
                </table>
              </div>
            )}
          </section>
        </div>
      </div>
    </main>
  )
}
