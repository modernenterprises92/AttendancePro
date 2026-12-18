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
4. Pehle se bana hua **Web application** OAuth client ho to use hi reuse karein; naya client sirf tab banayein jab koi existing client na ho.
5. Authorized JavaScript origins mein yeh add karein:
   - Asli production Vercel domain: `https://<VERCEL_PRODUCTION_DOMAIN>`
   - Sirf local development ki zaroorat ho to: `http://localhost:5173`
6. Upar diya gaya exact Supabase Edge Function callback URL, Authorized redirect URI mein add karein.
7. Sirf yeh scope maangein: `https://www.googleapis.com/auth/drive.file`. Server-side refresh tokens rakhne ke liye integration offline access maangta hai.
8. Usi existing OAuth client ka Client ID aur Client Secret seedhe Supabase Function secrets mein daalein. Naya client banane ki zaroorat nahi; credentials ko source code ya `VITE_` variable mein na rakhein.

`drive.file` scope ke saath app un folders ko dobara istemal kar sakta hai jinhe app ne banaya ya authorize kiya ho; yeh poori Drive ko scan karke koi anjaan folder nahi dhoondh sakta. Aisi surat mein app private `AttendancePro_Backups` folder banata hai aur uski ID surakshit record mein rakhta hai.

## 3. Database migration apply karein

Additive migration: `supabase/migrations/20261210000100_google_drive_connection.sql`. Isse sirf OAuth state aur platform connection ke liye storage banta hai. Tables par RLS enable aur force hota hai, aur table access sirf `service_role` ko milta hai.

Migration apply karne se pehle target database ka backup lein aur migration history verify karein. Ise normal, review kiye hue migration workflow se apply karein. **Is repository change ke dauran production par SQL nahi chalaya gaya.** Target project review aur backup ke bina purani migrations dobara na chalayein aur na hi yeh file production par apply karein.

SQL Editor mein `42P07 relation already exists` aaye to existing table drop na karein. Pehle uske columns verify karein; migration table/index creation ko idempotently skip karta hai jab woh pehle se maujood hon.

## 4. Supabase Edge Function secrets set karein

**Supabase Dashboard > Edge Functions > Secrets** mein yeh values configure karein:

Safe placeholder example: [`supabase/Secrets/google-drive.env.example`](./supabase/Secrets/google-drive.env.example). Actual credential values sirf Dashboard ya ignored local `google-drive.env` file mein rakhein; example file ko secrets ke roop mein set na karein.

| Secret | Value |
|---|---|
| `GOOGLE_CLIENT_ID` | Pehle se istemal ho rahe usi OAuth Web client ka ID |
| `GOOGLE_CLIENT_SECRET` | Usi existing OAuth Web client ka secret |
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

Manual Dashboard deploy mein **Edge Functions > `google-drive-oauth` > function settings** kholkar **Verify JWT** ko OFF karein, phir setting save/deploy karein. Yeh setting sirf isi function par badlein. Yeh bhi jaanch lein ki deployed function mein wahi in-function authorization checks maujood hain. Google callback ke liye gateway JWT band hota hai, lekin function ke POST actions apna user-session aur Super Admin authorization verify karte hain.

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
3. `NOT_CONFIGURED` aaye to usi existing Google OAuth client ka `GOOGLE_CLIENT_ID`/`GOOGLE_CLIENT_SECRET` Supabase Edge Function secrets mein set karein. `GOOGLE_CLIENT_ID is not configured` ke bawajood secret name list mein dikh raha ho to value khaali na ho aur dashboard ka project reference deployed function ke project reference se match karta ho, yeh verify karein. Redirect URI dono jagah bilkul same ho; allowed origin Vercel URL ho, bina path ya trailing slash ke; encryption key Base64 mein exactly 32 bytes decode honi chahiye.
4. `AUTHORIZATION_UNAVAILABLE` aaye to latest function logs mein `Google Drive platform role lookup failed` ke saath logged database error dekhein. `platform_roles` migration/table aur authenticated user's own role-row access verify karein; service-role key browser mein na daalein.
5. `UNAUTHORIZED_NO_AUTH_HEADER` aaye to `google-drive-oauth` ke liye Supabase **Verify JWT** toggle off karein ya function ko `--no-verify-jwt` se deploy karein. Google callback ek public GET hota hai; function ke andar ke POST bearer-token aur Super Admin checks phir bhi zaroori hain—unhe na hatayein.
6. `SUPER_ADMIN_REQUIRED` aaye to Super Admin account se sign in karein. Google consent/callback error ho to OAuth consent screen ka test-user access, Google Drive API enablement, aur authorized redirect URI check karein.
7. Secrets ya migration badalne ke baad page reload karke dobara try karein. **Test Connection** tabhi chalega jab pehle account Connected ho.
8. **Test Connection** par `NOT_CONFIGURED` aaye to `GOOGLE_TOKEN_ENCRYPTION_KEY` ki current project value valid Base64 mein exactly 32 bytes decode honi chahiye. `TOKEN_RECONNECT_REQUIRED` aaye to key ko pehle usi value par confirm karein jo connection save karte waqt thi; phir **Reconnect Google Drive** se naya refresh token issue karein. Key ko bina backup badalne se purana token decrypt nahi ho sakta.

## Google OAuth `403: access_denied`

Yeh error aam taur par Google account consent ko rokta hai ya user ne access deny kiya hota hai; yeh `GOOGLE_TOKEN_ENCRYPTION_KEY` ka error nahi hai.

1. Google Cloud > **Google Auth Platform > Audience** (ya OAuth consent screen) par app **Testing** mein ho to jis Google account se connect kar rahe hain, usi exact email ko **Test users** mein add karein.
2. Google Drive connect karte waqt usi test-user account se sign in karke requested `drive.file` permission par **Allow** karein. Agar pehle **Deny** kiya tha, dobara connect karke permission allow karein.
3. Audience **Internal** ho to account usi Google Workspace organization ka hona chahiye. Workspace policy app ko block kar rahi ho to Workspace admin se app/scope allow karwayein.
4. Google OAuth client **Web application** ho; Supabase secrets mein Client ID aur usi client ka Secret ho. Authorized redirect URI mein `GOOGLE_REDIRECT_URI` ka exact Supabase callback maujood ho.
5. Consent/Test-user changes save karke dobara try karein. Redirect URI mismatch alag error (`redirect_uri_mismatch`) hota hai; encryption-key ya server configuration issue ke liye Supabase Edge Function logs dekhein.

## Verification status aur limitations

- Implementation ke baad frontend build aur lint checks chalane chahiye.
- Is code change ke dauran production deployment, Google API call, live OAuth flow ya database migration nahi chalayi gayi.
- Google account consent, token refresh/revocation, folder access aur upload/delete **NOT TESTED** hain. Inhe configured disposable ya staging project mein test karna hoga.
- Yeh feature sirf ek platform-wide Drive account manage karta hai. Ismein backup scheduling ya database backup/restore shamil nahi hai.
