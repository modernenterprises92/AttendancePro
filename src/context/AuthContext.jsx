import {
  useCallback,
  useEffect,
  useMemo,
  useRef,
  useState,
} from 'react'
import { isSupabaseConfigured, supabase } from '../lib/supabase'
import { clearAttendanceEvents } from '../lib/offlineAttendanceQueue'
import { AuthContext } from './AuthStore'

const AUTH_REQUEST_TIMEOUT_MS = 7000

function withTimeout(promise, message) {
  return new Promise((resolve, reject) => {
    const timer = setTimeout(() => reject(new Error(message)), AUTH_REQUEST_TIMEOUT_MS)
    Promise.resolve(promise).then(
      (value) => {
        clearTimeout(timer)
        resolve(value)
      },
      (error) => {
        clearTimeout(timer)
        reject(error)
      },
    )
  })
}

export function AuthProvider({ children }) {
  const [session, setSession] = useState(null)
  const [profile, setProfile] = useState(null)
  const [memberships, setMemberships] = useState([])
  const [companies, setCompanies] = useState([])
  const [isSuperAdmin, setIsSuperAdmin] = useState(false)
  const [employeeLinkStatus, setEmployeeLinkStatus] = useState('')
  const [authorizationError, setAuthorizationError] = useState('')
  const [selectedCompanyByUser, setSelectedCompanyByUser] = useState({})
  const [sessionError, setSessionError] = useState('')
  const [authReady, setAuthReady] = useState(!isSupabaseConfigured)
  const [loading, setLoading] = useState(isSupabaseConfigured)
  const sessionRef = useRef(null)
  const authorizationUserRef = useRef(null)
  const refreshInProgressRef = useRef(false)

  const loadAuthorization = useCallback(async (userId, { linkEmployee = true } = {}) => {
    if (!supabase || !userId) {
      return {
        profile: null,
        memberships: [],
        companies: [],
        isSuperAdmin: false,
        employeeLinkStatus: '',
        authorizationError: '',
      }
    }

    const controller = new AbortController()
    const timeout = setTimeout(() => controller.abort(), AUTH_REQUEST_TIMEOUT_MS)
    try {
      const linkPromise = linkEmployee
        ? supabase.rpc('link_employee_account').abortSignal(controller.signal)
        : Promise.resolve({ data: null, error: null })
      const [linkResult, profileResult, membershipResult, platformResult, companyResult] = await Promise.all([
        linkPromise,
        supabase.from('profiles').select('*').eq('id', userId).maybeSingle().abortSignal(controller.signal),
        supabase
          .from('company_members')
          .select('id, company_id, role, is_active, joined_at, companies(id, name, slug, status, timezone)')
          .eq('user_id', userId)
          .eq('is_active', true)
          .abortSignal(controller.signal),
        supabase
          .from('platform_roles')
          .select('role')
          .eq('user_id', userId)
          .maybeSingle()
          .abortSignal(controller.signal),
        supabase
          .from('companies')
          .select('id,name,slug,status,timezone')
          .eq('status', 'ACTIVE')
          .order('name')
          .abortSignal(controller.signal),
      ])
      const { data: linkStatus, error: linkError } = linkResult

      const authorizationErrors = [
        profileResult.error && `Profile: ${profileResult.error.message}`,
        membershipResult.error && `Company memberships: ${membershipResult.error.message}`,
        platformResult.error && `Platform role: ${platformResult.error.message}`,
        companyResult.error && `Company list: ${companyResult.error.message}`,
      ].filter(Boolean)

      const memberships = membershipResult.error
        ? []
        : [...(membershipResult.data ?? [])].sort((a, b) => a.joined_at.localeCompare(b.joined_at))
      const companies = companyResult.error
        ? memberships.map((membership) => membership.companies).filter(Boolean)
        : companyResult.data ?? []

      return {
        profile: profileResult.error ? null : profileResult.data,
        memberships,
        companies,
        isSuperAdmin: !platformResult.error && platformResult.data?.role === 'SUPER_ADMIN',
        employeeLinkStatus: linkEmployee
          ? linkError ? `ERROR: ${linkError.message}` : linkStatus ?? ''
          : undefined,
        authorizationError: authorizationErrors.join(' '),
      }
    } finally {
      clearTimeout(timeout)
    }
  }, [])

  const applyAuthorization = useCallback((authorization) => {
    setProfile(authorization.profile)
    setMemberships(authorization.memberships)
    setCompanies(authorization.companies ?? [])
    setIsSuperAdmin(authorization.isSuperAdmin)
    if (authorization.employeeLinkStatus !== undefined) {
      setEmployeeLinkStatus(authorization.employeeLinkStatus)
    }
  }, [])

  useEffect(() => {
    if (!isSupabaseConfigured) {
      return undefined
    }

    let active = true
    let receivedAuthEvent = false
    let fallbackLoadingTimer = window.setTimeout(() => {
      if (!active || receivedAuthEvent) return
      sessionRef.current = null
      setSession(null)
      setSessionError('Session: Restoring your session timed out. Retry or sign in again.')
      setAuthReady(true)
      setLoading(false)
    }, AUTH_REQUEST_TIMEOUT_MS + 1000)

    const acceptSession = (nextSession) => {
      const previousUserId = sessionRef.current?.user?.id ?? null
      const nextUserId = nextSession?.user?.id ?? null
      sessionRef.current = nextSession
      setSession(nextSession)
      setSessionError('')
      setAuthReady(true)

      if (!nextUserId) {
        authorizationUserRef.current = null
        setProfile(null)
        setMemberships([])
        setCompanies([])
        setIsSuperAdmin(false)
        setEmployeeLinkStatus('')
        setAuthorizationError('')
        setLoading(false)
      } else if (nextUserId !== previousUserId) {
        authorizationUserRef.current = null
        setProfile(null)
        setMemberships([])
        setCompanies([])
        setIsSuperAdmin(false)
        setEmployeeLinkStatus('')
        setAuthorizationError('')
        setLoading(true)
      }
    }

    const {
      data: { subscription },
    } = supabase.auth.onAuthStateChange((_event, nextSession) => {
      if (!active) return
      receivedAuthEvent = true
      acceptSession(nextSession)
    })

    withTimeout(
      supabase.auth.getSession(),
      'Restoring your session took too long. Check your connection and retry.',
    ).then(({ data, error }) => {
      if (!active || receivedAuthEvent) return
      window.clearTimeout(fallbackLoadingTimer)
      if (error) throw error
      acceptSession(data.session)
    }).catch((error) => {
      if (!active || receivedAuthEvent) return
      window.clearTimeout(fallbackLoadingTimer)
      sessionRef.current = null
      setSession(null)
      setSessionError(`Session: ${error?.message || 'Unable to restore the saved login session.'}`)
      setAuthReady(true)
      setLoading(false)
    })

    return () => {
      active = false
      window.clearTimeout(fallbackLoadingTimer)
      subscription.unsubscribe()
    }
  }, [])

  const userId = session?.user?.id

  useEffect(() => {
    if (!authReady) return undefined

    let active = true
    const requestedUserId = userId

    withTimeout(
      loadAuthorization(userId),
      'Loading account access took too long. Your session is still available; retry account refresh.',
    )
      .then((authorization) => {
        if (!active || sessionRef.current?.user?.id !== requestedUserId) return
        applyAuthorization(authorization)
        setAuthorizationError(authorization.authorizationError)
        authorizationUserRef.current = requestedUserId
      })
      .catch((error) => {
        if (!active || sessionRef.current?.user?.id !== requestedUserId) return
        setAuthorizationError(`Authorization: ${error?.message || 'Unable to load account access.'}`)
      })
      .finally(() => {
        if (active) {
          if (sessionRef.current?.user?.id === requestedUserId) {
            authorizationUserRef.current = requestedUserId
          }
          setLoading(false)
        }
      })

    return () => {
      active = false
    }
  }, [applyAuthorization, authReady, loadAuthorization, userId])

  const refreshAuthorization = useCallback(async () => {
    const currentUserId = sessionRef.current?.user?.id
    if (
      !currentUserId ||
      authorizationUserRef.current !== currentUserId ||
      refreshInProgressRef.current
    ) return

    refreshInProgressRef.current = true
    try {
      const authorization = await withTimeout(
        loadAuthorization(currentUserId, { linkEmployee: false }),
        'Background account refresh timed out. Check your connection and retry.',
      )
      if (sessionRef.current?.user?.id !== currentUserId) return
      if (authorization.authorizationError) {
        setAuthorizationError(`Background account refresh failed: ${authorization.authorizationError}`)
        return
      }
      applyAuthorization(authorization)
      setAuthorizationError('')
    } catch (error) {
      if (sessionRef.current?.user?.id === currentUserId) {
        setAuthorizationError(`Background account refresh failed: ${error?.message || 'Check your connection and retry.'}`)
      }
    } finally {
      refreshInProgressRef.current = false
    }
  }, [applyAuthorization, loadAuthorization])

  useEffect(() => {
    if (!userId) return undefined
    let lastRefresh = 0
    const refreshWhenActive = () => {
      if (document.visibilityState === 'hidden') return
      const now = Date.now()
      if (now - lastRefresh < 5000) return
      lastRefresh = now
      void refreshAuthorization()
    }

    document.addEventListener('visibilitychange', refreshWhenActive)
    window.addEventListener('focus', refreshWhenActive)
    window.addEventListener('online', refreshWhenActive)
    return () => {
      document.removeEventListener('visibilitychange', refreshWhenActive)
      window.removeEventListener('focus', refreshWhenActive)
      window.removeEventListener('online', refreshWhenActive)
    }
  }, [refreshAuthorization, userId])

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

  const selectedCompanyId = selectedCompanyByUser[userId]
  const activeCompanyId = companies.some((company) => company.id === selectedCompanyId)
    ? selectedCompanyId
    : (isSuperAdmin ? null : memberships[0]?.company_id ?? null)
  const activeCompany = companies.find((company) => company.id === activeCompanyId)
    ?? memberships.find((membership) => membership.company_id === activeCompanyId)?.companies
    ?? null
  const activeMembership = memberships.find(
    (membership) => membership.company_id === activeCompanyId,
  ) ?? null
  const selectCompany = useCallback((companyId) => {
    if (!userId || !companies.some((company) => company.id === companyId)) return
    setSelectedCompanyByUser((current) => ({ ...current, [userId]: companyId }))
  }, [companies, userId])

  const clearSelectedCompany = useCallback(() => {
    if (!userId) return
    setSelectedCompanyByUser((current) => {
      const next = { ...current }
      delete next[userId]
      return next
    })
    for (const key of [
      'attendancePro.activeCompanyId',
      'attendance_pro_active_company_id',
      'activeCompanyId',
      'selectedCompanyId',
      'selected_company_id',
    ]) {
      window.localStorage.removeItem(key)
      window.sessionStorage.removeItem(key)
    }
  }, [userId])

  const value = useMemo(
    () => ({
      session,
      user: session?.user ?? null,
      profile,
      memberships,
      companies,
      activeMembership,
      activeCompany,
      activeCompanyId,
      isSuperAdmin,
      isPlatformAdmin: isSuperAdmin,
      employeeLinkStatus,
      authorizationError,
      sessionError,
      retryAuthorization: refreshAuthorization,
      selectCompany,
      clearSelectedCompany,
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
      companies,
      activeMembership,
      activeCompany,
      activeCompanyId,
      isSuperAdmin,
      clearSelectedCompany,
      employeeLinkStatus,
      authorizationError,
      sessionError,
      refreshAuthorization,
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

