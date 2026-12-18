# Attendance Pro Enterprise: Razorpay Standard Checkout Setup

Yeh guide is project ke React/Vite frontend (Vercel), Supabase Postgres aur Supabase Edge Functions ke liye hai.

> **Security:** Neeche ke saare credentials sirf dummy placeholders hain. Inhe copy karke use na karein. Pehle share kiya gaya Razorpay Key Secret revoke karke Razorpay Dashboard se naya key pair generate karein. Koi bhi API Secret ya Webhook Secret Git, frontend code, chat ya `VITE_` variable mein nahi jaana chahiye.

## Dummy Values, Asli Values Kahan Milengi, Aur Kahan Dalni Hain

Pehle **Test Mode** se setup aur payment test karein. Live Mode keys alag hoti hain aur unse real payment ho sakti hai. Neeche ke dummy values sirf format samjhane ke liye hain—actual setup mein inhe replace karein.

| Setup order | Field / variable | Dummy example | Asli value kahan milegi / kaise banegi | Kahan set karni hai |
|---|---|---|---|---|
| 1 | Supabase Project Ref | `abcdefghijklmnop` | Supabase Dashboard → **Project Settings → General → Reference ID**; project URL `https://abcdefghijklmnop.supabase.co` mein bhi ref dikhta hai | Webhook URL aur `VITE_SUPABASE_URL` banane ke liye |
| 2 | Razorpay Test Key ID | `rzp_test_DEMO123456789` | Razorpay Dashboard mein **Test Mode** chunein → **Account & Settings → API Keys → Generate Key** | Supabase `RAZORPAY_KEY_ID`; frontend `VITE_RAZORPAY_KEY_ID` |
| 3 | Razorpay Test Key Secret | `DEMO_ONLY_replace_with_test_secret` | Usi **Test Mode API Keys** screen par Key ID ke saath milta hai; generate karte waqt hi safely copy/store karein | Sirf Supabase `RAZORPAY_KEY_SECRET` |
| 4 | Webhook URL | `https://abcdefghijklmnop.supabase.co/functions/v1/razorpay-webhook` | Apne Project Ref ke aage `https://` aur aakhir mein `/functions/v1/razorpay-webhook` jodkar banayein | Razorpay Dashboard → **Test Mode → Account & Settings → Webhooks → Add New Webhook** |
| 5 | Webhook Secret | `DEMO_ONLY_replace_with_random_webhook_secret` | Khud password manager se strong random secret generate karein; Razorpay ise aapke liye nahi banata | Razorpay Webhook ke **Secret** field aur Supabase `RAZORPAY_WEBHOOK_SECRET` dono mein same value |
| 6 | Webhook Events | `payment.captured`, `order.paid` | Razorpay Webhook create/edit screen ke **Active Events** list se select karein | Test webhook mein dono tick karein; Live webhook mein bhi dono tick karein |
| 7 | App origin | `https://attendancepro-demo.vercel.app` | Vercel Dashboard → **Project → Deployments** mein deployed site ka domain; local origin aam taur par `http://localhost:5173` hota hai | Supabase `ALLOWED_APP_ORIGINS`; multiple origins comma-separated |
| 8 | `VITE_SUPABASE_URL` | `https://abcdefghijklmnop.supabase.co` | Supabase Dashboard → **Project Settings → API → Project URL** | Local `.env.local` aur Vercel Environment Variables |
| 9 | `VITE_SUPABASE_ANON_KEY` | `<SUPABASE_PUBLIC_ANON_OR_PUBLISHABLE_KEY>` | Supabase Dashboard → **Project Settings → API → Project API keys → anon/publishable** (Dashboard version ke hisaab se label alag ho sakta hai) | Local `.env.local` aur Vercel Environment Variables; yeh public client key hai, RLS enabled rakhein |
| 10 | Razorpay Live Key ID/Secret | `rzp_live_DEMO123456789` / `DEMO_ONLY_replace_with_live_secret` | Account activation/KYC ke baad Razorpay Dashboard ko **Live Mode** par switch karein → **Account & Settings → API Keys → Generate Key** | Live Supabase secrets aur Vercel Production variables; Test credentials se alag rakhein |

### Is project ke liye copy/paste examples

**Local `.env.local`** — project root mein file banayein/edit karein. `<...>` placeholders ko apni values se badlein:

```env
VITE_SUPABASE_URL=https://abcdefghijklmnop.supabase.co
VITE_SUPABASE_ANON_KEY=<SUPABASE_PUBLIC_ANON_OR_PUBLISHABLE_KEY>
VITE_RAZORPAY_KEY_ID=rzp_test_DEMO123456789
```

**Supabase Test Mode secrets** — pehle `supabase link --project-ref YOUR_PROJECT_REF` se sahi project link karein. Phir Test Mode ki actual values se command chalayein:

