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
  const thresholdValue = Deno.env.get('FACE_VERIFICATION_MIN_CONFIDENCE')?.trim()
  if (!thresholdValue) return null
  const minimumConfidence = Number(thresholdValue)

  if (!url || !secret || secret.length < 32 || !Number.isFinite(minimumConfidence) || minimumConfidence < 0 || minimumConfidence > 1) {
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

async function verifyResponseSignature(secret: string, rawBody: Uint8Array, signature: string | null) {
  const provided = signature?.match(/^sha256=([0-9a-f]{64})$/i)?.[1]?.toLowerCase()
  if (!provided) throw new FaceProviderError('Face provider response signature is missing or invalid')

  const key = await crypto.subtle.importKey(
    'raw',
    new TextEncoder().encode(secret),
    { name: 'HMAC', hash: 'SHA-256' },
    false,
    ['sign'],
  )
  const digestInput = rawBody.buffer.slice(
    rawBody.byteOffset,
    rawBody.byteOffset + rawBody.byteLength,
  ) as ArrayBuffer
  const digest = new Uint8Array(await crypto.subtle.sign('HMAC', key, digestInput))
  if (!constantTimeEqual(toHex(digest), provided)) {
    throw new FaceProviderError('Face provider response signature did not verify')
  }
}

async function readBoundedBody(response: Response, maxBytes: number) {
  if (!response.body) throw new FaceProviderError('Face provider response body is missing')
  const reader = response.body.getReader()
  const chunks: Uint8Array[] = []
  let totalBytes = 0
  while (true) {
    const { done, value } = await reader.read()
    if (done) break
    totalBytes += value.byteLength
    if (totalBytes > maxBytes) {
      await reader.cancel()
      throw new FaceProviderError('Face provider response exceeds the allowed size')
    }
    chunks.push(value)
  }
  const body = new Uint8Array(totalBytes)
  let offset = 0
  for (const chunk of chunks) {
    body.set(chunk, offset)
    offset += chunk.byteLength
  }
  return body
}

export async function callFaceProvider(
  config: FaceProviderConfig,
  requestBody: Record<string, unknown>,
  challengeId: string,
) {
  const controller = new AbortController()
  const timeout = setTimeout(() => controller.abort(), 15_000)
  const requestBodyBytes = new TextEncoder().encode(JSON.stringify(requestBody))
  if (requestBodyBytes.byteLength > 32_768) {
    clearTimeout(timeout)
    throw new FaceProviderError('Face provider request exceeds the allowed size', 413)
  }

  let response: Response
  let rawBodyBytes: Uint8Array
  try {
    response = await fetch(config.url, {
      method: 'POST',
      headers: {
        Authorization: `Bearer ${config.secret}`,
        'Content-Type': 'application/json',
      },
      body: requestBodyBytes,
      signal: controller.signal,
    })
    if (!response.ok) {
      throw new FaceProviderError(`Face verification provider returned HTTP ${response.status}`)
    }
    const declaredLengthHeader = response.headers.get('Content-Length')
    if (declaredLengthHeader !== null) {
      const declaredLength = Number(declaredLengthHeader)
      if (!Number.isSafeInteger(declaredLength) || declaredLength < 0 || declaredLength > 32_768) {
        throw new FaceProviderError('Face provider response exceeds the allowed size')
      }
    }
    rawBodyBytes = await readBoundedBody(response, 32_768)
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
    rawBodyBytes,
    response.headers.get('X-Face-Provider-Signature'),
  )

  let payload: unknown
  try {
    payload = JSON.parse(new TextDecoder('utf-8', { fatal: true }).decode(rawBodyBytes))
  } catch {
    throw new FaceProviderError('Face verification provider returned invalid UTF-8 JSON')
  }

  if (!payload || typeof payload !== 'object' || Array.isArray(payload)) {
    throw new FaceProviderError('Face verification provider response must be a JSON object')
  }

  const result = payload as Record<string, unknown>
  const issuedAt = typeof result.issued_at === 'string' ? Date.parse(result.issued_at) : Number.NaN
  const timestampIsRfc3339 = typeof result.issued_at === 'string'
    && /^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(?:\.\d{1,9})?(?:Z|[+-]\d{2}:\d{2})$/i.test(result.issued_at)
  const now = Date.now()
  if (
    result.challenge_id !== challengeId ||
    !timestampIsRfc3339 ||
    !Number.isFinite(issuedAt) ||
    issuedAt < now - 120_000 ||
    issuedAt > now + 30_000
  ) {
    throw new FaceProviderError('Face provider response is expired or does not match this request')
  }
  if (typeof result.request_id !== 'string' || !result.request_id.trim() || result.request_id.length > 200) {
    throw new FaceProviderError('Face provider response is missing a valid request ID')
  }

  result.provider_http_status = response.status
  result.provider_response_top_keys = Object.keys(result).sort()
  const nestedKeys: Record<string, string[]> = {}
  for (const key of ['data', 'result']) {
    const nested = result[key]
    if (nested && typeof nested === 'object' && !Array.isArray(nested)) {
      nestedKeys[key] = Object.keys(nested as Record<string, unknown>).sort()
    }
  }
  result.provider_response_nested_keys = nestedKeys
  return result
}
