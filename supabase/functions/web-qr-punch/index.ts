import { createClient } from 'npm:@supabase/supabase-js@2'
type FaceProviderConfig = {
  url: string
  secret: string
  minimumConfidence: number
}

class FaceProviderError extends Error {
  status: number

  constructor(message: string, status = 502) {
    super(message)
    this.name = 'FaceProviderError'
    this.status = status
  }
}

function getFaceProviderConfig(): FaceProviderConfig | null {
  const url = Deno.env.get('FACE_VERIFICATION_URL')
  const secret = Deno.env.get('FACE_VERIFICATION_SECRET')
  const thresholdValue = Deno.env.get('FACE_VERIFICATION_MIN_CONFIDENCE')?.trim()
  if (!thresholdValue) return null
  const minimumConfidence = Number(thresholdValue)

  if (!url || !secret || secret.length < 32 || !Number.isFinite(minimumConfidence) || minimumConfidence < 0 || minimumConfidence > 1) {
    return null
  }

  try {
    if (new URL(url).protocol !== 'https:') return null
  } catch {
    return null
  }

  return { url, secret, minimumConfidence }
}

function evaluateFaceVerification(
  payload: Record<string, unknown>,
  expectedSubjectId: string,
  minimumConfidence: number,
) {
  const faceMatchVerified = payload.face_match_verified === true
  const identityVerified = payload.identity_verified === true && faceMatchVerified
  const matched = payload.matched === true
    || payload.match === true
    || faceMatchVerified
  const dataPayload = payload.data && typeof payload.data === 'object' && !Array.isArray(payload.data)
    ? payload.data as Record<string, unknown>
    : {}
  const resultPayload = payload.result && typeof payload.result === 'object' && !Array.isArray(payload.result)
    ? payload.result as Record<string, unknown>
    : {}
  const detections = [payload.detections, dataPayload.detections, resultPayload.detections]
    .find((value) => Array.isArray(value))
  const faceCountValue = payload.face_count
    ?? payload.faceCount
    ?? payload.detected_faces
    ?? payload.faces_detected
    ?? payload.faces_count
    ?? (Array.isArray(payload.faces) ? payload.faces.length : undefined)
    ?? dataPayload.face_count
    ?? dataPayload.faceCount
    ?? dataPayload.faces_detected
    ?? resultPayload.face_count
    ?? resultPayload.faceCount
    ?? resultPayload.faces_detected
    ?? (Array.isArray(detections) ? detections.length : undefined)
  const faceCount = typeof faceCountValue === 'number'
    && Number.isInteger(faceCountValue)
    && faceCountValue >= 0
    ? faceCountValue
    : typeof faceCountValue === 'string' && /^\d+$/.test(faceCountValue.trim())
      ? Number(faceCountValue)
      : null
  const subjectId = typeof payload.subject_id === 'string'
    && payload.subject_id.trim().length > 0
    && payload.subject_id.trim().length <= 255
    ? payload.subject_id.trim()
    : null
  const livenessVerified = payload.liveness_verified === true
  const normalizeMetric = (value: unknown) => {
    if (typeof value !== 'number' || !Number.isFinite(value) || value < 0) return null
    if (value <= 1) return value
    if (value <= 100) return value / 100
    return null
  }
  const confidence = normalizeMetric(
    payload.normalized_confidence
    ?? payload.confidence
    ?? dataPayload.normalized_confidence
    ?? dataPayload.confidence,
  )
  const rawScore = typeof payload.score === 'number' && Number.isFinite(payload.score)
    ? payload.score
    : typeof payload.similarity === 'number' && Number.isFinite(payload.similarity)
      ? payload.similarity
      : null
  const effectiveScore = normalizeMetric(rawScore) ?? confidence
  const providerStatus = typeof payload.provider_http_status === 'number'
    && Number.isInteger(payload.provider_http_status)
    ? payload.provider_http_status
    : null
  const providerStatusOk = providerStatus !== null
    && providerStatus >= 200
    && providerStatus <= 299
  const providerStatusAcceptable = providerStatus === null || providerStatusOk
  const thresholdValid = typeof minimumConfidence === 'number'
    && Number.isFinite(minimumConfidence)
    && minimumConfidence >= 0
    && minimumConfidence <= 1
  const enrolledTemplatePresent = typeof expectedSubjectId === 'string'
    && expectedSubjectId.trim().length > 0
    && expectedSubjectId.trim().length <= 255
  const verified = thresholdValid
    && enrolledTemplatePresent
    && providerStatusAcceptable
    && payload.verified === true
    && matched
    && faceMatchVerified
    && identityVerified
    && (faceCount === null || faceCount === 1)
    && subjectId === expectedSubjectId
    && livenessVerified
    && confidence !== null
    && effectiveScore !== null
    && effectiveScore >= minimumConfidence
    && confidence >= minimumConfidence

  let failureReason: string | undefined
  if (!verified) {
    if (!enrolledTemplatePresent) failureReason = 'Active enrolled face template is required'
    else if (!providerStatusAcceptable) failureReason = 'Face provider did not return a successful HTTP 2xx response'
    else if (faceCount === 0) failureReason = 'NO_FACE_DETECTED'
    else if (faceCount !== null && faceCount !== 1) failureReason = 'Ambiguous image: exactly one face is required'
    else if (!faceMatchVerified) failureReason = 'Provider did not confirm a match against the enrolled face template'
    else if (!matched) failureReason = 'Provider returned a missing or ambiguous face match'
    else if (!identityVerified) failureReason = 'Provider did not verify the enrolled identity'
    else if (subjectId !== expectedSubjectId) failureReason = 'Provider returned a different enrolled face template'
    else if (!livenessVerified) failureReason = 'Liveness check failed'
    else if (confidence === null) failureReason = 'Provider returned an invalid confidence score'
    else if (!thresholdValid) failureReason = 'Face verification threshold is invalid'
    else if (effectiveScore === null) failureReason = 'Provider returned an invalid match score'
    else if (confidence < minimumConfidence || effectiveScore < minimumConfidence) failureReason = 'Face match score was below the required threshold'
    else failureReason = 'Provider did not confirm the face match'
  }

  return {
    faceMatchVerified,
    matched,
    faceCount,
    score: effectiveScore,
    rawScore,
    identityVerified,
    subjectId,
    livenessVerified,
    confidence,
    verified,
    failureReason,
  }
}

