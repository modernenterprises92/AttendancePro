# Supabase Edge Function secrets

`google-drive.env.example` sirf variable names aur placeholders dikhata hai. Is file mein real credentials kabhi na likhein.

## Setup

1. Supabase Dashboard > **Edge Functions > Secrets** mein values seedhe add karein, ya local machine par private copy banayein:

   ```powershell
   Copy-Item supabase\Secrets\google-drive.env.example supabase\Secrets\google-drive.env
   ```

2. `google-drive.env` mein apne Google OAuth client values, project callback URI, Vercel origin, aur generated 32-byte Base64 encryption key daalein.
3. Ise sirf sahi Supabase project par secrets ke roop mein bhejein:

   ```powershell
   npx supabase secrets set --env-file supabase\Secrets\google-drive.env --project-ref YOUR_STAGING_PROJECT_REF
   ```

4. `google-drive.env` local file ko Git mein add/commit na karein. `.gitignore` ise ignore karta hai. Placeholder `.env.example` ko secrets command mein seedha use na karein.

Supabase Edge Functions ke built-in `SUPABASE_URL`, `SUPABASE_ANON_KEY`, aur `SUPABASE_SERVICE_ROLE_KEY` ko example file mein na daalein. Service-role key frontend ya repository mein kabhi na rakhein.
