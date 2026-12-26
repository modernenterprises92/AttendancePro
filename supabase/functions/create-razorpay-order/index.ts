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
  const keyId = Deno.env.get('RAZORPAY_KEY_ID')
  const keySecret = Deno.env.get('RAZORPAY_KEY_SECRET')
  const authorization = request.headers.get('Authorization')
  if (!supabaseUrl || !anonKey || !serviceRoleKey || !keyId || !keySecret) {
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
      body = asObject(JSON.parse(rawBody))
    } catch {
      return jsonResponse({ error: 'A valid JSON object is required' }, 400, cors.headers)
    }
    const companyId = body?.company_id
    const planCode = body?.plan_code
    if (
      typeof companyId !== 'string'
      || !/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(companyId)
      || typeof planCode !== 'string'
      || !/^[A-Z0-9_-]{1,64}$/.test(planCode)
    ) {
      return jsonResponse({ error: 'A valid company_id and plan_code are required' }, 400, cors.headers)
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

    const { data: plan, error: planError } = await admin
      .from('subscription_plans')
      .select('code,pricing_model,monthly_price_minor,per_employee_price_minor,currency,is_active')
      .eq('code', planCode)
      .eq('is_active', true)
      .maybeSingle()
    if (planError) throw planError
    if (!plan) return jsonResponse({ error: 'Subscription plan is not available' }, 404, cors.headers)

    if (!['STARTER_FIXED', 'GROWTH_PER_EMPLOYEE'].includes(plan.code)) {
      return jsonResponse({ error: 'This plan does not create a Razorpay checkout order' }, 400, cors.headers)
    }

    let amountPaise = plan.monthly_price_minor
    if (plan.pricing_model === 'PER_EMPLOYEE') {
      const { count, error: employeeError } = await admin
        .from('employees')
        .select('id', { count: 'exact', head: true })
        .eq('company_id', companyId)
        .eq('employment_status', 'ACTIVE')
      if (employeeError) throw employeeError
      const billableEmployeeCount = Math.max(1, count ?? 0)
      amountPaise = plan.per_employee_price_minor * billableEmployeeCount
    }
    if (!Number.isSafeInteger(amountPaise) || amountPaise < 100) {
      return jsonResponse({ error: 'The plan amount must be at least 100 paise for the current company usage' }, 400, cors.headers)
    }
    const currency = plan.currency
    if (typeof currency !== 'string' || !/^[A-Z]{3}$/.test(currency)) {
      return jsonResponse({ error: 'The selected plan has an invalid currency' }, 500, cors.headers)
    }

    const razorpayResponse = await fetch('https://api.razorpay.com/v1/orders', {
      method: 'POST',
      headers: {
        Authorization: `Basic ${btoa(`${keyId}:${keySecret}`)}`,
        'Content-Type': 'application/json',
      },
      body: JSON.stringify({
        amount: amountPaise,
        currency,
        receipt: crypto.randomUUID(),
        notes: { company_id: companyId, plan_code: plan.code },
      }),
    })
    if (!razorpayResponse.ok) {
      const providerError = await razorpayResponse.text()
      console.error('Razorpay order creation failed', razorpayResponse.status, providerError.slice(0, 1000))
      return jsonResponse({ error: 'Razorpay could not create the payment order' }, 502, cors.headers)
    }
    const order = asObject(await razorpayResponse.json())
    if (
      !order
      || typeof order.id !== 'string'
      || order.amount !== amountPaise
      || order.currency !== currency
    ) {
      console.error('Razorpay returned an invalid order response')
      return jsonResponse({ error: 'Razorpay returned an invalid payment order' }, 502, cors.headers)
    }

    const { error: insertError } = await admin.from('subscription_payment_orders').insert({
      company_id: companyId,
      plan_code: plan.code,
      amount_paise: amountPaise,
      currency,
      razorpay_order_id: order.id,
      status: 'CREATED',
      created_by: userData.user.id,
    })
    if (insertError) throw insertError

    return jsonResponse({
      order_id: order.id,
      amount: amountPaise,
      currency,
      key_id: keyId,
    }, 200, cors.headers)
  } catch (error) {
    console.error('Razorpay order request failed', error)
    return jsonResponse({ error: 'Unable to create the payment order' }, 500, cors.headers)
  }
})
