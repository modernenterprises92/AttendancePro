import { createClient } from 'npm:@supabase/supabase-js@2'

type JsonObject = Record<string, unknown>

function jsonResponse(body: JsonObject, status: number, headers: HeadersInit) {
  return new Response(JSON.stringify(body), {
    status,
    headers: { ...Object.fromEntries(new Headers(headers)), 'Content-Type': 'application/json' },
  })
}

function corsHeaders(request: Request) {
  const allowedOrigins = (Deno.env.get('ALLOWED_APP_ORIGINS') ?? '')
    .split(',')
    .map((origin) => origin.trim())
    .filter(Boolean)
  const origin = request.headers.get('Origin') ?? ''
  return {
    allowed: !origin || allowedOrigins.includes(origin),
    headers: {
      'Access-Control-Allow-Origin': allowedOrigins.includes(origin) ? origin : '',
      'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type',
      'Access-Control-Allow-Methods': 'POST, OPTIONS',
      Vary: 'Origin',
    },
  }
}

function asObject(value: unknown): JsonObject | null {
  return value !== null && typeof value === 'object' && !Array.isArray(value)
    ? value as JsonObject
    : null
}

function constantTimeEqual(left: string, right: string) {
  let difference = left.length ^ right.length
  const length = Math.max(left.length, right.length)
  for (let index = 0; index < length; index += 1) {
    difference |= (left.charCodeAt(index) || 0) ^ (right.charCodeAt(index) || 0)
  }
  return difference === 0
}

async function hmacSha256Hex(secret: string, message: string) {
  const key = await crypto.subtle.importKey(
    'raw',
    new TextEncoder().encode(secret),
    { name: 'HMAC', hash: 'SHA-256' },
    false,
    ['sign'],
  )
  const signature = new Uint8Array(
    await crypto.subtle.sign('HMAC', key, new TextEncoder().encode(message)),
  )
  return Array.from(signature, (byte) => byte.toString(16).padStart(2, '0')).join('')
}

