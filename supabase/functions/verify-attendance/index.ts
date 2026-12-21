import { createClient } from 'npm:@supabase/supabase-js@2'
import { callFaceProvider, FaceProviderError, getFaceProviderConfig } from './faceProvider.ts'
import { evaluateFaceVerification } from './verificationPolicy.js'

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

function haversineMeters(latitudeA: number, longitudeA: number, latitudeB: number, longitudeB: number) {
  const radians = (value: number) => value * Math.PI / 180
  const latDelta = radians(latitudeB - latitudeA)
  const lngDelta = radians(longitudeB - longitudeA)
  const a = Math.sin(latDelta / 2) ** 2
    + Math.cos(radians(latitudeA)) * Math.cos(radians(latitudeB))
    * Math.sin(lngDelta / 2) ** 2
  return 6371000 * 2 * Math.asin(Math.sqrt(a))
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

    const admin = createClient(supabaseUrl, serviceRoleKey)
    const providerConfig = getFaceProviderConfig()
    if (body.action === 'capability') {
      if (typeof body.company_id !== 'string') {
        return jsonResponse({ error: 'A company ID is required' }, 400, corsHeaders)
      }
      const { data: employee, error: employeeError } = await admin
        .from('employees')
        .select('id,employment_status,biometric_enrollment_status,biometric_consent_at,biometric_consent_revoked_at,biometric_deletion_pending,attendance_face_verification_required')
        .eq('company_id', body.company_id)
        .eq('user_id', userData.user.id)
        .maybeSingle()
      if (employeeError) throw employeeError
      return jsonResponse({
        provider_configured: Boolean(providerConfig),
        employee_enrolled: employee?.employment_status === 'ACTIVE'
          && employee.biometric_enrollment_status === 'ACTIVE'
          && employee.biometric_consent_at !== null
          && employee.biometric_consent_revoked_at === null
          && employee.biometric_deletion_pending === false,
        face_verification_required: employee?.attendance_face_verification_required !== false,
      }, 200, corsHeaders)
    }

    const companyId = body.company_id
    const attemptId = body.attempt_id
    const verificationId = body.verification_id
    const storagePath = typeof body.storage_path === 'string' ? body.storage_path : ''
    const uuidPattern = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i
    const storagePathParts = typeof storagePath === 'string' ? storagePath.split('/') : []
    const imageId = storagePathParts[2]?.replace(/\.jpg$/i, '') ?? ''
    const invalidFields = [
      ...(typeof companyId === 'string' && uuidPattern.test(companyId) ? [] : ['company_id']),
      ...(typeof attemptId === 'string' && uuidPattern.test(attemptId) ? [] : ['attempt_id']),
      ...(typeof verificationId === 'string' && uuidPattern.test(verificationId) ? [] : ['verification_id']),
      ...(
        storagePathParts.length === 3 &&
        storagePathParts[0].toLowerCase() === String(companyId).toLowerCase() &&
        storagePathParts[1].toLowerCase() === String(attemptId).toLowerCase() &&
        uuidPattern.test(imageId)
          ? []
          : ['storage_path']
      ),
    ]
    if (
      invalidFields.length > 0
    ) {
      return jsonResponse({
        error: `Invalid attempt-scoped verification parameters: ${invalidFields.join(', ')}`,
      }, 400, corsHeaders)
    }

    const { data: attempt, error: attemptError } = await admin
      .from('attendance_attempts')
      .select('id,company_id,employee_id,user_id,event_type,idempotency_key,state,expires_at,qr_token_id,site_id,site_name,latitude,longitude')
      .eq('id', attemptId)
      .eq('company_id', companyId)
      .maybeSingle()
    if (attemptError) throw attemptError
    if (!attempt || attempt.user_id !== userData.user.id) {
      return jsonResponse({ error: 'Attendance attempt not found for this user' }, 404, corsHeaders)
    }
    let activeSiteId = typeof attempt.site_id === 'string' ? attempt.site_id : null
    if (attempt.qr_token_id) {
      // QR lifecycle is authoritative in qr_tokens.status/revoked_at.
      // qr_metadata history is never used to validate a punch.
      const { data: qrToken, error: qrError } = await admin
        .from('qr_tokens')
        .select('id,branch_id,location_name,location_lat,location_lng,name,status,revoked_at,valid_from,expires_at,use_count,max_uses,attendance_mode')
        .eq('id', attempt.qr_token_id)
        .eq('company_id', companyId)
        .maybeSingle()
      if (qrError) throw qrError
      if (
        !qrToken ||
        qrToken.status !== 'ACTIVE' ||
        qrToken.revoked_at !== null ||
        qrToken.valid_from > new Date().toISOString() ||
        qrToken.expires_at <= new Date().toISOString() ||
        (qrToken.max_uses !== null && qrToken.use_count >= qrToken.max_uses) ||
        (qrToken.attendance_mode !== 'BOTH' && qrToken.attendance_mode !== attempt.event_type) ||
        (activeSiteId !== null && qrToken.branch_id !== null && activeSiteId !== qrToken.branch_id)
      ) {
        return jsonResponse({ error: 'Attendance QR site is no longer active' }, 409, corsHeaders)
      }
      activeSiteId = qrToken.branch_id
      if (qrToken.branch_id && activeSiteId !== qrToken.branch_id) {
        return jsonResponse({ error: 'You are not authorized for this branch QR' }, 403, corsHeaders)
      }
      if (qrToken.branch_id) {
        const { data: employee, error: employeeError } = await admin
          .from('employees')
          .select('id,branch_id,assigned_geofence_id,assigned_geofence_ids')
          .eq('id', attempt.employee_id)
          .eq('company_id', companyId)
          .maybeSingle()
        if (employeeError) throw employeeError
        if (!employee) {
          return jsonResponse({ error: 'Employee is not authorized for this branch QR' }, 403, corsHeaders)
        }
        const { data: branchFences, error: fencesError } = await admin
          .from('geofences')
          .select('id,latitude,longitude,radius_meters,branch_id')
          .eq('company_id', companyId)
          .eq('branch_id', qrToken.branch_id)
          .eq('is_active', true)
        if (fencesError) throw fencesError
        const assignedIds = Array.isArray(employee.assigned_geofence_ids)
          ? employee.assigned_geofence_ids
          : (employee.assigned_geofence_id ? [employee.assigned_geofence_id] : [])
        const authorizedByBranch = employee.branch_id === qrToken.branch_id
          && assignedIds.length === 0
        const authorizedByFence = (branchFences ?? []).some((fence) => assignedIds.includes(fence.id))
        if (!authorizedByBranch && !authorizedByFence) {
          return jsonResponse({ error: 'You are not authorized for this branch QR' }, 403, corsHeaders)
        }
        if (typeof attempt.latitude === 'number' && typeof attempt.longitude === 'number') {
          const fences = branchFences ?? []
          const insideBranchFence = fences.some((fence) =>
            haversineMeters(attempt.latitude, attempt.longitude, fence.latitude, fence.longitude)
            <= fence.radius_meters)
          if (fences.length > 0 && !insideBranchFence) {
            return jsonResponse({ error: 'Live GPS is outside the scanned branch geofence' }, 403, corsHeaders)
          }
          if (fences.length === 0
            && typeof qrToken.location_lat === 'number'
            && typeof qrToken.location_lng === 'number'
            && haversineMeters(attempt.latitude, attempt.longitude, qrToken.location_lat, qrToken.location_lng) > 100) {
            return jsonResponse({ error: 'Live GPS is outside the scanned branch QR location' }, 403, corsHeaders)
          }
        } else {
          return jsonResponse({ error: 'A current GPS location is required' }, 400, corsHeaders)
        }
      }
      const qrFloorLabel = typeof qrToken.location_name === 'string' && qrToken.location_name.trim()
        ? qrToken.location_name.trim()
        : (typeof qrToken.name === 'string' && qrToken.name.trim() ? qrToken.name.trim() : null)
      if (qrFloorLabel && qrFloorLabel !== attempt.site_name) {
        const { error: labelError } = await admin
          .from('attendance_attempts')
          .update({ site_name: qrFloorLabel })
          .eq('id', attempt.id)
          .eq('company_id', companyId)
        if (labelError) throw labelError
      }
    }
    if (activeSiteId) {
      const { data: activeSite, error: siteError } = await admin
        .from('company_branches')
        .select('id')
        .eq('id', activeSiteId)
        .eq('company_id', companyId)
        .eq('is_active', true)
        .maybeSingle()
      if (siteError) throw siteError
      if (!activeSite) {
        return jsonResponse({ error: 'Attendance site is no longer active' }, 409, corsHeaders)
      }
    }
    if (attempt.expires_at <= new Date().toISOString()) {
      return jsonResponse({ error: 'Attendance attempt has expired' }, 410, corsHeaders)
    }
    if (!['VERIFYING', 'REJECTED', 'VERIFIED'].includes(attempt.state)) {
      return jsonResponse({ error: 'Attendance attempt is not awaiting face verification' }, 409, corsHeaders)
    }

    const [employeeResult, membershipResult, companyResult, photoResult, verificationResult] = await Promise.all([
      admin
        .from('employees')
        .select('id,user_id,company_id,employment_status,biometric_subject_id,biometric_enrollment_status,biometric_consent_at,biometric_consent_revoked_at,biometric_deletion_pending,attendance_face_verification_required')
        .eq('id', attempt.employee_id)
        .eq('company_id', companyId)
        .maybeSingle(),
      admin
        .from('company_members')
        .select('id')
        .eq('company_id', companyId)
        .eq('user_id', userData.user.id)
        .eq('is_active', true)
        .maybeSingle(),
      admin
        .from('companies')
        .select('status')
        .eq('id', companyId)
        .maybeSingle(),
      admin
        .from('attendance_photos')
        .select('id,storage_path,attendance_attempt_id')
        .eq('company_id', companyId)
        .eq('attendance_attempt_id', attemptId)
        .eq('storage_path', storagePath)
        .maybeSingle(),
      admin
        .from('attendance_verifications')
        .select('id,verification_status,photo_id,provider_request_id,liveness_verified,identity_verified,confidence,minimum_confidence_used')
        .eq('id', verificationId)
        .eq('company_id', companyId)
        .eq('attendance_attempt_id', attemptId)
        .maybeSingle(),
    ])
    if (employeeResult.error) throw employeeResult.error
    if (membershipResult.error) throw membershipResult.error
    if (companyResult.error) throw companyResult.error
    if (photoResult.error) throw photoResult.error
    if (verificationResult.error) throw verificationResult.error

    const employee = employeeResult.data
    const photo = photoResult.data
    const verification = verificationResult.data
    if (!employee || employee.user_id !== userData.user.id || employee.employment_status !== 'ACTIVE') {
      return jsonResponse({ error: 'Cannot verify another or inactive employee' }, 403, corsHeaders)
    }
    if (!membershipResult.data || companyResult.data?.status !== 'ACTIVE') {
      return jsonResponse({ error: 'Active company membership is required' }, 403, corsHeaders)
    }
    if (employee.attendance_face_verification_required !== true || (
      employee.biometric_enrollment_status !== 'ACTIVE' ||
      !employee.biometric_consent_at ||
      employee.biometric_consent_revoked_at ||
      employee.biometric_deletion_pending ||
      !employee.biometric_subject_id
    )) {
      return jsonResponse({ error: 'Active biometric enrollment and consent are required' }, 409, corsHeaders)
    }
    if (!photo || !verification || verification.photo_id !== photo.id) {
      return jsonResponse({ error: 'Verification photo is not registered to this exact attempt' }, 404, corsHeaders)
    }

    if (['VERIFIED', 'FAILED', 'UNAVAILABLE'].includes(verification.verification_status)) {
      return jsonResponse({
        verification_id: verification.id,
        verification_status: verification.verification_status,
        identity_verified: verification.identity_verified,
        liveness_verified: verification.liveness_verified,
        confidence: verification.confidence,
        minimum_confidence_used: verification.minimum_confidence_used,
        verified: verification.verification_status === 'VERIFIED',
        request_id: verification.provider_request_id,
      }, 200, corsHeaders)
    }
    if (attempt.state === 'VERIFIED') {
      return jsonResponse({ error: 'Verified attendance attempt has incomplete verification evidence' }, 409, corsHeaders)
    }

    const retryCutoff = new Date(Date.now() - 60_000).toISOString()
    const { data: claimedAttempt, error: claimError } = await admin
      .from('attendance_verifications')
      .update({ verification_status: 'VERIFYING', verification_started_at: new Date().toISOString() })
      .eq('id', verification.id)
      .or(`verification_status.eq.PENDING,and(verification_status.eq.VERIFYING,verification_started_at.lt.${retryCutoff})`)
      .select('id')
      .maybeSingle()
    if (claimError) throw claimError
    if (!claimedAttempt) {
      return jsonResponse({ error: 'This selfie verification is in progress or was already processed' }, 409, corsHeaders)
    }

    const challengeId = crypto.randomUUID()
    const completeAttempt = async (
      status: 'VERIFIED' | 'FAILED' | 'UNAVAILABLE',
      fields: {
        identityVerified?: boolean
        livenessVerified?: boolean
        confidence?: number | null
        minimumConfidence?: number | null
        subjectId?: string | null
        requestId?: string | null
        model?: string | null
        providerPayload?: Record<string, unknown>
        failureReason?: string
      } = {},
    ) => {
      const { data, error: completionError } = await admin.rpc('complete_attendance_attempt_verification', {
        p_attempt_id: attempt.id,
        p_verification_id: verification.id,
        p_status: status,
        p_identity_verified: fields.identityVerified ?? false,
        p_liveness_verified: fields.livenessVerified ?? false,
        p_confidence: fields.confidence ?? null,
        p_minimum_confidence: fields.minimumConfidence ?? providerConfig?.minimumConfidence ?? null,
        p_subject_id: fields.subjectId ?? null,
        p_provider_request_id: fields.requestId ?? null,
        p_provider_model: fields.model ?? null,
        p_challenge_id: challengeId,
        p_provider_payload: fields.providerPayload ?? {},
        p_failure_reason: fields.failureReason ?? null,
      })
      if (completionError) throw completionError
      return data as string
    }

    if (!providerConfig) {
      const status = await completeAttempt('UNAVAILABLE', { failureReason: 'No genuine verification provider configured' })
      return jsonResponse({
        verification_id: verification.id,
        verification_status: status,
        reason: 'No genuine verification provider configured',
      }, 200, corsHeaders)
    }

    const signed = await admin.storage
      .from('attendance-verifications')
      .createSignedUrl(storagePath, 60)
    if (signed.error || !signed.data?.signedUrl) {
      const status = await completeAttempt('UNAVAILABLE', { failureReason: 'Unable to prepare verification image' })
      return jsonResponse({ verification_id: verification.id, verification_status: status }, 503, corsHeaders)
    }

    const enrolledTemplatePresent = employee.biometric_enrollment_status === 'ACTIVE'
      && Boolean(employee.biometric_consent_at)
      && !employee.biometric_consent_revoked_at
      && !employee.biometric_deletion_pending
      && typeof employee.biometric_subject_id === 'string'
      && employee.biometric_subject_id.length > 0

    let providerPayload: Record<string, unknown>
    try {
      providerPayload = await callFaceProvider(
        providerConfig,
        {
          action: 'verify',
          challenge_id: challengeId,
          image_url: signed.data.signedUrl,
          employee_id: employee.id,
          company_id: companyId,
          expected_subject_id: employee.biometric_subject_id,
          attendance_attempt_id: attempt.id,
          event_type: attempt.event_type,
          idempotency_key: attempt.idempotency_key,
        },
        challengeId,
      )
    } catch (providerError) {
      const status = providerError instanceof FaceProviderError && providerError.status >= 500
        ? 'UNAVAILABLE'
        : 'FAILED'
      const reason = providerError instanceof Error ? providerError.message : 'Face provider verification failed'
      console.log(JSON.stringify({
        event: 'verify-attendance-result',
        mode: 'provider',
        employee_id: employee.id,
        company_id: companyId,
        attempt_id: attempt.id,
        has_template: enrolledTemplatePresent,
        face_count: null,
        provider_status: providerError instanceof FaceProviderError ? providerError.status : 502,
        score: null,
        exempted: false,
        final_decision: false,
      }))
      const verificationStatus = await completeAttempt(status, {
        minimumConfidence: providerConfig.minimumConfidence,
        failureReason: reason,
      })
      return jsonResponse({
        verification_id: verification.id,
        verification_status: verificationStatus,
        error: reason,
      }, providerError instanceof FaceProviderError ? providerError.status : 502, corsHeaders)
    }

    const faceVerificationResult = evaluateFaceVerification(
      providerPayload,
      employee.biometric_subject_id,
      providerConfig.minimumConfidence,
    )
    const {
      faceMatchVerified,
      matched,
      faceCount,
      score,
      identityVerified,
      subjectId,
      livenessVerified,
      confidence,
      verified,
      failureReason,
    } = faceVerificationResult
    const providerHttpStatus = typeof providerPayload.provider_http_status === 'number'
      ? providerPayload.provider_http_status
      : null
    console.log(JSON.stringify({
      event: 'verify-attendance-result',
      mode: 'provider',
      employee_id: employee.id,
      company_id: companyId,
      attempt_id: attempt.id,
      has_template: enrolledTemplatePresent,
      face_count: faceCount,
      provider_status: providerHttpStatus,
      provider_response_top_keys: Array.isArray(providerPayload.provider_response_top_keys)
        ? providerPayload.provider_response_top_keys
        : [],
      provider_response_nested_keys: providerPayload.provider_response_nested_keys ?? {},
      matched,
      score,
      exempted: false,
      final_decision: verified === true,
    }))
    const providerModel = typeof providerPayload.model === 'string' ? providerPayload.model.slice(0, 100) : null
    const requestId = typeof providerPayload.request_id === 'string' ? providerPayload.request_id : null
    const completionStatus = await completeAttempt(verified ? 'VERIFIED' : 'FAILED', {
      identityVerified,
      livenessVerified,
      confidence,
      minimumConfidence: providerConfig.minimumConfidence,
      subjectId,
      requestId,
      model: providerModel,
      providerPayload: {
        verified: providerPayload.verified === true,
        face_match_verified: faceMatchVerified,
        identity_verified: identityVerified,
        subject_id: subjectId,
        liveness_verified: livenessVerified,
        face_count: faceCount,
        matched,
        score,
        confidence,
        request_id: requestId,
        model: providerModel,
        challenge_id: providerPayload.challenge_id,
        issued_at: providerPayload.issued_at,
        provider_http_status: providerHttpStatus,
      },
      failureReason,
    })

    return jsonResponse({
      verification_id: verification.id,
      verification_status: completionStatus,
      attempt_id: attempt.id,
      identity_verified: identityVerified,
      liveness_verified: livenessVerified,
      confidence,
      minimum_confidence_used: providerConfig.minimumConfidence,
      verified,
      matched,
      score,
      enrolled_template_present: enrolledTemplatePresent,
      provider_http_status: providerHttpStatus,
      request_id: requestId,
      failure_reason: verified ? null : failureReason,
    }, 200, corsHeaders)
  } catch (error) {
    const message = safeErrorMessage(error)
    console.error('Attendance attempt verification failed', message)
    return jsonResponse({
      error: message,
      code: error instanceof FaceProviderError ? 'FACE_PROVIDER_ERROR' : 'ATTENDANCE_VERIFICATION_FAILED',
    }, error instanceof FaceProviderError ? error.status : 500, corsHeaders)
  }
})
