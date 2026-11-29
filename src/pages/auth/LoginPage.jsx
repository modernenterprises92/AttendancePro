import { useEffect, useState } from 'react'
import { useForm } from 'react-hook-form'
import { zodResolver } from '@hookform/resolvers/zod'
import { z } from 'zod'
import { Link, useLocation, useNavigate } from 'react-router-dom'
import { isSupabaseConfigured } from '../../lib/supabase'
import { useAuth } from '../../context/useAuth'

const loginSchema = z.object({
  email: z.string().trim().email('Enter a valid email address'),
  password: z.string().min(1, 'Enter your password'),
})

export default function LoginPage() {
  const { signIn, signInWithGoogle, resendSignUpConfirmation, sessionError } = useAuth()
  const navigate = useNavigate()
  const location = useLocation()
  const [error, setError] = useState('')
  const [confirmationMessage, setConfirmationMessage] = useState('')
  const [isResendingConfirmation, setIsResendingConfirmation] = useState(false)
  const [resendCooldown, setResendCooldown] = useState(0)
  const [isGoogleLoading, setIsGoogleLoading] = useState(false)
  const {
    register,
    handleSubmit,
    watch,
    formState: { errors, isSubmitting },
  } = useForm({ resolver: zodResolver(loginSchema) })
  const emailForResend = watch('email')

  useEffect(() => {
    if (resendCooldown <= 0) return undefined
    const timer = window.setInterval(() => {
      setResendCooldown((current) => Math.max(0, current - 1))
    }, 1000)
    return () => window.clearInterval(timer)
  }, [resendCooldown])

  async function onSubmit(values) {
    setError('')
    setConfirmationMessage('')
    try {
      await signIn(values)
      navigate(location.state?.from ?? '/app', { replace: true })
    } catch (signInError) {
      const code = signInError?.code || ''
      const message = signInError?.message || ''
      if (code === 'email_not_confirmed' || /email not confirmed|email.*confirm/i.test(message)) {
        setError('Email verify nahi hui. Signup confirmation email inbox/spam mein check karein, phir resend confirmation use karein.')
      } else if (code === 'invalid_credentials' || /invalid login credentials/i.test(message)) {
        setError('Email ya password match nahi hua. Google se account banaya hai to pehle password setup link mangayein.')
      } else if (/too many requests|rate limit/i.test(message)) {
        setError('Zyada login attempts ho gaye. Kuch der baad dobara koshish karein.')
      } else {
        setError(message || 'Unable to sign in.')
      }
    }
  }

  async function handleResendConfirmation() {
    const email = emailForResend?.trim()
    if (!email) return
    const emailResult = z.string().trim().email().safeParse(email)
    if (!emailResult.success) {
      setError('Enter a valid email address.')
      return
    }
    setError('')
    setConfirmationMessage('')
    setIsResendingConfirmation(true)
    try {
      await resendSignUpConfirmation(email)
      setConfirmationMessage('A confirmation email was requested. Check your inbox and spam folder.')
      setResendCooldown(60)
    } catch (resendError) {
      setError(resendError.message || 'Unable to resend the confirmation email.')
    } finally {
      setIsResendingConfirmation(false)
    }
  }

  async function handleGoogleSignIn() {
    setError('')
    setIsGoogleLoading(true)
    try {
      await signInWithGoogle()
    } catch (signInError) {
      setError(signInError.message || 'Unable to sign in with Google.')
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
              <p className="font-bold tracking-tight text-slate-100">Attendance Pro</p>
              <p className="text-xs text-slate-400">Enterprise workspace</p>
            </div>
          </div>
          <div className="mt-28 max-w-xl">
            <p className="text-sm font-semibold uppercase tracking-[0.2em] text-cyan-400">One connected workspace</p>
            <h1 className="mt-5 text-5xl font-bold leading-tight tracking-tight text-slate-100">
              Workforce operations, simplified.
            </h1>
            <p className="mt-6 max-w-lg text-lg leading-8 text-slate-400">
              Manage attendance, shifts, leave, payroll, and company administration from one secure platform.
            </p>
          </div>
        </div>
        <p className="relative text-xs text-slate-400">Secure access for employees and administrators</p>
      </section>

      <section className="flex min-h-screen items-center justify-center px-5 py-10">
        <div className="w-full max-w-md rounded-2xl border border-slate-800 bg-slate-900 p-6 shadow-xl sm:p-8">
          <div className="mb-8">
            <div className="mb-6 flex items-center gap-3 lg:hidden">
              <div className="grid h-10 w-10 place-items-center rounded-xl bg-cyan-500 text-sm font-bold">AP</div>
              <p className="font-bold">Attendance Pro</p>
            </div>
            <p className="text-sm font-semibold uppercase tracking-[0.16em] text-cyan-400">Welcome back</p>
            <h1 className="mt-2 text-3xl font-bold">Sign in</h1>
            <p className="mt-2 text-sm text-slate-400">
              Access your company workspace securely.
            </p>
          </div>

        {!isSupabaseConfigured && (
          <div role="alert" className="mb-5 rounded-lg border border-amber-700 bg-amber-950/40 p-3 text-sm text-amber-200">
            Supabase is not configured. Add the public URL and anon key to your environment settings.
          </div>
        )}

        {sessionError && (
          <div role="alert" className="mb-5 rounded-lg border border-amber-700 bg-amber-950/40 p-3 text-sm text-amber-200">
            {sessionError}
          </div>
        )}

        {error && (
          <div role="alert" className="mb-5 rounded-lg border border-red-800 bg-red-950/40 p-3 text-sm text-red-200">
            {error}
          </div>
        )}
        {confirmationMessage && (
          <div role="status" className="mb-5 rounded-lg border border-emerald-800 bg-emerald-950/40 p-3 text-sm text-emerald-200">
            {confirmationMessage}
          </div>
        )}

        <form onSubmit={handleSubmit(onSubmit)} className="space-y-5" noValidate>
          <div>
            <label htmlFor="email" className="mb-2 block text-sm font-medium">Email</label>
            <input
              id="email"
              type="email"
              autoComplete="email"
              disabled={!isSupabaseConfigured}
              className="w-full rounded-lg border border-slate-700 bg-slate-950 px-3 py-2.5 outline-none focus:border-cyan-500"
              {...register('email')}
            />
            {errors.email && <p className="mt-1 text-sm text-red-300">{errors.email.message}</p>}
          </div>
          <div>
            <label htmlFor="password" className="mb-2 block text-sm font-medium">Password</label>
            <input
              id="password"
              type="password"
              autoComplete="current-password"
              disabled={!isSupabaseConfigured}
              className="w-full rounded-lg border border-slate-700 bg-slate-950 px-3 py-2.5 outline-none focus:border-cyan-500"
              {...register('password')}
            />
            {errors.password && <p className="mt-1 text-sm text-red-300">{errors.password.message}</p>}
            <p className="mt-2 text-right text-sm">
              <Link className="font-semibold text-cyan-400 hover:text-cyan-300" to="/reset-password">
                Forgot password or set one for Google sign-in?
              </Link>
            </p>
          </div>
          <button
            type="submit"
            disabled={isSubmitting || isGoogleLoading || !isSupabaseConfigured}
            className="w-full rounded-lg bg-cyan-500 px-4 py-2.5 font-semibold text-slate-950 hover:bg-cyan-400 disabled:cursor-not-allowed disabled:opacity-50"
          >
            {isSubmitting ? 'Signing in...' : 'Sign in'}
          </button>
        </form>

        <button
          type="button"
          onClick={handleResendConfirmation}
          disabled={!emailForResend?.trim() || isResendingConfirmation || resendCooldown > 0 || isSubmitting || isGoogleLoading}
          className="mt-3 w-full rounded-lg border border-slate-700 px-4 py-2.5 text-sm font-semibold hover:bg-slate-800 disabled:cursor-not-allowed disabled:opacity-50"
        >
          {isResendingConfirmation
            ? 'Sending confirmation...'
            : resendCooldown > 0
              ? `Resend available in ${resendCooldown}s`
              : 'Resend confirmation email'}
        </button>

        <div className="my-5 flex items-center gap-3 text-xs text-slate-500">
          <span className="h-px flex-1 bg-slate-800" />
          OR
          <span className="h-px flex-1 bg-slate-800" />
        </div>
        <button
          type="button"
          onClick={handleGoogleSignIn}
          disabled={!isSupabaseConfigured || isSubmitting || isGoogleLoading}
          className="w-full rounded-lg border border-slate-700 px-4 py-2.5 font-semibold hover:bg-slate-800 disabled:cursor-not-allowed disabled:opacity-50"
        >
          {isGoogleLoading ? 'Redirecting to Google...' : 'Continue with Google'}
        </button>

        <p className="mt-6 text-center text-sm text-slate-400">
          New applicant?{' '}
          <Link className="font-semibold text-cyan-400 hover:text-cyan-300" to="/signup">
            Create an account
          </Link>
        </p>
        </div>
      </section>
    </main>
  )
}
