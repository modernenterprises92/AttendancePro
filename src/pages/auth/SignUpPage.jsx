import { useEffect, useState } from 'react'
import { useForm } from 'react-hook-form'
import { zodResolver } from '@hookform/resolvers/zod'
import { z } from 'zod'
import { Link } from 'react-router-dom'
import { isSupabaseConfigured } from '../../lib/supabase'
import { useAuth } from '../../context/useAuth'

const signUpSchema = z.object({
  fullName: z.string().trim().min(2, 'Enter your full name'),
  email: z.string().trim().email('Enter a valid email address'),
  password: z.string()
    .min(12, 'Password must be at least 12 characters')
    .regex(/[a-z]/, 'Password must include a lowercase letter')
    .regex(/[A-Z]/, 'Password must include an uppercase letter')
    .regex(/[0-9]/, 'Password must include a number')
    .regex(/[^A-Za-z0-9]/, 'Password must include a symbol'),
})

export default function SignUpPage() {
  const { signUp, signInWithGoogle, resendSignUpConfirmation } = useAuth()
  const [error, setError] = useState('')
  const [success, setSuccess] = useState('')
  const [showAccountRecovery, setShowAccountRecovery] = useState(false)
  const [pendingConfirmationEmail, setPendingConfirmationEmail] = useState('')
  const [isResendingConfirmation, setIsResendingConfirmation] = useState(false)
  const [resendCooldown, setResendCooldown] = useState(0)
  const [isGoogleLoading, setIsGoogleLoading] = useState(false)
  const {
    register,
    handleSubmit,
    formState: { errors, isSubmitting },
  } = useForm({ resolver: zodResolver(signUpSchema) })

  useEffect(() => {
    if (resendCooldown <= 0) return undefined
    const timer = window.setInterval(() => {
      setResendCooldown((current) => Math.max(0, current - 1))
    }, 1000)
    return () => window.clearInterval(timer)
  }, [resendCooldown])

  async function onSubmit(values) {
    setError('')
    setSuccess('')
    setShowAccountRecovery(false)
    try {
      const data = await signUp(values)
      if (data.user && Array.isArray(data.user.identities) && data.user.identities.length === 0) {
        setShowAccountRecovery(true)
        setSuccess('If this email was used before, sign in with its original method or set a password. For a new account, check the confirmation email.')
        return
      }
      if (data.session) {
        setPendingConfirmationEmail('')
        setSuccess('Account created. You can now submit a company application.')
      } else {
        setPendingConfirmationEmail(values.email.trim())
        setResendCooldown(60)
        setSuccess('Account created. A confirmation email was requested. Check your inbox and spam folder; if it does not arrive, use the resend button below.')
      }
    } catch (signUpError) {
      if (signUpError?.code === 'user_already_exists') {
        setShowAccountRecovery(true)
        setSuccess('This email may already have an account. Sign in with its original method or request a password setup link.')
      } else {
        setError(signUpError.message || 'Unable to create account.')
      }
    }
  }

  async function handleResendConfirmation() {
    if (!pendingConfirmationEmail) return
    setError('')
    setSuccess('')
    setIsResendingConfirmation(true)
    try {
      await resendSignUpConfirmation(pendingConfirmationEmail)
      setSuccess('A confirmation email was requested again. Check your inbox and spam folder.')
      setResendCooldown(60)
    } catch (resendError) {
      setError(resendError.message || 'Unable to resend the confirmation email.')
    } finally {
      setIsResendingConfirmation(false)
    }
  }

  async function handleGoogleSignUp() {
    setError('')
    setIsGoogleLoading(true)
    try {
      await signInWithGoogle()
    } catch (signUpError) {
      setError(signUpError.message || 'Unable to sign up with Google.')
      setIsGoogleLoading(false)
    }
  }

  return (
    <main className="grid min-h-screen bg-slate-950 text-slate-100 lg:grid-cols-[minmax(0,1.1fr)_minmax(420px,0.9fr)]">
      <section className="relative hidden overflow-hidden bg-slate-900 px-12 py-10 lg:flex lg:flex-col lg:justify-between">
        <div className="absolute inset-0" style={{ background: 'linear-gradient(145deg, #eff6ff 0%, #ffffff 58%, #eaf2ff 100%)' }} />
        <div className="relative">
          <div className="flex items-center gap-3">
            <div className="grid h-11 w-11 place-items-center rounded-xl bg-cyan-500 text-base font-bold">AP</div>
            <div>
              <p className="font-bold text-slate-100">Attendance Pro</p>
              <p className="text-xs text-slate-400">Enterprise workspace</p>
            </div>
          </div>
          <div className="mt-28 max-w-xl">
            <p className="text-sm font-semibold uppercase tracking-[0.2em] text-cyan-400">Get started</p>
            <h1 className="mt-5 text-5xl font-bold leading-tight tracking-tight text-slate-100">Create your secure account.</h1>
            <p className="mt-6 max-w-lg text-lg leading-8 text-slate-400">Join your company workspace or submit a company application for platform review.</p>
          </div>
        </div>
        <p className="relative text-xs text-slate-400">Enterprise-ready workforce management</p>
      </section>
      <section className="flex min-h-screen items-center justify-center px-5 py-10">
      <div className="w-full max-w-md rounded-2xl border border-slate-800 bg-slate-900 p-6 shadow-xl sm:p-8">
        <div className="mb-6 flex items-center gap-3 lg:hidden">
          <div className="grid h-10 w-10 place-items-center rounded-xl bg-cyan-500 text-sm font-bold">AP</div>
          <p className="font-bold">Attendance Pro</p>
        </div>
        <p className="text-sm font-semibold uppercase tracking-[0.16em] text-cyan-400">New account</p>
        <h1 className="mt-2 text-3xl font-bold">Create account</h1>

        {!isSupabaseConfigured && (
          <div role="alert" className="mt-5 rounded-lg border border-amber-700 bg-amber-950/40 p-3 text-sm text-amber-200">
            Supabase is not configured.
          </div>
        )}
        {error && <div role="alert" className="mt-5 rounded-lg border border-red-800 bg-red-950/40 p-3 text-sm text-red-200">{error}</div>}
        {success && (
          <div role="status" className="mt-5 rounded-lg border border-emerald-800 bg-emerald-950/40 p-3 text-sm text-emerald-200">
            {success}
            {showAccountRecovery && (
              <Link className="mt-2 block font-semibold text-cyan-300 hover:text-cyan-200" to="/reset-password">
                Set or reset password
              </Link>
            )}
          </div>
        )}

        <form onSubmit={handleSubmit(onSubmit)} className="mt-6 space-y-5" noValidate>
          <div>
            <label htmlFor="fullName" className="mb-2 block text-sm font-medium">Full name</label>
            <input id="fullName" autoComplete="name" disabled={!isSupabaseConfigured} className="w-full rounded-lg border border-slate-700 bg-slate-950 px-3 py-2.5 outline-none focus:border-cyan-500" {...register('fullName')} />
            {errors.fullName && <p className="mt-1 text-sm text-red-300">{errors.fullName.message}</p>}
          </div>
          <div>
            <label htmlFor="email" className="mb-2 block text-sm font-medium">Email</label>
            <input id="email" type="email" autoComplete="email" disabled={!isSupabaseConfigured} className="w-full rounded-lg border border-slate-700 bg-slate-950 px-3 py-2.5 outline-none focus:border-cyan-500" {...register('email')} />
            {errors.email && <p className="mt-1 text-sm text-red-300">{errors.email.message}</p>}
          </div>
          <div>
            <label htmlFor="password" className="mb-2 block text-sm font-medium">Password</label>
            <input id="password" type="password" autoComplete="new-password" disabled={!isSupabaseConfigured} className="w-full rounded-lg border border-slate-700 bg-slate-950 px-3 py-2.5 outline-none focus:border-cyan-500" {...register('password')} />
            {errors.password && <p className="mt-1 text-sm text-red-300">{errors.password.message}</p>}
          </div>
          <button type="submit" disabled={isSubmitting || isGoogleLoading || !isSupabaseConfigured} className="w-full rounded-lg bg-cyan-500 px-4 py-2.5 font-semibold text-slate-950 hover:bg-cyan-400 disabled:cursor-not-allowed disabled:opacity-50">
            {isSubmitting ? 'Creating account...' : 'Create account'}
          </button>
        </form>

        {pendingConfirmationEmail && (
          <button
            type="button"
            onClick={handleResendConfirmation}
            disabled={isResendingConfirmation || resendCooldown > 0 || isSubmitting || isGoogleLoading}
            className="mt-3 w-full rounded-lg border border-slate-700 px-4 py-2.5 text-sm font-semibold hover:bg-slate-800 disabled:cursor-not-allowed disabled:opacity-50"
          >
            {isResendingConfirmation
              ? 'Sending confirmation...'
              : resendCooldown > 0
                ? `Resend available in ${resendCooldown}s`
                : 'Resend confirmation email'}
          </button>
        )}

        <div className="my-5 flex items-center gap-3 text-xs text-slate-500">
          <span className="h-px flex-1 bg-slate-800" />
          OR
          <span className="h-px flex-1 bg-slate-800" />
        </div>
        <button
          type="button"
          onClick={handleGoogleSignUp}
          disabled={!isSupabaseConfigured || isSubmitting || isGoogleLoading}
          className="w-full rounded-lg border border-slate-700 px-4 py-2.5 font-semibold hover:bg-slate-800 disabled:cursor-not-allowed disabled:opacity-50"
        >
          {isGoogleLoading ? 'Redirecting to Google...' : 'Continue with Google'}
        </button>
        <p className="mt-2 text-center text-xs text-slate-500">
          Google se continue karne par account automatically create ya sign in hoga.
        </p>

        <p className="mt-6 text-center text-sm text-slate-400">
          Already have an account? <Link className="font-semibold text-cyan-400" to="/login">Sign in</Link>
        </p>
      </div>
      </section>
    </main>
  )
}
