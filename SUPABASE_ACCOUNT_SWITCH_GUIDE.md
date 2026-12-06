# Supabase Account ya Project Switch Guide

Yeh guide Attendance Pro Enterprise ko kisi doosre Supabase account ya naye Supabase project par le jaane ke liye hai. Is project mein database schema, Auth, Edge Functions, private storage, aur Vercel frontend ek doosre se settings ke zariye jude hue hain. Sirf frontend URL/key badalne se purana database data naye project mein copy nahi hota.

## Pehle yeh farq samjhein

### Sirf Supabase account access badal rahe hain, project wahi hai

Agar project, Project Reference, aur database wahi rehte hain aur sirf owner/team account badalta hai, to migrations dobara chalane ki zaroorat nahi. Naye account ko Supabase project ka authorized access dein. Project URL, API keys, Auth settings, Edge Function secrets, aur database usi project par rehte hain.

### Naya project bana rahe hain

Agar doosre Supabase account mein naya project banate hain to uska naya Project Reference, URL, keys, database, Auth users, storage, aur secrets honge. Neeche ke setup steps follow karein. Database migrations schema/policies/RPCs banati hain; purane employees, Auth users, attendance records, leave data, storage objects, ya provider templates ko migrate nahi karti.

Purana data chahiye ho to pehle supported Supabase backup/restore ya reviewed data-migration plan banayein. Auth users, Storage objects, private biometric evidence, database foreign keys, aur provider subject IDs ko bina planning ke copy na karein. Provider templates ke liye provider ki secure transfer/deletion policy follow karein.

## 1. Naye project ki taiyari

1. Supabase mein sahi account kholkar naya project banayein.
2. Company ki data-residency aur latency zaroorat ke mutabik region chunein. Repo ka local Supabase config PostgreSQL major version `17` batata hai; target project version compatible hona chahiye.
3. Database password ko password manager mein rakhein. Use source code, GitHub, browser variables, ya chat mein na daalein.
4. Project banne ke baad Dashboard se **Project Reference**, **Project URL**, aur public **anon/publishable key** note karein. Service-role key ko alag, server-only secret ki tarah rakhein.
5. Agar purana production project hai, source ka backup lein aur pehle tay karein ki sirf naya empty setup chahiye ya purana data bhi migrate karna hai.

## 2. Database migrations apply karein

Repo mein abhi 43 ordered migrations hain. Pehli migration `20261126000000_multi_tenant_foundation.sql` hai aur is checkout ki latest migration `20261207000400_salary_advance_ledger.sql` hai. Recent migrations `QR_GPS` attendance mode, employee ke apne locked payslip period, RLS-scoped payroll reads, audited payroll unlock, aur audited salary advance ledger ko enable karti hain.

Har Supabase project ki apni migration history hoti hai. Naye empty project par pehli baar sab pending migrations order mein apply hongi; pehle se migrated project par sirf us project ki pending migrations. Har account switch par SQL files manually dobara run na karein, aur existing project ko reset na karein. Migrations schema/code setup karti hain; purana business data khud se copy nahi karti.

Recommended tareeqa Supabase CLI hai. Project root ke terminal mein:

```powershell
npx supabase login
npx supabase link --project-ref NEW_PROJECT_REF
npx supabase migration list --remote
npx supabase db push --dry-run
```

`NEW_PROJECT_REF` ko naye project ke actual reference se badlein. Dry-run output mein sahi project aur expected pending migration list verify karein. Fresh project ke liye pehli pending migration foundation honi chahiye aur latest `20261207000400_salary_advance_ledger.sql` honi chahiye. Sab sahi ho tabhi migrations apply karein:

```powershell
npx supabase db push
```

`db push` schema, functions, grants, RLS policies, attendance evidence bucket/policies, aur baaki migration changes target database mein apply karta hai. Ye command data migration ya backup restore nahi hai.

### SQL Editor ke baare mein

Is checkout ke `supabase/master.sql`, `master_part1.sql`, aur `master_part2.sql` current latest migrations ka poora badal nahi hain; khaas taur par inmein `QR_GPS` wala `20261207000000` change nahi mila. In purane bundles ko naye complete setup ke liye use na karein. Har migration ko andaze se copy/paste karke SQL Editor mein chalana bhi avoid karein; migration order aur CLI history ka dhyan rakhta hai.

