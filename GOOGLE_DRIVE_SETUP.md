# Google Drive connection setup

This phase adds a platform-wide Google Drive connection for Super Admins. It does not schedule, create, restore, or manage database backups. The refresh token stays encrypted in Supabase and is never returned to the browser.

## 1. Confirm deployment URLs

The production Vercel domain is not stored in this repository. Before configuring OAuth, copy the exact production origin from **Vercel > Project > Settings > Domains**, for example `https://attendance.example.com`. Do not include a path or trailing slash in an origin.

Confirm the Supabase project reference in **Supabase > Project Settings > General**. If the previously supplied reference `digjmgbhlqfnenkplgoo` is correct, the callback URI is:

```text
https://digjmgbhlqfnenkplgoo.supabase.co/functions/v1/google-drive-oauth
```

Otherwise replace the reference in that URL. The callback URL must be identical in the Google OAuth client and the `GOOGLE_REDIRECT_URI` Edge Function secret.

## 2. Configure Google Cloud

In the Google Cloud project `AttendancePro-Backup`:

1. Enable **Google Drive API**.
2. Configure the OAuth consent screen with the application name **Attendance Pro Enterprise** and the appropriate support/developer contact information.
3. While the consent screen is in testing, add each authorized test Google account under **Test users**. Follow Google's publishing and verification requirements before broader production use.
4. Create an OAuth client with application type **Web application**.
5. Add Authorized JavaScript origins:
   - `https://<VERCEL_PRODUCTION_DOMAIN>` using the actual Vercel production domain.
   - `http://localhost:5173` only if local development is needed.
6. Add the exact Supabase Edge Function callback URL above as an Authorized redirect URI.
7. Request only `https://www.googleapis.com/auth/drive.file`. The integration requests offline access so server-side refresh tokens can be stored.
8. Copy the OAuth Client ID and Client Secret directly into Supabase Function secrets. Do not put either value in source code or a `VITE_` variable.

The connection uses `drive.file`: it can reuse an app-created/authorized folder, but cannot search the entire Drive for a folder that the app has never accessed. In that case the app creates a private `AttendancePro_Backups` folder and stores its ID.

## 3. Apply the database migration

The additive migration is `supabase/migrations/20261210000100_google_drive_connection.sql`. It creates only the OAuth state and platform connection storage, enables and forces RLS, and grants table access only to `service_role`.

Back up the target database and verify the migration history before applying it through the normal reviewed migration workflow. **This repository change did not execute SQL against production.** Do not rerun original migrations or apply this file to production without reviewing the target project and taking a backup.

## 4. Set Supabase Edge Function secrets

In **Supabase Dashboard > Edge Functions > Secrets**, configure:

| Secret | Value |
|---|---|
| `GOOGLE_CLIENT_ID` | OAuth Web client ID |
| `GOOGLE_CLIENT_SECRET` | OAuth Web client secret |
| `GOOGLE_REDIRECT_URI` | Exact deployed callback URL, e.g. `https://<PROJECT_REF>.supabase.co/functions/v1/google-drive-oauth` |
| `GOOGLE_TOKEN_ENCRYPTION_KEY` | Base64 encoding of exactly 32 random bytes |
| `ALLOWED_APP_ORIGINS` | Comma-separated exact trusted origins, e.g. `https://<VERCEL_PRODUCTION_DOMAIN>`; add `http://localhost:5173` only when needed |

Generate a key in PowerShell and copy it directly to the Supabase secret form. Do not save or commit the output:

```powershell
$bytes = New-Object byte[] 32
$rng = [Security.Cryptography.RandomNumberGenerator]::Create()
$rng.GetBytes($bytes)
[Convert]::ToBase64String($bytes)
$rng.Dispose()
```

The Supabase Edge runtime must also provide `SUPABASE_URL`, `SUPABASE_ANON_KEY`, and `SUPABASE_SERVICE_ROLE_KEY` (or `SERVICE_ROLE_KEY`). Verify these runtime values in the target project. The service-role key must remain server-side.

`GOOGLE_DRIVE_BACKUP_FOLDER_ID` is intentionally not an environment variable: the folder is created/located after OAuth and its ID is stored in the restricted connection record. No additional Vercel environment variables are required; the browser uses the existing public Supabase URL and anon key only.

Keep a secure copy of the encryption key. Replacing it without decrypting and re-encrypting the stored token makes that connection unreadable; reconnect Google Drive after a lost key.

## 5. Deploy the Edge Function

Deploy the single self-contained function (no `_shared` imports):

```powershell
npx supabase functions deploy google-drive-oauth --project-ref <PROJECT_REF> --no-verify-jwt
```

The gateway JWT check must be disabled for this function because Google's redirect callback is a public `GET`. This does **not** make admin actions public: all `POST` actions validate the Supabase access token with `auth.getUser()` and check `platform_roles` for `SUPER_ADMIN`; callback requests require a one-time, expiring, user-bound state and recheck that user's role. Do not remove these in-function checks.

If deploying from the Supabase Dashboard instead, disable **Verify JWT** for this function and verify the deployed function contains the same in-function authorization checks.

## 6. Verify in the app

1. Sign in as a Super Admin and open **Platform administration > Backup settings**.
2. Connect Google Drive and complete consent as the intended platform account.
3. Confirm the page reports **Connected**, displays the account and private folder, and shows a connection date.
4. Use **Test Connection**. It refreshes access, checks the folder, uploads a temporary text file, deletes it, and records the verification time.
5. Use **Disconnect Google Drive** to revoke access and remove the locally stored token. If Google cannot confirm revocation, the app still removes the local token and reports a warning.
6. Confirm a non-Super Admin cannot use status, connect, test, or disconnect actions.

## Verification status and limitations

- Frontend build/lint checks should be run after implementation.
- No production deployment, Google API call, real OAuth flow, or database migration was run as part of this code change.
- Google account consent, token refresh/revocation, folder access, and upload/delete remain **NOT TESTED** until configured in a disposable or staging project.
- This feature only manages one platform-wide Drive account. It does not implement backup scheduling or database backup/restore.
