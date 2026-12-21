import { createClient } from 'npm:@supabase/supabase-js@2'
import { callFaceProvider, FaceProviderError, getFaceProviderConfig } from './faceProvider.ts'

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
      body = await readJsonRequestBody(request, 2_150_000)
    } catch (bodyError) {
      if (!(bodyError instanceof RequestBodyError)) throw bodyError
      return jsonResponse({ error: bodyError.message, code: 'INVALID_REQUEST_BODY' }, bodyError.status, corsHeaders)
    }

    const companyId = body.company_id
    const uuidPattern = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i
    if (typeof companyId !== 'string' || !uuidPattern.test(companyId)) {
      return jsonResponse({ error: 'A valid company ID is required' }, 400, corsHeaders)
    }

    const admin = createClient(supabaseUrl, serviceRoleKey)
    const providerConfig = getFaceProviderConfig()
    const retryDelete = body.action === 'retry_delete'
    const employeeId = body.employee_id
    const targetedAction = typeof body.action === 'string'
      && ['enroll', 'withdraw', 'retry_delete'].includes(body.action)
    if (employeeId !== undefined && (
      typeof employeeId !== 'string' || !uuidPattern.test(employeeId) || !targetedAction
    )) {
      return jsonResponse({ error: 'A valid employee ID is required for this action' }, 400, corsHeaders)
    }
    if (retryDelete && (typeof body.employee_id !== 'string' || !uuidPattern.test(body.employee_id))) {
      return jsonResponse({ error: 'A valid employee ID is required for provider deletion retry' }, 400, corsHeaders)
    }
    if (body.action === 'capability' && employeeId !== undefined) {
      return jsonResponse({ error: 'Capability checks are only available for the signed-in employee' }, 403, corsHeaders)
    }
    let employeeQuery = admin
      .from('employees')
      .select('id,user_id,company_id,employment_status,biometric_subject_id,biometric_consent_at,biometric_consent_revoked_at,biometric_enrollment_status,biometric_deletion_pending,attendance_face_verification_required,face_enrollment_allowed')
      .eq('company_id', companyId)
    employeeQuery = employeeId !== undefined
      ? employeeQuery.eq('id', employeeId)
      : employeeQuery.eq('user_id', userData.user.id)
    const { data: employee, error: employeeError } = await employeeQuery.maybeSingle()
    if (employeeError) throw employeeError
    if (!employee) return jsonResponse({ error: 'No employee profile is linked to this account' }, 404, corsHeaders)

    const isSelfAction = employee.user_id === userData.user.id
    let adminMembership = null
    if (!isSelfAction) {
      const { data: membership, error: membershipError } = await admin
        .from('company_members')
        .select('id')
        .eq('company_id', companyId)
        .eq('user_id', userData.user.id)
        .eq('role', 'COMPANY_ADMIN')
        .eq('is_active', true)
        .maybeSingle()
      if (membershipError) throw membershipError
      adminMembership = membership
      if (!adminMembership || !targetedAction || employeeId === undefined) {
        return jsonResponse({ error: 'Active Company Admin membership is required to target another employee' }, 403, corsHeaders)
      }
      const { data: company, error: companyError } = await admin
        .from('companies')
        .select('status')
        .eq('id', companyId)
        .maybeSingle()
      if (companyError) throw companyError
      if (company?.status !== 'ACTIVE') {
        return jsonResponse({ error: 'Active company membership is required' }, 403, corsHeaders)
      }
    }

    if (body.action === 'capability') {
      return jsonResponse({
        provider_configured: Boolean(providerConfig),
        employee_enrolled: employee.employment_status === 'ACTIVE'
          && employee.biometric_enrollment_status === 'ACTIVE'
          && employee.biometric_consent_at !== null
          && employee.biometric_consent_revoked_at === null
          && employee.biometric_deletion_pending === false,
        face_verification_required: employee.attendance_face_verification_required !== false,
        face_enrollment_allowed: employee.face_enrollment_allowed !== false,
        deletion_pending: employee.biometric_deletion_pending,
      }, 200, corsHeaders)
    }

    if (retryDelete) {
      if (!employee.biometric_deletion_pending || !employee.biometric_subject_id) {
        return jsonResponse({ enrollment_status: employee.biometric_enrollment_status, deletion_pending: false }, 200, corsHeaders)
      }
      if (!providerConfig) {
        return jsonResponse({
          error: 'Provider deletion remains pending because the provider is unavailable',
          enrollment_status: 'REVOKED',
          deletion_pending: true,
        }, 503, corsHeaders)
      }

      const challengeId = crypto.randomUUID()
      let providerResult: Record<string, unknown>
      try {
        providerResult = await callFaceProvider(
          providerConfig,
          {
            action: 'delete',
            challenge_id: challengeId,
            employee_id: employee.id,
            company_id: companyId,
            subject_id: employee.biometric_subject_id,
          },
          challengeId,
        )
      } catch (providerError) {
        const message = safeErrorMessage(providerError)
        return jsonResponse({
          error: `Provider deletion remains pending: ${message}`,
          enrollment_status: 'REVOKED',
          deletion_pending: true,
        }, providerError instanceof FaceProviderError ? providerError.status : 502, corsHeaders)
      }
      if (providerResult.deleted !== true) {
        throw new FaceProviderError('Provider did not confirm biometric template deletion')
      }
      const { data: clearedEmployee, error: clearError } = await admin
        .from('employees')
        .update({
          biometric_subject_id: null,
          biometric_enrollment_status: 'NOT_ENROLLED',
          biometric_deletion_pending: false,
        })
        .eq('id', employee.id)
        .eq('company_id', companyId)
        .eq('biometric_subject_id', employee.biometric_subject_id)
        .select('id')
        .maybeSingle()
      if (clearError) throw clearError
      if (!clearedEmployee) {
        return jsonResponse({ error: 'Provider deleted the template, but the employee record changed; administrator reconciliation is required' }, 409, corsHeaders)
      }

      const { error: auditError } = await admin.from('audit_logs').insert({
        company_id: companyId,
        actor_id: userData.user.id,
        action: 'RETRY_DELETE_PROVIDER_BIOMETRIC_TEMPLATE',
        entity_type: 'employee',
        entity_id: employee.id,
        after_state: { provider_request_id: providerResult.request_id, provider_deleted: true },
      })
      if (auditError) {
        return jsonResponse({
          error: 'Provider deletion and enrollment removal succeeded, but the audit record could not be saved',
          enrollment_status: 'NOT_ENROLLED',
          deletion_pending: false,
          provider_deleted: true,
        }, 500, corsHeaders)
      }
      return jsonResponse({ enrollment_status: 'NOT_ENROLLED', provider_deleted: true, deletion_pending: false }, 200, corsHeaders)
    }

    if (body.action === 'enroll') {
      if (employee.face_enrollment_allowed === false) {
        return jsonResponse({ error: 'Face enrollment is disabled for this employee by company admin policy' }, 403, corsHeaders)
      }
      if (employee.employment_status !== 'ACTIVE' || body.consent !== true) {
        return jsonResponse({
          error: employee.employment_status !== 'ACTIVE'
            ? 'Only an active employee can enroll a face'
            : 'Explicit employee consent is required',
        }, 403, corsHeaders)
      }
      if (employee.biometric_deletion_pending) {
        return jsonResponse({
          error: 'Biometric template deletion is still pending. Confirm deletion before enrolling again.',
          code: 'BIOMETRIC_DELETION_PENDING',
        }, 409, corsHeaders)
      }
      if (!providerConfig) {
        return jsonResponse({ error: 'Face verification provider is unavailable; enrollment was not stored' }, 503, corsHeaders)
      }
      const { data: settings, error: settingsError } = await admin
        .from('company_settings')
        .select('face_enrollment_enabled')
        .eq('company_id', companyId)
        .maybeSingle()
      if (settingsError) throw settingsError
      if (settings?.face_enrollment_enabled !== true) {
        return jsonResponse({ error: 'Face enrollment is disabled by the company' }, 403, corsHeaders)
      }
      if (typeof body.image_base64 !== 'string' || body.image_base64.length > 2_100_000) {
        return jsonResponse({ error: 'A compressed JPEG selfie under 1.5 MB is required' }, 400, corsHeaders)
      }

      let imageBytes: Uint8Array
      try {
        imageBytes = Uint8Array.from(atob(body.image_base64), (character) => character.charCodeAt(0))
      } catch {
        return jsonResponse({ error: 'Selfie image data is invalid' }, 400, corsHeaders)
      }
      if (
        imageBytes.byteLength < 4 ||
        imageBytes.byteLength > 1_500_000 ||
        imageBytes[0] !== 0xff ||
        imageBytes[1] !== 0xd8 ||
        imageBytes[2] !== 0xff
      ) {
        return jsonResponse({ error: 'A valid compressed JPEG selfie under 1.5 MB is required' }, 400, corsHeaders)
      }

      let membershipQuery = admin
        .from('company_members')
        .select('id')
        .eq('company_id', companyId)
        .eq('user_id', userData.user.id)
        .eq('is_active', true)
      if (!isSelfAction) membershipQuery = membershipQuery.eq('role', 'COMPANY_ADMIN')
      const membershipResult = await membershipQuery.maybeSingle()
      const companyResult = await admin
        .from('companies')
        .select('status')
        .eq('id', companyId)
        .maybeSingle()
      if (membershipResult.error) throw membershipResult.error
      if (companyResult.error) throw companyResult.error
      if (!membershipResult.data || companyResult.data?.status !== 'ACTIVE') {
        return jsonResponse({ error: 'Active company membership is required' }, 403, corsHeaders)
      }

      const imagePath = `${companyId}/enrollment/${employee.id}/${crypto.randomUUID()}.jpg`
      const imageArrayBuffer = imageBytes.buffer.slice(
        imageBytes.byteOffset,
        imageBytes.byteOffset + imageBytes.byteLength,
      ) as ArrayBuffer
      const imageBlob = new Blob([imageArrayBuffer], { type: 'image/jpeg' })
      const uploaded = await admin.storage
        .from('attendance-verifications')
        .upload(imagePath, imageBlob, { contentType: 'image/jpeg', upsert: false })
      if (uploaded.error) throw uploaded.error

      let enrollmentResult: Record<string, unknown> | null = null
      let enrollmentError: unknown = null
      try {
        const signed = await admin.storage
          .from('attendance-verifications')
          .createSignedUrl(imagePath, 60)
        if (signed.error || !signed.data?.signedUrl) throw new Error('Unable to prepare private enrollment image')

        const challengeId = crypto.randomUUID()
        const providerResult = await callFaceProvider(
          providerConfig,
          {
            action: 'enroll',
            challenge_id: challengeId,
            image_url: signed.data.signedUrl,
            employee_id: employee.id,
            company_id: companyId,
            existing_subject_id: employee.biometric_subject_id,
          },
          challengeId,
        )
        const subjectId = typeof providerResult.subject_id === 'string' ? providerResult.subject_id.trim() : ''
        const dataPayload = providerResult.data && typeof providerResult.data === 'object' && !Array.isArray(providerResult.data)
          ? providerResult.data as Record<string, unknown>
          : {}
        const resultPayload = providerResult.result && typeof providerResult.result === 'object' && !Array.isArray(providerResult.result)
          ? providerResult.result as Record<string, unknown>
          : {}
        const detections = [
          providerResult.detections,
          dataPayload.detections,
          resultPayload.detections,
        ].find((value) => Array.isArray(value))
        const faceCountValue = providerResult.face_count
          ?? providerResult.faceCount
          ?? providerResult.detected_faces
          ?? providerResult.faces_detected
          ?? providerResult.faces_count
          ?? (Array.isArray(providerResult.faces) ? providerResult.faces.length : undefined)
          ?? dataPayload.face_count
          ?? dataPayload.faceCount
          ?? dataPayload.faces_detected
          ?? resultPayload.face_count
          ?? resultPayload.faceCount
          ?? resultPayload.faces_detected
          ?? (Array.isArray(detections) ? detections.length : undefined)
        const faceCount = typeof faceCountValue === 'number'
          ? faceCountValue
          : typeof faceCountValue === 'string' && /^\d+$/.test(faceCountValue.trim())
            ? Number(faceCountValue)
            : null
        const rawConfidenceCandidates = [
          providerResult.confidence,
          providerResult.score,
          providerResult.similarity,
        ]
        const rawConfidence = rawConfidenceCandidates.find((value) =>
          typeof value === 'number' && Number.isFinite(value)
        )
        const normalizedConfidence = typeof rawConfidence === 'number'
          ? rawConfidence > 1 && rawConfidence <= 100
            ? rawConfidence / 100
            : rawConfidence >= 0 && rawConfidence <= 1
              ? rawConfidence
              : null
          : null
        const providerStatus = typeof providerResult.provider_http_status === 'number'
          ? providerResult.provider_http_status
          : null
        const qualityCandidates = [
          providerResult.quality,
          providerResult.image_quality,
          providerResult.quality_score,
        ]
        const rawQuality = qualityCandidates.find((value) =>
          typeof value === 'number' && Number.isFinite(value)
        )
        const normalizedQuality = typeof rawQuality === 'number'
          ? rawQuality > 1 && rawQuality <= 100
            ? rawQuality / 100
            : rawQuality >= 0 && rawQuality <= 1
              ? rawQuality
              : null
          : null
        const lowQuality = providerResult.low_quality === true
          || providerResult.is_blurry === true
          || (normalizedQuality !== null && normalizedQuality < 0.6)
        console.log(JSON.stringify({
          event: 'face-enrollment-provider-result',
          mode: 'enrollment',
          company_id: companyId,
          employee_id: employee.id,
          provider_status: providerStatus,
          provider_response_top_keys: Array.isArray(providerResult.provider_response_top_keys)
            ? providerResult.provider_response_top_keys
            : [],
          provider_response_nested_keys: providerResult.provider_response_nested_keys ?? {},
          face_count: typeof faceCount === 'number' ? faceCount : null,
          raw_confidence: typeof rawConfidence === 'number' ? rawConfidence : null,
          normalized_confidence: normalizedConfidence,
          raw_quality: typeof rawQuality === 'number' ? rawQuality : null,
          normalized_quality: normalizedQuality,
          low_quality: lowQuality,
          enrolled_template_present: Boolean(subjectId),
          liveness_verified: providerResult.liveness_verified === true,
          enrollment_confirmed: providerResult.enrolled === true,
        }))
        if (providerStatus !== null && (providerStatus < 200 || providerStatus > 299)) {
          throw new FaceProviderError('Face provider returned a non-success HTTP status')
        }
        if (providerResult.enrolled !== true) {
          throw new FaceProviderError('Provider did not confirm live face enrollment')
        }
        if (typeof faceCount !== 'number' || !Number.isInteger(faceCount) || faceCount !== 1) {
          throw new FaceProviderError(
            faceCount === null
              ? 'NO_FACE_DETECTED: Provider response is missing face_count'
              : faceCount === 0
                ? 'NO_FACE_DETECTED'
                : 'NO_FACE_DETECTED: Provider detected multiple faces',
          )
        }
        if (lowQuality) {
          throw new FaceProviderError('LOW_QUALITY: Move closer, improve lighting, and remove blur')
        }
        if (providerResult.liveness_verified !== true) {
          throw new FaceProviderError('Provider did not verify liveness')
        }
        if (!subjectId || subjectId.length > 255) {
          throw new FaceProviderError('Provider returned an invalid or missing subject template')
        }
        if (normalizedConfidence === null) {
          throw new FaceProviderError('LOW_CONFIDENCE: Provider returned an invalid confidence or similarity score')
        }
        if (normalizedConfidence < providerConfig.minimumConfidence) {
          throw new FaceProviderError(`LOW_CONFIDENCE: Provider score ${normalizedConfidence.toFixed(3)} is below the configured threshold ${providerConfig.minimumConfidence.toFixed(3)}`)
        }
        if (employee.biometric_subject_id && subjectId !== employee.biometric_subject_id) {
          const deleteChallengeId = crypto.randomUUID()
          try {
            const cleanupResult = await callFaceProvider(
              providerConfig,
              {
                action: 'delete',
                challenge_id: deleteChallengeId,
                employee_id: employee.id,
                company_id: companyId,
                subject_id: subjectId,
              },
              deleteChallengeId,
            )
            if (cleanupResult.deleted !== true) throw new Error('Deletion was not confirmed')
          } catch {
            throw new FaceProviderError(
              'Provider returned a different subject ID for an existing enrollment; cleanup of the unexpected template could not be confirmed',
            )
          }
          throw new FaceProviderError('Provider returned a different subject ID for an existing enrollment')
        }

        const consentAt = new Date().toISOString()
        let updateQuery = admin
          .from('employees')
          .update({
            biometric_subject_id: subjectId,
            biometric_consent_at: consentAt,
            biometric_consent_revoked_at: null,
            biometric_enrollment_status: 'ACTIVE',
            biometric_deletion_pending: false,
          })
          .eq('id', employee.id)
          .eq('company_id', companyId)
          .eq('employment_status', 'ACTIVE')
          .eq('biometric_deletion_pending', false)
        if (isSelfAction) updateQuery = updateQuery.eq('user_id', userData.user.id)
        updateQuery = employee.biometric_consent_revoked_at === null
          ? updateQuery.is('biometric_consent_revoked_at', null)
          : updateQuery.eq('biometric_consent_revoked_at', employee.biometric_consent_revoked_at)
        updateQuery = employee.biometric_subject_id === null
          ? updateQuery.is('biometric_subject_id', null)
          : updateQuery.eq('biometric_subject_id', employee.biometric_subject_id)
        const { data: updatedEmployee, error: updateError } = await updateQuery.select('id').maybeSingle()
        if (updateError) throw updateError
        if (!updatedEmployee) {
          throw new Error('Employee enrollment state changed during verification. Refresh the employee record before retrying.')
        }
        enrollmentResult = {
          enrollment_status: 'ACTIVE',
          provider_request_id: providerResult.request_id,
        }

        const { error: auditError } = await admin.from('audit_logs').insert({
          company_id: companyId,
          actor_id: userData.user.id,
          action: employee.biometric_subject_id ? 'RE_ENROLL_EMPLOYEE_FACE' : 'ENROLL_EMPLOYEE_FACE',
          entity_type: 'employee',
          entity_id: employee.id,
          after_state: {
            enrollment_status: 'ACTIVE',
            provider_request_id: providerResult.request_id,
            consent_at: consentAt,
            confidence: normalizedConfidence,
            liveness_verified: true,
          },
        })
        if (auditError) throw auditError
      } catch (error) {
        enrollmentError = error
      }

      const { error: cleanupError } = await admin.storage
        .from('attendance-verifications')
        .remove([imagePath])
      if (cleanupError) {
        console.error('Temporary biometric enrollment image cleanup failed')
        if (!enrollmentError && enrollmentResult) {
          return jsonResponse({
            ...enrollmentResult,
            warning: 'Enrollment is active, but temporary selfie cleanup failed. Do not retry; contact an administrator.',
          }, 200, corsHeaders)
        }
      }
      if (enrollmentError) {
        const message = safeErrorMessage(enrollmentError)
        return jsonResponse({
          error: cleanupError
            ? `${message} Temporary selfie cleanup also failed; contact an administrator.`
            : message,
          code: enrollmentError instanceof FaceProviderError ? 'FACE_PROVIDER_ERROR' : 'BIOMETRIC_ENROLLMENT_FAILED',
          ...(enrollmentResult ? { enrollment_status: 'ACTIVE' } : {}),
        }, enrollmentError instanceof FaceProviderError ? enrollmentError.status : 500, corsHeaders)
      }
      if (!enrollmentResult) {
        return jsonResponse({ error: 'Face enrollment did not produce a verified result' }, 500, corsHeaders)
      }
      return jsonResponse(enrollmentResult, 200, corsHeaders)
    }

    if (body.action === 'withdraw') {
      const revokedAt = new Date().toISOString()
      let revokeQuery = admin
        .from('employees')
        .update({
          biometric_consent_revoked_at: revokedAt,
          biometric_enrollment_status: employee.biometric_subject_id ? 'REVOKED' : 'NOT_ENROLLED',
          biometric_deletion_pending: Boolean(employee.biometric_subject_id),
        })
        .eq('id', employee.id)
        .eq('company_id', companyId)
        .eq('biometric_deletion_pending', employee.biometric_deletion_pending)
      if (isSelfAction) revokeQuery = revokeQuery.eq('user_id', userData.user.id)
      revokeQuery = employee.biometric_subject_id === null
        ? revokeQuery.is('biometric_subject_id', null)
        : revokeQuery.eq('biometric_subject_id', employee.biometric_subject_id)
      revokeQuery = employee.biometric_consent_revoked_at === null
        ? revokeQuery.is('biometric_consent_revoked_at', null)
        : revokeQuery.eq('biometric_consent_revoked_at', employee.biometric_consent_revoked_at)
      const { data: revokedEmployee, error: revokeError } = await revokeQuery.select('id').maybeSingle()
      if (revokeError) throw revokeError
      if (!revokedEmployee) {
        return jsonResponse({
          error: 'Biometric enrollment changed before consent could be withdrawn. Refresh and retry.',
          code: 'BIOMETRIC_ENROLLMENT_CHANGED',
        }, 409, corsHeaders)
      }

      const { error: consentAuditError } = await admin.from('audit_logs').insert({
        company_id: companyId,
        actor_id: userData.user.id,
        action: 'WITHDRAW_BIOMETRIC_ENROLLMENT_CONSENT',
        entity_type: 'employee',
        entity_id: employee.id,
        after_state: { enrollment_status: 'REVOKED', consent_revoked_at: revokedAt },
      })
      if (consentAuditError) {
        return jsonResponse({
          error: 'Consent was revoked locally, but the audit record could not be saved; provider deletion remains pending',
          enrollment_status: employee.biometric_subject_id ? 'REVOKED' : 'NOT_ENROLLED',
          deletion_pending: Boolean(employee.biometric_subject_id),
        }, 500, corsHeaders)
      }

      if (!employee.biometric_subject_id) {
        return jsonResponse({ enrollment_status: 'NOT_ENROLLED', provider_deleted: true }, 200, corsHeaders)
      }
      if (!providerConfig) {
        return jsonResponse({
          error: 'Consent revoked locally; provider deletion is pending because the provider is unavailable',
          enrollment_status: 'REVOKED',
          deletion_pending: true,
        }, 503, corsHeaders)
      }

      const challengeId = crypto.randomUUID()
      let providerResult: Record<string, unknown>
      try {
        providerResult = await callFaceProvider(
          providerConfig,
          {
            action: 'delete',
            challenge_id: challengeId,
            employee_id: employee.id,
            company_id: companyId,
            subject_id: employee.biometric_subject_id,
          },
          challengeId,
        )
        if (providerResult.deleted !== true) {
          throw new FaceProviderError('Provider did not confirm biometric template deletion')
        }
      } catch (providerError) {
        const message = safeErrorMessage(providerError)
        return jsonResponse({
          error: `Consent is revoked locally; provider deletion remains pending: ${message}`,
          enrollment_status: 'REVOKED',
          deletion_pending: true,
        }, providerError instanceof FaceProviderError ? providerError.status : 502, corsHeaders)
      }

      let clearQuery = admin
        .from('employees')
        .update({
          biometric_subject_id: null,
          biometric_enrollment_status: 'NOT_ENROLLED',
          biometric_deletion_pending: false,
        })
        .eq('id', employee.id)
        .eq('company_id', companyId)
        .eq('biometric_subject_id', employee.biometric_subject_id)
      if (isSelfAction) clearQuery = clearQuery.eq('user_id', userData.user.id)
      const { data: clearedEmployee, error: clearError } = await clearQuery.select('id').maybeSingle()
      if (clearError) {
        return jsonResponse({
          error: 'Provider deleted the template, but the employee record could not be updated; administrator reconciliation is required',
          enrollment_status: 'REVOKED',
          deletion_pending: true,
          provider_deleted: true,
        }, 500, corsHeaders)
      }
      if (!clearedEmployee) {
        return jsonResponse({
          error: 'Provider deleted the template, but the employee record changed. Administrator reconciliation is required.',
          enrollment_status: 'REVOKED',
          deletion_pending: true,
          provider_deleted: true,
        }, 409, corsHeaders)
      }

      const { error: deletionAuditError } = await admin.from('audit_logs').insert({
        company_id: companyId,
        actor_id: userData.user.id,
        action: 'DELETE_PROVIDER_BIOMETRIC_TEMPLATE',
        entity_type: 'employee',
        entity_id: employee.id,
        after_state: { provider_request_id: providerResult.request_id, provider_deleted: true },
      })
      if (deletionAuditError) {
        return jsonResponse({
          error: 'Provider deletion and enrollment removal succeeded, but the audit record could not be saved',
          enrollment_status: 'NOT_ENROLLED',
          deletion_pending: false,
          provider_deleted: true,
        }, 500, corsHeaders)
      }
      return jsonResponse({ enrollment_status: 'NOT_ENROLLED', provider_deleted: true }, 200, corsHeaders)
    }

    return jsonResponse({ error: 'Unsupported biometric enrollment action' }, 400, corsHeaders)
  } catch (error) {
    const message = safeErrorMessage(error)
    console.error('Biometric enrollment operation failed', message)
    return jsonResponse({
      error: message,
      code: error instanceof FaceProviderError ? 'FACE_PROVIDER_ERROR' : 'BIOMETRIC_ENROLLMENT_FAILED',
    }, error instanceof FaceProviderError ? error.status : 500, corsHeaders)
  }
})
