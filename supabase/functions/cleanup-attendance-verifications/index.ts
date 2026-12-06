import { createClient } from 'npm:@supabase/supabase-js@2'

Deno.serve(async (request) => {
  if (request.method !== 'POST') {
    return new Response('Method not allowed', { status: 405 })
  }

  const supabaseUrl = Deno.env.get('SUPABASE_URL')
  const serviceRoleKey = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY') ?? Deno.env.get('SERVICE_ROLE_KEY')
  if (!supabaseUrl || !serviceRoleKey) {
    return new Response('Server configuration missing', { status: 503 })
  }

  if (request.headers.get('Authorization') !== `Bearer ${serviceRoleKey}`) {
    return new Response('Authentication required', { status: 401 })
  }

  const admin = createClient(supabaseUrl, serviceRoleKey)
  let deletedCount = 0

  try {
    const { error: attemptExpiryError } = await admin
      .from('attendance_attempts')
      .update({ state: 'EXPIRED' })
      .in('state', ['STARTED', 'VERIFYING', 'VERIFIED'])
      .lte('expires_at', new Date().toISOString())
    if (attemptExpiryError) throw attemptExpiryError

    for (let batch = 0; batch < 5; batch += 1) {
      const { data: expiredPhotos, error: queryError } = await admin
        .from('attendance_photos')
        .select('id,storage_path')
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
    }
  } catch (error) {
    console.error('Attendance verification retention cleanup failed', error)
    return new Response('Retention cleanup failed; see function logs', { status: 500 })
  }

  return Response.json({ deleted_count: deletedCount })
})
