# Attendance Pro Enterprise

Yeh attendance aur HR app hai. Website Vercel par chalegi; login aur database Supabase se aayenge.

[User manual](./USER_MANUAL.md)
[Full setup guide](./FULL_SETUP_GUIDE.md)
[Supabase account/project switch guide](./SUPABASE_ACCOUNT_SWITCH_GUIDE.md)

[Google Drive connection setup](./GOOGLE_DRIVE_SETUP.md)
[Biometric provider setup](./BIOMETRIC_PROVIDER_SETUP.md)
[UI and feature audit (Hindi)](./AUDIT_REPORT_HI.md)

## Production setup

Naye setup ke liye Supabase migrations, Auth redirects, Edge Function secrets, Vercel variables aur initial Super Admin ke steps [full setup guide](./FULL_SETUP_GUIDE.md) mein hain. Existing Supabase account/project switch karne ke liye [account switch guide](./SUPABASE_ACCOUNT_SWITCH_GUIDE.md) dekhein.

Repository ki migration list waqt ke saath badalti hai. Target project ki history verify karke Supabase CLI se pending migrations apply karein; purane `supabase/master*.sql` bundles current migrations ka substitute nahi hain. Naye project par migrations apply karne se purana data apne aap copy nahi hota.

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
npx supabase db reset --no-seed
```

`--no-seed` local reset ke waqt repository mein configured seed file na hone par seed error se bachata hai. `db reset` sirf local database mita kar dobara banane ke liye hai. Cloud ya production project par ise kabhi na chalayein. Local Supabase band karne ke liye `npx supabase stop` chalayein.

## Secret safety

`.env.local` ko Git mein commit na karein. `VITE_` values browser bundle mein dikh sakti hain, isliye unmein sirf public Supabase URL/key rakhein. Service-role key aur face-provider secrets sirf server-side Supabase Function/scheduler secrets mein rakhein.
