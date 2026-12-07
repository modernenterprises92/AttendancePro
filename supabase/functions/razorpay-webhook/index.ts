import { createClient } from 'npm:@supabase/supabase-js@2'

type JsonObject = Record<string, unknown>

function jsonResponse(body: JsonObject, status: number) {
  return new Response(JSON.stringify(body), {
    status,
    headers: { 'Content-Type': 'application/json' },
  })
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

function stringValue(value: unknown) {
  return typeof value === 'string' ? value : null
}

Deno.serve(async (request) => {
  if (request.method !== 'POST') return jsonResponse({ error: 'Method not allowed' }, 405)

  const supabaseUrl = Deno.env.get('SUPABASE_URL')
  const serviceRoleKey = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY') ?? Deno.env.get('SERVICE_ROLE_KEY')
  const keyId = Deno.env.get('RAZORPAY_KEY_ID')
  const keySecret = Deno.env.get('RAZORPAY_KEY_SECRET')
  const webhookSecret = Deno.env.get('RAZORPAY_WEBHOOK_SECRET')
  if (!supabaseUrl || !serviceRoleKey || !keyId || !keySecret || !webhookSecret) {
    return jsonResponse({ error: 'Webhook service is not configured' }, 503)
  }

  try {
    const rawBody = await request.text()
    if (new TextEncoder().encode(rawBody).byteLength > 1_048_576) {
      return jsonResponse({ error: 'Request body is too large' }, 413)
    }
    const signature = request.headers.get('X-Razorpay-Signature')
    if (!signature || !/^[a-f0-9]{64}$/i.test(signature)) {
      return jsonResponse({ error: 'Invalid webhook signature' }, 400)
    }
    const expectedSignature = await hmacSha256Hex(webhookSecret, rawBody)
    if (!constantTimeEqual(expectedSignature, signature.toLowerCase())) {
      return jsonResponse({ error: 'Invalid webhook signature' }, 400)
    }

    let event: JsonObject | null
    try {
      event = asObject(JSON.parse(rawBody))
    } catch {
      return jsonResponse({ error: 'Invalid webhook payload' }, 400)
    }
    const eventName = stringValue(event?.event)
    if (eventName !== 'order.paid' && eventName !== 'payment.captured') {
      return jsonResponse({ received: true, ignored: true }, 200)
    }

    const payload = asObject(event?.payload)
    const orderEntity = asObject(asObject(payload?.order)?.entity)
    const paymentEntity = asObject(asObject(payload?.payment)?.entity)
    const orderId = stringValue(orderEntity?.id) ?? stringValue(paymentEntity?.order_id)
    const paymentId = stringValue(paymentEntity?.id)
    let notes = asObject(orderEntity?.notes) ?? asObject(paymentEntity?.notes)
    if (!orderId || !paymentId) return jsonResponse({ error: 'Webhook payment details are incomplete' }, 400)

    const admin = createClient(supabaseUrl, serviceRoleKey)
    const { data: paymentOrder, error: lookupError } = await admin
      .from('subscription_payment_orders')
      .select('company_id,plan_code,amount_paise,currency')
      .eq('razorpay_order_id', orderId)
      .maybeSingle()
    if (lookupError) throw lookupError
    if (!paymentOrder) {
      console.error('Razorpay webhook order was not found', orderId)
      return jsonResponse({ error: 'Payment order was not found' }, 404)
    }

    if (!notes?.company_id || !notes?.plan_code) {
      const providerResponse = await fetch(
        `https://api.razorpay.com/v1/orders/${encodeURIComponent(orderId)}`,
        { headers: { Authorization: `Basic ${btoa(`${keyId}:${keySecret}`)}` } },
      )
      if (!providerResponse.ok) {
        console.error('Razorpay order lookup failed for webhook', providerResponse.status)
        return jsonResponse({ error: 'Unable to resolve payment order notes' }, 502)
      }
      const providerOrder = asObject(await providerResponse.json())
      notes = asObject(providerOrder?.notes)
    }

    const notesCompanyId = stringValue(notes?.company_id)
    const notesPlanCode = stringValue(notes?.plan_code)
    if (
      notesCompanyId !== paymentOrder.company_id
      || notesPlanCode !== paymentOrder.plan_code
      || paymentEntity?.amount !== paymentOrder.amount_paise
      || paymentEntity?.currency !== paymentOrder.currency
    ) {
      console.error('Razorpay webhook details did not match the stored order', orderId)
      return jsonResponse({ error: 'Webhook payment does not match the stored order' }, 400)
    }

    const { data: subscriptionId, error: completionError } = await admin.rpc(
      'complete_razorpay_subscription_payment',
      {
        p_razorpay_order_id: orderId,
        p_razorpay_payment_id: paymentId,
        p_company_id: notesCompanyId,
        p_plan_code: notesPlanCode,
        p_razorpay_signature: null,
      },
    )
    if (completionError) throw completionError
    return jsonResponse({ received: true, status: 'PAID', subscription_id: subscriptionId }, 200)
  } catch (error) {
    console.error('Razorpay webhook processing failed', error)
    return jsonResponse({ error: 'Webhook processing failed' }, 500)
  }
})
