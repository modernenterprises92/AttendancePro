# Supabase Edge Function secrets

Isi folder mein har service ka alag safe template hai. Example files mein real credentials kabhi na likhein.

## Setup

1. Sirf required services ke templates ko project root mein private local files ke roop mein copy karein:

   ```powershell
   Copy-Item supabase\Secrets\google-drive.env.example supabase\Secrets\google-drive.env
   Copy-Item supabase\Secrets\face-verification.env.example supabase\Secrets\face-verification.env
   Copy-Item supabase\Secrets\razorpay.env.example supabase\Secrets\razorpay.env
   ```

2. Har file mein placeholders replace karein. `ALLOWED_APP_ORIGINS` mein exact app origins comma-separated dein, bina trailing slash/path ke. Google Drive ke liye Google Cloud OAuth Web client mein exact `GOOGLE_REDIRECT_URI` add karein; encryption key Base64 mein 32 random bytes honi chahiye.
3. Sirf us service ki file ko sahi Supabase project par secrets ke roop mein bhejein:

   ```powershell
   npx supabase secrets set --env-file .\supabase\Secrets\google-drive.env --project-ref YOUR_PROJECT_REF
   npx supabase secrets set --env-file .\supabase\Secrets\face-verification.env --project-ref YOUR_PROJECT_REF
   npx supabase secrets set --env-file .\supabase\Secrets\razorpay.env --project-ref YOUR_PROJECT_REF
   ```

4. Ya Supabase Dashboard > **Edge Functions > Secrets** mein values manually add karein. Local `.env` files Git-ignored hain. Koi placeholder chhod kar deploy na karein. Browser checkout ke liye `VITE_RAZORPAY_KEY_ID` frontend `.env.local`/Vercel environment mein alag set hota hai; ise Edge Function secrets mein na daalein.

Supabase Edge Functions ke built-in `SUPABASE_URL`, `SUPABASE_ANON_KEY`, aur `SUPABASE_SERVICE_ROLE_KEY` ko example file mein na daalein. Service-role key frontend ya repository mein kabhi na rakhein.
