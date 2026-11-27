# Attendance Pro Enterprise

Yeh attendance aur HR app hai. Website Vercel par chalegi; login aur database Supabase se aayenge.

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

VS Code terminal mein project folder kholkar commands **isi order mein** chalayein:

```powershell
npx supabase login
npx supabase link --project-ref YOUR_PROJECT_REF
npx supabase db push
```

`YOUR_PROJECT_REF` ko apne project reference se badlein. `db push` database migrations apply karega. Link karne ke baad project sahi hai ye check karein. Agar doubt ho to `db push` na chalayein—ye production database ko badalta hai.

**Production par `npx supabase db reset` kabhi na chalayein.** Woh database reset karke data mita sakta hai; use sirf local development ke liye hai.

### Step 3 — Supabase Edge Functions publish karein

Project folder ke terminal mein:

```powershell
npx supabase functions deploy verify-attendance
npx supabase functions deploy delete-attendance-verification
npx supabase functions deploy cleanup-attendance-verifications
```

Face verification ke liye alag provider chahiye. Provider use karne ka faisla ho tabhi uske secrets Supabase mein set karein. Provider set na ho to face verification `UNAVAILABLE` rahegi.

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
- **Redirect URLs** mein bhi wahi URL add karein.
- Email confirmation chahiye to email/SMTP service configure karein.

Google login ka button abhi app mein nahi hai; isliye Google OAuth abhi kaam nahi karega.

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
