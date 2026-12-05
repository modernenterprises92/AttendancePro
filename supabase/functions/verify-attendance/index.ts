import { createClient } from 'npm:@supabase/supabase-js@2'
import { callFaceProvider, FaceProviderError, getFaceProviderConfig } from './faceProvider.ts'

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
    const storagePath = body.storage_path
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
      .select('id,company_id,employee_id,user_id,event_type,idempotency_key,state,expires_at')
      .eq('id', attemptId)
      .eq('company_id', companyId)
      .maybeSingle()
    if (attemptError) throw attemptError
    if (!attempt || attempt.user_id !== userData.user.id) {
      return jsonResponse({ error: 'Attendance attempt not found for this user' }, 404, corsHeaders)
    }
    if (attempt.expires_at <= new Date().toISOString()) {
      return jsonResponse({ error: 'Attendance attempt has expired' }, 410, corsHeaders)
    }
    if (!['VERIFYING', 'REJECTED'].includes(attempt.state)) {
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
    if (!employee.attendance_face_verification_required) {
      return jsonResponse({ error: 'Attendance face verification is disabled for this employee by company policy' }, 409, corsHeaders)
    }
    if (
      employee.biometric_enrollment_status !== 'ACTIVE' ||
      !employee.biometric_consent_at ||
      employee.biometric_consent_revoked_at ||
      employee.biometric_deletion_pending ||
      !employee.biometric_subject_id
    ) {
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
        request_id: verification.provider_request_id,
      }, 200, corsHeaders)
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

    const identityVerified = providerPayload.identity_verified === true
    const subjectId = typeof providerPayload.subject_id === 'string' && providerPayload.subject_id.trim()
      ? providerPayload.subject_id.trim()
      : null
    const livenessVerified = providerPayload.liveness_verified === true
    const confidence = typeof providerPayload.confidence === 'number'
      && Number.isFinite(providerPayload.confidence)
      && providerPayload.confidence >= 0
      && providerPayload.confidence <= 1
      ? providerPayload.confidence
      : null
    const verified = providerPayload.verified === true
      && identityVerified
      && subjectId === employee.biometric_subject_id
      && livenessVerified
      && confidence !== null
      && confidence >= providerConfig.minimumConfidence
    const failureReason = verified
      ? undefined
      : !identityVerified
        ? 'Selfie did not match the enrolled face template'
        : subjectId !== employee.biometric_subject_id
          ? 'Provider returned a different enrolled face template'
          : !livenessVerified
            ? 'Liveness check failed'
            : confidence === null
              ? 'Provider returned an invalid confidence score'
              : confidence < providerConfig.minimumConfidence
                ? 'Face match score was below the required threshold'
                : 'Provider did not confirm the face match'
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
        identity_verified: identityVerified,
        subject_id: subjectId,
        liveness_verified: livenessVerified,
        confidence,
        request_id: requestId,
        model: providerModel,
        challenge_id: providerPayload.challenge_id,
        issued_at: providerPayload.issued_at,
      },
      failureReason,
    })

    return jsonResponse({
      verification_id: verification.id,
      verification_status: completionStatus,
      identity_verified: identityVerified,
      liveness_verified: livenessVerified,
      confidence,
      minimum_confidence_used: providerConfig.minimumConfidence,
      request_id: requestId,
      failure_reason: verified ? null : failureReason,
    }, 200, corsHeaders)
  } catch (error) {
    console.error('Attendance attempt verification failed', error)
    return jsonResponse({ error: 'Unable to verify attendance attempt' }, 500, corsHeaders)
  }
})
