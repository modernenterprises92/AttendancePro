# Attendance Pro Enterprise

Yeh attendance aur HR app hai. Website Vercel par chalegi; login aur database Supabase se aayenge.

[User manual](./USER_MANUAL.md)
[Supabase account/project switch guide](./SUPABASE_ACCOUNT_SWITCH_GUIDE.md)

[Google Drive connection setup](./GOOGLE_DRIVE_SETUP.md)
[Biometric provider setup](./BIOMETRIC_PROVIDER_SETUP.md)
[UI and feature audit (Hindi)](./AUDIT_REPORT_HI.md)

## Production setup

Supabase migrations, Auth redirects, Edge Function secrets, Vercel variables, initial Super Admin, aur safe cutover ke steps [Supabase account/project switch guide](./SUPABASE_ACCOUNT_SWITCH_GUIDE.md) mein rakhe gaye hain.

Is repository mein 43 ordered migrations hain; filhaal latest `20261207000400_salary_advance_ledger.sql` hai. Purane `supabase/master*.sql` bundles ko current migrations ka substitute na samjhein. Migrations ko target project ki history verify karke Supabase CLI se apply karein. Naye project par bhi purana data apne aap copy nahi hota.

## Local development

Project root ke terminal mein:

```powershell
npm install
Copy-Item .env.example .env.local
```

`.env.local` mein naye/selected Supabase project ka `VITE_SUPABASE_URL` aur public `VITE_SUPABASE_ANON_KEY` bharein, phir:

```powershell
npm run dev
```

Local Supabase ke liye Docker Desktop ke saath:

```powershell
npx supabase start
npx supabase db reset
```

`db reset` sirf local database mita kar dobara banane ke liye hai. Cloud ya production project par ise kabhi na chalayein. Local Supabase band karne ke liye `npx supabase stop` chalayein.

## Secret safety

`.env.local` ko Git mein commit na karein. `VITE_` values browser bundle mein dikh sakti hain, isliye unmein sirf public Supabase URL/key rakhein. Service-role key aur face-provider secrets sirf server-side Supabase Function/scheduler secrets mein rakhein.
