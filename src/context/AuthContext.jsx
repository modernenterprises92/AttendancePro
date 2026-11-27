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
  const [loading, setLoading] = useState(isSupabaseConfigured)

  const loadAuthorization = useCallback(async (user) => {
    if (!supabase || !user) {
      setProfile(null)
      setMemberships([])
      setIsSuperAdmin(false)
      setEmployeeLinkStatus('')
      return
    }

    const { data: linkStatus, error: linkError } = await supabase.rpc('link_employee_account')
    setEmployeeLinkStatus(
      linkError ? `ERROR: ${linkError.message}` : linkStatus ?? '',
    )

    const [profileResult, membershipResult, platformResult] = await Promise.all([
      supabase.from('profiles').select('*').eq('id', user.id).maybeSingle(),
      supabase
        .from('company_members')
        .select('id, company_id, role, is_active, companies(id, name, slug, status)')
        .eq('user_id', user.id)
        .eq('is_active', true),
      supabase
        .from('platform_roles')
        .select('role')
        .eq('user_id', user.id)
        .maybeSingle(),
    ])

    setProfile(profileResult.error ? null : profileResult.data)
    setMemberships(membershipResult.error ? [] : membershipResult.data ?? [])
    setIsSuperAdmin(
      !platformResult.error && platformResult.data?.role === 'SUPER_ADMIN',
    )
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
        setLoading(false)
        return
      }
      setSession(data.session)
      loadAuthorization(data.session?.user).finally(() => {
        if (active) setLoading(false)
      })
    })

    const {
      data: { subscription },
    } = supabase.auth.onAuthStateChange((_event, nextSession) => {
      if (!active) return
      setSession(nextSession)
      setLoading(true)
      loadAuthorization(nextSession?.user).finally(() => {
        if (active) setLoading(false)
      })
    })

    return () => {
      active = false
      subscription.unsubscribe()
    }
  }, [loadAuthorization])

  const signIn = useCallback(async ({ email, password }) => {
    if (!supabase) throw new Error('Supabase is not configured.')
    const { error } = await supabase.auth.signInWithPassword({ email, password })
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

  const signUp = useCallback(async ({ fullName, email, password }) => {
    if (!supabase) throw new Error('Supabase is not configured.')
    const { data, error } = await supabase.auth.signUp({
      email,
      password,
      options: { data: { full_name: fullName } },
    })
    if (error) throw error
    return data
  }, [])

  const signOut = useCallback(async () => {
    if (!supabase) return
    const userId = session?.user?.id
    const { error } = await supabase.auth.signOut()
    if (error) throw error
    await clearAttendanceEvents(userId)
  }, [session])

  const activeMembership = memberships[0] ?? null

  const value = useMemo(
    () => ({
      session,
      user: session?.user ?? null,
      profile,
      memberships,
      activeMembership,
      isSuperAdmin,
      employeeLinkStatus,
      loading,
      signIn,
      signInWithGoogle,
      signUp,
      signOut,
    }),
    [
      session,
      profile,
      memberships,
      activeMembership,
      isSuperAdmin,
      employeeLinkStatus,
      loading,
      signIn,
      signInWithGoogle,
      signUp,
      signOut,
    ],
  )

  return <AuthContext.Provider value={value}>{children}</AuthContext.Provider>
}

