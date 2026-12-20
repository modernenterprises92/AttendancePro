# QR + Face Verification Codebase Audit

**Audit date:** 2026-11-29  
**Scope:** Static inspection of QR attendance, attendance/GPS/geofence RPCs, offline replay, selfie capture, provider verification, related RLS/storage policies, and project documentation.  
**Changes made for this audit:** This report only. No application source or SQL was changed for this audit.  
**Production status:** Not verified; no live Supabase database or configured biometric provider was available for execution tests.

## Executive Summary

- The QR generator and QR management UI are present in `src/pages/app/AttendancePage.jsx`; the earlier statement that the generator UI is incomplete does not match the current source.
- The database reuses one `public.qr_tokens` table. Tokens are generated from 32 random bytes, only a SHA-256 hash is stored, and the latest attendance RPC validates and consumes QR use under a row lock.
- Fixed-day, calendar-month/year, custom duration, valid-from, expiry, revocation, use limit, and nullable branch/company-wide QR behavior are represented in the existing schema and UI.
- The `public.geofences` table and server-side distance checks exist, but no geofence administration UI or geofence write policy/RPC was found. QR coordinates are metadata and are not used as a geofence.
- Selfie capture is distinct from biometric verification. The page captures and uploads an image; the Edge Function calls a configured HTTPS provider and checks match, subject ID, and liveness fields. If the provider is not configured, the function reports `UNAVAILABLE`.
- No employee face enrollment UI or provider enrollment/deletion flow exists. The current workflow requires an operator to populate `employees.biometric_subject_id` outside the app.
- Attendance is committed by `record_attendance_event` before optional selfie verification. An invalid or failed selfie does not roll back or prevent the already-recorded attendance event.
- Live migration, RLS, Storage, provider, camera, concurrency, and end-to-end tests were not run. `SELFIE_FACE_VERIFICATION_REPORT.md` was not present during inspection.

## 1. Existing Files and Functions

### React and browser code

| File | Existing responsibility |
|---|---|
| `src/pages/app/AttendancePage.jsx` | Admin QR generator/management, employee QR scanning, attendance event submission, GPS capture, selfie camera and upload, provider capability check, and consent/delete UI. |
| `src/components/attendance/TeamAttendanceManager.jsx` | Loads team attendance and supports audited corrections. It selects `verified` and `verification_status`, but does not render those fields or provider verification history. |
| `src/lib/offlineAttendanceQueue.js` | Stores offline events in IndexedDB keyed by idempotency key, preserves `occurredAt`, sorts pending events by event time, and retains failed synchronization attempts. |
| `package.json` | Includes `@zxing/browser` for QR reading and `qrcode.react` for QR rendering. No automated test script is defined. |

### Relevant SQL migrations / schema history

| Migration | Relevant implementation |
|---|---|
| `supabase/migrations/20261126000000_multi_tenant_foundation.sql` | Creates `qr_tokens`, `geofences`, `attendance_photos`, and `attendance_verifications`; enables and forces RLS. |
| `supabase/migrations/20261126000400_secure_attendance_rpc.sql` | Initial `record_attendance_event` implementation with QR/geofence checks. |
| `supabase/migrations/20261126000500_biometric_verification_hardening.sql` | Private `attendance-verifications` bucket, initial biometric consent RPC, photo/verification RLS policies. |
| `supabase/migrations/20261127000000_phase12_security_remediation.sql` | Replaces scoped RLS/storage policies, adds tenant-link trigger, retention fields/index, and replaces attendance/biometric functions. |
| `supabase/migrations/20261129000500_qr_attendance_and_leave_permissions.sql` | Adds QR usage limits and a legacy short-lived QR generator. |
| `supabase/migrations/20261130000000_security_hardening.sql` | Adds `employees.biometric_subject_id`; hardens attendance and biometric functions, including active-employee and enrollment-subject checks. |
| `supabase/migrations/20261130000100_phase2_security_remediation.sql` | Further replaces attendance RPC and storage policies; adds active-employee storage checks. |
| `supabase/migrations/20261130000200_enterprise_qr_attendance.sql` | Adds QR metadata/constraints/indexes and implements calendar validity, enterprise generation/revocation, and the latest QR-aware attendance RPC. |
| `supabase/migrations/20261130000300_attendance_and_leave_grants.sql` | Grants authenticated reads needed by QR and Leave & Shifts pages; RLS remains the row boundary. |

