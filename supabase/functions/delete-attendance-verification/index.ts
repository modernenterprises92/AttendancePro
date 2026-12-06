import { createClient } from 'npm:@supabase/supabase-js@2'

class RequestBodyError extends Error {
  status: number

  constructor(message: string, status = 400) {
    super(message)
    this.name = 'RequestBodyError'
    this.status = status
  }
}

function getAllowedAppOrigins() {
  return (Deno.env.get('ALLOWED_APP_ORIGINS') ?? '')
    .split(',')
    .map((origin) => origin.trim())
    .filter(Boolean)
}

function getCorsHeaders(request: Request, allowedOrigins = getAllowedAppOrigins()) {
  const origin = request.headers.get('Origin') ?? ''
  return {
    'Access-Control-Allow-Origin': allowedOrigins.includes(origin) ? origin : '',
    'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type',
    'Access-Control-Allow-Methods': 'POST, OPTIONS',
    'Vary': 'Origin',
  }
}

function isAllowedRequestOrigin(request: Request, allowedOrigins = getAllowedAppOrigins()) {
  const origin = request.headers.get('Origin')
  return !origin || allowedOrigins.includes(origin)
}

function getServiceRoleKey() {
  return Deno.env.get('SUPABASE_SERVICE_ROLE_KEY') ?? Deno.env.get('SERVICE_ROLE_KEY')
}

function safeErrorMessage(error: unknown) {
  let message = error instanceof Error ? error.message : 'The request could not be completed'
  for (const secret of [
    Deno.env.get('FACE_VERIFICATION_SECRET'),
    Deno.env.get('SUPABASE_SERVICE_ROLE_KEY'),
    Deno.env.get('SERVICE_ROLE_KEY'),
  ]) {
    if (secret) message = message.replaceAll(secret, '[redacted]')
  }
  return message.replace(/https?:\/\/[^\s"'<>]+/gi, '[redacted URL]').slice(0, 500)
}

async function readJsonRequestBody(request: Request, maximumBytes: number): Promise<Record<string, unknown>> {
  const declaredLength = request.headers.get('Content-Length')
  if (declaredLength !== null) {
    if (!/^\d+$/.test(declaredLength)) {
      throw new RequestBodyError('Invalid Content-Length header')
    }
    const length = Number(declaredLength)
    if (!Number.isSafeInteger(length) || length > maximumBytes) {
      throw new RequestBodyError('Request body exceeds the allowed size', 413)
    }
  }

  if (!request.body) throw new RequestBodyError('A JSON request body is required')
  const reader = request.body.getReader()
  const chunks: Uint8Array[] = []
  let totalBytes = 0
  while (true) {
    const { done, value } = await reader.read()
    if (done) break
    totalBytes += value.byteLength
    if (totalBytes > maximumBytes) {
      await reader.cancel()
      throw new RequestBodyError('Request body exceeds the allowed size', 413)
    }
    chunks.push(value)
  }

  const bytes = new Uint8Array(totalBytes)
  let offset = 0
  for (const chunk of chunks) {
    bytes.set(chunk, offset)
    offset += chunk.byteLength
  }

  let parsed: unknown
  try {
    parsed = JSON.parse(new TextDecoder('utf-8', { fatal: true }).decode(bytes))
  } catch {
    throw new RequestBodyError('Request body must contain valid JSON')
  }
  if (!parsed || typeof parsed !== 'object' || Array.isArray(parsed)) {
    throw new RequestBodyError('A JSON object is required')
  }
  return parsed as Record<string, unknown>
}

function jsonResponse(body: Record<string, unknown>, status: number, headers: HeadersInit) {
  return new Response(JSON.stringify(body), {
    status,
    headers: { ...Object.fromEntries(new Headers(headers)), 'Content-Type': 'application/json' },
  })
}

Deno.serve(async (request) => {
  const allowedOrigins = getAllowedAppOrigins()
  const corsHeaders = getCorsHeaders(request, allowedOrigins)
  const origin = request.headers.get('Origin')
  if (request.method === 'OPTIONS') {
    if (!origin || !allowedOrigins.includes(origin)) {
      return jsonResponse({ error: 'Origin not allowed' }, 403, corsHeaders)
    }
    return new Response('ok', { headers: corsHeaders })
  }
  if (!isAllowedRequestOrigin(request, allowedOrigins)) {
    return jsonResponse({ error: 'Origin not allowed' }, 403, corsHeaders)
  }
  if (request.method !== 'POST') return jsonResponse({ error: 'Method not allowed' }, 405, corsHeaders)

  const supabaseUrl = Deno.env.get('SUPABASE_URL')
  const serviceRoleKey = getServiceRoleKey()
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

    let body: Record<string, unknown>
    try {
      body = await readJsonRequestBody(request, 32_768)
    } catch (bodyError) {
      if (!(bodyError instanceof RequestBodyError)) throw bodyError
      return jsonResponse({ error: bodyError.message, code: 'INVALID_REQUEST_BODY' }, bodyError.status, corsHeaders)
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
    const message = safeErrorMessage(error)
    console.error('Biometric data deletion failed', message)
    return jsonResponse({
      error: message,
      code: 'BIOMETRIC_DATA_DELETION_FAILED',
    }, 500, corsHeaders)
  }
})
