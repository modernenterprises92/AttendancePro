import { createClient } from 'npm:@supabase/supabase-js@2'

const corsHeaders = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type',
}

Deno.serve(async (request) => {
  if (request.method === 'OPTIONS') {
    return new Response('ok', { headers: corsHeaders })
  }

  try {
    const supabaseUrl = Deno.env.get('SUPABASE_URL')
    const serviceRoleKey = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')
    const providerUrl = Deno.env.get('FACE_VERIFICATION_URL')
    const providerSecret = Deno.env.get('FACE_VERIFICATION_SECRET')

    if (!supabaseUrl || !serviceRoleKey) {
      return new Response(
        JSON.stringify({ verification_status: 'UNAVAILABLE', reason: 'Server configuration missing' }),
        { status: 200, headers: { ...corsHeaders, 'Content-Type': 'application/json' } },
      )
    }

    const authHeader = request.headers.get('Authorization')
    if (!authHeader) {
      return new Response(JSON.stringify({ error: 'Authentication required' }), {
        status: 401,
        headers: { ...corsHeaders, 'Content-Type': 'application/json' },
      })
    }

    const userClient = createClient(supabaseUrl, Deno.env.get('SUPABASE_ANON_KEY')!, {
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

    if (!providerUrl || !providerSecret) {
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
      body: JSON.stringify({ image_url: signed.data.signedUrl }),
    })

    if (!providerResponse.ok) {
      return new Response(JSON.stringify({ error: 'Verification provider rejected request' }), {
        status: 502,
        headers: { ...corsHeaders, 'Content-Type': 'application/json' },
      })
    }

    const providerPayload = await providerResponse.json()
    const verified = providerPayload?.verified === true
    const livenessVerified = providerPayload?.liveness_verified === true
    const confidence =
      typeof providerPayload?.confidence === 'number'
        ? providerPayload.confidence
        : null
    const verificationStatus = verified && livenessVerified ? 'VERIFIED' : 'FAILED'

    await admin
      .from('attendance_verifications')
      .update({
        provider: 'CONFIGURED_PROVIDER',
        verification_status: verificationStatus,
        confidence,
        liveness_verified: livenessVerified,
        provider_payload: providerPayload,
        verified_at: new Date().toISOString(),
      })
      .eq('attendance_record_id', recordId)
      .eq('company_id', companyId)

    await admin
      .from('attendance_records')
      .update({
        verified: verificationStatus === 'VERIFIED',
        verification_status: verificationStatus,
        updated_at: new Date().toISOString(),
      })
      .eq('id', recordId)
      .eq('company_id', companyId)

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
