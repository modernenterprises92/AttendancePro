# Razorpay subscription billing setup

## Configure keys

In the Razorpay Dashboard, create API keys in **Test Mode** first. Configure these Supabase Edge Function secrets:

- `RAZORPAY_KEY_ID` — Razorpay API key ID (`rzp_test_...` in Test Mode).
- `RAZORPAY_KEY_SECRET` — matching Razorpay API key secret.
- `RAZORPAY_WEBHOOK_SECRET` — a strong, independently generated webhook secret; it is not the API key secret.
- `ALLOWED_APP_ORIGINS` — comma-separated exact origins allowed to call the browser-facing functions, for example `https://billing.example.com,http://localhost:5173`.

The order endpoint rejects plan totals below 100 paise. If an API key secret has ever been pasted into a chat, ticket, or source file, revoke it in Razorpay and configure a newly generated key pair instead.

Set them with the Supabase CLI without committing them:

```powershell
supabase secrets set RAZORPAY_KEY_ID=rzp_test_replace_me RAZORPAY_KEY_SECRET=replace_me RAZORPAY_WEBHOOK_SECRET=replace_me ALLOWED_APP_ORIGINS=https://billing.example.com,http://localhost:5173
```

Supabase provides `SUPABASE_URL`, `SUPABASE_ANON_KEY`, and `SUPABASE_SERVICE_ROLE_KEY` to deployed functions. For self-hosted Supabase, provide those server environment variables as well.

Other project Edge Function settings:

- `FACE_VERIFICATION_URL` and `FACE_VERIFICATION_SECRET` — required only when the external face-verification provider is enabled. The URL must use HTTPS and the secret must be at least 32 characters.
- `FACE_VERIFICATION_MIN_CONFIDENCE` — optional threshold from `0` to `1`; defaults to `0.8`.

The Vite frontend build environment requires `VITE_SUPABASE_URL` and `VITE_SUPABASE_ANON_KEY` to connect to Supabase, plus the public Razorpay key ID:

```env
VITE_SUPABASE_URL=https://<project-ref>.supabase.co
VITE_SUPABASE_ANON_KEY=<supabase-publishable-or-anon-key>
VITE_RAZORPAY_KEY_ID=rzp_test_replace_me
```

Set these in the frontend build environment and rebuild/redeploy the frontend. Never put the Supabase service-role key, `RAZORPAY_KEY_SECRET`, or `RAZORPAY_WEBHOOK_SECRET` in a `VITE_` variable, frontend file, or browser-visible environment. The Supabase publishable/anon key and Razorpay key ID are public client keys, not secrets.

## Deploy functions

Apply the database migration, then deploy the three functions:

```powershell
supabase db push
supabase functions deploy create-razorpay-order
supabase functions deploy verify-razorpay-payment
supabase functions deploy razorpay-webhook --no-verify-jwt
```

The webhook function verifies the Razorpay signature itself and intentionally does not require a Supabase user JWT. Do not disable JWT verification on either browser-facing function; each validates the caller session and active company administrator membership.

## Configure the Razorpay webhook

1. In the Razorpay Dashboard, switch to **Test Mode**, then open **Account & Settings → Webhooks** and add a webhook.
2. Set the URL to `https://<project-ref>.supabase.co/functions/v1/razorpay-webhook`.
3. Use a strong webhook secret, then set the exact same value as Supabase's `RAZORPAY_WEBHOOK_SECRET`.
4. Subscribe to `order.paid` and `payment.captured`, save the webhook, and ensure the endpoint is enabled.
5. For production, create the production Razorpay API keys and webhook separately, set the production Supabase secrets and frontend public key, and use the production app origin.

## Test Mode verification

1. Confirm all three Edge Functions are deployed, the database migration is applied, `ALLOWED_APP_ORIGINS` includes the app's exact origin, and the frontend was rebuilt with the Test Mode `VITE_RAZORPAY_KEY_ID`.
2. Sign in as an active `COMPANY_ADMIN` of an active company. Choose an active plan and complete a payment using Razorpay's published Test Mode payment details.
3. Confirm the checkout success message, an order with `PAID` status in Subscription → Payment history, and the expected active plan/subscription end date.
4. Close the browser after the payment and confirm the webhook still changes the order to `PAID` and activates the subscription. Re-deliver the same webhook event and confirm the subscription is not extended a second time.
5. Confirm that a non-admin cannot create or verify an order, a modified payment signature is rejected, and an unpaid/failed checkout does not activate a subscription.

