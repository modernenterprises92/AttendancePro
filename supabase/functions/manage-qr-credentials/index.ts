import { createClient } from 'npm:@supabase/supabase-js@2'

function allowedOrigins() {
  return (Deno.env.get('ALLOWED_APP_ORIGINS') ?? '')
    .split(',')
    .map((origin) => origin.trim())
    .filter(Boolean)
}

function headers(request: Request) {
  const origin = request.headers.get('Origin') ?? ''
  const allowed = allowedOrigins()
  return {
    'Access-Control-Allow-Origin': allowed.includes(origin) ? origin : '',
    'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type',
    'Access-Control-Allow-Methods': 'POST, OPTIONS',
    'Vary': 'Origin',
  }
}

function response(body: Record<string, unknown>, status: number, cors: HeadersInit) {
  return new Response(JSON.stringify(body), {
    status,
    headers: { ...Object.fromEntries(new Headers(cors)), 'Content-Type': 'application/json' },
  })
}

function randomHex(bytesLength: number) {
  const bytes = crypto.getRandomValues(new Uint8Array(bytesLength))
  return Array.from(bytes, (byte) => byte.toString(16).padStart(2, '0')).join('')
}

function generatePin() {
  const values = new Uint32Array(1)
  crypto.getRandomValues(values)
  return (values[0] % 10_000).toString().padStart(4, '0')
}