function toHex(bytes: Uint8Array) {
  return Array.from(bytes, (byte) => byte.toString(16).padStart(2, '0')).join('')
}

function constantTimeEqual(left: string, right: string) {
  if (left.length !== right.length) return false
  let mismatch = 0
  for (let index = 0; index < left.length; index += 1) {
    mismatch |= left.charCodeAt(index) ^ right.charCodeAt(index)
  }
  return mismatch === 0
}

async function verifyResponseSignature(secret: string, rawBody: Uint8Array, signature: string | null) {
  const provided = signature?.match(/^sha256=([0-9a-f]{64})$/i)?.[1]?.toLowerCase()
  if (!provided) throw new FaceProviderError('Face provider response signature is missing or invalid')

  const key = await crypto.subtle.importKey(
    'raw',
    new TextEncoder().encode(secret),
    { name: 'HMAC', hash: 'SHA-256' },
    false,
    ['sign'],
  )
  const digest = new Uint8Array(await crypto.subtle.sign('HMAC', key, rawBody))
  if (!constantTimeEqual(toHex(digest), provided)) {
    throw new FaceProviderError('Face provider response signature did not verify')
  }
}

async function readBoundedBody(response: Response, maxBytes: number) {
  if (!response.body) throw new FaceProviderError('Face provider response body is missing')
  const reader = response.body.getReader()
  const chunks: Uint8Array[] = []
  let totalBytes = 0
  while (true) {
    const { done, value } = await reader.read()
    if (done) break
    totalBytes += value.byteLength
    if (totalBytes > maxBytes) {
      await reader.cancel()
      throw new FaceProviderError('Face provider response exceeds the allowed size')
    }
    chunks.push(value)
  }
  const body = new Uint8Array(totalBytes)
  let offset = 0
  for (const chunk of chunks) {
    body.set(chunk, offset)
    offset += chunk.byteLength
  }
  return body
}

async function callFaceProvider(
  config: FaceProviderConfig,
  requestBody: Record<string, unknown>,
  challengeId: string,
) {
  const controller = new AbortController()
  const timeout = setTimeout(() => controller.abort(), 15_000)
  const requestBodyBytes = new TextEncoder().encode(JSON.stringify(requestBody))
  if (requestBodyBytes.byteLength > 32_768) {
    clearTimeout(timeout)
    throw new FaceProviderError('Face provider request exceeds the allowed size', 413)
  }

  let response: Response
  let rawBodyBytes: Uint8Array
  try {
    response = await fetch(config.url, {
      method: 'POST',
      headers: {
        Authorization: `Bearer ${config.secret}`,
        'Content-Type': 'application/json',
      },
      body: requestBodyBytes,
      signal: controller.signal,
    })
    if (!response.ok) {
      throw new FaceProviderError(`Face verification provider returned HTTP ${response.status}`)
    }
    const declaredLengthHeader = response.headers.get('Content-Length')
    if (declaredLengthHeader !== null) {
      const declaredLength = Number(declaredLengthHeader)
      if (!Number.isSafeInteger(declaredLength) || declaredLength < 0 || declaredLength > 32_768) {
        throw new FaceProviderError('Face provider response exceeds the allowed size')
      }
    }
    rawBodyBytes = await readBoundedBody(response, 32_768)
  } catch (error) {
    if (controller.signal.aborted) {
      throw new FaceProviderError('Face verification provider timed out', 504)
    }
    if (error instanceof FaceProviderError) throw error
    throw new FaceProviderError('Unable to connect to the face verification provider', 502)
  } finally {
    clearTimeout(timeout)
  }

  await verifyResponseSignature(
    config.secret,
    rawBodyBytes,
    response.headers.get('X-Face-Provider-Signature'),
  )

  let payload: unknown
  try {
    payload = JSON.parse(new TextDecoder('utf-8', { fatal: true }).decode(rawBodyBytes))
  } catch {
    throw new FaceProviderError('Face verification provider returned invalid UTF-8 JSON')
  }

  if (!payload || typeof payload !== 'object' || Array.isArray(payload)) {
    throw new FaceProviderError('Face provider response must be a JSON object')
  }

  const result = payload as Record<string, unknown>
  const issuedAt = typeof result.issued_at === 'string' ? Date.parse(result.issued_at) : Number.NaN
  const timestampIsRfc3339 = typeof result.issued_at === 'string'
    && /^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(?:\.\d{1,9})?(?:Z|[+-]\d{2}:\d{2})$/i.test(result.issued_at)
  const now = Date.now()
  if (
    result.challenge_id !== challengeId ||
    !timestampIsRfc3339 ||
    !Number.isFinite(issuedAt) ||
    issuedAt < now - 120_000 ||
    issuedAt > now + 30_000
  ) {
    throw new FaceProviderError('Face provider response is expired or does not match this request')
  }
  if (typeof result.request_id !== 'string' || !result.request_id.trim() || result.request_id.length > 200) {
    throw new FaceProviderError('Face provider response is missing a valid request ID')
  }

  return result
}

