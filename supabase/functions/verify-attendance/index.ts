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
  }
}

function hasSecureFaceProvider(providerUrl: string | undefined, providerSecret: string | undefined) {
  if (!providerUrl || !providerSecret) return false
  try {
    return new URL(providerUrl).protocol === 'https:'
  } catch {
    return false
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
    const providerUrl = Deno.env.get('FACE_VERIFICATION_URL')
    const providerSecret = Deno.env.get('FACE_VERIFICATION_SECRET')
    const providerConfigured = hasSecureFaceProvider(providerUrl, providerSecret)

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
    if (body.action === 'capability') {
      return new Response(
        JSON.stringify({ provider_configured: providerConfigured }),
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

    const admin = createClient(supabaseUrl, serviceRoleKey)
    const { data: record, error: recordError } = await admin
      .from('attendance_records')
      .select('id,company_id,employee_id')
      .eq('id', recordId)
      .eq('company_id', companyId)
      .maybeSingle()
    if (recordError || !record) {
      return new Response(JSON.stringify({ error: 'Attendance record not found' }), {
        status: 404,
        headers: { ...corsHeaders, 'Content-Type': 'application/json' },
      })
    }

    const { data: employee } = await admin
      .from('employees')
      .select('id,user_id')
      .eq('id', record.employee_id)
      .maybeSingle()
    if (!employee || employee.user_id !== userData.user.id) {
      return new Response(JSON.stringify({ error: 'Cannot verify another employee' }), {
        status: 403,
        headers: { ...corsHeaders, 'Content-Type': 'application/json' },
      })
    }

    const { data: photo, error: photoError } = await admin
      .from('attendance_photos')
      .select('storage_path')
      .eq('company_id', companyId)
      .eq('attendance_record_id', recordId)
      .eq('storage_path', storagePath)
      .maybeSingle()
    if (photoError || !photo) {
      return new Response(JSON.stringify({ error: 'Verification image is not registered to this attendance record' }), {
        status: 404,
        headers: { ...corsHeaders, 'Content-Type': 'application/json' },
      })
    }

    if (!providerConfigured || !providerUrl || !providerSecret) {
      return new Response(
        JSON.stringify({ verification_status: 'UNAVAILABLE', reason: 'No genuine verification provider configured' }),
        { status: 200, headers: { ...corsHeaders, 'Content-Type': 'application/json' } },
      )
    }

    const signed = await admin.storage
      .from('attendance-verifications')
      .createSignedUrl(storagePath, 60)
    if (signed.error || !signed.data?.signedUrl) {
      return new Response(JSON.stringify({ error: 'Unable to prepare verification image' }), {
        status: 400,
        headers: { ...corsHeaders, 'Content-Type': 'application/json' },
      })
    }

    const providerResponse = await fetch(providerUrl, {
      method: 'POST',
      headers: {
        'Authorization': `Bearer ${providerSecret}`,
        'Content-Type': 'application/json',
      },
      body: JSON.stringify({
        image_url: signed.data.signedUrl,
        employee_id: employee.id,
        attendance_record_id: recordId,
        company_id: companyId,
      }),
    })

    if (!providerResponse.ok) {
      return new Response(JSON.stringify({ error: 'Verification provider rejected request' }), {
        status: 502,
        headers: { ...corsHeaders, 'Content-Type': 'application/json' },
      })
    }

    const providerPayload = await providerResponse.json()
    if (!providerPayload || typeof providerPayload !== 'object') {
      return new Response(JSON.stringify({ error: 'Verification provider returned an invalid response' }), {
        status: 502,
        headers: { ...corsHeaders, 'Content-Type': 'application/json' },
      })
    }
    const identityVerified = providerPayload?.identity_verified === true
    const subjectId =
      typeof providerPayload?.subject_id === 'string' && providerPayload.subject_id.trim()
        ? providerPayload.subject_id.trim()
        : null
    const employeeSubjectId = await admin
      .from('employees')
      .select('biometric_subject_id')
      .eq('id', record.employee_id)
      .eq('company_id', companyId)
      .maybeSingle()
    const enrolledSubjectId = employeeSubjectId.data?.biometric_subject_id ?? null
    const verified =
      providerPayload?.verified === true &&
      identityVerified &&
      subjectId !== null &&
      enrolledSubjectId !== null &&
      subjectId === enrolledSubjectId
    const livenessVerified = providerPayload?.liveness_verified === true
    const confidence =
      typeof providerPayload?.confidence === 'number' && Number.isFinite(providerPayload.confidence)
        ? providerPayload.confidence
        : null
    const verificationStatus = verified && livenessVerified ? 'VERIFIED' : 'FAILED'

    const requestId =
      typeof providerPayload?.request_id === 'string'
        ? providerPayload.request_id
        : null
    const providerModel =
      typeof providerPayload?.model === 'string'
        ? providerPayload.model
        : null

    const { error: verificationUpdateError } = await admin
      .from('attendance_verifications')
      .update({
        provider: 'CONFIGURED_PROVIDER',
        verification_status: verificationStatus,
        confidence,
        liveness_verified: livenessVerified,
        provider_request_id: requestId,
        provider_subject_id: subjectId,
        provider_model: providerModel,
        provider_payload: {
          verified,
          identity_verified: identityVerified,
          subject_id: subjectId,
          liveness_verified: livenessVerified,
          confidence,
          request_id: requestId,
          model: providerModel,
        },
        verified_at: new Date().toISOString(),
      })
      .eq('attendance_record_id', recordId)
      .eq('company_id', companyId)
    if (verificationUpdateError) throw verificationUpdateError

    const { error: attendanceUpdateError } = await admin
      .from('attendance_records')
      .update({
        verified: verificationStatus === 'VERIFIED',
        verification_status: verificationStatus,
        updated_at: new Date().toISOString(),
      })
      .eq('id', recordId)
      .eq('company_id', companyId)
    if (attendanceUpdateError) throw attendanceUpdateError

    return new Response(
      JSON.stringify({ verification_status: verificationStatus, liveness_verified: livenessVerified, confidence }),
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