The inspected migration set contains one `qr_tokens` table and the existing attendance biometric tables. No duplicate QR or biometric table was found. Historical migrations define successive versions of the same RPCs; the latest function definition in migration order is the operative one after the full chain is applied.

### Edge Functions and documentation

- `supabase/functions/verify-attendance/index.ts`: authenticated capability check and provider-backed verification.
- `supabase/functions/delete-attendance-verification/index.ts`: owner-checked deletion of attendance photos/verification metadata.
- `supabase/functions/cleanup-attendance-verifications/index.ts`: service-role-scheduled retention cleanup.
- `README.md` and `USER_MANUAL.md`: document `FACE_VERIFICATION_URL`, `FACE_VERIFICATION_SECRET`, expected provider fields, manual subject-ID setup, and cleanup scheduling.
- `SELFIE_FACE_VERIFICATION_REPORT.md`: not found at audit time.

## 2. Existing Database Schema

### QR and location

- `public.qr_tokens` starts with `id`, `company_id`, nullable `branch_id`, unique `token_hash`, `expires_at`, `used_at`, and `created_at`.
- The enterprise QR migration adds `name`, `valid_from`, `status`, `attendance_mode`, location name/coordinates, revocation fields, day/month/year duration fields, and `qr_metadata`.
- Constraints cover QR status/mode, paired coordinate presence/ranges, and non-negative duration components. Indexes cover company/status/expiry and company/branch/validity.
- `branch_id` is nullable: `NULL` represents company-wide QR; a non-NULL branch represents site-specific QR. A tenant-link trigger validates that a branch belongs to the same company.
- `public.geofences` contains company, nullable branch, latitude/longitude, radius, and active state.

### Attendance and biometrics

- `attendance_records` stores GPS coordinates, `verified`, and `verification_status`.
- `attendance_events` stores event time, GPS, idempotency key, sync status, and payload. The current RPC records the QR ID/validation result in this payload.
- `attendance_photos` stores company/attendance record, storage path, consent timestamp, and retention deadline.
- `attendance_verifications` stores provider, status, confidence, liveness flag, provider payload, and verification timestamp. Later migrations add provider request/model/subject fields.
- `employees.biometric_subject_id` stores an opaque provider subject identifier. No biometric template is stored in this column, but it is on the general employee row rather than a provider-private enrollment store.
- `company_settings` supplies company timezone and biometric retention days. `company_branches` also has a timezone field, but QR expiry uses the company timezone.

## 3. Existing QR Implementation

### Generation and management

- The Company Admin Attendance UI contains a generator, active-company selector, optional branch selector, location fields, valid-from input, duration presets/custom duration, usage limit, attendance mode, duplicate-branch option, PNG download, print/share, and search/status/month/year filters.
- It calls `create_enterprise_attendance_qr`. That `SECURITY DEFINER` RPC checks authenticated Company Admin role, validates branch/company and coordinates, serializes duplicate branch QR creation with an advisory transaction lock, generates a 32-byte random token, and stores only `SHA-256(token)`.
- The raw token is returned to the authorized browser once and placed in the QR payload. It is not recoverable from the stored hash.
- `revoke_attendance_qr` locks the row, checks Company Admin authorization, sets the revoked status/timestamps, and writes an audit log.
- QR creation also writes an audit log. QR use increments `use_count` and records `qr_id` in `attendance_events.payload`; no separate administrator QR-scan/audit-history screen was found.
- The duplicate-prevention option applies to an existing active QR for a specific non-null branch. Company-wide QR duplicates are not checked by this branch-only condition.
- The management list loads at most 200 QR rows. Existing codes cannot be recovered for download after the generation screen is lost because only hashes are stored.

### Consumption, usage, idempotency, and attendance integration

