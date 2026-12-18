import { createClient } from 'npm:@supabase/supabase-js@2'

function allowedOrigins() {
  return (Deno.env.get('ALLOWED_APP_ORIGINS') ?? '')
    .split(',')
    .map((origin) => origin.trim())
    .filter(Boolean)
}

function corsHeaders(request: Request) {
  const origin = request.headers.get('Origin') ?? ''
  const allowed = allowedOrigins().includes(origin)
  return {
    allowed,
    headers: {
      'Access-Control-Allow-Origin': allowed ? origin : '',
      'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type',
      'Access-Control-Allow-Methods': 'POST, OPTIONS',
      'Cache-Control': 'no-store',
      'Vary': 'Origin',
    },
  }
}

function respond(body: Record<string, unknown>, status: number, headers: HeadersInit) {
  return new Response(JSON.stringify(body), {
    status,
    headers: { ...Object.fromEntries(new Headers(headers)), 'Content-Type': 'application/json' },
  })
}

Deno.serve(async (request) => {
  const cors = corsHeaders(request)
  if (request.method === 'OPTIONS') {
    if (!cors.allowed) return respond({ error: 'Origin not allowed' }, 403, cors.headers)
    return new Response('ok', { headers: cors.headers })
  }
  if (!cors.allowed) return respond({ error: 'Origin not allowed' }, 403, cors.headers)
  if (request.method !== 'POST') return respond({ error: 'Method not allowed' }, 405, cors.headers)

  const supabaseUrl = Deno.env.get('SUPABASE_URL')
  const anonKey = Deno.env.get('SUPABASE_ANON_KEY') ?? Deno.env.get('SUPABASE_PUBLISHABLE_KEY')
  const googleMapsApiKey = Deno.env.get('GOOGLE_MAPS_BROWSER_API_KEY')
    ?? Deno.env.get('GOOGLE_MAPS_API_KEY')
  const authorization = request.headers.get('Authorization')
  if (!supabaseUrl || !anonKey) {
    return respond({ error: 'Supabase authentication is not configured' }, 503, cors.headers)
  }
  if (!authorization) return respond({ error: 'Authentication required' }, 401, cors.headers)

  try {
    const userClient = createClient(supabaseUrl, anonKey, {
      global: { headers: { Authorization: authorization } },
    })
    const { data: userResult, error: userError } = await userClient.auth.getUser()
    if (userError || !userResult.user) return respond({ error: 'Invalid session' }, 401, cors.headers)

    let body: unknown
    try {
      body = await request.json()
    } catch {
      return respond({ error: 'A valid JSON request is required' }, 400, cors.headers)
    }
    if (!body || typeof body !== 'object' || Array.isArray(body)) {
      return respond({ error: 'A JSON object is required' }, 400, cors.headers)
    }
    const companyId = (body as Record<string, unknown>).company_id
    if (typeof companyId !== 'string'
      || !/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(companyId)) {
      return respond({ error: 'A valid company_id is required' }, 400, cors.headers)
    }

    const { data: hasCompanyAdminRole, error: roleError } = await userClient.rpc('has_company_role', {
      target_company_id: companyId,
      required_roles: ['COMPANY_ADMIN'],
    })
    if (roleError) return respond({ error: 'Unable to verify company administrator access' }, 403, cors.headers)
    if (hasCompanyAdminRole !== true) {
      return respond({ error: 'Active company administrator access is required' }, 403, cors.headers)
    }
    if (!googleMapsApiKey?.trim()) {
      return respond({ error: 'Set GOOGLE_MAPS_BROWSER_API_KEY in Supabase Edge Function secrets' }, 503, cors.headers)
    }

    return respond({ api_key: googleMapsApiKey.trim() }, 200, cors.headers)
  } catch {
    return respond({ error: 'Unable to load Google Maps configuration' }, 500, cors.headers)
  }
})