```powershell
supabase secrets set RAZORPAY_KEY_ID="rzp_test_DEMO123456789" RAZORPAY_KEY_SECRET="DEMO_ONLY_replace_with_test_secret" RAZORPAY_WEBHOOK_SECRET="DEMO_ONLY_replace_with_random_webhook_secret" ALLOWED_APP_ORIGINS="http://localhost:5173,https://attendancepro-demo.vercel.app"
```

**Razorpay Live Mode ke liye:** Razorpay Dashboard mein Test Mode ki jagah Live Mode se nayi Key ID/Secret generate karein; Supabase secrets mein un values ko set karein aur Vercel Production ke `VITE_RAZORPAY_KEY_ID` ko matching Live Key ID se update karke redeploy karein. Live Webhook alag banayein; uska secret Live Supabase project ke `RAZORPAY_WEBHOOK_SECRET` mein exact same hona chahiye. Test aur Live secrets ko same project mein mix na karein.

Vercel variables ka exact section: **Vercel Dashboard → Project → Settings → Environment Variables**. Yahan `VITE_SUPABASE_URL`, `VITE_SUPABASE_ANON_KEY`, `VITE_RAZORPAY_KEY_ID` add karein. Values set/update karne ke baad **Redeploy** karein. Vercel frontend mein `RAZORPAY_KEY_SECRET`, `RAZORPAY_WEBHOOK_SECRET` ya `SUPABASE_SERVICE_ROLE_KEY` kabhi add na karein.

### 1. Razorpay Dashboard (Live Mode) Mein Kya-Kya Generate / Set Karein?

#### A. API Keys (`Account & Settings → API Keys` — Live Mode)

- Live payments lene se pehle Razorpay account activation/KYC complete karein.
- Dashboard mein **Live Mode** select karke nayi API Key generate karein.
- **Dummy Key ID:** `rzp_live_REPLACE_WITH_REAL_KEY_ID`
- **Dummy Key Secret:** `REPLACE_WITH_REAL_KEY_SECRET`
- Razorpay se mili asli Key ID aur Secret hi use karein. Test Mode ki keys alag hoti hain; Test aur Live credentials ko mix na karein.

#### B. Server IP Addresses (`IP Whitelisting` — Agar Screen Par Dikhe)

- **Kahan hai:** Razorpay Dashboard → **Account & Settings → API Keys / IP Whitelisting**.
- Hosted Supabase Edge Functions ke liye agar IP whitelist optional hai, to ise blank/OFF chhodein. Hosted Edge Functions ka outbound IP fixed na ho sakta hai.
- Sirf tab apne dedicated static-IP proxy/server ka static IPv4 add karein jab Razorpay API calls us server se hi jaati hon. `203.0.113.45` documentation ka dummy IP hai; ise apne account mein add na karein.
- Ghar/office computer ka IP ya Vercel frontend ka IP yahan na daalein.

#### C. Webhook (`Account & Settings → Webhooks` — Live Mode)

1. Supabase Dashboard → **Project Settings → General** se apna Project Ref copy karein.
2. Webhook URL:
   `https://YOUR_PROJECT_REF.supabase.co/functions/v1/razorpay-webhook`
3. **Dummy example URL:**
   `https://abcdefghijklmnop.supabase.co/functions/v1/razorpay-webhook`
   `abcdefghijklmnop` ko apne actual Supabase Project Ref se badlein.
4. **Webhook Secret:** Apna strong, random secret banayein. Dummy example: `REPLACE_WITH_A_LONG_RANDOM_WEBHOOK_SECRET`. Yeh Razorpay API Key Secret se alag hai.
5. **Active Events mein sirf ye select karein:**
   - `payment.captured`
   - `order.paid`
6. Webhook ko enabled rakhkar save karein. Webhook Secret ki wahi exact value Supabase ke `RAZORPAY_WEBHOOK_SECRET` mein set karein.

> Pehle Test Mode mein integration check karna recommended hai. Test aur Live Mode ke API keys, webhook configuration aur transactions alag hote hain. Live Mode mein real payments ho sakte hain.

### 2. Supabase Edge Functions Secrets Mein Kya Add Karein?

- **Kahan:** Supabase Dashboard → **Edge Functions → Secrets**, ya neeche diya PowerShell command.
- **Secrets:**
  - `RAZORPAY_KEY_ID` = Razorpay Live Mode ki asli Key ID.
  - `RAZORPAY_KEY_SECRET` = usi Live Mode key pair ka asli Secret.
  - `RAZORPAY_WEBHOOK_SECRET` = Dashboard webhook mein set kiya hua wahi Secret.
  - `ALLOWED_APP_ORIGINS` = frontend ke exact origins, comma-separated.
