export type FaceProviderConfig = {
  url: string
  secret: string
  minimumConfidence: number
}

export class FaceProviderError extends Error {
  status: number

  constructor(message: string, status = 502) {
    super(message)
    this.name = 'FaceProviderError'
    this.status = status
  }
}

export function getFaceProviderConfig(): FaceProviderConfig | null {
  const url = Deno.env.get('FACE_VERIFICATION_URL')
  const secret = Deno.env.get('FACE_VERIFICATION_SECRET')
  const thresholdValue = Deno.env.get('FACE_VERIFICATION_MIN_CONFIDENCE') ?? '0.8'
  const minimumConfidence = Number(thresholdValue)

  if (!url || !secret || !Number.isFinite(minimumConfidence) || minimumConfidence < 0 || minimumConfidence > 1) {
    return null
  }

  try {
    if (new URL(url).protocol !== 'https:') return null
  } catch {
    return null
  }

  return { url, secret, minimumConfidence }
}

function toHex(bytes: Uint8Array) {
  return Array.from(bytes, (byte) => byte.toString(16).padStart(2, '0')).join('')
}

function constantTimeEqual(left: string, right: string) {
  if (left.length !== right.length) return false
  let mismatch = 0
  for (let index = 0; index < left.length; index += 1) {
    mismatch |= left.charCodeAt(index) ^ right.charCodeAt(index)
  }
  return mismatch === 0
}

async function verifyResponseSignature(secret: string, rawBody: string, signature: string | null) {
  const provided = signature?.match(/^sha256=([0-9a-f]{64})$/i)?.[1]?.toLowerCase()
  if (!provided) throw new FaceProviderError('Face provider response signature is missing or invalid')

  const key = await crypto.subtle.importKey(
    'raw',
    new TextEncoder().encode(secret),
    { name: 'HMAC', hash: 'SHA-256' },
    false,
    ['sign'],
  )
  const digest = new Uint8Array(await crypto.subtle.sign('HMAC', key, new TextEncoder().encode(rawBody)))
  if (!constantTimeEqual(toHex(digest), provided)) {
    throw new FaceProviderError('Face provider response signature did not verify')
  }
}

async function readBoundedBody(response: Response, maxBytes: number) {
  if (!response.body) throw new FaceProviderError('Face provider response body is missing')
  const reader = response.body.getReader()
  const decoder = new TextDecoder()
  let totalBytes = 0
  let body = ''
  while (true) {
    const { done, value } = await reader.read()
    if (done) break
    totalBytes += value.byteLength
    if (totalBytes > maxBytes) {
      await reader.cancel()
      throw new FaceProviderError('Face provider response exceeds the allowed size')
    }
    body += decoder.decode(value, { stream: true })
  }
  return body + decoder.decode()
}

export async function callFaceProvider(
  config: FaceProviderConfig,
  requestBody: Record<string, unknown>,
  challengeId: string,
) {
  const controller = new AbortController()
  const timeout = setTimeout(() => controller.abort(), 15_000)

  let response: Response
  let rawBody: string
  try {
    response = await fetch(config.url, {
      method: 'POST',
      headers: {
        Authorization: `Bearer ${config.secret}`,
        'Content-Type': 'application/json',
      },
      body: JSON.stringify(requestBody),
      signal: controller.signal,
    })
    if (!response.ok) {
      throw new FaceProviderError(`Face verification provider returned HTTP ${response.status}`)
    }
    const declaredLength = Number(response.headers.get('Content-Length') ?? 0)
    if (declaredLength > 32_768) {
      throw new FaceProviderError('Face provider response exceeds the allowed size')
    }
    rawBody = await readBoundedBody(response, 32_768)
  } catch (error) {
    if (controller.signal.aborted) {
      throw new FaceProviderError('Face verification provider timed out', 504)
    }
    if (error instanceof FaceProviderError) throw error
    throw new FaceProviderError('Unable to connect to the face verification provider', 502)
  } finally {
    clearTimeout(timeout)
  }

  await verifyResponseSignature(
    config.secret,
    rawBody,
    response.headers.get('X-Face-Provider-Signature'),
  )

  let payload: unknown
  try {
    payload = JSON.parse(rawBody)
  } catch {
    throw new FaceProviderError('Face verification provider returned invalid JSON')
  }

  if (!payload || typeof payload !== 'object' || Array.isArray(payload)) {
    throw new FaceProviderError('Face verification provider response must be a JSON object')
  }

  const result = payload as Record<string, unknown>
  const issuedAt = typeof result.issued_at === 'string' ? Date.parse(result.issued_at) : Number.NaN
  const age = Date.now() - issuedAt
  if (result.challenge_id !== challengeId || !Number.isFinite(issuedAt) || age < -30_000 || age > 120_000) {
    throw new FaceProviderError('Face provider response is expired or does not match this request')
  }
  if (typeof result.request_id !== 'string' || !result.request_id.trim() || result.request_id.length > 200) {
    throw new FaceProviderError('Face provider response is missing a valid request ID')
  }

  return result
}
