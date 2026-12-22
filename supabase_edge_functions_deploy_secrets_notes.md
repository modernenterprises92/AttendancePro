# Attendance Pro Enterprise — Supabase Edge Functions Deploy & Secrets Notes

* **Project Ref:** `digjmgbhlqfnenkplgoo`
* **Allowed App Origin:** `https://attendance-pro-liard.vercel.app`
* **Shell:** PowerShell

---

## 1. Supabase CLI Login

Terminal mein run karein:

```powershell
npx supabase login
```

Browser open hoga — login confirm karein.

### Alternative: Access Token (Sirf current session ke liye)
Dashboard → **Account Settings → Access Tokens** se token banayein:

```powershell
$env:SUPABASE_ACCESS_TOKEN = "YOUR_PRIVATE_TOKEN"
npx supabase projects list
```

> **Security Note:** Token ko chat, screenshot, Git, ya source code mein kabhi share na karein.

---

## 2. Edge Functions Deploy Karna

Login confirm hone ke baad PowerShell mein run karein:

```powershell
$fns = @(
  "manage-biometric-enrollment",
  "verify-attendance",
  "web-qr-punch",
  "manage-qr-credentials",
  "cleanup-attendance-verifications",
  "delete-attendance-verification",
  "create-razorpay-order",
  "verify-razorpay-payment",
  "razorpay-webhook",
  "google-drive-oauth"
)

foreach ($fn in $fns) {
  Write-Host "Deploying $fn ..." -ForegroundColor Cyan
  npx supabase functions deploy $fn --project-ref digjmgbhlqfnenkplgoo
  if ($LASTEXITCODE -ne 0) { throw "Failed deploying $fn" }
}
```

* **Verification:** Loop bina error ke finish ho aur har function ka deploy status success dikhe.

---

## 3. Edge Functions Secrets Set / Push Karna

### A. Direct CLI se set karna
```powershell
npx supabase secrets set `
  FACE_VERIFICATION_MIN_CONFIDENCE="0.80" `
  ALLOWED_APP_ORIGINS="https://attendance-pro-liard.vercel.app" `
  --project-ref digjmgbhlqfnenkplgoo
```

### B. Repo ke `.env` file se push karna
```powershell
npx supabase secrets set --env-file supabase/Secrets/.env.example --project-ref digjmgbhlqfnenkplgoo
```

### C. Custom path se push karna
*(Note: path mein `destop` likha hai — agar folder ka naam `Desktop` hai to use update kar lein.)*

```powershell
npx supabase secrets set --env-file "F:\destop\Attendance Pro Enterprise\supabase\Secrets\.env.example" --project-ref digjmgbhlqfnenkplgoo
```

---

## 4. Secrets Verify Karna

Values security ke liye hidden rehti hain, sirf key names check honge:

```powershell
npx supabase secrets list --project-ref digjmgbhlqfnenkplgoo
```