- The latest `record_attendance_event` validates authenticated company access and an active employee, validates timestamp/GPS bounds, and checks an existing idempotency key before QR consumption.
- For a supplied QR on check-in/check-out, it locks the matching token row and validates company, revocation/status, valid-from, expiry, use limit, attendance mode, and employee branch.
- Use count and event writes occur in the same PostgreSQL transaction. A later validation exception rolls back consumption; a repeated successful idempotency key returns its prior event before consuming another use.
- Branch-specific QR requires exact equality with the employee’s `branch_id`. A company-wide QR has no branch restriction.
- A QR is optional at the UI/RPC level. Check-in/check-out may proceed without one when the company’s geofence/remote-attendance rules allow it.
- QR attendance is online-only in the UI: an event containing a QR token is rejected rather than queued offline. Offline events without QR retain original timestamps/idempotency and replay sequentially.

## 4. Validity Audit

| Requirement | Source evidence / status |
|---|---|
| Fixed days | Supported, including 1/7/15/30-day presets. |
| Calendar months/years | Supported by `add_calendar_months`; month-end clamping uses the last valid target-month day. |
| Custom days/months/years | Supported; the SQL expiry helper requires a positive total duration. |
| Valid-from | Stored as `timestamptz` and checked by the attendance RPC against server time. |
| Expiry | Stored as `timestamptz` and checked by the RPC against server time. |
| Automatic expiration | Scan rejection is enforced from `expires_at`; a scheduled job is not needed for enforcement. The persisted `status` may remain `ACTIVE` after wall-clock expiry until a use-limit transition; the UI derives `EXPIRED` from expiry when rendering. |
| Manual revocation | Supported through Company Admin-only `revoke_attendance_qr`. |
| Timezone | Expiry uses the company timezone for calendar arithmetic and timestamptz comparisons. The UI converts `datetime-local` from the browser’s local timezone to ISO; if the browser timezone differs from the company timezone, the entered wall time may not mean the intended company-local time. Branch timezone is not used. |

## 5. Existing Biometric Implementation

### Photo capture vs match vs liveness

1. **Photo capture:** The Attendance page requires a current attendance record, user consent, and provider capability before opening the front-facing camera. Current source has live preview, capture/retake, JPEG compression, upload progress, and camera error messages. These are source-code observations, not camera-device test results.
2. **Photo registration:** `record_attendance_biometric` checks that the signed-in user owns an active employee profile and that the employee has a non-empty `biometric_subject_id`; it records `attendance_photos.consent_at`, retention deadline, an initial `UNAVAILABLE` verification row, and an audit log.
3. **Face match:** The Edge Function creates a 60-second signed URL and sends it with employee, company, and attendance IDs to the configured HTTPS provider. It requires provider `verified`, `identity_verified`, subject ID equal to the stored employee subject, and `liveness_verified` to set the record to `VERIFIED`.
4. **Liveness:** It is a provider-returned boolean. There is no client-side liveness check, and none is simulated in the React code.

### Storage, consent, retention

- The `attendance-verifications` bucket is private and restricts file size/MIME types.
- Storage policies scope upload paths to company/attendance UUID paths and the owning active employee; later policies scope reads/deletes to the employee or Company Admin.
- The verification Edge Function creates a short-lived signed URL server-side. The Edge Function does not log the signed URL.
- Consent is stored per uploaded attendance photo (`consent_at`) and audit logged. There is no enrollment-consent record, consent policy version, or provider-template withdrawal workflow.
- Retention days are clamped to 1–365, defaulting to 30. A cleanup Edge Function exists and is protected by the service-role bearer; a trusted scheduler must invoke it. No scheduler configuration was found in the repository.

## 6. Missing UI Components

- **Geofence administration:** No geofence UI was found in Attendance or Organization pages. The migration set exposes only a geofence SELECT policy; no geofence create/update/delete policy or admin RPC was found.
- **Face enrollment/re-enrollment:** No employee enrollment screen, admin authorization flow, provider enrollment action, or provider-side template deletion action exists. The app expects the subject ID to be set manually.
- **Verification history:** Team Attendance selects `verified` and `verification_status` but does not display them. No admin UI displays provider request IDs, liveness, confidence, photo consent/retention, or verification attempts.
- **QR audit history:** QR create/revoke logs exist, and scans appear in attendance event payloads, but no admin audit-history view was found.
- **Company-wide duplicate prevention:** The UI label correctly says “Prevent duplicate active branch QR”; the server check does not apply when `branch_id` is null.