- **Dummy PowerShell example** (values apne actual values se replace karein):

```powershell
supabase secrets set RAZORPAY_KEY_ID="rzp_live_REPLACE_WITH_REAL_KEY_ID" RAZORPAY_KEY_SECRET="REPLACE_WITH_REAL_KEY_SECRET" RAZORPAY_WEBHOOK_SECRET="REPLACE_WITH_A_LONG_RANDOM_WEBHOOK_SECRET" ALLOWED_APP_ORIGINS="https://attendancepro.vercel.app,http://localhost:5173"
```

- Supabase project link karne ke liye: `supabase link --project-ref YOUR_PROJECT_REF`.
- `ALLOWED_APP_ORIGINS` mein Vercel app ka exact origin aur local development origin add karein. URL mein path ya trailing slash na jodein.
- `SUPABASE_URL`, `SUPABASE_ANON_KEY` aur `SUPABASE_SERVICE_ROLE_KEY` deployed Edge Functions ko Supabase runtime se milte hain. Aam hosted setup mein inhe manually secrets command se set karne ki zaroorat nahi.
- `SUPABASE_SERVICE_ROLE_KEY` bahut sensitive hai. Ise frontend, Vercel ke `VITE_` variables, chat ya Git mein kabhi na rakhein.
- Project ke face verification feature ke `FACE_VERIFICATION_URL`, `FACE_VERIFICATION_SECRET`, `FACE_VERIFICATION_MIN_CONFIDENCE` alag configuration hain; Razorpay setup ke liye unhe badalne ki zaroorat nahi.

### 3. Frontend (`.env.local` aur Vercel Environment Variables) Mein Kya Add Karein?

#### A. Local Development

Project root ki `.env.local` file mein sirf frontend ke values rakhein:

```env
VITE_SUPABASE_URL=https://abcdefghijklmnop.supabase.co
VITE_SUPABASE_ANON_KEY=<YOUR_SUPABASE_PUBLIC_ANON_OR_PUBLISHABLE_KEY>
VITE_RAZORPAY_KEY_ID=rzp_live_REPLACE_WITH_REAL_KEY_ID
```

- `VITE_RAZORPAY_KEY_ID` mein Supabase ke `RAZORPAY_KEY_ID` wali **same Key ID** rakhein.
- Local development ke liye Razorpay Test Mode test kar rahe hon to dono jagah `rzp_test_...` wali **Test Key ID** use karein. Live test ke liye hi dono jagah Live Key ID lagayein.
- `.env.local` ko Git mein commit na karein. Values badalne ke baad Vite dev server restart karein.

#### B. Vercel

Vercel Dashboard → **Project → Settings → Environment Variables** mein ye names add karein:

- `VITE_SUPABASE_URL`
- `VITE_SUPABASE_ANON_KEY`
- `VITE_RAZORPAY_KEY_ID`

In variables ke values sahi Vercel environment—Preview ya Production—ke liye set karein. Save karne ke baad **Redeploy** karein, taaki Vite nayi values ko build mein shamil kare.

> `RAZORPAY_KEY_SECRET`, `RAZORPAY_WEBHOOK_SECRET` aur `SUPABASE_SERVICE_ROLE_KEY` ko Vercel frontend variables ya kisi bhi `VITE_` variable mein **mat** daalein. Razorpay Key ID aur Supabase anon/publishable key public client keys hain; database access RLS se secure rehna chahiye.

### 4. Quick Summary Table (Kahan Kya Jayega)

| Variable / Field Name | Kahan Add Karna Hai | Dummy Value Example | Security Note (Public vs Secret) |
|---|---|---|---|
| `VITE_RAZORPAY_KEY_ID` | Local `.env.local` + Vercel Environment Variables | `rzp_live_REPLACE_WITH_REAL_KEY_ID` | Public Key ID; `RAZORPAY_KEY_ID` ke same |
| `RAZORPAY_KEY_ID` | Supabase Edge Function Secrets + Razorpay API Keys | `rzp_live_REPLACE_WITH_REAL_KEY_ID` | Public identifier; server/frontend par same |
| `RAZORPAY_KEY_SECRET` | Sirf Supabase Edge Function Secrets + Razorpay API Keys | `REPLACE_WITH_REAL_KEY_SECRET` | **Secret**; frontend/Vercel mein nahi |
| `RAZORPAY_WEBHOOK_SECRET` | Supabase Secrets + Razorpay Webhook Secret field | `REPLACE_WITH_A_LONG_RANDOM_WEBHOOK_SECRET` | **Secret**; dono jagah exact same |
| Webhook URL | Razorpay Dashboard → Webhooks | `https://abcdefghijklmnop.supabase.co/functions/v1/razorpay-webhook` | Public endpoint URL; URL mein secret nahi |
| Webhook Events | Razorpay Dashboard → Webhooks | `payment.captured`, `order.paid` | Dono events enable karein |
| `ALLOWED_APP_ORIGINS` | Supabase Edge Function Secrets | `https://attendancepro.vercel.app,http://localhost:5173` | Secret nahi; exact trusted origins |
| `VITE_SUPABASE_URL` | Local `.env.local` + Vercel | `https://abcdefghijklmnop.supabase.co` | Public project URL |
| `VITE_SUPABASE_ANON_KEY` | Local `.env.local` + Vercel | `<YOUR_SUPABASE_PUBLIC_ANON_OR_PUBLISHABLE_KEY>` | Client-side public key; RLS enabled hona chahiye |
| `SUPABASE_SERVICE_ROLE_KEY` | Supabase Edge Functions runtime | Supabase runtime se milta hai | **Highly sensitive**; frontend/Vercel mein kabhi nahi |
| IP Whitelisting | Razorpay API Key settings | Hosted Supabase ke liye blank/OFF | Sirf fixed egress IP ho tab set karein |

