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

  const message = typeof error?.message === 'string' ? error.message.trim() : ''
  if (/failed to send a request to the edge function/i.test(message)) {
    return "Could not reach the enrollment service. Confirm the Edge Function is deployed and ALLOWED_APP_ORIGINS includes this website's exact origin."
  }

  return message || fallback
}
