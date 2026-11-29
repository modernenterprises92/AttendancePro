# Phase 2 Security Remediation

## Status

Database changes are implemented as new migrations only. No migration has been deployed automatically. Frontend and Edge Function changes require build verification and live staging tests before deployment.

## Database migration

- **New migration:** `supabase/migrations/20261130000100_phase2_security_remediation.sql`
- **Depends on:** `20261130000000_security_hardening.sql` and the complete migration history.
- **Production deployment:** Not performed.

## Fixes

### SEC-F-003 - Deactivated employee access

- **Original issue:** Employee deactivation could leave privileged membership rows active or rely on partial role handling.
- **Changed files:** `supabase/migrations/20261130000000_security_hardening.sql`, `supabase/migrations/20261130000100_phase2_security_remediation.sql`.
- **Technical solution:** Phase 2 backfills every linked membership for inactive employees to `is_active=false`. The employee-status RPC revokes every company membership when deactivated. Company access and role helpers require an active company and membership.
- **Security impact:** Deactivated accounts lose company and role access, including previously privileged membership roles.
- **Migration required:** Yes.
- **Testing required:** Reactivate/deactivate EMPLOYEE, MANAGER and COMPANY_ADMIN records; verify all direct table and RPC access is denied after deactivation.

### Attendance event sequence

- **Original issue:** Duplicate check-ins, invalid check-outs, repeated breaks and concurrent state changes were not consistently rejected.
- **Changed files:** `supabase/migrations/20261130000100_phase2_security_remediation.sql`.
- **Technical solution:** A new 7-argument `record_attendance_event` overload preserves the existing 6-argument signature. The RPC locks the employee and attendance record, checks idempotency before mutation, rejects duplicate in/out, requires active break and session state, and prevents multiple active breaks or check-out with an active break.
- **Security impact:** Server-controlled attendance transitions reduce out-of-order and duplicate records.
- **Migration required:** Yes.
- **Testing required:** Concurrent CHECK_IN, duplicate CHECK_IN/CHECK_OUT, CHECK_OUT without check-in, BREAK_START twice, BREAK_END without break and cross-company employee IDs.

### Attendance original timestamp and offline replay

- **Original issue:** Offline events did not preserve an original timestamp and could not validate replay order correctly.
- **Changed files:** `src/pages/app/AttendancePage.jsx`, `src/lib/offlineAttendanceQueue.js`, database RPC migration.
- **Technical solution:** The queue schema now stores `occurredAt`, `createdAt`, `lastSyncAttemptAt` and `syncError`. Pending events are sorted chronologically. Replay sends `p_occurred_at` and failed synchronization stays in the queue. Duplicate synchronization is prevented by idempotency lookup. The RPC accepts timestamps only within 24 hours in the past or 5 minutes in the future and stores the original validated timestamp.
- **Security impact:** Pending events are not silently deleted, replay order is stable and suspicious timestamps are rejected.
- **Migration required:** No for IndexedDB; yes for RPC timestamp support.
- **Testing required:** Offline airplane-mode check-in/check-out, repeated replay, stale/future timestamps, failed network synchronization, browser restart and queue ownership isolation.

### GPS trust

- **Original issue:** Caller-supplied GPS was accepted without attestation.
- **Changed files:** `supabase/migrations/20261130000100_phase2_security_remediation.sql`.
- **Technical solution:** Server-side validation now rejects incomplete coordinates and values outside latitude/longitude ranges. Geofence matching remains but is not described as cryptographically trusted.
- **Security impact:** Invalid coordinates are rejected and geofence calculations remain server-side.
- **Remaining limitation:** Browser GPS provenance is still not cryptographically attested. High-assurance deployments require a device attestation provider.
- **Migration required:** Yes.
- **Testing required:** Invalid coordinates, geofence boundary, remote attendance and QR bypass behavior.

### QR and idempotency