### Agar target database pehle se use hua hai

Naye project mein pehle se tables/data hon, ya migrations manually chalayi gayi hon, to ruk kar `migration list --remote`, actual schema, aur data ka review karein. Bina review ke `db push`, `--include-all`, `migration repair`, ya SQL bundle na chalayein. Existing records ko nayi schema mein lane ke liye backup/restore aur migration history ko alag se reconcile karna padega.

**Cloud/production database par `npx supabase db reset` na chalayein.** Isse database data mit sakta hai. Yeh local development ke liye hai.

## 3. Pehla Super Admin set karein

1. Naye Supabase project ke Auth mein trusted admin account banayein aur email verify karein.
2. [`supabase/setup_initial_super_admin.sql`](./supabase/setup_initial_super_admin.sql) kholkar usmein hard-coded `wazahul@gmail.com` ko apne trusted admin ke verified email se badlein. Is file mein apna email rakhna local-only rakhein; personal identity ya secret ko Git mein commit na karein.
3. Naye project ke SQL Editor mein reviewed script ek baar run karein.
4. Script ke output mein sahi email ke saamne `SUPER_ADMIN` role confirm karein.

Yeh one-time role setup normal migrations ka hissa nahi hai; `db push` ise run nahi karta. Is step ko chhod sakte hain agar platform-level Super Admin account ki zaroorat nahi hai.

## 4. Supabase Auth aur sign-in settings

Dashboard mein **Authentication > URL Configuration** kholen:

- **Site URL:** Naya production Vercel domain, jaise `https://your-app.example`.
- **Redirect URLs:** Naye domain ke sign-in/reset routes allow karein, jaise `https://your-app.example/login`, `https://your-app.example/reset-password`, aur OAuth return ke liye production origin. Local development ke liye zaroorat par `http://localhost:5173/**` add karein.
- Sirf bharosemand production/preview domains allowlist karein. Purane domain ko tabhi rakhein jab abhi use hota ho.
- Email signup/confirmation use karna ho to email delivery/SMTP settings configure aur test karein.

Google sign-in use hota ho to naye project mein **Authentication > Providers > Google** configure karein. Google Cloud OAuth client mein naye Supabase callback URL ko Authorized redirect URI mein add karein:

```text
https://NEW_PROJECT_REF.supabase.co/auth/v1/callback
```

Google client ID aur secret ko sirf Supabase provider settings mein rakhein, frontend mein nahi.

## 5. Edge Functions deploy aur secrets configure karein

Naye project ko link karne ke baad yeh functions deploy karein:

```powershell
npx supabase functions deploy verify-attendance
npx supabase functions deploy manage-biometric-enrollment
npx supabase functions deploy delete-attendance-verification
npx supabase functions deploy cleanup-attendance-verifications
```

Dashboard ke **Edge Functions > Secrets** section mein zaroorat ke mutabik yeh values configure karein:

| Secret/config | Kab chahiye | Kahan se |
|---|---|---|
| `ALLOWED_APP_ORIGINS` | Browser se Edge Functions call ke liye | Exact trusted production origin; multiple origins comma se alag. Misal: `https://your-app.example`. Local testing ke liye `http://localhost:5173` alag se add ho sakta hai. |
| `FACE_VERIFICATION_URL` | Selfie + GPS ke liye trusted face provider ho to | Apne provider adapter/bridge ka HTTPS endpoint; placeholder URL kaam nahi karega. |
| `FACE_VERIFICATION_SECRET` | Face provider use ho to | Random strong shared secret; Supabase Edge Functions aur provider adapter dono par server-side set karein. |
| `FACE_VERIFICATION_MIN_CONFIDENCE` | Optional face verification threshold | `0` se `1` ke beech value; agar set na ho to code ka default `0.8` hai. Provider ka score scale samjhein. |
| `SUPABASE_URL`, `SUPABASE_ANON_KEY`, `SUPABASE_SERVICE_ROLE_KEY` | Edge Function runtime ko Supabase se baat karne ke liye | Supabase platform inhe runtime mein provide kar sakta hai; naye project mein availability verify karein. Zaroorat pade to sirf server-side Function secrets mein configure karein. |