### 5. Deployment & Verification Checklist

#### A. Test Mode Se Shuru Karein

1. Razorpay Dashboard ko **Test Mode** par rakhein aur Test Mode API key pair banayein.
2. Supabase Secrets mein Test Mode ki `RAZORPAY_KEY_ID`, matching `RAZORPAY_KEY_SECRET`, alag `RAZORPAY_WEBHOOK_SECRET` aur `ALLOWED_APP_ORIGINS` set karein.
3. Local/Vercel frontend mein bhi Test Mode wali **wahi Key ID** `VITE_RAZORPAY_KEY_ID` ke roop mein set karein.
4. Test Mode webhook URL banayein aur `payment.captured`, `order.paid` events select karein. Webhook Secret Supabase wale secret se match kare.
5. Test payment ke liye [Razorpay Test Card details](https://razorpay.com/docs/payments/payments/test-card-details/) use karein. Test Mode mein real paise charge nahi hote.

#### B. Supabase Project Link, Migration aur Functions Deploy

PowerShell mein project root se:

```powershell
supabase login
supabase link --project-ref YOUR_SUPABASE_PROJECT_REF
supabase db push
supabase functions deploy create-razorpay-order
supabase functions deploy verify-razorpay-payment
supabase functions deploy razorpay-webhook --no-verify-jwt
```

Agar project pehle se linked hai to `supabase link` step dobara chalana zaroori nahi. Webhook function khud Razorpay signature verify karti hai, isliye sirf `razorpay-webhook` ko `--no-verify-jwt` se deploy karein. Browser se invoke hone wale baaki dono functions ka JWT verification on rehna chahiye.

#### C. Checkout Verify Karein

1. Vercel environment variables set karke frontend redeploy karein; local mein `.env.local` badalne par Vite restart karein.
2. Active company ke `COMPANY_ADMIN` account se login karein, Subscription page par active plan chunein aur checkout kholein.
3. Successful Test Mode payment ke baad Payment history mein `PAID` aur subscription usage mein active plan/end date check karein.
4. Browser checkout band karne ke baad bhi webhook order ko `PAID` kare aur subscription activate kare. Razorpay Dashboard se same webhook dobara deliver karke verify karein ki subscription duplicate extend na ho.
5. Razorpay Test Mode UPI QR ko normal UPI app se scan karne par “Unable to verify the QR code” aa sakta hai. Test integration ke liye Test Card flow use karein; QR screenshot mein `random@razorpay` sandbox recipient tha.
6. Test Mode sahi chalne ke baad hi Live Mode ke liye alag **Live** keys/webhook Supabase aur Vercel mein set karein, phir redeploy karein. Live Mode mein real payments ho sakte hain.

#### D. Common Errors

- **`Checkout is not configured`** — Vercel/local frontend mein `VITE_RAZORPAY_KEY_ID` add karein; Vite restart ya Vercel redeploy karein.
- **`The configured Razorpay public key does not match the billing server`** — frontend `VITE_RAZORPAY_KEY_ID` aur Supabase `RAZORPAY_KEY_ID` ko exact same Test ya Live Key ID karein.
- **`Payment service is not configured`** — Supabase `RAZORPAY_KEY_ID` aur `RAZORPAY_KEY_SECRET` secrets check karein.
- **Webhook signature error** — Razorpay Webhook Secret aur Supabase `RAZORPAY_WEBHOOK_SECRET` exact match karein.
- **`permission denied for table subscription_plans`** — `supabase db push` chalakar migration apply karein.
- **Payment captured hai par app mein status pending hai** — Supabase Dashboard → **Edge Functions → Logs** mein `verify-razorpay-payment` aur `razorpay-webhook` logs check karein. Logs share karne se pehle credentials hata dein.
