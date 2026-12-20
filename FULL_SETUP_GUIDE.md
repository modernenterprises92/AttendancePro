# Attendance Pro Enterprise - Full Setup Guide

Yeh guide is repository ke React/Vite PWA, Supabase Auth/Postgres/RLS/Edge Functions aur Vercel deployment ke liye hai. Google sign-in aur Google Drive connection alag integrations hain. Optional biometric verification aur Razorpay billing ke setup links bhi neeche diye hain.

## 1. Zaroori cheezein

- Git aur Node.js ka supported LTS version
- Supabase account/project
- Vercel account, agar website production mein host karni hai
- Google Cloud project, agar Google sign-in ya Drive connection enable karna hai
- Razorpay account, sirf online subscription payment ke liye
- Face-provider/adapter endpoint, sirf Selfie + GPS verification ke liye

Project root par PowerShell terminal kholen. Commands repository root se chalayein.

## 2. Local frontend setup

```powershell
npm install
Copy-Item .env.example .env.local
```

`.env.local` mein selected Supabase project ki **public** values set karein:

```env
VITE_SUPABASE_URL=https://YOUR_PROJECT_REF.supabase.co
VITE_SUPABASE_ANON_KEY=YOUR_PUBLIC_ANON_OR_PUBLISHABLE_KEY
```

Supabase Dashboard mein Project URL aur public anon/publishable key **Project Settings > API** par milti hain. Local dev mein Razorpay checkout test karna ho to `VITE_RAZORPAY_KEY_ID` bhi set karein.

```powershell
npm run dev
```

Vite ka diya URL (aam taur par `http://localhost:5173`) kholen. `.env.local` ko Git mein commit na karein. `VITE_` variables browser bundle mein dikh sakti hain; inmein kabhi service-role key, OAuth client secret, provider secret, ya payment secret na rakhein.

## 3. Supabase project aur database

1. Supabase mein project banayein. Project Reference, Project URL aur public key note karein; database password ko password manager mein rakhein.
2. `supabase/config.jsonc` PostgreSQL major version `17` configure karta hai; hosted target compatible hona chahiye.
3. CLI login karke sahi project link karein aur migration history/dry-run inspect karein:

```powershell
npx supabase login
npx supabase link --project-ref YOUR_PROJECT_REF
npx supabase migration list --remote
npx supabase db push --dry-run
```

Dry-run mein sahi project aur expected pending migration list verify karein. Is repository mein migration files badalti rehti hain; count ya ek fixed “latest migration” assume na karein. Naye empty project par sab pending ordered migrations ek hi `db push` se apply hoti hain—har `.sql` file ko alag manually run karna zaroori nahi:

```powershell
npx supabase db push
```

`db push` schema, grants, RLS policies, RPCs, storage policies aur migration history update karta hai; purane employees, Auth users, attendance ya payroll data copy nahi karta. Agar migration list/dry-run duplicate version, schema mismatch, ya unexpected pending migration report kare, apply rok kar history reconcile karein. Existing project par bina review `migration repair`, `--include-all`, purane `master*.sql` bundles, ya reset na chalayein.

**Cloud/production database par `npx supabase db reset` kabhi na chalayein.** Yeh local development ke liye hai aur data mita sakta hai.

### Optional: local Supabase

Docker Desktop available ho to local Supabase start karein:

```powershell
npx supabase start
npx supabase db reset --no-seed
npx supabase status
```

`--no-seed` is project mein configured seed file maujood na hone par seed-file error se bachata hai. Local-only `db reset` local database ko migrations se dobara banata hai. `supabase status` se local API URL aur anon key lekar `.env.local` mein set karein. Kaam ke baad:

```powershell
npx supabase stop
```

## 4. Supabase Auth aur Google sign-in

App email/password aur Google sign-in support karti hai.

### Email sign-in

- Supabase **Authentication > Providers > Email** mein email provider aur confirmation requirement review karein.
- Production signup confirmation/password-reset ke liye reliable SMTP/email delivery configure karke test karein.
- Supabase **Authentication > URL Configuration** mein Site URL production app origin set karein. Redirect URLs mein production aur local app allowlist karein, misal:

```text
https://YOUR_APP_DOMAIN/**
http://localhost:5173/**
```

### Google sign-in (app login)

1. Google Cloud Console mein OAuth consent/app branding configure karein. Testing mode mein apne test Google accounts ko Test users mein add karein.
2. **Web application** OAuth client banayein. Authorized redirect URI mein Supabase Auth callback add karein:

```text
https://YOUR_PROJECT_REF.supabase.co/auth/v1/callback
```

