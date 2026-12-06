export async function getSupabaseFunctionErrorDetails(error) {
  if (!(error?.context instanceof Response)) return null
  try {
    const body = await error.context.clone().json()
    return body && typeof body === 'object' && !Array.isArray(body) ? body : null
  } catch {
    return null
  }
}

export async function getSupabaseFunctionErrorMessage(error, fallback = 'Edge Function request failed.') {
  const body = await getSupabaseFunctionErrorDetails(error)
  if (typeof body?.error === 'string' && body.error.trim()) return body.error
  if (typeof body?.message === 'string' && body.message.trim()) return body.message

  const message = typeof error?.message === 'string' ? error.message.trim() : ''
  if (/failed to send a request to the edge function/i.test(message)) {
    return "Could not reach the biometric service. Confirm the Edge Function is deployed and ALLOWED_APP_ORIGINS includes this website's exact origin."
  }
  if (/non-2xx status code/i.test(message)) {
    return 'The biometric service returned an error without details. Confirm the latest Edge Function is deployed and check its Supabase function logs.'
  }

  return message || fallback
}