## 7. Security Weaknesses and Findings

| # | Severity | File | Lines | Vulnerability | Confidence |
|---|----------|------|-------|---------------|------------|
| 1 | 🟠 HIGH | `supabase/functions/verify-attendance/index.ts` | 199-270 | No confidence threshold, response freshness/challenge, or replay/idempotency control; `request_id` is optional. | 9/10 |
| 2 | 🟠 HIGH | `supabase/functions/verify-attendance/index.ts` | 128-140 | Edge verification checks user ownership but not active employment or active company membership, so a deactivated owner can attempt verification of an existing record/photo. | 8/10 |
| 3 | 🟠 HIGH | `supabase/migrations/20261130000000_security_hardening.sql`; `src/pages/app/AttendancePage.jsx` | 345-395; 686-757 | No enrollment workflow exists; verification depends on manually populated `biometric_subject_id`. | 10/10 |
| 4 | 🟠 HIGH | `src/pages/app/AttendancePage.jsx`; `supabase/migrations/20261130000200_enterprise_qr_attendance.sql` | 316-358; 371-526; 686-757 | Attendance is committed before optional selfie verification; a failed selfie does not prevent or roll back the attendance event. | 10/10 |
| 5 | 🟡 MEDIUM | `supabase/functions/delete-attendance-verification/index.ts` | 120-178 | Deleting one requested photo removes its object/metadata without clearing the record’s verified flag or verification row. | 9/10 |
| 6 | 🟡 MEDIUM | `supabase/migrations/20261130000200_enterprise_qr_attendance.sql` | 501-527 | QR location coordinates are not checked; any valid QR bypasses the geofence condition, and geofences are checked company-wide rather than by branch. | 10/10 |
| 7 | 🟡 MEDIUM | `supabase/functions/verify-attendance/index.ts` | 234-256 | One verification response updates every verification row for the attendance record, not a specific photo/attempt; concurrent/repeated attempts are not serialized. | 9/10 |
| 8 | 🟡 MEDIUM | `src/components/attendance/TeamAttendanceManager.jsx` | 66-68; 176-184 | Admin team view fetches verification flags but does not render them or verification history. | 10/10 |

### Finding details

1. **Provider response hardening:** Confidence is recorded but not part of the `verified` decision. The code accepts no required response timestamp or challenge and treats `request_id` as optional. A provider response is trusted over HTTPS with a bearer-authenticated request, but the code has no application-level request correlation or replay check. Add a configured threshold, per-request nonce/challenge, response freshness validation, required provider request ID, idempotency, and timeout in a new Edge Function contract.
2. **Deactivated access:** `verify-attendance` loads `employees.id,user_id` and checks only the user ID. It does not select/check `employment_status`, active membership, or company status before calling the provider and updating verification. Add server-side active employee/company membership checks; preserve a separate privacy deletion path for former employees.
3. **Enrollment and consent:** `record_attendance_biometric` rejects an employee without `biometric_subject_id`, but no app flow creates or verifies that binding. README instructs operators to set the value manually. Consent currently covers an attendance photo, not enrollment or re-enrollment; withdrawal deletes attendance evidence but has no provider-template deletion call.
4. **Attendance coupling:** The UI first invokes `record_attendance_event`; selfie submission is a separate optional action. The RPC does not inspect a selfie result. If business policy requires selfie as a prerequisite, it must be enforced server-side with a transactional design; a React-only requirement would be bypassable.
5. **Deletion state integrity:** The full-record deletion branch clears `attendance_records.verified`; the requested-single-path branch does not. This can leave `verified=true` after associated evidence is removed. Recompute/reset verification status when the last evidence is deleted, and update the exact verification attempt atomically.
6. **Location integration:** The QR stores `location_lat/lng`, but the attendance RPC uses only geofence rows for distance checks. Its geofence query filters by company and `is_active`, not branch. When a QR is valid, `not v_qr_valid` makes the geofence failure condition false. Define whether QR is an intentional location bypass; otherwise bind QR location/branch to the geofence and validate server-side. Browser GPS remains client-provided and can be spoofed.
7. **Concurrent verification attempts:** `attendance_verifications` has no per-photo attempt key/unique constraint; the Edge Function update is filtered only by attendance record and company. Add a specific verification ID/idempotency key and update exactly one row per attempt.
8. **Admin visibility:** Verification details are not rendered in Team Attendance; the UI cannot currently satisfy the requirement for admin inspection of QR and verification history.