`SUPABASE_SERVICE_ROLE_KEY` aur `FACE_VERIFICATION_SECRET` ko kabhi `VITE_` variable, Vercel frontend environment, browser code, GitHub, ya chat mein na daalein. Service-role key RLS ko bypass kar sakti hai; use sirf trusted backend/scheduler mein rakhein.

Face provider nahi laga rahe hon to provider secrets set karne ki zaroorat nahi, lekin face-required **Selfie + GPS** mode kaam nahi karega. GPS Only/QR + GPS use karte waqt company GPS/QR/geofence policy phir bhi server par enforce hoti hai. Provider contract aur response-signature rules [`BIOMETRIC_PROVIDER_SETUP.md`](./BIOMETRIC_PROVIDER_SETUP.md) mein dekhein.

## 6. Retention cleanup scheduler

Expired attendance evidence ko automatic clean karna ho to trusted daily scheduler configure karein. Scheduler yeh endpoint call kare:

```text
POST https://NEW_PROJECT_REF.supabase.co/functions/v1/cleanup-attendance-verifications
Authorization: Bearer <server-side service-role key>
```

Service-role key ko scheduler ke secret store mein rakhein; job logs, browser, Vercel frontend, ya public URL mein expose na karein. Scheduler ke baad Supabase logs mein successful invocation verify karein.

## 7. Vercel frontend ko naye project se jodein

Vercel project ke **Settings > Environment Variables** mein har required environment (Production; zaroorat par Preview/Development) ke liye set karein:

| Variable | Value |
|---|---|
| `VITE_SUPABASE_URL` | Naye Supabase project ka Project URL, aam taur par `https://NEW_PROJECT_REF.supabase.co` |
| `VITE_SUPABASE_ANON_KEY` | Naye project ki public anon/publishable key |

Local development ke liye `.env.example` ko `.env.local` mein copy karke sirf ye do public values bharein. `.env.local` ko GitHub par commit na karein. `VITE_` values browser bundle mein dikh sakti hain, isliye sirf public key yahan allowed hai—service-role key ya provider secret nahi.

Values badalne ke baad Vercel redeploy karein. Vercel deployment par site URL ko `ALLOWED_APP_ORIGINS` aur Supabase Auth URL allowlist mein bhi update karein.

## 8. Go-live se pehle jaanch

- [ ] Supabase Dashboard ka Project Reference expected naye project se match karta hai.
- [ ] `migration list --remote` aur dry-run reviewed hain; final migration `20261207000400_salary_advance_ledger.sql` apply hai.
- [ ] Storage mein `attendance-verifications` bucket private hai; public na karein.
- [ ] Vercel mein URL aur public anon/publishable key naye project ki hain; frontend mein koi secret nahi.
- [ ] Auth Site URL, redirect URLs, aur zaroori OAuth provider callback naye app/project se match karte hain.
- [ ] Chaar Edge Functions deploy hain; required server-side settings/secrets configured hain.
- [ ] Face verification use ho to trusted provider `enroll`, `verify`, `delete`, signature, freshness, aur subject-match requirements pass karta hai.
- [ ] Check-in/out par GPS, active company membership, geofence, aur QR rules verify hote hain. `QR_GPS` ke liye valid QR token bhi required hai.
- [ ] Naye admin ka role zaroori ho to one-time Super Admin script mein email badal kar run aur verify ki gayi hai.
- [ ] Cleanup schedule chahiye ho to trusted scheduler test hua hai.
- [ ] Agar purana data chahiye, backup/restore aur record-count checks alag se kiye hain; sirf migrations ko data-copy na samjhein.

Pehle staging project mein signup, login/reset, company membership/RLS, employee linking, leave, payroll, QR + GPS, aur (agar configure kiya ho) face verification test karein. Purane project ko tab tak band na karein jab tak data, Auth, storage, functions, aur production traffic ka switch verify na ho.
