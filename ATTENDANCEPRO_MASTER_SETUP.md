# Attendance Pro Enterprise — Master Setup & Deployment Runbook

| Item | Value |
|---|---|
| Project | AttendancePro |
| Supabase project ref | `digjmgbhlqfnenkplgoo` |
| Repository path | `F:\destop\Attendance Pro Enterprise` |
| GitHub remote | `https://github.com/modernenterprises92/AttendancePro.git` |
| Last updated | 2026-12-25 |

> **Production safety:** This project is marked Production. The normal deployment
> path applies pending migrations; it does not reset the database. The optional
> reset below permanently removes public-schema objects and data. Use it only
> for an explicitly approved fresh/test database after verifying an external
> backup—not for routine production deployment.

## 1. Non-destructive application and data locks

- Keep the QR download button in `CompanyAttendanceQrManager.jsx`.
- Keep the single `Manage` button layout in `OrganizationPage.jsx`.
- Preserve face-circle framing and consent UI in `PublicQrPunchPage.jsx`.
- Preserve one-day payroll calculations and multi-tenant `company_id` isolation.
- Do not merge, split, rename, or rewrite existing files under
  `supabase/migrations/` without explicit approval of a new migration baseline.

## 2. Preflight

1. Confirm the repository root and Supabase project ref before running commands.
2. Review pending migrations and take a verified database backup outside the
   repository.
3. Use a staging project for migration and Edge Function checks before
   production.
4. Keep production credentials and provider secrets out of Git, logs, chat, and
   `VITE_` frontend variables.

## 3. Local Git identity

Run from the repository root if the console reports that local Git identity is
missing or incorrect:

```powershell
Set-Location 'F:\destop\Attendance Pro Enterprise'

git config --local user.name 'modernenterprises92'
git config --local user.email 'modernenterprises92@gmail.com'

# Verify the repository-local values.
git config --local user.name
git config --local user.email
```

### If a merge, rebase, or cherry-pick is unfinished

Check `git status` first. Run only the matching abort command if that operation
is genuinely unfinished and you intend to cancel it:

```powershell
git status

# Choose only the command matching the active operation:
git merge --abort
# or
git rebase --abort
# or
git cherry-pick --abort
```

## 4. Supabase migrations

This is the standard, non-reset deployment path. Confirm the linked project and
review the migration state before pushing:

```powershell
Set-Location 'F:\destop\Attendance Pro Enterprise'

npx supabase login
npx supabase link --project-ref digjmgbhlqfnenkplgoo
npx supabase migration list
npx supabase db push --project-ref digjmgbhlqfnenkplgoo
```

Do not clear migration history to resolve a migration mismatch. Investigate the
remote schema and migration state first; a normal `db push` should apply only
pending migrations.

## 5. Optional fresh database reset

> **Destructive and irreversible without a backup.** A reset drops every object
> and all data in `public`, then clears
> `supabase_migrations.schema_migrations`. `CASCADE` may also remove dependent
> objects outside `public`. Auth and Storage schemas are not explicitly dropped,
> but review dependencies before proceeding. After reset, reapply all
> timestamped migrations and reinstall operator-only SQL helpers.

**Recommended:** use **Fresh Reset** in the DevOps Master Console. It requires a
verified external `.dump` backup and the exact typed confirmation
`RESET PUBLIC SCHEMA`.

For a deliberate manual reset only, use the SQL below in the correct project's
SQL Editor after verifying the backup and project ref. The commands below are
commented out to prevent an accidental paste-and-run. To execute them, first
review the target, then remove the leading SQL comment markers from the
statements. The same opt-in block is at the end of
`supabase/ops/clean_company_data.sql`; installing that helper does not reset
the database.

```sql
-- BEGIN;

-- DROP SCHEMA IF EXISTS public CASCADE;
-- CREATE SCHEMA public;

-- GRANT ALL ON SCHEMA public TO postgres;
-- GRANT USAGE ON SCHEMA public TO anon, authenticated, service_role;

-- TRUNCATE TABLE supabase_migrations.schema_migrations;
-- COMMIT;
```

The broad `GRANT ALL ON SCHEMA public TO public` is intentionally omitted:
`PUBLIC` includes every database role and would grant all of them `CREATE` on
the schema. Do not add that grant without a deliberate security review.

## 6. Edge Function secrets

The production `FACE_VERIFICATION_URL` should remain unset until a real,
audited provider adapter is available. `example.com` and sample URLs are
placeholders, not working providers. See
[BIOMETRIC_PROVIDER_SETUP.md](./BIOMETRIC_PROVIDER_SETUP.md) for the provider
contract.

