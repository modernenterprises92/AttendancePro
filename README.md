# Attendance Pro Enterprise

Yeh attendance aur HR app hai. Website Vercel par chalegi; login aur database Supabase se aayenge.

[User manual](./USER_MANUAL.md)  
[UI and feature audit (Hindi)](./AUDIT_REPORT_HI.md)

## Latest UI revision

- Authenticated app pages now share a responsive sidebar and top navigation.
- Dashboard has been reorganized into a role-aware workspace overview.
- Mobile navigation and active-company selector are included.
- Company application page now uses the shared app header instead of a duplicate sign-out header.
- See `AUDIT_REPORT_HI.md` for the files changed and the remaining feature gaps.

**Verification note:** The face-attendance implementation is source-only and has not been deployed. Build/lint and test results for this revision are recorded in [QR_FACE_MANDATORY_IMPLEMENTATION_REPORT.md](./QR_FACE_MANDATORY_IMPLEMENTATION_REPORT.md). Production database state must be reconciled before any migration is considered.

## Abhi kya taiyar hai?

- Code local project folder mein hai.
- Production build, lint aur dependency audit pass hue.
- App abhi GitHub/Vercel par publish nahi hui.
- Supabase ke saath login aur database flows live test nahi hue.

## Deploy karne ka seedha raasta

Deploy ke liye 3 cheezein chahiye: **GitHub** (code rakhne ke liye), **Supabase** (login/database ke liye), aur **Vercel** (website host karne ke liye).

### Step 1 — Code ko GitHub par bhejein

1. VS Code mein project folder kholein.
2. Left side **Source Control** icon par click karein.
3. **Stage All Changes** (`+`) dabayein.
4. Message likhein `Initial upload`, phir **Commit** dabayein.
5. **Publish to GitHub** dabakar **Private** repository chunein.

`.env.local` GitHub par nahi jana chahiye. Project ka `.gitignore` use exclude karta hai. Agar `.env.local` files list mein dikhe, publish na karein.

### Step 2 — Supabase database taiyar karein

Supabase Dashboard mein apna project kholein aur Project Reference copy karein. Production database ka backup lein.

Recommended tareeqa Supabase CLI se migrations apply karna hai; isse migration history bhi track hoti hai. SQL Editor mein run karne ke liye sabhi migrations ka ordered bundle [supabase/master.sql](./supabase/master.sql) bhi diya gaya hai. Is bundle ko sirf bilkul naye Supabase project par ek baar chalayein—existing ya production database par nahi, warna migration history aur schema mismatch ho sakte hain. Isme pehle Super Admin banane wali one-time script shamil nahi hai.

Alag-alag migration files ya statements ko SQL Editor mein na chalayein. Jaise, `20261126000200_company_application_hardening.sql` `subscription_plans` mein data insert karti hai, lekin table usse pehle `20261126000000_multi_tenant_foundation.sql` banati hai.

VS Code terminal mein project folder kholkar pehle remote project link karein aur migration history check karein:

```powershell
npx supabase login
npx supabase link --project-ref YOUR_PROJECT_REF
npx supabase migration list --remote
npx supabase db push --dry-run
```

Dry-run mein target project aur pending migrations verify karein. Pehla migration `20261126000000_multi_tenant_foundation.sql` hona chahiye; latest migration `20261202000000_admin_feature_controls_and_enrollment.sql` hai. Phir actual migrations apply karein:

```powershell
npx supabase db push
```

`YOUR_PROJECT_REF` ko apne project reference se badlein. `db push` sirf migration history ke mutabiq pending migrations chalata hai; yeh production database ko badalta hai. Agar SQL Editor se schema pehle hi manually banaya/modify kiya ho, ya dry-run unexpected migrations dikhaye, to push rok kar schema aur migration history reconcile karwayein. `--include-all` ya `migration repair` bina verify kiye na chalayein.

**Production par `npx supabase db reset` kabhi na chalayein.** Woh database reset karke data mita sakta hai; use sirf local development ke liye hai.

### Pehla Super Admin set karein

Signup ke baad Supabase Dashboard → **SQL Editor** kholein aur project file [supabase/setup_initial_super_admin.sql](./supabase/setup_initial_super_admin.sql) ka SQL run karein. Yeh `wazahul@gmail.com` ko `SUPER_ADMIN` role deta hai; run karne se pehle email ko apne trusted admin account se match karein. Is one-time script ko `db push` se apply nahi kiya jata.

### Step 3 — Supabase Edge Functions publish karein

Project folder ke terminal mein:

```powershell
npx supabase functions deploy verify-attendance
npx supabase functions deploy manage-biometric-enrollment
npx supabase functions deploy delete-attendance-verification
npx supabase functions deploy cleanup-attendance-verifications
```

Check-in/check-out by default active face enrollment, explicit selfie consent, provider identity match, liveness aur configured confidence threshold require karte hain. Company Admin Team Attendance se kisi active employee ke liye face requirement audit reason ke saath exempt kar sakta hai; exempt attendance event `EXEMPT` ke roop mein audit hota hai. Provider unavailable ho ya required verification fail ho to attendance record nahi banega. Is source update ke liye migrations ya Edge Functions deploy nahi kiye gaye.

