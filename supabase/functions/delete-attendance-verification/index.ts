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

  const headers = { ...corsHeaders, 'Content-Type': 'application/json' }
  if (request.method !== 'POST') {
    return new Response(JSON.stringify({ error: 'Method not allowed' }), { status: 405, headers })
  }

  const supabaseUrl = Deno.env.get('SUPABASE_URL')
  const serviceRoleKey = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')
  const anonKey = Deno.env.get('SUPABASE_ANON_KEY')
  const authorization = request.headers.get('Authorization')
  if (!supabaseUrl || !serviceRoleKey || !anonKey) {
    return new Response(JSON.stringify({ error: 'Server configuration is missing' }), {
      status: 503,
      headers,
    })
  }
  if (!authorization) {
    return new Response(JSON.stringify({ error: 'Server configuration or authentication is missing' }), {
      status: 401,
      headers,
    })
  }

  try {
    const userClient = createClient(supabaseUrl, anonKey, {
      global: { headers: { Authorization: authorization } },
    })
    const { data: userData, error: userError } = await userClient.auth.getUser()
    if (userError || !userData.user) {
      return new Response(JSON.stringify({ error: 'Invalid session' }), { status: 401, headers })
    }

    const body = await request.json()
    const companyId = body.company_id
    const recordId = body.attendance_record_id
    const requestedStoragePath = body.storage_path
    const uuidPattern = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i
    if (
      typeof companyId !== 'string' ||
      typeof recordId !== 'string' ||
      !uuidPattern.test(companyId) ||
      !uuidPattern.test(recordId)
    ) {
      return new Response(JSON.stringify({ error: 'Valid company and attendance record IDs are required' }), {
        status: 400,
        headers,
      })
    }

    const admin = createClient(supabaseUrl, serviceRoleKey)
    const { data: record, error: recordError } = await admin
      .from('attendance_records')
      .select('id,employee_id')
      .eq('id', recordId)
      .eq('company_id', companyId)
      .maybeSingle()
    if (recordError || !record) {
      return new Response(JSON.stringify({ error: 'Attendance record not found' }), { status: 404, headers })
    }

    const { data: employee, error: employeeError } = await admin
      .from('employees')
      .select('id,user_id')
      .eq('id', record.employee_id)
      .eq('company_id', companyId)
      .maybeSingle()
    if (employeeError || employee?.user_id !== userData.user.id) {
      return new Response(JSON.stringify({ error: "Cannot delete another employee's biometric data" }), {
        status: 403,
        headers,
      })
    }

    const prefix = `${companyId}/${recordId}/`
    const safePathPattern = new RegExp(
      `^${companyId}/${recordId}/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\\.jpg$`,
      'i',
    )
    if (requestedStoragePath !== undefined && (
      typeof requestedStoragePath !== 'string' ||
      !requestedStoragePath.startsWith(prefix) ||
      !safePathPattern.test(requestedStoragePath)
    )) {
      return new Response(JSON.stringify({ error: 'Invalid attendance image path' }), {
        status: 400,
        headers,
      })
    }

    let photoQuery = admin
      .from('attendance_photos')
      .select('id,storage_path')
      .eq('company_id', companyId)
      .eq('attendance_record_id', recordId)
    if (requestedStoragePath) photoQuery = photoQuery.eq('storage_path', requestedStoragePath)
    const { data: photos, error: photosError } = await photoQuery
    if (photosError) throw photosError

    if (photos?.some((photo) => !photo.storage_path.startsWith(prefix) || !safePathPattern.test(photo.storage_path))) {
      return new Response(JSON.stringify({ error: 'Stored image path requires administrator review before deletion' }), {
        status: 409,
        headers,
      })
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
      const { error: deletePhotosError } = await admin
        .from('attendance_photos')
        .delete()
        .in('id', photos.map((photo) => photo.id))
      if (deletePhotosError) throw deletePhotosError
    }

    if (!requestedStoragePath) {
      const { error: verificationError } = await admin
        .from('attendance_verifications')
        .delete()
        .eq('company_id', companyId)
        .eq('attendance_record_id', recordId)
      if (verificationError) throw verificationError
    }

    if (!requestedStoragePath || photos?.length) {
      const { data: latestVerification, error: latestVerificationError } = await admin
        .from('attendance_verifications')
        .select('verification_status')
        .eq('company_id', companyId)
        .eq('attendance_record_id', recordId)
        .order('created_at', { ascending: false })
        .limit(1)
        .maybeSingle()
      if (latestVerificationError) throw latestVerificationError
      const { error: attendanceError } = await admin
        .from('attendance_records')
        .update({
          verified: latestVerification?.verification_status === 'VERIFIED',
          verification_status: latestVerification?.verification_status ?? 'UNAVAILABLE',
          updated_at: new Date().toISOString(),
        })
        .eq('company_id', companyId)
        .eq('id', recordId)
      if (attendanceError) throw attendanceError
    }

    const { error: auditError } = await admin.from('audit_logs').insert({
      company_id: companyId,
      actor_id: userData.user.id,
      action: requestedStoragePath ? 'DELETE_BIOMETRIC_UPLOAD' : 'WITHDRAW_BIOMETRIC_CONSENT',
      entity_type: 'attendance_record',
      entity_id: recordId,
      after_state: { deleted_photo_count: pathsToRemove.length },
    })
    if (auditError) throw auditError

    return new Response(JSON.stringify({ deleted_photo_count: pathsToRemove.length }), {
      status: 200,
      headers,
    })
  } catch (error) {
    console.error('Biometric data deletion failed', error)
    return new Response(JSON.stringify({ error: 'Unable to delete biometric data' }), {
      status: 500,
      headers,
    })
  }
})
