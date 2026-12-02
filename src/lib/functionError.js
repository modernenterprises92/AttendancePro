export async function getSupabaseFunctionErrorMessage(error, fallback = 'Edge Function request failed.') {
  if (error?.context instanceof Response) {
    try {
      const body = await error.context.clone().json()
      if (typeof body?.error === 'string' && body.error.trim()) return body.error
      if (typeof body?.message === 'string' && body.message.trim()) return body.message
    } catch {
      // Non-JSON responses fall back to the Supabase SDK error message.
    }
  }

  return typeof error?.message === 'string' && error.message.trim()
    ? error.message
    : fallback
}