## 8. Required Migrations

No new migration is needed merely to use the QR schema and generator already present, provided the full migration history has been applied.

If implementing the gaps, create new timestamped migrations without editing historical files:

1. **Geofence administration:** Add least-privilege Company Admin write policies or role-checked RPCs for the existing `geofences` table. Preserve tenant branch checks.
2. **Biometric enrollment/consent:** Extend the existing employee/attendance biometric records (do not create a duplicate biometric system) with durable enrollment status, consent/withdrawal metadata, provider identity binding, and any needed uniqueness/idempotency constraints. First inspect existing subject IDs for duplicates and confirm provider key semantics before constraints/backfill.
3. **Verification attempt integrity:** Add a per-attempt idempotency/challenge identifier and any response-freshness metadata to existing verification records, with appropriate uniqueness/indexes. Ensure RLS does not expose provider-private fields unnecessarily.
4. **Audit history:** Existing attendance events and audit logs may support a read-only admin history view without schema changes. Add schema only if required fields are missing after a staging data review.

## 9. Backward Compatibility Risks

- The latest attendance function is replaced in successive migrations and has both legacy 6-argument and timestamp-aware 7-argument call shapes in the migration history. Keep both signatures or provide a tested wrapper when changing it.
- New QR logic relies on enterprise columns/defaults added by `20261130000200`; applying only a later grant SQL to a fresh database will not create the required schema/functions.
- A new confidence threshold or provider challenge contract will reject current provider responses unless the provider is updated first. Current README documents `confidence`, `request_id`, and `model` as optional.
- Replacing manual subject-ID provisioning with an enrollment flow must preserve existing employees and handle null, duplicate, or stale subject IDs. Do not overwrite or drop the existing column until a staged migration/backfill is verified.
- Changing the meaning of `verified` or making selfie mandatory can affect existing attendance workflows and team corrections. Define how records with `UNAVAILABLE` status are treated.
- Changing QR/geofence interaction may reject check-ins that currently succeed through a valid QR or remote-attendance permission. Confirm company policy before changing it.
- Keep migration history immutable for databases where these migration versions may already have been applied.

## 10. Recommended Implementation Order

1. Confirm required attendance policy: optional selfie vs mandatory selfie; whether QR may bypass GPS/geofence; and whether branch-specific geofences are required.
2. Select/confirm the real provider and its enrollment, verification, response-authentication, confidence scale, liveness, deletion, timeout, and retention contracts.
3. Implement employee-consented enrollment and authorized re-enrollment using the existing biometric schema where possible; prevent clients from writing trusted subject IDs.
4. Harden Edge Functions: active employee/membership checks, strict provider response validation, minimum confidence, request challenge/freshness, retry idempotency, timeouts, specific verification-row updates, and provider deletion on withdrawal.
5. Add geofence management for the existing table and clarify branch/QR/GPS policy without creating duplicate tables.
6. Add admin views for QR creation/revocation/usage audit and biometric verification status/history.
7. Apply migrations to a disposable/staging Supabase database; run tenant/RLS/storage, SQL boundary, concurrency/idempotency, provider, camera, retention, and regression tests.
8. Deploy only after staging evidence and approved production change control.

## Verification Status

- Static source inspection: **completed for the files and migrations listed above**.
- Build/lint: **not run for this audit**; the earlier report’s pass was not re-executed here.
- Automated test suite: **not available as an npm script** in the inspected `package.json`.
- Live migrations/RLS/Storage/provider/device tests: **not run**; no staging database, provider credentials/configuration, or physical camera test was available.
- Production readiness: **not established**.
