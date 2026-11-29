import { createClient } from 'npm:@supabase/supabase-js@2'

function getCorsHeaders(request: Request) {
  const allowedOrigins = (Deno.env.get('ALLOWED_APP_ORIGINS') ?? '')
    .split(',')
    .map((origin) => origin.trim())
    .filter(Boolean)
  const origin = request.headers.get('Origin') ?? ''
  const allowedOrigin = allowedOrigins.includes(origin) ? origin : ''
  return {
    'Access-Control-Allow-Origin': allowedOrigin,
    'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type',
    'Access-Control-Allow-Methods': 'POST, OPTIONS',
  }
}

function jsonResponse(body: Record<string, unknown>, status: number, headers: HeadersInit) {
  return new Response(JSON.stringify(body), {
    status,
    headers: { ...Object.fromEntries(new Headers(headers)), 'Content-Type': 'application/json' },
  })
}

Deno.serve(async (request) => {
  const corsHeaders = getCorsHeaders(request)
  if (
    (Deno.env.get('ALLOWED_APP_ORIGINS') ?? '').trim() &&
    request.headers.get('Origin') &&
    !corsHeaders['Access-Control-Allow-Origin']
  ) {
    return jsonResponse({ error: 'Origin not allowed' }, 403, corsHeaders)
  }
  if (request.method === 'OPTIONS') return new Response('ok', { headers: corsHeaders })
  if (request.method !== 'POST') return jsonResponse({ error: 'Method not allowed' }, 405, corsHeaders)

  const supabaseUrl = Deno.env.get('SUPABASE_URL')
  const serviceRoleKey = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')
  const anonKey = Deno.env.get('SUPABASE_ANON_KEY')
  const authorization = request.headers.get('Authorization')
  if (!supabaseUrl || !serviceRoleKey || !anonKey) {
    return jsonResponse({ error: 'Server configuration is missing' }, 503, corsHeaders)
  }
  if (!authorization) return jsonResponse({ error: 'Authentication required' }, 401, corsHeaders)

  try {
    const userClient = createClient(supabaseUrl, anonKey, {
      global: { headers: { Authorization: authorization } },
    })
    const { data: userData, error: userError } = await userClient.auth.getUser()
    if (userError || !userData.user) return jsonResponse({ error: 'Invalid session' }, 401, corsHeaders)

    const body = await request.json()
    if (!body || typeof body !== 'object' || Array.isArray(body)) {
      return jsonResponse({ error: 'A JSON request body is required' }, 400, corsHeaders)
    }
    const companyId = body.company_id
    const recordId = body.attendance_record_id
    const attemptId = body.attendance_attempt_id
    const requestedStoragePath = body.storage_path
    const uuidPattern = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i
    if (
      typeof companyId !== 'string' ||
      !uuidPattern.test(companyId) ||
      (typeof recordId !== 'string' && typeof attemptId !== 'string') ||
      (recordId && attemptId) ||
      (recordId && !uuidPattern.test(recordId)) ||
      (attemptId && !uuidPattern.test(attemptId))
    ) {
      return jsonResponse({ error: 'Provide a valid company and exactly one attendance record or attempt ID' }, 400, corsHeaders)
    }

    const admin = createClient(supabaseUrl, serviceRoleKey)
    let employeeId: string
    let entityId: string
    let entityType: 'attendance_record' | 'attendance_attempt'
    if (attemptId) {
      const { data: attempt, error: attemptError } = await admin
        .from('attendance_attempts')
        .select('id,employee_id,user_id,state')
        .eq('id', attemptId)
        .eq('company_id', companyId)
        .maybeSingle()
      if (attemptError) throw attemptError
      if (!attempt || attempt.user_id !== userData.user.id) {
        return jsonResponse({ error: 'Attendance attempt not found for this employee' }, 403, corsHeaders)
      }
      employeeId = attempt.employee_id
      entityId = attempt.id
      entityType = 'attendance_attempt'
    } else {
      const { data: record, error: recordError } = await admin
        .from('attendance_records')
        .select('id,employee_id')
        .eq('id', recordId)
        .eq('company_id', companyId)
        .maybeSingle()
      if (recordError) throw recordError
      if (!record) return jsonResponse({ error: 'Attendance record not found' }, 404, corsHeaders)
      employeeId = record.employee_id
      entityId = record.id
      entityType = 'attendance_record'
    }

    const { data: employee, error: employeeError } = await admin
      .from('employees')
      .select('id,user_id')
      .eq('id', employeeId)
      .eq('company_id', companyId)
      .maybeSingle()
    if (employeeError) throw employeeError
    if (employee?.user_id !== userData.user.id) {
      return jsonResponse({ error: "Cannot delete another employee's biometric data" }, 403, corsHeaders)
    }

    const safePathPattern = new RegExp(
      `^${companyId}/${entityId}/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\\.jpg$`,
      'i',
    )
    if (
      requestedStoragePath !== undefined &&
      (typeof requestedStoragePath !== 'string' || !safePathPattern.test(requestedStoragePath))
    ) {
      return jsonResponse({ error: 'Invalid attendance image path' }, 400, corsHeaders)
    }

    let photoQuery = admin
      .from('attendance_photos')
      .select('id,storage_path')
      .eq('company_id', companyId)
      .eq('employee_id', employeeId)
    photoQuery = attemptId
      ? photoQuery.eq('attendance_attempt_id', attemptId)
      : photoQuery.eq('attendance_record_id', recordId)
    if (requestedStoragePath) photoQuery = photoQuery.eq('storage_path', requestedStoragePath)
    const { data: photos, error: photosError } = await photoQuery
    if (photosError) throw photosError
    if (photos?.some((photo) => !safePathPattern.test(photo.storage_path))) {
      return jsonResponse({ error: 'Stored image path requires administrator review before deletion' }, 409, corsHeaders)
    }

    const pathsToRemove = photos?.map((photo) => photo.storage_path) ?? []
    if (requestedStoragePath && !pathsToRemove.includes(requestedStoragePath)) {
      pathsToRemove.push(requestedStoragePath)
    }
    if (pathsToRemove.length) {
      const { error: storageError } = await admin.storage
        .from('attendance-verifications')
        .remove(pathsToRemove)
      if (storageError) throw storageError
    }
    if (photos?.length) {
      const { error: photoDeleteError } = await admin
        .from('attendance_photos')
        .delete()
        .in('id', photos.map((photo) => photo.id))
      if (photoDeleteError) throw photoDeleteError
    }

    const { error: auditError } = await admin.from('audit_logs').insert({
      company_id: companyId,
      actor_id: userData.user.id,
      action: requestedStoragePath ? 'DELETE_BIOMETRIC_UPLOAD' : 'WITHDRAW_BIOMETRIC_CONSENT',
      entity_type: entityType,
      entity_id: entityId,
      after_state: { deleted_photo_count: pathsToRemove.length, verification_decision_retained: true },
    })
    if (auditError) throw auditError

    return jsonResponse({
      deleted_photo_count: pathsToRemove.length,
      verification_decision_retained: true,
    }, 200, corsHeaders)
  } catch (error) {
    console.error('Biometric data deletion failed', error)
    return jsonResponse({ error: 'Unable to delete biometric image data' }, 500, corsHeaders)
  }
})