Deno.serve(async (request) => {
  const cors = corsHeaders(request)
  if (request.method === 'OPTIONS') {
    if (!cors.allowed) return jsonResponse({ error: 'Origin not allowed' }, 403, cors.headers)
    return new Response('ok', { headers: cors.headers })
  }
  if (!cors.allowed) return jsonResponse({ error: 'Origin not allowed' }, 403, cors.headers)
  if (request.method !== 'POST') return jsonResponse({ error: 'Method not allowed' }, 405, cors.headers)

  const supabaseUrl = Deno.env.get('SUPABASE_URL')
  const anonKey = Deno.env.get('SUPABASE_ANON_KEY')
  const serviceRoleKey = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY') ?? Deno.env.get('SERVICE_ROLE_KEY')
  const keySecret = Deno.env.get('RAZORPAY_KEY_SECRET')
  const authorization = request.headers.get('Authorization')
  if (!supabaseUrl || !anonKey || !serviceRoleKey || !keySecret) {
    return jsonResponse({ error: 'Payment service is not configured' }, 503, cors.headers)
  }
  if (!authorization) return jsonResponse({ error: 'Authentication required' }, 401, cors.headers)

  try {
    const userClient = createClient(supabaseUrl, anonKey, {
      global: { headers: { Authorization: authorization } },
    })
    const { data: userData, error: userError } = await userClient.auth.getUser()
    if (userError || !userData.user) return jsonResponse({ error: 'Invalid session' }, 401, cors.headers)

    const rawBody = await request.text()
    if (new TextEncoder().encode(rawBody).byteLength > 16_384) {
      return jsonResponse({ error: 'Request body is too large' }, 413, cors.headers)
    }
    let body: JsonObject | null
    try {
      const parsed: unknown = JSON.parse(rawBody)
      body = asObject(parsed)
    } catch {
      return jsonResponse({ error: 'A valid JSON object is required' }, 400, cors.headers)
    }
    const companyId = body?.company_id
    const orderId = body?.razorpay_order_id
    const paymentId = body?.razorpay_payment_id
    const signature = body?.razorpay_signature
    if (
      typeof companyId !== 'string'
      || !/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(companyId)
      || typeof orderId !== 'string'
      || !/^order_[A-Za-z0-9]+$/.test(orderId)
      || typeof paymentId !== 'string'
      || !/^pay_[A-Za-z0-9]+$/.test(paymentId)
      || typeof signature !== 'string'
      || !/^[a-f0-9]{64}$/i.test(signature)
    ) {
      return jsonResponse({ error: 'Valid payment verification details are required' }, 400, cors.headers)
    }

    const admin = createClient(supabaseUrl, serviceRoleKey)
    const { data: membership, error: membershipError } = await admin
      .from('company_members')
      .select('id')
      .eq('company_id', companyId)
      .eq('user_id', userData.user.id)
      .eq('role', 'COMPANY_ADMIN')
      .eq('is_active', true)
      .maybeSingle()
    if (membershipError) throw membershipError
    const { data: company, error: companyError } = await admin
      .from('companies')
      .select('id')
      .eq('id', companyId)
      .eq('status', 'ACTIVE')
      .maybeSingle()
    if (companyError) throw companyError
    if (!membership || !company) return jsonResponse({ error: 'Active company administrator access is required' }, 403, cors.headers)

    const { data: paymentOrder, error: orderError } = await admin
      .from('subscription_payment_orders')
      .select('company_id,plan_code,amount_paise,currency,status,razorpay_payment_id')
      .eq('razorpay_order_id', orderId)
      .eq('company_id', companyId)
      .maybeSingle()
    if (orderError) throw orderError
    if (!paymentOrder) return jsonResponse({ error: 'Payment order not found for this company' }, 404, cors.headers)
    if (!Number.isSafeInteger(paymentOrder.amount_paise) || paymentOrder.amount_paise < 100) {
      return jsonResponse({ error: 'This payment order is below the minimum payable amount' }, 400, cors.headers)
    }

    const expectedSignature = await hmacSha256Hex(keySecret, `${orderId}|${paymentId}`)
    if (!constantTimeEqual(expectedSignature, signature.toLowerCase())) {
      return jsonResponse({ error: 'Payment signature is invalid' }, 400, cors.headers)
    }
    if (
      paymentOrder.razorpay_payment_id
      && paymentOrder.razorpay_payment_id !== paymentId
    ) {
      return jsonResponse({ error: 'Payment order is already associated with another payment' }, 409, cors.headers)
    }

    const razorpayKeyId = Deno.env.get('RAZORPAY_KEY_ID')
    if (!razorpayKeyId) return jsonResponse({ error: 'Payment service is not configured' }, 503, cors.headers)
    const providerResponse = await fetch(`https://api.razorpay.com/v1/payments/${encodeURIComponent(paymentId)}`, {
      headers: { Authorization: `Basic ${btoa(`${razorpayKeyId}:${keySecret}`)}` },
    })
    if (!providerResponse.ok) {
      console.error('Razorpay payment lookup failed', providerResponse.status, (await providerResponse.text()).slice(0, 1000))
      return jsonResponse({ error: 'Razorpay could not confirm the payment' }, 502, cors.headers)
    }
    const providerPayment = asObject(await providerResponse.json())
    if (
      !providerPayment
      || providerPayment.order_id !== orderId
      || providerPayment.amount !== paymentOrder.amount_paise
      || providerPayment.currency !== paymentOrder.currency
      || providerPayment.status !== 'captured'
    ) {
      return jsonResponse({ error: 'Razorpay has not confirmed a captured payment for this order' }, 409, cors.headers)
    }

    const { data: subscriptionId, error: completionError } = await admin.rpc(
      'complete_razorpay_subscription_payment',
      {
        p_razorpay_order_id: orderId,
        p_razorpay_payment_id: paymentId,
        p_company_id: companyId,
        p_plan_code: paymentOrder.plan_code,
        p_razorpay_signature: signature.toLowerCase(),
      },
    )
    if (completionError) throw completionError
    return jsonResponse({ status: 'PAID', subscription_id: subscriptionId }, 200, cors.headers)
  } catch (error) {
    console.error('Razorpay payment verification failed', error)
    return jsonResponse({ error: 'Unable to verify the payment; support can confirm its status' }, 500, cors.headers)
  }
})