Supabase Edge Function secrets mein allowlisted browser origins aur provider URL/secret set karein. `FACE_VERIFICATION_MIN_CONFIDENCE` optional hai; default `0.8`, valid range `0..1`.

```text
ALLOWED_APP_ORIGINS=https://your-production-domain.example,http://localhost:5173
FACE_VERIFICATION_URL=https://your-verified-provider.example/adapter
FACE_VERIFICATION_SECRET=YOUR_FACE_PROVIDER_SECRET
FACE_VERIFICATION_MIN_CONFIDENCE=0.8
```

The adapter contract and exact request/response signatures are documented in [BIOMETRIC_PROVIDER_SETUP.md](./BIOMETRIC_PROVIDER_SETUP.md). Do not manually populate `employees.biometric_subject_id`; employees enroll with explicit consent in Attendance. The backend accepts provider responses only when the raw response body has a valid HMAC signature, matching request challenge, fresh `issued_at`, unique `request_id`, subject match, liveness success, and confidence at or above the configured threshold.

Company Admins manage Company QR/Site QR and active geofences in the app. QR check-in/out requires GPS inside a matching active company/site geofence; remote-attendance permission never bypasses this QR rule. When face verification is required, the app uses begin-attempt → fresh selfie → provider verification → atomic finalization. An admin-exempt employee uses the same server-side attempt, sequence, QR/GPS, and atomic finalization checks, without creating selfie evidence.

Apply migrations only after reviewing the target project and migration history. The face flow requires the attempt-schema, enforcement, and admin-exemption migrations, but they are not deployed automatically. Do not rerun migrations against a database where `attendance_attempts` already exists; inspect migration history and actual schema first.

Expired selfie cleanup ke liye roz chalne wala trusted scheduler bhi set karna hoga. Scheduler ko yeh endpoint call karna hai:

```text
POST https://YOUR_PROJECT_REF.supabase.co/functions/v1/cleanup-attendance-verifications
Authorization: Bearer SERVICE_ROLE_KEY
```

Scheduler mein service-role key ko secret ki tarah rakhein. Use browser, Vercel frontend variables, GitHub, ya chat mein **na** dalein.

### Step 4 — Vercel par website publish karein

1. Vercel mein sign in karke **Add New → Project** chunein.
2. Apni GitHub repository ke saamne **Import** dabayein.
3. Build command `npm run build` aur output directory `dist` rakhein.
4. **Environment Variables** mein ye do values add karein:

   | Name | Value kahan se milegi |
   |---|---|
   | `VITE_SUPABASE_URL` | Supabase Dashboard → Project Settings → API → Project URL |
   | `VITE_SUPABASE_ANON_KEY` | Usi page par public anon key |

5. **Deploy** dabayein. Vercel URL dega; us URL ko kholkar website check karein.

`VITE_` values browser mein dekhi ja sakti hain, isliye sirf public anon key dalein. **`SUPABASE_SERVICE_ROLE_KEY` yahan kabhi na dalein.** [vercel.json](./vercel.json) direct app routes ko chalne deta hai.

### Step 5 — Supabase login settings karein

Supabase Dashboard → **Authentication → URL Configuration**:

- **Site URL** mein Vercel se mila website URL dalein.
- **Redirect URLs** mein production app ke `/login` aur `/reset-password` URLs, aur local testing ke liye `http://localhost:5173/login` aur `http://localhost:5173/reset-password` add karein.
- Email confirmation chahiye to email/SMTP service configure karein.

Google login/signup ke liye Supabase Dashboard → **Authentication → Providers → Google** enable karein. Google Cloud Console mein Web OAuth client banayein, uska client ID/secret Supabase provider settings mein dalein, aur Google ke **Authorized redirect URI** mein Supabase ke dikhaye callback URL ko add karein (aam taur par `https://<project-ref>.supabase.co/auth/v1/callback`). Phir app ke login/signup page par **Continue with Google** use karein.

Google se banaye account ke liye password automatic set nahi hota. Password login chahiye to app ke login page se **Forgot password or set one for Google sign-in?** use karein; password setup email `/reset-password` par wapas aata hai.

## Agar pehle local computer par check karna ho

Project folder ke terminal mein:

```powershell
npm install
Copy-Item .env.example .env.local
```

`.env.local` mein upar diye Supabase URL aur public anon key dalein, phir:

```powershell
npm run dev
```

Terminal ka local URL browser mein kholein (aksar `http://localhost:5173`). Supabase values na hon to login disabled dikhega.

Local Supabase chalane ke liye Docker Desktop chalu karke:

```powershell
npx supabase start
npx supabase db reset
```

`db reset` local database mita kar dobara banata hai. Isse local data delete hota hai—production mein kabhi na chalayein. Local Supabase band karne ke liye `npx supabase stop` chalayein.

## Test ki sthiti

- `npm install` — pass
- `npm run build` — pass
- `npm run lint` — pass
- `npm audit` — 0 vulnerabilities
- Login/signup pages 375px mobile viewport par khule; console errors nahi mile.
- Asli Supabase login, attendance, payroll aur database policies abhi test nahi hue.
- Is workspace se koi production deployment nahi hua hai.