- **Original issue:** QR token consumption could be inconsistent with duplicate replay.
- **Changed files:** `supabase/migrations/20261130000100_phase2_security_remediation.sql`.
- **Technical solution:** Existing event idempotency is checked before QR consumption and mutations. QR checks remain atomic in the RPC; event replay returns the existing event ID for the same employee/company/key.
- **Security impact:** Duplicate replay does not create duplicate events or consume a second QR use.
- **Migration required:** Yes.
- **Testing required:** Concurrent duplicate submission with and without QR, QR expiry, max-use boundaries and replay after partial network failure.

### RLS tenant isolation

- **Original issue:** Deactivated employees and inactive companies could remain in helper-based authorization paths.
- **Changed files:** `supabase/migrations/20261130000100_phase2_security_remediation.sql`.
- **Technical solution:** `has_company_access()` and `has_company_role()` require active company and active membership; the Employee select policy excludes inactive employees. Super Admin remains explicitly scoped.
- **Security impact:** Tenant access is revoked at the central helper and scoped employee policy.
- **Migration required:** Yes.
- **Testing required:** Company A/B reads, employee self-only reads, manager limits, company-admin mutations, Super Admin access and inactive company attempts.

### Storage ownership

- **Original issue:** Storage select/delete policy ownership was incomplete.
- **Changed files:** `supabase/migrations/20261130000100_phase2_security_remediation.sql`.
- **Technical solution:** New insert/select/delete storage policies require the bucket, exact UUID path and linked active employee record. Company Admin is allowed to read/delete company employee verification objects.
- **Security impact:** Direct cross-company or cross-employee storage access is blocked by RLS.
- **Migration required:** Yes.
- **Testing required:** Upload valid/invalid path, employee read/delete own file, Company Admin read/delete, manager denied, deactivated employee denied and cross-company denied.

### Biometric provider binding

- **Original issue:** Provider booleans were not bound to an enrolled employee subject.
- **Changed files:** `supabase/migrations/20261130000000_security_hardening.sql`, `supabase/migrations/20261130000100_phase2_security_remediation.sql`, `supabase/functions/verify-attendance/index.ts`.
- **Technical solution:** Database stores provider evidence fields and biometric subject ID. Verification RPC requires employee enrollment. Edge Function rejects mismatched subject IDs and requires identity and liveness provider booleans.
- **Security impact:** An image cannot be marked verified against a mismatched or missing employee subject.
- **Migration required:** Yes.
- **Remaining limitation:** A real provider must be configured and subjects enrolled. No provider-only claims are accepted by the database path.
- **Testing required:** Provider unavailable, enrolled/mismatched subject, liveness false, identity false, confidence threshold, invalid payload and repeat verification.

## Migration rollback considerations

The migration is additive where possible:

- Membership backfill is a data update and should be reviewed before rollback.
- Helper functions are replaced; rollback must restore prior helper definitions.
- Employee select and storage policies are replaced/dropped and recreated; preserve a copy of prior policies before production.
- The attendance RPC gains a backward-compatible overload. The 6-argument wrapper remains for existing clients.
- Biometric and attendance evidence columns are retained for auditability and should not be dropped in a rollback.
- A rollback migration can restore prior RPC/helper/policy bodies but should not delete added columns or backfilled audit data without approval.

## Environment

Configure Supabase Edge secrets:

- `ALLOWED_APP_ORIGINS`
- `FACE_VERIFICATION_URL`
- `FACE_VERIFICATION_SECRET`

Frontend variables remain public Supabase URL and anon/publishable key. Never add a service-role key to `VITE_*` variables or browser code.

## Testing and deployment gate

Do not deploy until:

1. Migration is applied to a disposable local/staging database.
2. Migration SQL parses and applies from the full migration history.
3. RLS integration tests pass across two companies.
4. Attendance concurrent-state tests pass.
5. Offline replay tests pass after browser restart and network recovery.
6. Storage employee/admin/cross-company tests pass.
7. Edge providers are configured and subject IDs are enrolled.
