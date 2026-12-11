import { createClient } from 'npm:@supabase/supabase-js@2'
import { callFaceProvider, FaceProviderError, getFaceProviderConfig } from '../verify-attendance/faceProvider.ts'
import { evaluateFaceVerification } from '../verify-attendance/verificationPolicy.js'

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

    if (body.action === 'info') {
      if (typeof body.qr_token !== 'string') {
        return jsonResponse({ available: false }, 400, corsHeaders)
      }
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
      const isKiosk = mode !== 'web_pin'
      const actor = isKiosk ? await getAuthenticatedUser(request, supabaseUrl, anonKey) : null
      if (isKiosk && !actor) return jsonResponse({ error: 'Supervisor sign-in is required' }, 401, corsHeaders)

      const requestId = typeof body.request_id === 'string'
        && /^[0-9a-f-]{36}$/i.test(body.request_id)
        ? body.request_id
        : crypto.randomUUID()
      const { data, error } = await admin.rpc('begin_zero_login_attendance_attempt', {
        p_mode: mode,
        p_qr_token: typeof body.qr_token === 'string' ? body.qr_token.trim() : null,
        p_employee_code: typeof body.employee_code === 'string' ? body.employee_code.trim() : null,
        p_pin: typeof body.pin === 'string' ? body.pin : null,
        p_badge_token: typeof body.badge_token === 'string' ? body.badge_token.trim() : null,
        p_site_id: typeof body.site_id === 'string' ? body.site_id : null,
        p_latitude: typeof body.latitude === 'number' ? body.latitude : null,
        p_longitude: typeof body.longitude === 'number' ? body.longitude : null,
        p_actor_user_id: actor?.id ?? null,
        p_request_id: requestId,
      })
      if (error) {
        return jsonResponse({ error: 'Attendance credentials could not be verified' }, 400, corsHeaders)
      }
      const result = data as Record<string, unknown> | null
      if (!result?.ok) {
        return jsonResponse({
          error: typeof result?.error === 'string'
            ? result.error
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
      const finalized = await admin.rpc('finalize_zero_login_attendance_attempt', {
        p_attempt_id: result.attempt_id,
      })
      if (finalized.error || !finalized.data?.ok) {
        return jsonResponse({
          error: finalized.data?.error || 'The attendance punch could not be finalized.',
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
      const { error: uploadError } = await admin.storage
        .from('attendance-verifications')
        .upload(storagePath, imageBytes, { contentType: 'image/jpeg', upsert: false })
      if (uploadError) throw uploadError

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
            confidence: result.confidence,
            request_id: requestId,
            model: providerModel,
            challenge_id: providerPayload.challenge_id,
            issued_at: providerPayload.issued_at,
          },
          p_failure_reason: result.failureReason ?? null,
        },
      )
      if (completionError) throw completionError
      if (completionStatus !== 'VERIFIED') {
        return jsonResponse({
          error: 'Face identity or liveness could not be verified. No attendance punch was recorded.',
        }, 422, corsHeaders)
      }

      const { data: finalized, error: finalizeError } = await admin.rpc(
        'finalize_zero_login_attendance_attempt',
        { p_attempt_id: attempt.id },
      )
      if (finalizeError) throw finalizeError
      if (!finalized?.ok) {
        return jsonResponse({
          error: finalized?.error || 'The attendance punch could not be finalized.',
        }, 409, corsHeaders)
      }
      return jsonResponse(finalized as Record<string, unknown>, 200, corsHeaders)
    }

    return jsonResponse({ error: 'Unsupported attendance request' }, 400, corsHeaders)
  } catch (error) {
    const message = error instanceof RequestBodyError
      ? error.message
      : 'The attendance request could not be completed'
    if (error instanceof RequestBodyError) return jsonResponse({ error: message }, error.status, corsHeaders)
    console.error('Zero-login attendance request failed')
    return jsonResponse({ error: message }, 500, corsHeaders)
  }
})
