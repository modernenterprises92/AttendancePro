import { createClient } from 'npm:@supabase/supabase-js@2'

Deno.serve(async (request) => {
  if (request.method !== 'POST') {
    return new Response('Method not allowed', { status: 405 })
  }

  const supabaseUrl = Deno.env.get('SUPABASE_URL')
  const serviceRoleKey = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')
  if (!supabaseUrl || !serviceRoleKey) {
    return new Response('Server configuration missing', { status: 503 })
  }

  if (request.headers.get('Authorization') !== `Bearer ${serviceRoleKey}`) {
    return new Response('Authentication required', { status: 401 })
  }

  const admin = createClient(supabaseUrl, serviceRoleKey)
  let deletedCount = 0

  try {
    for (let batch = 0; batch < 5; batch += 1) {
      const { data: expiredPhotos, error: queryError } = await admin
        .from('attendance_photos')
        .select('id,company_id,attendance_record_id,storage_path')
        .lte('retained_until', new Date().toISOString())
        .order('retained_until')
        .limit(100)

      if (queryError) throw queryError
      if (!expiredPhotos?.length) break

      const { error: storageError } = await admin.storage
        .from('attendance-verifications')
        .remove(expiredPhotos.map((photo) => photo.storage_path))
      if (storageError) throw storageError

      const photoIds = expiredPhotos.map((photo) => photo.id)
      const { error: metadataError } = await admin
        .from('attendance_photos')
        .delete()
        .in('id', photoIds)
      if (metadataError) throw metadataError
      deletedCount += expiredPhotos.length

      const records = new Map(
        expiredPhotos.map((photo) => [
          `${photo.company_id}:${photo.attendance_record_id}`,
          { companyId: photo.company_id, recordId: photo.attendance_record_id },
        ]),
      )

      for (const { companyId, recordId } of records.values()) {
        const { data: remainingPhotos, error: remainingError } = await admin
          .from('attendance_photos')
          .select('id')
          .eq('company_id', companyId)
          .eq('attendance_record_id', recordId)
          .gt('retained_until', new Date().toISOString())
          .limit(1)
        if (remainingError) throw remainingError
        if (!remainingPhotos?.length) {
          const { error: verificationError } = await admin
            .from('attendance_verifications')
            .delete()
            .eq('company_id', companyId)
            .eq('attendance_record_id', recordId)
          if (verificationError) throw verificationError
        }

        const { data: latestVerification, error: latestVerificationError } = await admin
          .from('attendance_verifications')
          .select('verification_status')
          .eq('company_id', companyId)
          .eq('attendance_record_id', recordId)
          .order('created_at', { ascending: false })
          .limit(1)
          .maybeSingle()
        if (latestVerificationError) throw latestVerificationError

        const { error: recordError } = await admin
          .from('attendance_records')
          .update({
            verified: latestVerification?.verification_status === 'VERIFIED',
            verification_status: latestVerification?.verification_status ?? 'UNAVAILABLE',
            updated_at: new Date().toISOString(),
          })
          .eq('company_id', companyId)
          .eq('id', recordId)
        if (recordError) throw recordError
      }
    }
  } catch (error) {
    console.error('Attendance verification retention cleanup failed', error)
    return new Response('Retention cleanup failed; see function logs', { status: 500 })
  }

  return Response.json({ deleted_count: deletedCount })
})
