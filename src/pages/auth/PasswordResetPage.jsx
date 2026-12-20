import { useState } from 'react'
import { useForm } from 'react-hook-form'
import { zodResolver } from '@hookform/resolvers/zod'
import { z } from 'zod'
import { Link, useNavigate } from 'react-router-dom'
import { isSupabaseConfigured } from '../../lib/supabase'
import { useAuth } from '../../context/useAuth'
import BrandLogo from '../../components/BrandLogo'

const emailSchema = z.object({
  email: z.string().trim().email('Enter a valid email address'),
})

const passwordSchema = z.object({
  password: z.string()
    .min(12, 'Password must be at least 12 characters')
    .regex(/[a-z]/, 'Password must include a lowercase letter')
    .regex(/[A-Z]/, 'Password must include an uppercase letter')
    .regex(/[0-9]/, 'Password must include a number')
    .regex(/[^A-Za-z0-9]/, 'Password must include a symbol'),
  confirmPassword: z.string(),
}).refine((values) => values.password === values.confirmPassword, {
  path: ['confirmPassword'],
  message: 'Passwords do not match',
})

function RequestPasswordReset({ sessionError }) {
  const { requestPasswordReset } = useAuth()
  const [error, setError] = useState('')
  const [success, setSuccess] = useState('')
  const {
    register,
    handleSubmit,
    formState: { errors, isSubmitting },
  } = useForm({ resolver: zodResolver(emailSchema) })

  async function onSubmit({ email }) {
    setError('')
    setSuccess('')
    try {
      await requestPasswordReset(email)
      setSuccess('If an account exists for this email, a password setup link has been sent. Check your inbox and spam folder.')
    } catch (resetError) {
      setError(resetError.message || 'Unable to send a password setup link.')
    }
  }

  return (
    <>
      <p className="text-sm font-semibold uppercase tracking-[0.16em] text-cyan-400">Account access</p>
      <h1 className="mt-2 text-3xl font-bold">Set or reset password</h1>
      <p className="mt-2 text-sm text-slate-400">
        Google sign-in does not create an app password. Enter the same email to receive a secure setup link.
      </p>
      {sessionError && (
        <div role="alert" className="mt-5 rounded-lg border border-amber-700 bg-amber-950/40 p-3 text-sm text-amber-200">
          {sessionError}
        </div>
      )}
      {error && (
        <div role="alert" className="mt-5 rounded-lg border border-red-800 bg-red-950/40 p-3 text-sm text-red-200">
          {error}
        </div>
      )}
      {success && (
        <div role="status" className="mt-5 rounded-lg border border-emerald-800 bg-emerald-950/40 p-3 text-sm text-emerald-200">
          {success}
        </div>
      )}
      {!isSupabaseConfigured && (
        <div role="alert" className="mt-5 rounded-lg border border-amber-700 bg-amber-950/40 p-3 text-sm text-amber-200">
          Supabase is not configured. Add the public URL and anon key to your environment settings.
        </div>
      )}
      <form onSubmit={handleSubmit(onSubmit)} className="mt-6 space-y-5" noValidate>
        <div>
          <label htmlFor="reset-email" className="mb-2 block text-sm font-medium">Email</label>
          <input
            id="reset-email"
            type="email"
            autoComplete="email"
            disabled={!isSupabaseConfigured}
            className="w-full rounded-lg border border-slate-700 bg-slate-950 px-3 py-2.5 outline-none focus:border-cyan-500"
            {...register('email')}
          />
          {errors.email && <p className="mt-1 text-sm text-red-300">{errors.email.message}</p>}
        </div>
        <button
          type="submit"
          disabled={isSubmitting || !isSupabaseConfigured}
          className="w-full rounded-lg bg-cyan-500 px-4 py-2.5 font-semibold text-slate-950 hover:bg-cyan-400 disabled:cursor-not-allowed disabled:opacity-50"
        >
          {isSubmitting ? 'Sending link...' : 'Send password setup link'}
        </button>
      </form>
      <p className="mt-6 text-center text-sm text-slate-400">
        Remember your password?{' '}
        <Link className="font-semibold text-cyan-400 hover:text-cyan-300" to="/login">Sign in</Link>
      </p>
    </>
  )
}

function SetPassword() {
  const { updatePassword } = useAuth()
  const navigate = useNavigate()
  const [error, setError] = useState('')
  const {
    register,
    handleSubmit,
    formState: { errors, isSubmitting },
  } = useForm({ resolver: zodResolver(passwordSchema) })

  async function onSubmit({ password }) {
    setError('')
    try {
      await updatePassword(password)
      navigate('/app', { replace: true })
    } catch (updateError) {
      setError(updateError.message || 'Unable to update your password.')
    }
  }

  return (
    <>
      <p className="text-sm font-semibold uppercase tracking-[0.16em] text-cyan-400">Account access</p>
      <h1 className="mt-2 text-3xl font-bold">Choose a password</h1>
      <p className="mt-2 text-sm text-slate-400">
        Your account is signed in. Choose a password to use email and password sign-in next time.
      </p>
      {error && (
        <div role="alert" className="mt-5 rounded-lg border border-red-800 bg-red-950/40 p-3 text-sm text-red-200">
          {error}
        </div>
      )}
      <form onSubmit={handleSubmit(onSubmit)} className="mt-6 space-y-5" noValidate>
        <div>
          <label htmlFor="new-password" className="mb-2 block text-sm font-medium">New password</label>
          <input
            id="new-password"
            type="password"
            autoComplete="new-password"
            disabled={!isSupabaseConfigured}
            className="w-full rounded-lg border border-slate-700 bg-slate-950 px-3 py-2.5 outline-none focus:border-cyan-500"
            {...register('password')}
          />
          {errors.password && <p className="mt-1 text-sm text-red-300">{errors.password.message}</p>}
        </div>
        <div>
          <label htmlFor="confirm-password" className="mb-2 block text-sm font-medium">Confirm new password</label>
          <input
            id="confirm-password"
            type="password"
            autoComplete="new-password"
            disabled={!isSupabaseConfigured}
            className="w-full rounded-lg border border-slate-700 bg-slate-950 px-3 py-2.5 outline-none focus:border-cyan-500"
            {...register('confirmPassword')}
          />
          {errors.confirmPassword && <p className="mt-1 text-sm text-red-300">{errors.confirmPassword.message}</p>}
        </div>
        <button
          type="submit"
          disabled={isSubmitting || !isSupabaseConfigured}
          className="w-full rounded-lg bg-cyan-500 px-4 py-2.5 font-semibold text-slate-950 hover:bg-cyan-400 disabled:cursor-not-allowed disabled:opacity-50"
        >
          {isSubmitting ? 'Saving password...' : 'Save password'}
        </button>
      </form>
    </>
  )
}

export default function PasswordResetPage() {
  const { user, loading, sessionError } = useAuth()

  if (loading) {
    return (
      <div className="flex min-h-screen items-center justify-center bg-slate-950">
        <div className="h-9 w-9 animate-spin rounded-full border-2 border-slate-700 border-t-cyan-400" />
      </div>
    )
  }

  return (
    <main className="flex min-h-screen min-w-0 items-center justify-center overflow-x-clip bg-slate-950 px-4 py-8 text-slate-100 sm:px-5 sm:py-10">
      <section className="w-full max-w-md rounded-2xl border border-slate-800 bg-slate-900 p-6 shadow-xl sm:p-8">
        <Link className="mb-8 inline-block" to="/">
          <BrandLogo tone="light" />
        </Link>
        {user ? <SetPassword /> : <RequestPasswordReset sessionError={sessionError} />}
      </section>
    </main>
  )
}
