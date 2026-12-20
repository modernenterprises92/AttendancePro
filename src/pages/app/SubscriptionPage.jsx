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
      setPayments([])
      setIsLoading(false)
      return
    }
    setError('')
    setIsLoading(true)
    try {
      const [planResult, usageResult, settingsResult, paymentResult] = await Promise.all([
        supabase.from('subscription_plans').select('id,name,code,pricing_model,monthly_price_minor,currency,per_employee_price_minor,employee_limit,trial_days,features').eq('is_active', true).order('monthly_price_minor'),
        supabase.rpc('get_company_usage', { p_company_id: companyId }),
        supabase.from('company_settings').select('brand_name,logo_url,brand_color,login_tagline,white_label_enabled').eq('company_id', companyId).maybeSingle(),
        supabase.from('subscription_payment_orders').select('id,plan_code,amount_paise,currency,status,razorpay_order_id,created_at').eq('company_id', companyId).order('created_at', { ascending: false }),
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

  return (
    <main className="min-h-screen min-w-0 overflow-x-clip bg-slate-950 px-4 py-6 text-slate-100 sm:px-6 sm:py-8 lg:px-8 lg:py-8">
      <div className="mx-auto min-w-0 max-w-6xl xl:max-w-7xl">
        <p className="text-sm font-semibold uppercase tracking-widest text-cyan-400">Subscription and branding</p>
        <h1 className="mt-2 text-3xl font-bold">Billing and white-label</h1>

        {error && <div role="alert" className="mt-5 rounded-lg border border-red-800 bg-red-950/40 p-3 text-sm text-red-200">{error}</div>}
        {success && <div role="status" className="mt-5 rounded-lg border border-emerald-800 bg-emerald-950/40 p-3 text-sm text-emerald-200">{success}</div>}
        {checkoutMessage && <div role="status" aria-live="polite" className="mt-5 rounded-lg border border-cyan-800 bg-cyan-950/40 p-3 text-sm text-cyan-200">{checkoutMessage}</div>}

        {usage && (
          <section className="mt-6 grid min-w-0 gap-4 sm:grid-cols-2 xl:grid-cols-4">
            <article className="min-w-0 rounded-xl border border-slate-800 bg-slate-900 p-5"><p className="text-sm text-slate-400">Plan</p><p className="mt-2 break-words text-xl font-semibold">{usage.plan_name || 'None'}</p></article>
            <article className="min-w-0 rounded-xl border border-slate-800 bg-slate-900 p-5"><p className="text-sm text-slate-400">Status</p><p className="mt-2 break-words text-xl font-semibold">{usage.subscription_status || 'None'}</p></article>
            <article className="min-w-0 rounded-xl border border-slate-800 bg-slate-900 p-5"><p className="text-sm text-slate-400">Employees</p><p className="mt-2 text-xl font-semibold">{usage.active_employees}{usage.employee_limit ? ` / ${usage.employee_limit}` : ''}</p></article>
            <article className="min-w-0 rounded-xl border border-slate-800 bg-slate-900 p-5"><p className="text-sm text-slate-400">Trial ends</p><p className="mt-2 text-xl font-semibold">{usage.trial_end_at ? new Date(usage.trial_end_at).toLocaleDateString() : 'No trial'}</p></article>
          </section>
        )}

        <section className="mt-6 rounded-xl border border-slate-800 bg-slate-900 p-5">
          <h2 className="text-xl font-semibold">Available plans</h2>
          {isLoading ? (
            <p role="status" className="mt-4 text-sm text-slate-400">Loading subscription details...</p>
          ) : plans.length === 0 ? (
            <p className="mt-4 text-sm text-slate-400">No active plans are available.</p>
          ) : (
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
                <button
                  type="button"
                  onClick={() => startCheckout(plan)}
                  disabled={!isCompanyAdmin || Boolean(busyPlanCode)}
                  className="mt-4 w-full rounded-lg border border-cyan-700 px-3 py-2 text-sm font-semibold text-cyan-300 disabled:cursor-not-allowed disabled:opacity-50"
                >
                  {busyPlanCode === plan.code ? 'Opening secure checkout...' : 'Subscribe and pay'}
                </button>
              </article>
              ))}
            </div>
          )}
          {!isCompanyAdmin && <p className="mt-4 text-xs text-amber-300">Only an active company administrator can purchase a subscription.</p>}
          <p className="mt-4 text-xs text-slate-500">Plan price is calculated on the server. Your subscription is activated only after Razorpay confirms payment.</p>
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
            {isLoading ? (
              <p role="status" className="mt-4 text-sm text-slate-400">Loading payment history...</p>
            ) : payments.length === 0 ? (
              <p className="mt-4 text-sm text-slate-400">No payments recorded.</p>
            ) : (
              <div className="mt-4 space-y-3">
                {payments.map((payment) => (
                  <article key={payment.id} className="flex min-w-0 flex-wrap items-center justify-between gap-3 rounded-lg border border-slate-800 p-4">
                    <div className="min-w-0"><p className="break-words font-semibold">{payment.plan_code}</p><p className="text-xs text-slate-400">{new Date(payment.created_at).toLocaleString()}</p></div>
                    <div className="min-w-0 text-left sm:text-right"><p>{formatMinor(payment.amount_paise, payment.currency)}</p><p className="text-xs text-slate-400">{payment.status}</p></div>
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
