# QR + Face Verification Implementation Report

**Status:** Historical pre-mandatory implementation report; superseded by [QR_FACE_MANDATORY_IMPLEMENTATION_REPORT.md](./QR_FACE_MANDATORY_IMPLEMENTATION_REPORT.md)  
**Deployment:** No database migration or Edge Function was deployed  
**Historical attendance policy:** This report described optional selfie verification before the mandatory-face policy was approved. Its optional-selfie flow and retention behavior are not the current source design.

The current source requires a two-stage face-verified attempt for each check-in/check-out, blocks offline in/out replay, and retains finalized verification decisions after image deletion. Do not use the historical implementation or deployment instructions here as a description of current behavior.

## What Was Implemented

### Company and site QR

- Reused the existing `public.qr_tokens` table and current attendance RPC; no duplicate QR table was created.
- Added clear `Company QR` and `Site QR` scopes in the Company Admin Attendance UI. A site QR requires a selected branch; the database checks the employee belongs to that branch.
- The database generates 32-byte cryptographically random tokens, stores only SHA-256 hashes, and returns a raw token only to the authorized create/replace operation.
- Usage limits may be bounded or unlimited. QR use is consumed under the existing row lock in the attendance RPC; the event and consumption roll back together on validation failure.
- Added an atomic `regenerate_enterprise_attendance_qr` RPC: it revokes the old token and creates a replacement in one transaction. Failure creating the replacement rolls back the revocation.
- Added company-timezone valid-from input, live database-computed expiry preview, and calendar-month/year duration options. The expiry function now adds calendar days in the company timezone after calendar months/years.
- Added scope/site/validity/status/month/year/search filters; details include creator ID, scope, validity and remaining uses.
- Added QR history viewing from attendance events. The UI shows the latest 100 matching attendance events per QR.
- QR tokens are not selectable by authenticated users; column-level grants exclude the secret hash. RLS continues to restrict the management metadata to authorized admins.

### Geofence and QR enforcement

- Company Admins can add, edit, activate/deactivate, and delete company-wide or branch-specific geofences in **Organization → Geofences**.
- Geofence writes are Company Admin-only, audit logged, coordinate constrained, and checked so a branch belongs to the same company.
- QR check-in/out cannot bypass geofencing. A company QR must be used inside the employee’s matching company/branch geofence. A site QR must be used inside a geofence assigned to that QR’s site.
- Existing attendance sequence, company membership, employee status, idempotency, QR hash, valid-from/expiry, branch, mode and usage checks remain server-side.

### Face enrollment and verification

- Employee self-enrollment and re-enrollment require explicit enrollment consent and an active employee/company membership.
- Enrollment images are size/type checked, temporarily uploaded to the existing private `attendance-verifications` bucket, exposed to the provider only through a 60-second signed URL, then removed. Raw biometric templates are not returned to or stored in frontend code.
- The server stores only the provider subject identifier plus consent/enrollment/deletion status. Enrollment, withdrawal, deletion retry, and attendance verification actions write audit log records.
- Consent withdrawal revokes local use immediately. Provider deletion failures remain visible as pending; the employee or a Company Admin can retry provider deletion.
- Verification is bound to the exact photo and verification row. Concurrent submissions claim `PENDING` as `VERIFYING`; stale claims can be retried after one minute. Finished retries return the saved result and do not call the provider again.
- The provider must return an HMAC-authenticated response with a matching challenge, recent timestamp, unique request ID, identity/subject match, liveness success, and confidence at/above the configured threshold. Uploading a photo never marks it verified.
- Admins can inspect verification status, confidence, liveness, timestamps, and provider request IDs in Team Attendance.
- Cleanup and explicit photo deletion now recompute the attendance record’s verification state from remaining verification attempts.

## Files Changed

- `src/pages/app/AttendancePage.jsx`
- `src/pages/app/OrganizationPage.jsx`
- `src/components/attendance/TeamAttendanceManager.jsx`
- `supabase/functions/_shared/faceProvider.ts`
- `supabase/functions/verify-attendance/index.ts`
- `supabase/functions/manage-biometric-enrollment/index.ts`
- `supabase/functions/delete-attendance-verification/index.ts`
- `supabase/functions/cleanup-attendance-verifications/index.ts`
- `supabase/migrations/20261130000400_qr_face_remediation.sql`
- `README.md`
- `USER_MANUAL.md`
- `QR_SELFIE_IMPLEMENTATION_REPORT.md`
- `QR_ADMIN_USER_GUIDE.md`
- `BIOMETRIC_PROVIDER_SETUP.md`

## Migration and Deployment

New forward-only migration: `supabase/migrations/20261130000400_qr_face_remediation.sql`.

It extends existing employee/verification/QR/geofence schema, adjusts optional QR usage limits, updates QR expiry/create behavior, adds atomic QR replacement, and enforces QR/geofence and branch isolation. Historical migrations were not changed. The migration is not applied automatically; review migration history and back up the target database before deployment.

Deploy these Edge Functions only after applying the migration in staging and configuring the provider:

- `verify-attendance`
- `manage-biometric-enrollment`
- `delete-attendance-verification`
- `cleanup-attendance-verifications`

Use the contract in `BIOMETRIC_PROVIDER_SETUP.md`. Never place provider or service-role credentials in frontend environment variables.

## Verification Results

The source implementation is not equivalent to a passed live test. Record results only after running the checks; this report must be updated with their actual output.

| Check | Result |
|---|---|
| Vite production build | Not yet run for this implementation |
| Lint | Not yet run for this implementation |
| Automated test suite | No test script is defined in `package.json` |
| Migration replay / SQL execution | Not run; no staging PostgreSQL evidence |
| RLS, tenant isolation, concurrent QR scans | Not run against a live/staging database |
| Provider enrollment/verify/delete contract | Blocked until a provider implements and configures the adapter |
| Camera and physical-device tests | Not run |
| Production deployment | Not performed |

## Remaining Limitations and Risks

- Real face enrollment, matching, liveness, and provider deletion remain unavailable until an approved provider implements the documented adapter contract and its secrets are configured.
- The frontend GPS coordinate is device supplied and can be spoofed; the backend checks location/geofence policy but cannot independently attest to a physical device location.
- QR history is limited to 100 events and relies on existing attendance-event RLS. It is not a complete audit export.
- Attendance remains valid when optional selfie verification fails or is unavailable; the record remains unverified. This is intentional and matches the selected workflow.
- Offline QR attendance and offline biometric verification are not supported.
- Live migration, row-level security, storage policy, provider, concurrency, device, and full regression testing remain required before production.
