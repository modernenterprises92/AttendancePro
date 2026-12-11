# Google Drive connection setup

Is phase mein Super Admins ke liye platform-wide Google Drive connection diya gaya hai. Isse database backups schedule, create, restore ya manage nahi hote. Refresh token Supabase mein encrypted rehta hai aur browser ko kabhi nahi bheja jata.

## 1. Deployment URLs ki pushti karein

Production Vercel domain is repository mein nahi hai. OAuth configure karne se pehle **Vercel > Project > Settings > Domains** se exact production origin lein, jaise `https://attendance.example.com`. Origin mein path ya aakhir mein `/` na jodein.

**Supabase > Project Settings > General** mein project reference ki pushti karein. Agar pehle diya gaya reference `digjmgbhlqfnenkplgoo` sahi hai, to callback URI yeh hoga:

```text
https://digjmgbhlqfnenkplgoo.supabase.co/functions/v1/google-drive-oauth
```

Warna URL mein sahi project reference daalein. Google OAuth client aur Edge Function secret `GOOGLE_REDIRECT_URI` mein callback URL bilkul ek jaisa hona chahiye.

## 2. Google Cloud configure karein

Google Cloud project `AttendancePro-Backup` mein:

1. **Google Drive API** enable karein.
2. OAuth consent screen par application name **Attendance Pro Enterprise** aur sahi support/developer contact details set karein.
3. Consent screen testing mode mein ho to har adhikrit test Google account ko **Test users** mein add karein. Production mein zyada users ke liye Google ki publishing aur verification requirements poori karein.
4. **Web application** type ka OAuth client banayein.
5. Authorized JavaScript origins mein yeh add karein:
   - Asli production Vercel domain: `https://<VERCEL_PRODUCTION_DOMAIN>`
   - Sirf local development ki zaroorat ho to: `http://localhost:5173`
6. Upar diya gaya exact Supabase Edge Function callback URL, Authorized redirect URI mein add karein.
7. Sirf yeh scope maangein: `https://www.googleapis.com/auth/drive.file`. Server-side refresh tokens rakhne ke liye integration offline access maangta hai.
8. OAuth Client ID aur Client Secret seedhe Supabase Function secrets mein daalein. Inhe source code ya `VITE_` variable mein na rakhein.

`drive.file` scope ke saath app un folders ko dobara istemal kar sakta hai jinhe app ne banaya ya authorize kiya ho; yeh poori Drive ko scan karke koi anjaan folder nahi dhoondh sakta. Aisi surat mein app private `AttendancePro_Backups` folder banata hai aur uski ID surakshit record mein rakhta hai.

## 3. Database migration apply karein

Additive migration: `supabase/migrations/20261210000100_google_drive_connection.sql`. Isse sirf OAuth state aur platform connection ke liye storage banta hai. Tables par RLS enable aur force hota hai, aur table access sirf `service_role` ko milta hai.

Migration apply karne se pehle target database ka backup lein aur migration history verify karein. Ise normal, review kiye hue migration workflow se apply karein. **Is repository change ke dauran production par SQL nahi chalaya gaya.** Target project review aur backup ke bina purani migrations dobara na chalayein aur na hi yeh file production par apply karein.

## 4. Supabase Edge Function secrets set karein

**Supabase Dashboard > Edge Functions > Secrets** mein yeh values configure karein:

| Secret | Value |
|---|---|
| `GOOGLE_CLIENT_ID` | OAuth Web client ID |
| `GOOGLE_CLIENT_SECRET` | OAuth Web client secret |
| `GOOGLE_REDIRECT_URI` | Deployed callback URL bilkul sahi, jaise `https://<PROJECT_REF>.supabase.co/functions/v1/google-drive-oauth` |
| `GOOGLE_TOKEN_ENCRYPTION_KEY` | Bilkul 32 random bytes ka Base64 encoding |
| `ALLOWED_APP_ORIGINS` | Comma se alag kiye exact trusted origins, jaise `https://<VERCEL_PRODUCTION_DOMAIN>`; zaroorat ho tabhi `http://localhost:5173` jodein |

PowerShell mein key generate karke seedhe Supabase secrets form mein daalein. Output ko file mein save ya commit na karein:

```powershell
$bytes = New-Object byte[] 32
$rng = [Security.Cryptography.RandomNumberGenerator]::Create()
$rng.GetBytes($bytes)
[Convert]::ToBase64String($bytes)
$rng.Dispose()
```