class RequestBodyError extends Error {
  status: number

  constructor(message: string, status = 400) {
    super(message)
    this.status = status
  }
}

function getAllowedOrigins() {
  return (Deno.env.get('ALLOWED_APP_ORIGINS') ?? '')
    .split(',')
    .map((origin) => origin.trim())
    .filter(Boolean)
}

function getCorsHeaders(request: Request, allowedOrigins = getAllowedOrigins()) {
  const origin = request.headers.get('Origin') ?? ''
  return {
    'Access-Control-Allow-Origin': allowedOrigins.includes(origin) ? origin : '',
    'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type',
    'Access-Control-Allow-Methods': 'POST, OPTIONS',
    'Vary': 'Origin',
  }
}

function jsonResponse(body: Record<string, unknown>, status: number, headers: HeadersInit) {
  return new Response(JSON.stringify(body), {
    status,
    headers: { ...Object.fromEntries(new Headers(headers)), 'Content-Type': 'application/json' },
  })
}

async function readJsonRequestBody(request: Request, maximumBytes: number) {
  const declaredLength = request.headers.get('Content-Length')
  if (declaredLength !== null) {
    if (!/^\d+$/.test(declaredLength)) throw new RequestBodyError('Invalid Content-Length')
    const length = Number(declaredLength)
    if (!Number.isSafeInteger(length) || length > maximumBytes) {
      throw new RequestBodyError('Request body exceeds the allowed size', 413)
    }
  }
  if (!request.body) throw new RequestBodyError('A JSON request body is required')
  const reader = request.body.getReader()
  const chunks: Uint8Array[] = []
  let total = 0
  while (true) {
    const { done, value } = await reader.read()
    if (done) break
    total += value.byteLength
    if (total > maximumBytes) {
      await reader.cancel()
      throw new RequestBodyError('Request body exceeds the allowed size', 413)
    }
    chunks.push(value)
  }
  const bytes = new Uint8Array(total)
  let offset = 0
  for (const chunk of chunks) {
    bytes.set(chunk, offset)
    offset += chunk.byteLength
  }
  let value: unknown
  try {
    value = JSON.parse(new TextDecoder('utf-8', { fatal: true }).decode(bytes))
  } catch {
    throw new RequestBodyError('Request body must contain valid JSON')
  }
  if (!value || typeof value !== 'object' || Array.isArray(value)) {
    throw new RequestBodyError('A JSON object is required')
  }
  return value as Record<string, unknown>
}

function getServiceRoleKey() {
  return Deno.env.get('SUPABASE_SERVICE_ROLE_KEY') ?? Deno.env.get('SERVICE_ROLE_KEY')
}

function decodeJpeg(value: unknown) {
  if (typeof value !== 'string') throw new RequestBodyError('A selfie image is required')
  const base64 = value.startsWith('data:image/jpeg;base64,')
    ? value.slice('data:image/jpeg;base64,'.length)
    : value
  if (!/^[A-Za-z0-9+/]+={0,2}$/.test(base64) || base64.length > 2_100_000) {
    throw new RequestBodyError('The selfie image is invalid or too large', 413)
  }
  let binary: string
  try {
    binary = atob(base64)
  } catch {
    throw new RequestBodyError('The selfie image is invalid')
  }
  const bytes = Uint8Array.from(binary, (character) => character.charCodeAt(0))
  if (bytes.length < 4 || bytes[0] !== 0xff || bytes[1] !== 0xd8) {
    throw new RequestBodyError('The selfie must be a JPEG image')
  }
  return bytes
}