Deno.serve(async (request) => {
  const cors = headers(request)
  const origin = request.headers.get('Origin')
  if (request.method === 'OPTIONS') {
    if (!origin || !allowedOrigins().includes(origin)) return response({ error: 'Origin not allowed' }, 403, cors)
    return new Response('ok', { headers: cors })
  }
  if (origin && !allowedOrigins().includes(origin)) return response({ error: 'Origin not allowed' }, 403, cors)
  if (request.method !== 'POST') return response({ error: 'Method not allowed' }, 405, cors)

  const supabaseUrl = Deno.env.get('SUPABASE_URL')
  const serviceRoleKey = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY') ?? Deno.env.get('SERVICE_ROLE_KEY')
  const anonKey = Deno.env.get('SUPABASE_ANON_KEY')
  const authorization = request.headers.get('Authorization')
  if (!supabaseUrl || !serviceRoleKey || !anonKey) {
    return response({ error: 'Server configuration is missing' }, 503, cors)
  }
  if (!authorization) return response({ error: 'Authentication required' }, 401, cors)

  try {
    const userClient = createClient(supabaseUrl, anonKey, {
      global: { headers: { Authorization: authorization } },
    })
    const { data: userResult, error: userError } = await userClient.auth.getUser()
    if (userError || !userResult.user) return response({ error: 'Invalid session' }, 401, cors)

    const rawBody = await request.text()
    if (new TextEncoder().encode(rawBody).byteLength > 8192) {
      return response({ error: 'Request body exceeds the allowed size' }, 413, cors)
    }
    let body: Record<string, unknown>
    try {
      body = JSON.parse(rawBody) as Record<string, unknown>
    } catch {
      return response({ error: 'A valid JSON request is required' }, 400, cors)
    }
    if (!body || typeof body !== 'object' || Array.isArray(body)) {
      return response({ error: 'A JSON object is required' }, 400, cors)
    }
    const companyId = body.company_id
    const action = body.action
    if (
      typeof companyId !== 'string' || !/^[0-9a-f-]{36}$/i.test(companyId) ||
      typeof action !== 'string'
    ) {
      return response({ error: 'Invalid credential request' }, 400, cors)
    }

    if (action === 'update_attendance_qr_gps') {
      const qrId = body.qr_id
      const locationName = body.location_name
      const latitude = body.location_lat
      const longitude = body.location_lng
      const radiusMeters = body.location_radius_meters
      const syncBranchGeofence = body.sync_branch_geofence
      if (
        typeof qrId !== 'string' || !/^[0-9a-f-]{36}$/i.test(qrId) ||
        (locationName !== null && locationName !== undefined && typeof locationName !== 'string') ||
        typeof latitude !== 'number' || !Number.isFinite(latitude) || latitude < -90 || latitude > 90 ||
        typeof longitude !== 'number' || !Number.isFinite(longitude) || longitude < -180 || longitude > 180 ||
        (radiusMeters !== null && radiusMeters !== undefined &&
          (!Number.isInteger(radiusMeters) || radiusMeters < 1 || radiusMeters > 100_000)) ||
        (syncBranchGeofence !== undefined && typeof syncBranchGeofence !== 'boolean')
      ) {
        return response({ error: 'Invalid QR GPS update request' }, 400, cors)
      }

      const { data: qrRecord, error: qrLookupError } = await userClient
        .from('qr_tokens')
        .select('id,branch_id')
        .eq('id', qrId)
        .eq('company_id', companyId)
        .maybeSingle()
      if (qrLookupError) return response({ error: qrLookupError.message }, 400, cors)
      if (!qrRecord) return response({ error: 'QR not found in the selected company' }, 404, cors)

      const { error: updateError } = await userClient.rpc('update_attendance_qr_gps', {
        p_company_id: companyId,
        p_qr_id: qrId,
        p_location_name: typeof locationName === 'string' ? locationName.trim() || null : null,
        p_location_lat: latitude,
        p_location_lng: longitude,
        p_location_radius_meters: radiusMeters ?? null,
        p_sync_branch_geofence: syncBranchGeofence === true,
      })
      if (updateError) {
        const status = updateError.message.includes('Company admin permission')
          ? 403
          : updateError.message.includes('QR not found')
            ? 404
            : 400
        return response({ error: updateError.message }, status, cors)
      }

      const { data: updatedQr, error: refreshError } = await userClient
        .from('qr_tokens')
        .select('id,company_id,name,branch_id,valid_from,expires_at,max_uses,use_count,status,attendance_mode,location_name,location_lat,location_lng,location_radius_meters,revoked_at,created_at,validity_days,validity_months,validity_years,qr_metadata')
        .eq('id', qrId)
        .eq('company_id', companyId)
        .maybeSingle()
      if (refreshError) return response({ error: refreshError.message }, 400, cors)
      if (!updatedQr) return response({ error: 'Updated QR could not be reloaded for the selected company' }, 404, cors)
      return response({ qr: updatedQr }, 200, cors)
    }

    if (action === 'rotate_attendance_qr') {
      const qrId = body.qr_id
      if (typeof qrId !== 'string' || !/^[0-9a-f-]{36}$/i.test(qrId)) {
        return response({ error: 'Invalid attendance QR request' }, 400, cors)
      }

      const { data: qrRecord, error: qrLookupError } = await userClient
        .from('qr_tokens')
        .select('id,status,revoked_at')
        .eq('id', qrId)
        .eq('company_id', companyId)
        .maybeSingle()
      if (qrLookupError) return response({ error: qrLookupError.message }, 400, cors)
      if (!qrRecord) return response({ error: 'QR not found in the selected company' }, 404, cors)
      if (qrRecord.status !== 'ACTIVE' || qrRecord.revoked_at) {
        return response({ error: 'Only an unrevoked active QR can be rotated for printing' }, 409, cors)
      }

      const { data, error } = await userClient.rpc('rotate_enterprise_attendance_qr', {
        p_qr_id: qrId,
        p_reset_use_count: true,
      })
      if (error) {
        const status = error.message.includes('Company admin permission') ? 403 : 400
        return response({
          error: error.message.includes('Company admin permission')
            ? 'Company Admin permission is required.'
            : error.message,
        }, status, cors)
      }

      const rotated = Array.isArray(data) ? data[0] : data
      if (!rotated?.qr_id || !rotated?.token || !rotated?.valid_from || !rotated?.expires_at) {
        return response({ error: 'QR rotation did not return printable credentials' }, 500, cors)
      }
      return response(rotated, 200, cors)
    }

    const employeeId = body.employee_id
    if (typeof employeeId !== 'string' || !/^[0-9a-f-]{36}$/i.test(employeeId)) {
      return response({ error: 'Invalid credential request' }, 400, cors)
    }

    let rpcAction: string
    let secret: string | null = null
    let oneTimeValue: string | null = null
    if (action === 'status') {
      rpcAction = 'status'
    } else if (action === 'generate_pin') {
      rpcAction = 'set_pin'
      oneTimeValue = generatePin()
      secret = oneTimeValue
    } else if (action === 'set_pin') {
      if (typeof body.pin !== 'string' || !/^[0-9]{4}$/.test(body.pin)) {
        return response({ error: 'PIN must contain exactly four digits' }, 400, cors)
      }
      rpcAction = 'set_pin'
      oneTimeValue = body.pin
      secret = body.pin
    } else if (action === 'generate_badge') {
      rpcAction = 'set_badge'
      oneTimeValue = randomHex(32)
      secret = oneTimeValue
    } else if (action === 'revoke_badge') {
      rpcAction = 'revoke_badge'
    } else {
      return response({ error: 'Unsupported credential action' }, 400, cors)
    }

    const admin = createClient(supabaseUrl, serviceRoleKey)
    const { data, error } = await admin.rpc('manage_zero_login_qr_credentials', {
      p_company_id: companyId,
      p_employee_id: employeeId,
      p_action: rpcAction,
      p_secret: secret,
      p_actor_user_id: userResult.user.id,
    })
    if (error) {
      return response({
        error: error.message.includes('Company admin permission')
          ? 'Company Admin permission is required.'
          : error.message,
      }, error.message.includes('permission') ? 403 : 400, cors)
    }

    return response({
      ...((data && typeof data === 'object') ? data : {}),
      ...(action === 'generate_pin' || action === 'set_pin' ? { pin: oneTimeValue } : {}),
      ...(action === 'generate_badge' ? { badge_token: oneTimeValue } : {}),
    }, 200, cors)
  } catch {
    return response({ error: 'Unable to update attendance credentials' }, 500, cors)
  }
})
