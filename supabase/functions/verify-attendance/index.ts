import { createClient } from 'npm:@supabase/supabase-js@2'
import { callFaceProvider, FaceProviderError, getFaceProviderConfig } from '../_shared/faceProvider.ts'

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
  }
}

Deno.serve(async (request) => {
  const corsHeaders = getCorsHeaders(request)
  if (
    (Deno.env.get('ALLOWED_APP_ORIGINS') ?? '').trim() &&
    request.headers.get('Origin') &&
    !corsHeaders['Access-Control-Allow-Origin']
  ) {
    return new Response(JSON.stringify({ error: 'Origin not allowed' }), {
      status: 403,
      headers: { ...corsHeaders, 'Content-Type': 'application/json' },
    })
  }
  if (request.method === 'OPTIONS') {
    return new Response('ok', { headers: corsHeaders })
  }
  if (request.method !== 'POST') {
    return new Response(JSON.stringify({ error: 'Method not allowed' }), {
      status: 405,
      headers: { ...corsHeaders, 'Content-Type': 'application/json' },
    })
  }

  try {
    const supabaseUrl = Deno.env.get('SUPABASE_URL')
    const serviceRoleKey = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')
    const anonKey = Deno.env.get('SUPABASE_ANON_KEY')
    const providerConfig = getFaceProviderConfig()

    if (!supabaseUrl || !serviceRoleKey || !anonKey) {
      return new Response(JSON.stringify({ error: 'Server configuration is missing' }), {
        status: 503,
        headers: { ...corsHeaders, 'Content-Type': 'application/json' },
      })
    }

    const authHeader = request.headers.get('Authorization')
    if (!authHeader) {
      return new Response(JSON.stringify({ error: 'Authentication required' }), {
        status: 401,
        headers: { ...corsHeaders, 'Content-Type': 'application/json' },
      })
    }

    const userClient = createClient(supabaseUrl, anonKey, {
      global: { headers: { Authorization: authHeader } },
    })
    const { data: userData, error: userError } = await userClient.auth.getUser()
    if (userError || !userData.user) {
      return new Response(JSON.stringify({ error: 'Invalid session' }), {
        status: 401,
        headers: { ...corsHeaders, 'Content-Type': 'application/json' },
      })
    }

    const body = await request.json()
    if (!body || typeof body !== 'object' || Array.isArray(body)) {
      return new Response(JSON.stringify({ error: 'A JSON request body is required' }), {
        status: 400,
        headers: { ...corsHeaders, 'Content-Type': 'application/json' },
      })
    }
    const admin = createClient(supabaseUrl, serviceRoleKey)
    if (body.action === 'capability') {
      const companyId = body.company_id
      let employeeEnrolled = false
      if (typeof companyId === 'string') {
        const { data: employee, error: employeeError } = await admin
          .from('employees')
          .select('biometric_enrollment_status,biometric_consent_at,biometric_consent_revoked_at,biometric_deletion_pending')
          .eq('company_id', companyId)
          .eq('user_id', userData.user.id)
          .eq('employment_status', 'ACTIVE')
          .maybeSingle()
        if (employeeError) throw employeeError
        employeeEnrolled = employee?.biometric_enrollment_status === 'ACTIVE'
          && employee.biometric_consent_at !== null
          && employee.biometric_consent_revoked_at === null
          && employee.biometric_deletion_pending === false
      }
      return new Response(
        JSON.stringify({
          provider_configured: Boolean(providerConfig),
          employee_enrolled: employeeEnrolled,
        }),
        { status: 200, headers: { ...corsHeaders, 'Content-Type': 'application/json' } },
      )
    }

    const companyId = body.company_id
    const recordId = body.attendance_record_id
    const storagePath = body.storage_path

    const uuidPattern = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i
    if (
      typeof companyId !== 'string' ||
      typeof recordId !== 'string' ||
      typeof storagePath !== 'string' ||
      !uuidPattern.test(companyId) ||
      !uuidPattern.test(recordId) ||
      !new RegExp(`^${companyId}/${recordId}/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\\.jpg$`, 'i').test(storagePath)
    ) {
      return new Response(JSON.stringify({ error: 'Missing verification parameters' }), {
        status: 400,
        headers: { ...corsHeaders, 'Content-Type': 'application/json' },
      })
    }

    const { data: record, error: recordError } = await admin
      .from('attendance_records')
      .select('id,company_id,employee_id')
      .eq('id', recordId)
      .eq('company_id', companyId)
      .maybeSingle()
    if (recordError || !record) {
      if (recordError) throw recordError
      return new Response(JSON.stringify({ error: 'Attendance record not found' }), {
        status: 404,
        headers: { ...corsHeaders, 'Content-Type': 'application/json' },
      })
    }

    const { data: employee, error: employeeError } = await admin
      .from('employees')
      .select('id,user_id,company_id,employment_status,biometric_subject_id,biometric_enrollment_status,biometric_consent_at,biometric_consent_revoked_at,biometric_deletion_pending')
      .eq('id', record.employee_id)
      .eq('company_id', companyId)
      .maybeSingle()
    if (employeeError) throw employeeError
    if (!employee || employee.user_id !== userData.user.id || employee.employment_status !== 'ACTIVE') {
      return new Response(JSON.stringify({ error: 'Cannot verify another employee' }), {
        status: 403,
        headers: { ...corsHeaders, 'Content-Type': 'application/json' },
      })
    }
    const [membershipResult, companyResult] = await Promise.all([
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
    ])
    if (membershipResult.error) throw membershipResult.error
    if (companyResult.error) throw companyResult.error
    if (!membershipResult.data || companyResult.data?.status !== 'ACTIVE') {
      return new Response(JSON.stringify({ error: 'Active company membership is required' }), {
        status: 403,
        headers: { ...corsHeaders, 'Content-Type': 'application/json' },
      })
    }
    if (
      employee.biometric_enrollment_status !== 'ACTIVE' ||
      !employee.biometric_consent_at ||
      employee.biometric_consent_revoked_at ||
      employee.biometric_deletion_pending ||
      !employee.biometric_subject_id
    ) {
      return new Response(JSON.stringify({ error: 'Active biometric enrollment and consent are required' }), {
        status: 409,
        headers: { ...corsHeaders, 'Content-Type': 'application/json' },
      })
    }

    const { data: photo, error: photoError } = await admin
      .from('attendance_photos')
      .select('id,storage_path')
      .eq('company_id', companyId)
      .eq('attendance_record_id', recordId)
      .eq('storage_path', storagePath)
      .maybeSingle()
    if (photoError) throw photoError
    if (!photo) {
      return new Response(JSON.stringify({ error: 'Verification image is not registered to this attendance record' }), {
        status: 404,
        headers: { ...corsHeaders, 'Content-Type': 'application/json' },
      })
    }

    const verificationId = body.verification_id
    if (verificationId !== undefined && (typeof verificationId !== 'string' || !uuidPattern.test(verificationId))) {
      return new Response(JSON.stringify({ error: 'Invalid verification request ID' }), {
        status: 400,
        headers: { ...corsHeaders, 'Content-Type': 'application/json' },
      })
    }

    let verificationQuery = admin
      .from('attendance_verifications')
      .select('id,verification_status,photo_id,provider_request_id,liveness_verified,confidence')
      .eq('company_id', companyId)
      .eq('attendance_record_id', recordId)
      .eq('photo_id', photo.id)
    if (verificationId) verificationQuery = verificationQuery.eq('id', verificationId)
    const { data: verification, error: verificationQueryError } = await verificationQuery.maybeSingle()
    if (verificationQueryError || !verification) {
      return new Response(JSON.stringify({ error: 'Verification attempt was not found for this selfie' }), {
        status: 404,
        headers: { ...corsHeaders, 'Content-Type': 'application/json' },
      })
    }

    if (['VERIFIED', 'FAILED', 'UNAVAILABLE'].includes(verification.verification_status)) {
      return new Response(
        JSON.stringify({
          verification_id: verification.id,
          verification_status: verification.verification_status,
          liveness_verified: verification.liveness_verified,
          confidence: verification.confidence,
          request_id: verification.provider_request_id,
        }),
        { status: 200, headers: { ...corsHeaders, 'Content-Type': 'application/json' } },
      )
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
      return new Response(JSON.stringify({ error: 'This selfie verification is already in progress or was already processed' }), {
        status: 409,
        headers: { ...corsHeaders, 'Content-Type': 'application/json' },
      })
    }

    const challengeId = crypto.randomUUID()
    const completeAttempt = async (
      status: 'VERIFIED' | 'FAILED' | 'UNAVAILABLE',
      fields: Record<string, unknown> = {},
    ) => {
      const { error: updateError } = await admin
        .from('attendance_verifications')
        .update({
          verification_status: status,
          verified_at: status === 'VERIFIED' ? new Date().toISOString() : null,
          verification_started_at: null,
          ...fields,
        })
        .eq('id', verification.id)
        .eq('company_id', companyId)
      if (updateError) throw updateError

      const { error: attendanceUpdateError } = await admin
        .from('attendance_records')
        .update({
          verified: status === 'VERIFIED',
          verification_status: status,
          updated_at: new Date().toISOString(),
        })
        .eq('id', recordId)
        .eq('company_id', companyId)
      if (attendanceUpdateError) throw attendanceUpdateError

      const { error: auditError } = await admin.from('audit_logs').insert({
        company_id: companyId,
        actor_id: userData.user.id,
        action: `FACE_VERIFICATION_${status}`,
        entity_type: 'attendance_record',
        entity_id: recordId,
        after_state: {
          verification_id: verification.id,
          verification_status: status,
          provider_request_id: fields.provider_request_id ?? null,
          confidence: fields.confidence ?? null,
          liveness_verified: fields.liveness_verified ?? false,
        },
      })
      if (auditError) throw auditError
    }

    if (!providerConfig) {
      await completeAttempt('UNAVAILABLE')
      return new Response(
        JSON.stringify({
          verification_id: verification.id,
          verification_status: 'UNAVAILABLE',
          reason: 'No genuine verification provider configured',
        }),
        { status: 200, headers: { ...corsHeaders, 'Content-Type': 'application/json' } },
      )
    }

    const signed = await admin.storage
      .from('attendance-verifications')
      .createSignedUrl(storagePath, 60)
    if (signed.error || !signed.data?.signedUrl) {
      await completeAttempt('UNAVAILABLE')
      return new Response(JSON.stringify({ error: 'Unable to prepare verification image' }), {
        status: 503,
        headers: { ...corsHeaders, 'Content-Type': 'application/json' },
      })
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
          attendance_record_id: recordId,
          company_id: companyId,
        },
        challengeId,
      )
    } catch (providerError) {
      const unavailable = providerError instanceof FaceProviderError && providerError.status === 504
      await completeAttempt(unavailable ? 'UNAVAILABLE' : 'FAILED')
      const status = providerError instanceof FaceProviderError ? providerError.status : 502
      const message = providerError instanceof Error ? providerError.message : 'Face provider verification failed'
      return new Response(JSON.stringify({
        verification_id: verification.id,
        verification_status: unavailable ? 'UNAVAILABLE' : 'FAILED',
        error: message,
      }), {
        status,
        headers: { ...corsHeaders, 'Content-Type': 'application/json' },
      })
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
    const verificationStatus = verified ? 'VERIFIED' : 'FAILED'
    const providerModel = typeof providerPayload.model === 'string' ? providerPayload.model.slice(0, 100) : null

    await completeAttempt(verificationStatus, {
      provider: 'CONFIGURED_PROVIDER',
      confidence,
      liveness_verified: livenessVerified,
      provider_request_id: providerPayload.request_id,
      provider_subject_id: subjectId,
      provider_model: providerModel,
      provider_payload: {
        verified: providerPayload.verified === true,
        identity_verified: identityVerified,
        subject_id: subjectId,
        liveness_verified: livenessVerified,
        confidence,
        request_id: providerPayload.request_id,
        model: providerModel,
        challenge_id: challengeId,
        issued_at: providerPayload.issued_at,
      },
    })

    return new Response(
      JSON.stringify({
        verification_id: verification.id,
        verification_status: verificationStatus,
        liveness_verified: livenessVerified,
        confidence,
        request_id: providerPayload.request_id,
      }),
      { status: 200, headers: { ...corsHeaders, 'Content-Type': 'application/json' } },
    )
  } catch (error) {
    console.error('Attendance verification failed', error)
    return new Response(JSON.stringify({ error: 'Unable to verify attendance' }), {
      status: 500,
      headers: { ...corsHeaders, 'Content-Type': 'application/json' },
    })
  }
})