Supabase Edge runtime mein `SUPABASE_URL`, `SUPABASE_ANON_KEY`, aur `SUPABASE_SERVICE_ROLE_KEY` (ya `SERVICE_ROLE_KEY`) bhi uplabdh hone chahiye. Target project mein inki uplabdhata verify karein. Service-role key ko sirf server par rakhein.

`GOOGLE_DRIVE_BACKUP_FOLDER_ID` jaanbujhkar environment variable nahi hai: OAuth ke baad folder banaya ya dhoondha jata hai aur uski ID restricted connection record mein rakhi jati hai. Vercel mein koi naya environment variable zaroori nahi hai; browser pehle se maujood public Supabase URL aur anon key hi istemal karta hai.

Encryption key ki surakshit copy sambhal kar rakhein. Stored token ko decrypt karke dobara encrypt kiye bina key badalne par connection ka token padhne layak nahi rahega. Key kho jaye to Google Drive ko dobara connect karein.

## 5. Edge Function deploy karein

Ek hi self-contained function deploy karein; ismein `_shared` imports nahi hain:

```powershell
npx supabase functions deploy google-drive-oauth --project-ref <PROJECT_REF> --no-verify-jwt
```

Is function ke liye gateway JWT check band hona zaroori hai, kyunki Google redirect callback ek public `GET` request hai. Isse admin actions public nahi hote: har `POST` action `auth.getUser()` se Supabase access token verify karta hai aur `platform_roles` mein `SUPER_ADMIN` role check karta hai. Callback ko ek baar istemal hone wali, samay-seemit, user se bandhi state chahiye; callback us user ka role dobara bhi verify karta hai. Function ke andar ke yeh checks na hatayein.

Supabase Dashboard se deploy kar rahe hon to is function ke liye **Verify JWT** band karein. Yeh bhi jaanch lein ki deployed function mein wahi in-function authorization checks maujood hain.

## 6. App mein jaanch karein

1. Super Admin ke roop mein sign in karke **Platform administration > Backup settings** kholein.
2. Google Drive connect karein aur sahi platform account se consent poora karein.
3. Page par **Connected**, account, private folder aur connection date dikhne ki pushti karein.
4. **Test Connection** dabayein. Yeh access token refresh karta hai, folder check karta hai, ek temporary text file upload karke delete karta hai, aur verification ka samay record karta hai.
5. **Disconnect Google Drive** se access revoke karke locally stored token hata dein. Google revocation confirm na kar paye tab bhi app local token hata dega aur warning dikhayega.
6. Jaanch karein ki non-Super Admin status dekh, connect, test ya disconnect na kar sake.

## Agar “Edge Function returned a non-2xx status code” aaye

1. Supabase Dashboard > **Edge Functions > `google-drive-oauth` > Logs** mein latest request ka error dekhein. App ab response ka safe error code/message dikhata hai; access tokens aur secret values kabhi share na karein.
2. `FUNCTION_NOT_FOUND` ya deployment error ho to wahi Supabase project verify karke function deploy karein. Database schema missing ho to pehle migration history verify karein aur reviewed migration apply karein.
3. `NOT_CONFIGURED` aaye to function secrets mein `GOOGLE_CLIENT_ID`, `GOOGLE_CLIENT_SECRET`, `GOOGLE_REDIRECT_URI`, `GOOGLE_TOKEN_ENCRYPTION_KEY`, aur `ALLOWED_APP_ORIGINS` check karein. Redirect URI dono jagah bilkul same ho; allowed origin Vercel URL ho, bina path ya trailing slash ke; encryption key Base64 mein exactly 32 bytes decode honi chahiye.
4. `SUPER_ADMIN_REQUIRED` aaye to Super Admin account se sign in karein. Google consent/callback error ho to OAuth consent screen ka test-user access, Google Drive API enablement, aur authorized redirect URI check karein.
5. Secrets ya migration badalne ke baad page reload karke dobara try karein. **Test Connection** tabhi chalega jab pehle account Connected ho.

## Verification status aur limitations

- Implementation ke baad frontend build aur lint checks chalane chahiye.
- Is code change ke dauran production deployment, Google API call, live OAuth flow ya database migration nahi chalayi gayi.
- Google account consent, token refresh/revocation, folder access aur upload/delete **NOT TESTED** hain. Inhe configured disposable ya staging project mein test karna hoga.
- Yeh feature sirf ek platform-wide Drive account manage karta hai. Ismein backup scheduling ya database backup/restore shamil nahi hai.