function normalizeWebQrError(message: string) {
  const normalized = message.toLowerCase()
  if (normalized.includes('trusted verification service') || normalized.includes('trusted attendance service')) return 'ATTENDANCE_SETUP_REQUIRED'
  if (normalized.includes('attempt is not awaiting verification') || normalized.includes('attendance attempt cannot be finalized')) return 'ATTENDANCE_ATTEMPT_INVALID'
  if (normalized.includes('attempt expired') || normalized.includes('attendance attempt expired')) return 'ATTENDANCE_ATTEMPT_EXPIRED'
  if (normalized.includes('verification does not belong') || normalized.includes('does not match this record') || normalized.includes('does not match this attempt')) return 'ATTENDANCE_ATTEMPT_SCOPE_MISMATCH'
  if (normalized.includes('attendance employee no longer exists') || normalized.includes('active employee') || normalized.includes('employee access is disabled')) return 'EMPLOYEE_INACTIVE'
  if (normalized.includes('invalid verification result')) return 'FACE_VERIFICATION_FAILED'
  if (normalized.includes('verified face evidence') || normalized.includes('verified face identity') || normalized.includes('photo is missing') || normalized.includes('biometric')) return 'FACE_VERIFICATION_FAILED'
  if (normalized.includes('evidence record') || normalized.includes('evidence attempt') || normalized.includes('verification photo') || normalized.includes('image was not uploaded') || normalized.includes('registered verification evidence')) return 'EVIDENCE_STORAGE_FAILED'
  if (normalized.includes('outside') && normalized.includes('gps')) return 'OUTSIDE_GEOFENCE'
  if (normalized.includes('geofence')) return 'OUTSIDE_GEOFENCE'
  if (normalized.includes('gps location') || normalized.includes('current gps') || normalized.includes('gps is required')) return 'GPS_REQUIRED'
  if (normalized.includes('branch qr') || normalized.includes('branch does not match') || normalized.includes('authorized for this branch') || normalized.includes('not authorized')) return 'SITE_MISMATCH'
  if (normalized.includes('qr is no longer valid') || normalized.includes('qr location') || normalized.includes('site is no longer active') || normalized.includes('selected site')) return 'SITE_MISMATCH'
  if (normalized.includes('attendance method was disabled') || normalized.includes('gps attendance was disabled') || normalized.includes('face verification was disabled')) return 'ATTENDANCE_METHOD_DISABLED'
  if (normalized.includes('disabled before punch finalization')) return 'ATTENDANCE_METHOD_DISABLED'
  if (normalized.includes('duplicate check-in')) return 'DUPLICATE_CHECK_IN'
  if (normalized.includes('duplicate check-out')) return 'DUPLICATE_CHECK_OUT'
  if (normalized.includes('preceding check-in')) return 'CHECK_OUT_WITHOUT_CHECK_IN'
  if (normalized.includes('check-out must occur after check-in')) return 'INVALID_PUNCH_ORDER'
  if (normalized.includes('break is active')) return 'ACTIVE_BREAK'
  if (normalized.includes('duplicate') || normalized.includes('already used')) return 'DUPLICATE_REQUEST'
  if (normalized.includes('revok')) return 'REVOKED'
  if (normalized.includes('expired') || normalized.includes('no longer valid')) return 'EXPIRED'
  if (normalized.includes('usage limit') || normalized.includes('maximum use')) return 'USAGE_LIMIT_EXCEEDED'
  if (normalized.includes('could not be verified')) return 'INVALID_CODE_OR_PIN'
  if (normalized.includes('not authorized for this branch qr')) return 'SITE_MISMATCH'
  if (/inside.*geofence|outside.*geofence|geofence.*outside/.test(normalized)) return 'OUTSIDE_GEOFENCE'
  if (normalized.includes('gps location is required') || normalized.includes('current gps')) return 'GPS_REQUIRED'
  if (normalized.includes('does not allow the next punch')) return 'MODE_MISMATCH'
  if (normalized.includes('gps attendance is disabled') || normalized.includes('face verification is disabled')) {
    return 'ATTENDANCE_METHOD_DISABLED'
  }
  if (
    normalized.includes('assigned to this qr site')
    || normalized.includes('selected site')
    || normalized.includes('not assigned to this site')
    || normalized.includes('not authorized for this active qr site')
    || normalized.includes('site is inactive')
  ) return 'SITE_MISMATCH'
  if (normalized.includes('attendance method') && normalized.includes('disabled')) return 'ATTENDANCE_METHOD_DISABLED'
  if (normalized.includes('active employee') || normalized.includes('employee access is disabled')) return 'EMPLOYEE_INACTIVE'
  if (normalized.includes('supervisor') || normalized.includes('company is not active')) return 'ATTENDANCE_NOT_AUTHORIZED'
  if (normalized.includes('face') || normalized.includes('biometric') || normalized.includes('selfie')) {
    return normalized.includes('unavailable') || normalized.includes('not configured')
      ? 'FACE_VERIFICATION_UNAVAILABLE'
      : 'FACE_VERIFICATION_FAILED'
  }
  if (normalized.includes('storage') || normalized.includes('photo') || normalized.includes('upload')) {
    return 'EVIDENCE_STORAGE_FAILED'
  }
  if (normalized.includes('duplicate') || normalized.includes('already used')) return 'DUPLICATE_REQUEST'
  return 'ATTENDANCE_POLICY_REJECTED'
}

