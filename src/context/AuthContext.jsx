import {
  useCallback,
  useEffect,
  useMemo,
  useState,
} from 'react'
import { isSupabaseConfigured, supabase } from '../lib/supabase'
import { clearAttendanceEvents } from '../lib/offlineAttendanceQueue'
import { AuthContext } from './AuthStore'

export function AuthProvider({ children }) {
  const [session, setSession] = useState(null)
  const [profile, setProfile] = useState(null)
  const [memberships, setMemberships] = useState([])
  const [isSuperAdmin, setIsSuperAdmin] = useState(false)
  const [employeeLinkStatus, setEmployeeLinkStatus] = useState('')
  const [authorizationError, setAuthorizationError] = useState('')
  const [selectedCompanyByUser, setSelectedCompanyByUser] = useState({})
  const [sessionError, setSessionError] = useState('')
  const [authReady, setAuthReady] = useState(!isSupabaseConfigured)
  const [loading, setLoading] = useState(isSupabaseConfigured)

  const loadAuthorization = useCallback(async (userId) => {
    if (!supabase || !userId) {
      return {
        profile: null,
        memberships: [],
        isSuperAdmin: false,
        employeeLinkStatus: '',
        authorizationError: '',
      }
    }

    const { data: linkStatus, error: linkError } = await supabase.rpc('link_employee_account')

    const [profileResult, membershipResult, platformResult] = await Promise.all([
      supabase.from('profiles').select('*').eq('id', userId).maybeSingle(),
      supabase
        .from('company_members')
        .select('id, company_id, role, is_active, joined_at, companies(id, name, slug, status, timezone)')
        .eq('user_id', userId)
        .eq('is_active', true),
      supabase
        .from('platform_roles')
        .select('role')
        .eq('user_id', userId)
        .maybeSingle(),
    ])

    const authorizationErrors = [
      profileResult.error && `Profile: ${profileResult.error.message}`,
      membershipResult.error && `Company memberships: ${membershipResult.error.message}`,
      platformResult.error && `Platform role: ${platformResult.error.message}`,
    ].filter(Boolean)

    return {
      profile: profileResult.error ? null : profileResult.data,
      memberships: membershipResult.error
        ? []
        : [...(membershipResult.data ?? [])].sort((a, b) => a.joined_at.localeCompare(b.joined_at)),
      isSuperAdmin: !platformResult.error && platformResult.data?.role === 'SUPER_ADMIN',
      employeeLinkStatus: linkError ? `ERROR: ${linkError.message}` : linkStatus ?? '',
      authorizationError: authorizationErrors.join(' '),
    }
  }, [])

  useEffect(() => {
    if (!isSupabaseConfigured) {
      return undefined
    }

    let active = true

    supabase.auth.getSession().then(({ data, error }) => {
      if (!active) return
      if (error) {
        setSession(null)
        setSessionError(`Session: ${error.message}`)
        setAuthReady(true)
        return
      }
      setSession(data.session)
      setSessionError('')
      setAuthReady(true)
    }).catch((error) => {
      if (!active) return
      setSession(null)
      setSessionError(`Session: ${error?.message || 'Unable to restore the saved login session.'}`)
      setAuthReady(true)
    })

    const {
      data: { subscription },
    } = supabase.auth.onAuthStateChange((_event, nextSession) => {
      if (!active) return
      setSession(nextSession)
      setSessionError('')
      setLoading(true)
      setAuthReady(true)
    })

    return () => {
      active = false
      subscription.unsubscribe()
    }
  }, [])

  const userId = session?.user?.id

  useEffect(() => {
    if (!authReady) return undefined

    let active = true

    loadAuthorization(userId)
      .then((authorization) => {
        if (!active) return
        setProfile(authorization.profile)
        setMemberships(authorization.memberships)
        setIsSuperAdmin(authorization.isSuperAdmin)
        setEmployeeLinkStatus(authorization.employeeLinkStatus)
        setAuthorizationError(authorization.authorizationError)
      })
      .catch((error) => {
        if (!active) return
        setProfile(null)
        setMemberships([])
        setIsSuperAdmin(false)
        setEmployeeLinkStatus('')
        setAuthorizationError(`Authorization: ${error?.message || 'Unable to load account access.'}`)
      })
      .finally(() => {
        if (active) setLoading(false)
      })

    return () => {
      active = false
    }
  }, [authReady, loadAuthorization, userId])

  const signIn = useCallback(async ({ email, password }) => {
    if (!supabase) throw new Error('Supabase is not configured.')
    const { error } = await supabase.auth.signInWithPassword({
      email: email?.trim().toLowerCase(),
      password,
    })
    if (error) throw error
  }, [])

  const signInWithGoogle = useCallback(async () => {
    if (!supabase) throw new Error('Supabase is not configured.')
    const { error } = await supabase.auth.signInWithOAuth({
      provider: 'google',
      options: { redirectTo: window.location.origin },
    })
    if (error) throw error
  }, [])

  const requestPasswordReset = useCallback(async (email) => {
    if (!supabase) throw new Error('Supabase is not configured.')
    const normalizedEmail = email?.trim().toLowerCase()
    if (!normalizedEmail) throw new Error('Enter a valid email address.')
    const { error } = await supabase.auth.resetPasswordForEmail(normalizedEmail, {
      redirectTo: `${window.location.origin}/reset-password`,
    })
    if (error) throw error
  }, [])

  const updatePassword = useCallback(async (password) => {
    if (!supabase) throw new Error('Supabase is not configured.')
    const { error } = await supabase.auth.updateUser({ password })
    if (error) throw error
  }, [])

  const signUp = useCallback(async ({ fullName, email, password }) => {
    if (!supabase) throw new Error('Supabase is not configured.')
    const { data, error } = await supabase.auth.signUp({
      email: email?.trim().toLowerCase(),
      password,
      options: {
        data: { full_name: fullName?.trim() },
        emailRedirectTo: `${window.location.origin}/login`,
      },
    })
    if (error) throw error
    return data
  }, [])

  const resendSignUpConfirmation = useCallback(async (email) => {
    if (!supabase) throw new Error('Supabase is not configured.')
    const normalizedEmail = email?.trim().toLowerCase()
    if (!normalizedEmail) throw new Error('Enter a valid email address.')
    const { error } = await supabase.auth.resend({
      type: 'signup',
      email: normalizedEmail,
      options: { emailRedirectTo: `${window.location.origin}/login` },
    })
    if (!error) return
    const code = error.code || ''
    const message = error.message || ''
    if (code === 'over_email_send_rate_limit' || /rate limit|too many/i.test(message)) {
      throw new Error('Please wait a minute before requesting another confirmation email.')
    }
    if (/already confirmed|email.*confirmed/i.test(message)) {
      throw new Error('This email is already confirmed. You can sign in now.')
    }
    throw new Error(message || 'Unable to resend the confirmation email.')
  }, [])

  const signOut = useCallback(async () => {
    if (!supabase) return
    const userId = session?.user?.id
    const { error } = await supabase.auth.signOut()
    if (error) throw error
    await clearAttendanceEvents(userId)
  }, [session])

  const activeMembership = memberships.find(
    (membership) => membership.company_id === selectedCompanyByUser[userId],
  ) ?? memberships[0] ?? null
  const selectCompany = useCallback((companyId) => {
    if (!userId || !memberships.some((membership) => membership.company_id === companyId)) return
    setSelectedCompanyByUser((current) => ({ ...current, [userId]: companyId }))
  }, [memberships, userId])

  const value = useMemo(
    () => ({
      session,
      user: session?.user ?? null,
      profile,
      memberships,
      activeMembership,
      isSuperAdmin,
      employeeLinkStatus,
      authorizationError,
      sessionError,
      selectCompany,
      loading,
      signIn,
      signInWithGoogle,
      requestPasswordReset,
      updatePassword,
      signUp,
      resendSignUpConfirmation,
      signOut,
    }),
    [
      session,
      profile,
      memberships,
      activeMembership,
      isSuperAdmin,
      employeeLinkStatus,
      authorizationError,
      sessionError,
      selectCompany,
      loading,
      signIn,
      signInWithGoogle,
      requestPasswordReset,
      updatePassword,
      signUp,
      resendSignUpConfirmation,
      signOut,
    ],
  )

  return <AuthContext.Provider value={value}>{children}</AuthContext.Provider>
}