Keep the secrets file outside the repository or ensure it is ignored by Git.
It should contain these keys with real, approved values:

```dotenv
FACE_VERIFICATION_URL=https://YOUR_REAL_PROVIDER_HOST/adapter
FACE_VERIFICATION_SECRET=REPLACE_WITH_REAL_SECRET
FACE_VERIFICATION_MIN_CONFIDENCE=0.80
ALLOWED_APP_ORIGINS=https://your-production-domain.example
```

Replace every placeholder before deploying. `ALLOWED_APP_ORIGINS` accepts
comma-separated exact browser origins; do not include paths or trailing `/`.
`FACE_VERIFICATION_MIN_CONFIDENCE` is a decimal from `0` to `1`.

Example PowerShell command (change the file path to your secured file):

```powershell
$SecretsFile = 'C:\secure\AttendancePro\production.secrets.env'
if (-not (Test-Path -LiteralPath $SecretsFile -PathType Leaf)) {
    throw "Secrets file not found: $SecretsFile"
}

npx supabase secrets set `
  --env-file $SecretsFile `
  --project-ref digjmgbhlqfnenkplgoo

npx supabase secrets list --project-ref digjmgbhlqfnenkplgoo
```

Never paste real secret values into this runbook or commit the secrets file.

## 7. Edge Functions deployment

Deploy in this order so the core attendance functions are handled first:

```powershell
$ProjectRef = 'digjmgbhlqfnenkplgoo'
$Functions = @(
    'manage-biometric-enrollment',
    'verify-attendance',
    'web-qr-punch',
    'manage-qr-credentials',
    'cleanup-attendance-verifications',
    'delete-attendance-verification',
    'create-razorpay-order',
    'verify-razorpay-payment',
    'razorpay-webhook',
    'google-drive-oauth'
)

foreach ($fn in $Functions) {
    Write-Host "Deploying $fn ..." -ForegroundColor Cyan
    npx supabase functions deploy $fn --project-ref $ProjectRef
    if ($LASTEXITCODE -ne 0) {
        throw "Failed deploying $fn"
    }
}
```

If the Supabase CLI asks to deploy to AttendancePro
(`digjmgbhlqfnenkplgoo`), verify the target and confirm only when the deployment
is approved. A remote deployment does not require Docker to be running locally.

## 8. Post-deployment verification

### CLI and Dashboard

```powershell
npx supabase functions list --project-ref digjmgbhlqfnenkplgoo
```

- In **Supabase Dashboard → Edge Functions**, verify the latest deployment
  timestamps for `manage-biometric-enrollment`, `verify-attendance`, and
  `web-qr-punch`.
- For billing and OAuth functions, limit checks to approved preflight or
  invalid-payload rejection tests. Do not create real charges or OAuth
  connections without authorization.

### Staging attendance smoke test

1. Create a test admin in **Authentication → Users** and configure a test
   company, branch, employee, and QR.
2. If a verified face provider is configured, test enrollment and confirm there
   are no provider connectivity or confidence-threshold errors.
3. Open a fresh QR and verify site GPS coordinates and a successful check-in.
4. Verify same-day check-out.

### Fail-closed checks

Confirm these cases are rejected:

- Wall, blank frame, or an incorrect face.
- Expired or reused `attempt_id`.

## 9. Quick error reference

| Error | Likely cause | Next check |
|---|---|---|
| `503` or empty logs on `manage-biometric-enrollment` | Boot error or unset/unreachable provider URL | Check function logs and provider configuration; do not use a placeholder URL. |
| `unable to connect to the face verification provider` | Incorrect URL, DNS failure, provider down, or timeout | Check provider health and the exact HTTPS endpoint. |
| `provider is unavailable; enrollment was not stored` | Provider 5xx, timeout, or cold start | Check provider logs, availability, and quota. |
| Confidence threshold rejection | Threshold or provider score scale mismatch | Confirm `FACE_VERIFICATION_MIN_CONFIDENCE` is `0`–`1` and review the provider contract. |
| `42710` / type `company_status` already exists | Existing remote schema conflicts with a migration | Review migration history and schema; do not reset a database with data to bypass the error. |
| `[BLOCKED]` local Git identity mismatch | Repository-local `user.name` or `user.email` is missing | Apply the commands in [Section 3](#3-local-git-identity). |
| `[BLOCKED]` unfinished merge/rebase | Git operation is still active | Review `git status`; only abort the matching operation if intended. |