function getErrorField(error: unknown, field: string) {
  if (!error || typeof error !== 'object') return ''
  const value = Reflect.get(error, field)
  return typeof value === 'string' ? value : ''
}

function classifyAttendanceFailure(error: unknown) {
  if (error instanceof RequestBodyError) {
    return { code: 'INVALID_REQUEST_BODY', status: error.status, message: error.message }
  }

  const upstreamCode = getErrorField(error, 'code').toUpperCase()
  const errorName = getErrorField(error, 'name').toLowerCase()
  const errorMessage = getErrorField(error, 'message').toLowerCase()

  if (error instanceof FaceProviderError) {
    return { code: 'FACE_VERIFICATION_UNAVAILABLE', status: 503, message: 'FACE_VERIFICATION_UNAVAILABLE' }
  }
  if (['PGRST200', 'PGRST201', 'PGRST202', 'PGRST204', '42883', '42P01'].includes(upstreamCode)) {
    return { code: 'ATTENDANCE_SETUP_REQUIRED', status: 503, message: 'ATTENDANCE_SETUP_REQUIRED' }
  }
  if (upstreamCode === '42501') {
    return { code: 'ATTENDANCE_NOT_AUTHORIZED', status: 403, message: 'ATTENDANCE_NOT_AUTHORIZED' }
  }
  if (upstreamCode === '23505') {
    return { code: 'DUPLICATE_REQUEST', status: 409, message: 'DUPLICATE_REQUEST' }
  }
  if (errorName.includes('storage') || errorMessage.includes('storage')) {
    return { code: 'EVIDENCE_STORAGE_FAILED', status: 503, message: 'EVIDENCE_STORAGE_FAILED' }
  }
  if (upstreamCode === 'P0001') {
    const code = normalizeWebQrError(errorMessage)
    return { code, status: 409, message: code }
  }
  if (/network|fetch|timeout|temporarily unavailable/.test(errorMessage) || upstreamCode.startsWith('08')) {
    return { code: 'ATTENDANCE_TEMPORARY_FAILURE', status: 503, message: 'ATTENDANCE_TEMPORARY_FAILURE' }
  }
  return { code: 'ATTENDANCE_TEMPORARY_FAILURE', status: 500, message: 'ATTENDANCE_TEMPORARY_FAILURE' }
}

function safePostgresError(error: unknown) {
  return {
    code: getErrorField(error, 'code') || null,
    message: getErrorField(error, 'message') || null,
    details: getErrorField(error, 'details') || null,
    hint: getErrorField(error, 'hint') || null,
  }
}

function logAttendanceFailure(
  error: unknown,
  action: string,
  requestId: string,
  failureCode: string,
  rpcName: string,
) {
  const postgres = safePostgresError(error)
  console.error('Zero-login attendance request failed', {
    request_id: requestId,
    action,
    rpc_name: rpcName || null,
    failure_code: failureCode,
    ...postgres,
  })
}

async function getAuthenticatedUser(request: Request, supabaseUrl: string, anonKey: string) {
  const authorization = request.headers.get('Authorization')
  if (!authorization) return null
  const client = createClient(supabaseUrl, anonKey, {
    global: { headers: { Authorization: authorization } },
  })
  const { data, error } = await client.auth.getUser()
  return error ? null : data.user
}