3. Supabase **Authentication > Providers > Google** mein provider enable karke isi client ka Client ID aur Client Secret set karein.
4. Google Cloud consent ke baad local aur production app par login/signup test karein. `redirect_uri_mismatch` aaye to Google callback URI aur Supabase project reference exact match karein.

Google sign-in Client Secret sirf Supabase Auth provider settings mein rahe; Vercel/frontend mein nahi.

## 5. Pehla Super Admin

1. Supabase Auth mein trusted admin account create karein (email/password se ya Google sign-in se) aur us email se kam-se-kam ek baar login karein.
2. `supabase/setup_initial_super_admin.sql` ki local copy kholen. Script mein maujood example email ko apne isi verified Auth user ke email se badlein.
3. Supabase Dashboard > **SQL Editor** mein reviewed script ko target project par ek baar run karein.
4. Result mein apna account aur `SUPER_ADMIN` role verify karein.

Script Auth user pehle se na ho to error degi. Apna personal email change source file mein commit na karein. Yeh one-time role setup normal migrations ka hissa nahi hai; `npx supabase db push` ise nahi chalata. Company Admin, Manager aur Employee access ke liye company/member setup alag hota hai.

## 6. Supabase Edge Functions aur secrets

Frontend se use hone wali functions ko wahi project reference dekar deploy karein. Jo optional integration use nahi hoti, uski function/secrets ko enable karna zaroori nahi.

### Attendance/biometric functions

```powershell
npx supabase functions deploy verify-attendance --project-ref YOUR_PROJECT_REF
npx supabase functions deploy manage-biometric-enrollment --project-ref YOUR_PROJECT_REF
npx supabase functions deploy delete-attendance-verification --project-ref YOUR_PROJECT_REF
npx supabase functions deploy cleanup-attendance-verifications --project-ref YOUR_PROJECT_REF
```

`cleanup-attendance-verifications` ke liye optional trusted scheduler configure karke server-side service-role JWT ke saath daily invoke karein. Service-role key ko scheduler ke secret store mein rakhein, URL/query string ya browser mein nahi.

Browser se call hone wali functions ke liye Supabase Edge Function secrets mein `ALLOWED_APP_ORIGINS` ke exact trusted origins set karein (comma-separated, path/trailing slash ke baghair). Hosted Supabase runtime `SUPABASE_URL`, `SUPABASE_ANON_KEY`, aur service-role credential provide karta hai; project ke runtime secrets verify karein.

### Optional: face provider

Selfie + GPS face mode tabhi enable karein jab trusted provider adapter/API `enroll`, `verify`, aur `delete` contract, response signature, liveness, retention aur privacy requirements poori kare. Supabase Edge Function secrets mein `FACE_VERIFICATION_URL`, `FACE_VERIFICATION_SECRET`, aur optional `FACE_VERIFICATION_MIN_CONFIDENCE` set karein. Inhe `VITE_` variables mein kabhi na rakhein. Contract/deployment detail [BIOMETRIC_PROVIDER_SETUP.md](./BIOMETRIC_PROVIDER_SETUP.md) mein hai.

### Optional: Razorpay billing

Pehle Razorpay Test Mode use karein. Supabase Edge Function secrets mein `RAZORPAY_KEY_ID`, `RAZORPAY_KEY_SECRET`, `RAZORPAY_WEBHOOK_SECRET` aur required `ALLOWED_APP_ORIGINS` configure karein. Frontend/Vercel mein sirf matching public `VITE_RAZORPAY_KEY_ID` rakhein.

```powershell
npx supabase functions deploy create-razorpay-order --project-ref YOUR_PROJECT_REF
npx supabase functions deploy verify-razorpay-payment --project-ref YOUR_PROJECT_REF
npx supabase functions deploy razorpay-webhook --project-ref YOUR_PROJECT_REF --no-verify-jwt
```

Webhook function apni Razorpay signature verify karti hai. Webhook ke liye hi gateway JWT verification off karein. Test/live credentials ko mix na karein; [RAZORPAY_BILLING_SETUP.md](./RAZORPAY_BILLING_SETUP.md) mein webhook aur Test Mode steps dekhein.

## 7. Optional: Google Drive connection

Google Drive connection app ke Google sign-in se alag OAuth flow hai. Current feature Super Admin ko Drive connect, test aur disconnect karne deta hai; yeh **database backup create/schedule/restore nahi karta**.

1. Google Cloud mein Google Drive API enable karein aur OAuth Web client banayein.
2. Authorized redirect URI mein yeh project-specific callback add karein:

```text
https://YOUR_PROJECT_REF.supabase.co/functions/v1/google-drive-oauth
```

