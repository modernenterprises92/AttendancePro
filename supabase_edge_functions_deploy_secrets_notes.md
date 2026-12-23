# Attendance Pro Enterprise — Supabase Edge Functions Deploy & Secrets Notes

* **Project Ref:** `digjmgbhlqfnenkplgoo`
* **Allowed App Origin:** `https://attendance-pro-liard.vercel.app`
* **Shell:** PowerShell

> **Current face-provider status:** `FACE_VERIFICATION_URL` is intentionally unset in production. Face enrollment will return “provider unavailable” until a real, verified adapter is available. Do not point it at the current `modern-face-adapter` stub; it does not perform actual face matching or liveness checks.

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
  npx supabase functions deploy $fn --use-api --remote=digjmgbhlqfnenkplgoo
  if ($LASTEXITCODE -ne 0) { throw "Failed deploying $fn" }
}
```

* **Verification:** Loop bina error ke finish ho aur har function ka deploy status success dikhe.

---

## 3. Edge Functions Secrets Set / Push Karna

### A. Direct CLI se set karna
```powershell
npx supabase secrets set `
  ALLOWED_APP_ORIGINS="https://attendance-pro-liard.vercel.app" `
  --remote=digjmgbhlqfnenkplgoo
```

`FACE_VERIFICATION_URL` tab tak set na karein jab tak real provider/adapter verify na ho. Threshold ko sirf policy ke mutabiq badlein.

### B. Private env file se push karna

```powershell
npx supabase secrets set --env-file .\supabase\Secrets\secrets.env --remote=digjmgbhlqfnenkplgoo
```

`secrets.env` private local file hai: ismein sirf real values rakhein, ise Git/chat/screenshots mein share na karein. `.env.example` sirf placeholders ka template hai—use kabhi deploy na karein.

### C. Custom path se push karna

```powershell
npx supabase secrets set --env-file "F:\destop\Attendance Pro Enterprise\supabase\Secrets\.env.example" --remote=digjmgbhlqfnenkplgoo

```

---

## 4. Secrets Verify Karna

Values security ke liye hidden rehti hain, sirf key names check honge:

```powershell
npx supabase secrets list --remote=digjmgbhlqfnenkplgoo
```