Deno.serve(async (request) => {
  const allowedOrigins = getAllowedOrigins()
  const corsHeaders = getCorsHeaders(request, allowedOrigins)
  const correlationId = crypto.randomUUID()
  let action = 'unknown'
  let rpcName = ''
  const origin = request.headers.get('Origin')
  if (request.method === 'OPTIONS') {
    if (!origin || !allowedOrigins.includes(origin)) {
      return jsonResponse({ error: 'Origin not allowed' }, 403, corsHeaders)
    }
    return new Response('ok', { headers: corsHeaders })
  }
  if (origin && !allowedOrigins.includes(origin)) {
    return jsonResponse({ error: 'Origin not allowed' }, 403, corsHeaders)
  }
  if (request.method !== 'POST') return jsonResponse({ error: 'Method not allowed' }, 405, corsHeaders)

  const supabaseUrl = Deno.env.get('SUPABASE_URL')
  const serviceRoleKey = getServiceRoleKey()
  const anonKey = Deno.env.get('SUPABASE_ANON_KEY')
  if (!supabaseUrl || !serviceRoleKey || !anonKey) {
    return jsonResponse({ error: 'Server configuration is missing' }, 503, corsHeaders)
  }

  const admin = createClient(supabaseUrl, serviceRoleKey)
  try {
    let body: Record<string, unknown>
    try {
      body = await readJsonRequestBody(request, 2_500_000)
    } catch (error) {
      if (!(error instanceof RequestBodyError)) throw error
      return jsonResponse({ error: error.message }, error.status, corsHeaders)
    }
    action = ['info', 'prepare', 'complete'].includes(String(body.action))
      ? String(body.action)
      : 'unsupported'

    if (body.action === 'info') {
      if (typeof body.qr_token !== 'string') {
        return jsonResponse({ available: false }, 400, corsHeaders)
      }
      rpcName = 'get_public_attendance_qr_info'
      const { data, error } = await admin.rpc('get_public_attendance_qr_info', {
        p_qr_token: body.qr_token,
      })
      if (error) throw error
      return jsonResponse(
        (data && typeof data === 'object') ? data as Record<string, unknown> : { available: false },
        200,
        corsHeaders,
      )
    }

    if (body.action === 'prepare') {
      const mode = body.mode
      if (!['web_pin', 'kiosk_pin', 'kiosk_badge'].includes(String(mode))) {
        return jsonResponse({ error: 'Unsupported attendance mode' }, 400, corsHeaders)
      }
      let employeeCode = typeof body.employee_code === 'string' ? body.employee_code.trim() : null
      if (mode === 'web_pin') {
        rpcName = 'get_public_attendance_qr_info'
        const { data: qrInfo, error: qrInfoError } = await admin.rpc('get_public_attendance_qr_info', {
          p_qr_token: typeof body.qr_token === 'string' ? body.qr_token.trim() : '',
        })
        if (qrInfoError) throw qrInfoError
        if (!qrInfo?.available) {
          return jsonResponse({ error: qrInfo?.error || 'INVALID_QR' }, 400, corsHeaders)
        }
        rpcName = 'resolve_web_qr_punch_employee_code'
        const { data: resolvedEmployeeCode, error: employeeLookupError } = await admin.rpc(
          'resolve_web_qr_punch_employee_code',
          {
            p_qr_token: typeof body.qr_token === 'string' ? body.qr_token.trim() : '',
            p_employee_identifier: employeeCode,
          },
        )
        if (employeeLookupError) throw employeeLookupError
        if (typeof resolvedEmployeeCode !== 'string') {
          return jsonResponse({ error: 'INVALID_CODE_OR_PIN' }, 400, corsHeaders)
        }
        employeeCode = resolvedEmployeeCode
      }
      const isKiosk = mode !== 'web_pin'
      const actor = isKiosk ? await getAuthenticatedUser(request, supabaseUrl, anonKey) : null
      if (isKiosk && !actor) return jsonResponse({ error: 'Supervisor sign-in is required' }, 401, corsHeaders)

      const requestId = typeof body.request_id === 'string'
        && /^[0-9a-f-]{36}$/i.test(body.request_id)
        ? body.request_id
        : crypto.randomUUID()
      rpcName = 'begin_zero_login_attendance_attempt'
      const { data, error } = await admin.rpc('begin_zero_login_attendance_attempt', {
        p_mode: mode,
        p_qr_token: typeof body.qr_token === 'string' ? body.qr_token.trim() : null,
        p_employee_code: employeeCode,
        p_pin: typeof body.pin === 'string' ? body.pin : null,
        p_badge_token: typeof body.badge_token === 'string' ? body.badge_token.trim() : null,
        p_site_id: typeof body.site_id === 'string' ? body.site_id : null,
        p_latitude: typeof body.latitude === 'number' ? body.latitude : null,
        p_longitude: typeof body.longitude === 'number' ? body.longitude : null,
        p_actor_user_id: actor?.id ?? null,
        p_request_id: requestId,
      })
      if (error) {
        const failure = classifyAttendanceFailure(error)
        logAttendanceFailure(error, action, correlationId, failure.code, rpcName)
        return jsonResponse({
          error: failure.message,
          code: failure.code,
          request_id: correlationId,
        }, failure.status, corsHeaders)
      }
      const result = data as Record<string, unknown> | null
      if (!result?.ok) {
        return jsonResponse({
          error: typeof result?.error === 'string'
            ? (mode === 'web_pin' ? normalizeWebQrError(result.error) : result.error)
            : 'Attendance credentials could not be verified',
        }, 400, corsHeaders)
      }
      if (result.finalized === true) {
        return jsonResponse({
          ok: true,
          event_type: result.event_type,
          employee_name: result.employee_name,
          site_name: result.site_name,
          duplicate_request: true,
        }, 200, corsHeaders)
      }
      if (result.requires_face === true) {
        return jsonResponse({
          ok: true,
          requires_face: true,
          attempt_id: result.attempt_id,
          employee_name: result.employee_name,
          event_type: result.event_type,
          site_name: result.site_name,
        }, 200, corsHeaders)
      }
      rpcName = 'finalize_zero_login_attendance_attempt'
      const finalized = await admin.rpc('finalize_zero_login_attendance_attempt', {
        p_attempt_id: result.attempt_id,
      })
      if (finalized.error || !finalized.data?.ok) {
        const finalizeMessage = finalized.data?.error
          || finalized.error?.message
          || 'The attendance punch could not be finalized.'
        return jsonResponse({
          error: mode === 'web_pin' ? normalizeWebQrError(finalizeMessage) : finalizeMessage,
        }, 409, corsHeaders)
      }
      return jsonResponse(finalized.data, 200, corsHeaders)
    }

    if (body.action === 'complete') {
      const attemptId = body.attempt_id
      if (typeof attemptId !== 'string' || !/^[0-9a-f-]{36}$/i.test(attemptId)) {
        return jsonResponse({ error: 'Attendance attempt is invalid' }, 400, corsHeaders)
      }
      const { data: attempt, error: attemptError } = await admin
        .from('attendance_attempts')
        .select('id,company_id,employee_id,user_id,state,expires_at,source,actor_user_id,event_type,idempotency_key')
        .eq('id', attemptId)
        .maybeSingle()
      if (attemptError) throw attemptError
      if (!attempt || attempt.user_id !== null || !['web_qr_pin', 'supervisor_kiosk'].includes(attempt.source)) {
        return jsonResponse({ error: 'Attendance attempt is invalid' }, 404, corsHeaders)
      }
      if (attempt.expires_at <= new Date().toISOString()) {
        return jsonResponse({ error: 'Attendance attempt has expired' }, 410, corsHeaders)
      }
      if (attempt.source === 'supervisor_kiosk') {
        const actor = await getAuthenticatedUser(request, supabaseUrl, anonKey)
        if (!actor || actor.id !== attempt.actor_user_id) {
          return jsonResponse({ error: 'The kiosk supervisor session is no longer valid' }, 401, corsHeaders)
        }
      }

      if (attempt.state === 'VERIFIED') {
        rpcName = 'finalize_zero_login_attendance_attempt'
        const finalized = await admin.rpc('finalize_zero_login_attendance_attempt', {
          p_attempt_id: attempt.id,
        })
        if (finalized.error) throw finalized.error
        return jsonResponse(finalized.data as Record<string, unknown>, 200, corsHeaders)
      }
      if (attempt.state !== 'STARTED') {
        return jsonResponse({ error: 'This attendance attempt cannot be completed' }, 409, corsHeaders)
      }
      if (body.consent !== true) {
        return jsonResponse({ error: 'Consent is required for the face verification photo' }, 400, corsHeaders)
      }

      const providerConfig = getFaceProviderConfig()
      if (!providerConfig) {
        return jsonResponse({ error: 'Face verification is not configured for this company' }, 503, corsHeaders)
      }
      const imageBytes = decodeJpeg(body.image)
      const { data: employee, error: employeeError } = await admin
        .from('employees')
        .select('id,company_id,employment_status,attendance_face_verification_required,biometric_subject_id,biometric_enrollment_status,biometric_consent_at,biometric_consent_revoked_at,biometric_deletion_pending')
        .eq('id', attempt.employee_id)
        .eq('company_id', attempt.company_id)
        .maybeSingle()
      if (employeeError) throw employeeError
      if (
        !employee ||
        employee.employment_status !== 'ACTIVE' ||
        employee.attendance_face_verification_required !== true ||
        employee.biometric_enrollment_status !== 'ACTIVE' ||
        !employee.biometric_consent_at ||
        employee.biometric_consent_revoked_at ||
        employee.biometric_deletion_pending ||
        !employee.biometric_subject_id
      ) {
        return jsonResponse({ error: 'Active face enrollment and consent are required for this punch' }, 409, corsHeaders)
      }

      const now = new Date()
      const photoId = crypto.randomUUID()
      const storagePath = `${attempt.company_id}/${attempt.id}/${photoId}.jpg`
      const { data: settings, error: settingsError } = await admin
        .from('company_settings')
        .select('biometric_retention_days')
        .eq('company_id', attempt.company_id)
        .maybeSingle()
      if (settingsError) throw settingsError
      const retentionDays = Math.min(Math.max(settings?.biometric_retention_days ?? 30, 1), 365)
      rpcName = 'storage.upload'
      const { error: uploadError } = await admin.storage
        .from('attendance-verifications')
        .upload(storagePath, imageBytes, { contentType: 'image/jpeg', upsert: false })
      if (uploadError) throw uploadError

      rpcName = 'attendance_photos.insert'
      const { data: photo, error: photoError } = await admin
        .from('attendance_photos')
        .insert({
          company_id: attempt.company_id,
          employee_id: attempt.employee_id,
          attendance_attempt_id: attempt.id,
          storage_path: storagePath,
          consent_at: now.toISOString(),
          retained_until: new Date(now.getTime() + retentionDays * 86_400_000).toISOString(),
        })
        .select('id')
        .single()
      if (photoError) {
        await admin.storage.from('attendance-verifications').remove([storagePath])
        throw photoError
      }

      rpcName = 'attendance_verifications.insert'
      const { data: verification, error: verificationError } = await admin
        .from('attendance_verifications')
        .insert({
          company_id: attempt.company_id,
          employee_id: attempt.employee_id,
          attendance_attempt_id: attempt.id,
          photo_id: photo.id,
          provider: 'CONFIGURED_PROVIDER',
          verification_status: 'PENDING',
          identity_verified: false,
          liveness_verified: false,
          provider_subject_id: employee.biometric_subject_id,
        })
        .select('id')
        .single()
      if (verificationError) throw verificationError

      const { error: attemptUpdateError } = await admin
        .from('attendance_attempts')
        .update({ state: 'VERIFYING' })
        .eq('id', attempt.id)
        .eq('state', 'STARTED')
      if (attemptUpdateError) throw attemptUpdateError
      await admin
        .from('attendance_verifications')
        .update({ verification_status: 'VERIFYING', verification_started_at: now.toISOString() })
        .eq('id', verification.id)

      const signed = await admin.storage
        .from('attendance-verifications')
        .createSignedUrl(storagePath, 60)
      if (signed.error || !signed.data?.signedUrl) throw signed.error ?? new Error('Unable to prepare verification photo')

      const challengeId = crypto.randomUUID()
      let providerPayload: Record<string, unknown>
      try {
        providerPayload = await callFaceProvider(
          providerConfig,
          {
            action: 'verify',
            challenge_id: challengeId,
            image_url: signed.data.signedUrl,
            employee_id: employee.id,
            company_id: attempt.company_id,
            expected_subject_id: employee.biometric_subject_id,
            attendance_attempt_id: attempt.id,
            event_type: attempt.event_type,
            idempotency_key: attempt.idempotency_key,
          },
          challengeId,
        )
      } catch (providerError) {
        const unavailable = providerError instanceof FaceProviderError && providerError.status >= 500
        rpcName = 'complete_zero_login_face_verification'
        const { error: completionError } = await admin.rpc('complete_zero_login_face_verification', {
          p_attempt_id: attempt.id,
          p_verification_id: verification.id,
          p_status: unavailable ? 'UNAVAILABLE' : 'FAILED',
          p_identity_verified: false,
          p_liveness_verified: false,
          p_confidence: null,
          p_minimum_confidence: providerConfig.minimumConfidence,
          p_subject_id: null,
          p_provider_request_id: null,
          p_provider_model: null,
          p_challenge_id: challengeId,
          p_provider_payload: {},
          p_failure_reason: 'Face verification provider did not confirm the employee',
        })
        if (completionError) throw completionError
        return jsonResponse({
          error: unavailable
            ? 'Face verification is temporarily unavailable. No attendance punch was recorded.'
            : 'Face identity or liveness could not be verified. No attendance punch was recorded.',
        }, unavailable ? 503 : 422, corsHeaders)
      }

      const result = evaluateFaceVerification(
        providerPayload,
        employee.biometric_subject_id,
        providerConfig.minimumConfidence,
      )
      const providerModel = typeof providerPayload.model === 'string' ? providerPayload.model.slice(0, 100) : null
      const requestId = typeof providerPayload.request_id === 'string' ? providerPayload.request_id : null
      rpcName = 'complete_zero_login_face_verification'
      const { data: completionStatus, error: completionError } = await admin.rpc(
        'complete_zero_login_face_verification',
        {
          p_attempt_id: attempt.id,
          p_verification_id: verification.id,
          p_status: result.verified ? 'VERIFIED' : 'FAILED',
          p_identity_verified: result.identityVerified,
          p_liveness_verified: result.livenessVerified,
          p_confidence: result.confidence,
          p_minimum_confidence: providerConfig.minimumConfidence,
          p_subject_id: result.subjectId,
          p_provider_request_id: requestId,
          p_provider_model: providerModel,
          p_challenge_id: challengeId,
          p_provider_payload: {
            verified: providerPayload.verified === true,
            face_match_verified: result.faceMatchVerified,
            identity_verified: result.identityVerified,
            subject_id: result.subjectId,
            liveness_verified: result.livenessVerified,
            face_count: result.faceCount,
            matched: result.matched,
            score: result.score,
            confidence: result.confidence,
            request_id: requestId,
            model: providerModel,
            challenge_id: providerPayload.challenge_id,
            issued_at: providerPayload.issued_at,
            provider_http_status: 200,
          },
          p_failure_reason: result.failureReason ?? null,
        },
      )
      if (completionError) throw completionError
      if (completionStatus !== 'VERIFIED') {
        return jsonResponse({
          error: 'Face identity or liveness could not be verified. No attendance punch was recorded.',
          code: 'FACE_VERIFICATION_FAILED',
          failure_reason: result.failureReason || 'Face identity or liveness could not be verified',
        }, 422, corsHeaders)
      }

      rpcName = 'finalize_zero_login_attendance_attempt'
      const { data: finalized, error: finalizeError } = await admin.rpc(
        'finalize_zero_login_attendance_attempt',
        { p_attempt_id: attempt.id },
      )
      if (finalizeError) throw finalizeError
      if (!finalized?.ok) {
        const finalizeCode = normalizeWebQrError(String(finalized?.error || 'The attendance punch could not be finalized'))
        return jsonResponse({
          error: finalizeCode,
          code: finalizeCode,
          request_id: correlationId,
        }, 409, corsHeaders)
      }
      return jsonResponse(finalized as Record<string, unknown>, 200, corsHeaders)
    }

    return jsonResponse({ error: 'Unsupported attendance request' }, 400, corsHeaders)
  } catch (error) {
    const failure = classifyAttendanceFailure(error)
    logAttendanceFailure(error, action, correlationId, failure.code, rpcName)
    return jsonResponse({
      error: failure.message,
      code: failure.code,
      request_id: correlationId,
    }, failure.status, corsHeaders)
  }
})