3. Supabase migration `20261210000100_google_drive_connection.sql` current project history ke mutabik apply hui ho, yeh verify karein. Fresh project ke liye migration list/dry-run review karke normal `npx supabase db push` use karein.
4. Supabase **Edge Functions > Secrets** mein `GOOGLE_CLIENT_ID`, `GOOGLE_CLIENT_SECRET`, `GOOGLE_REDIRECT_URI`, `GOOGLE_TOKEN_ENCRYPTION_KEY` (32 random bytes ka Base64), aur `ALLOWED_APP_ORIGINS` set karein. Is key ka kaam Google OAuth refresh token ko database mein store karne se pehle encrypt karna aur baad mein server par decrypt karna hai; yeh Google password ya Drive access credential nahi hai. Key Google se nahi milti; ise securely generate karein:

```powershell
$bytes = New-Object byte[] 32
$rng = [System.Security.Cryptography.RandomNumberGenerator]::Create()
try {
    $rng.GetBytes($bytes)
    [Convert]::ToBase64String($bytes)
} finally {
    $rng.Dispose()
}
```

PowerShell output ek Base64 value hogi. Supabase Dashboard mein **Edge Functions > Secrets > Add new secret** kholkar name `GOOGLE_TOKEN_ENCRYPTION_KEY` aur value mein yeh output paste karein. Key ko chat/source control mein share na karein; securely backup rakhein. Baad mein key badalne par pehle se stored Google refresh token decrypt nahi hoga aur Drive ko dobara connect karna padega.
5. Google Drive function ko callback GET ke liye gateway JWT check ke baghair deploy karein:

```powershell
npx supabase functions deploy google-drive-oauth --project-ref YOUR_PROJECT_REF --no-verify-jwt
```

6. Super Admin **Platform administration > Backup settings** mein **Connect Google Drive** aur **Test Connection** verify kare. POST actions function ke andar user session aur `SUPER_ADMIN` role check karti hain.

Refresh token Supabase mein encrypted rehta hai. Google OAuth secrets aur encryption key browser/Vercel `VITE_` variables mein nahi jaate. Exact setup/key-generation steps [GOOGLE_DRIVE_SETUP.md](./GOOGLE_DRIVE_SETUP.md) mein hain.

## 8. Vercel production deploy

1. Git repository Vercel mein import karein. Vite settings: build command `npm run build`, output folder `dist`. Repository ka `vercel.json` React Router SPA routes ke rewrites set karta hai.
2. Vercel **Project > Settings > Environment Variables** mein Production ke liye set karein:

| Variable | Value |
|---|---|
| `VITE_SUPABASE_URL` | Supabase Project URL |
| `VITE_SUPABASE_ANON_KEY` | Public anon/publishable key |
| `VITE_RAZORPAY_KEY_ID` | Sirf Razorpay checkout use karne par matching public Test/Live Key ID |

3. Deploy karke production domain note karein.
4. Supabase Auth Site URL/Redirect URLs aur Google sign-in OAuth app origins ko naye Vercel domain ke mutabik update karein.
5. Edge Function `ALLOWED_APP_ORIGINS` mein bhi exact production origin add karein. Optional preview/local origin sirf tab rakhein jab trusted ho.
6. Vercel variables badalne ke baad redeploy karein.

Vercel/frontend environment mein kabhi `SUPABASE_SERVICE_ROLE_KEY`, Google OAuth Client Secret, `GOOGLE_TOKEN_ENCRYPTION_KEY`, face-provider secret, Razorpay API secret ya webhook secret na rakhein.

## 9. Final verification checklist

- [ ] `.env.local` mein sahi Supabase project URL aur public key hain; file Git mein nahi.
- [ ] Sahi Supabase project linked hai, migration list aur dry-run reviewed hain, aur expected migrations apply hui hain.
- [ ] Auth Site URL/redirect allowlist production domain se match karte hain.
- [ ] Email login/reset aur Google sign-in (agar enabled) test hue hain.
- [ ] Initial Super Admin role (agar zaroorat hai) SQL Editor output se verify hua hai.
- [ ] Sirf required Edge Functions deploy hain; secrets server-side configure hain.
- [ ] Vercel build, login, reset route, protected app routes aur direct refresh test hue hain.
- [ ] Biometric, Drive aur Razorpay integrations ko staging/Test Mode mein separately test kiya hai.
- [ ] Existing data chahiye ho to backup/restore/data migration alag plan aur record-count checks ke saath hui hai. Migrations business data copy nahi karti.

Local quality checks:

```powershell
npm run lint
npm run build
```

Existing Supabase project ka ownership/access switch kar rahe hon to [SUPABASE_ACCOUNT_SWITCH_GUIDE.md](./SUPABASE_ACCOUNT_SWITCH_GUIDE.md) follow karein; existing production project ko bina backup/history review reset na karein.
