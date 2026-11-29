# Attendance Pro Enterprise - Phase 1 Security Audit

**Audit date:** 2026-11-29
**Scope:** Supabase database, RLS, RPCs, authentication, attendance, storage, Edge Functions, secret handling and frontend integration
**Audit mode:** Read-only; no application or migration changes were made.

## 1. Overall Security Assessment

The project has a strong foundational tenant model: RLS is enabled and forced on tenant tables, security-sensitive RPCs use `SECURITY DEFINER` with `set search_path`, and many cross-company foreign-key relationships are checked by triggers. The frontend also does not contain the Supabase service-role key.

The implementation is not yet suitable for production sign-off. The highest risks are identity-bound biometric verification, client-supplied GPS provenance, deactivation inconsistencies, and attendance state/idempotency weaknesses. Several weaknesses could permit inaccurate attendance records or fail to revoke access consistently.

## 2. Multi-Tenant Isolation Assessment

**Assessment: Conditionally adequate, but dependent on active membership and helper-function correctness.**

Positive controls:

- RLS is enabled and forced on the listed company/employee tables.
- `has_company_access()` and `has_company_role()` centralize company membership checks.
- Tenant cross-links are validated through `validate_tenant_foreign_keys()`.
- Company, employee and attendance paths consistently include `company_id` checks.
- Edge Functions verify authenticated users before service-role database access.

Residual risks:

- Super-admin helper functions intentionally bypass company-membership restrictions.
- One deactivation path does not revoke access for every company role.
- RLS policies rely on helper functions that do not require the company or employee to remain active in all authorization decisions.
- Several service-role Edge Function operations intentionally bypass RLS and require exact input/ownership checks.

## 3. Critical Issues Requiring Immediate Correction

1. Make biometric verification binding employee-specific; do not rely only on provider `verified`/`liveness_verified` booleans.
2. Replace or supplement caller-supplied GPS coordinates with a server-verifiable or attested location proof.
3. Deactivate every linked company membership role, not only `EMPLOYEE`, and enforce active employee/employment status consistently.
4. Add server-side attendance state validation and make QR/idempotency replay behavior atomic.
5. Review all migration order and constraints before production deployment.

## 4. Recommended Fixing Sequence

1. Revoke and recertify all active memberships for deactivated employees.
2. Introduce employee biometric enrollment and provider identity binding.
3. Add attendance state machines, constraints and atomic QR/idempotency handling.
4. Replace unauthenticated GPS trust with device attestation or a server-supported location verification mechanism.
5. Add missing indexes, uniqueness rules and cross-table constraints.
6. Restrict Edge Function CORS and harden provider response validation.
7. Add database integration/security tests and tenant isolation tests.

## 5. Findings

### SEC-F-001

- **Finding ID:** SEC-F-001
- **File path:** `supabase/functions/verify-attendance/index.ts`
- **Exact function/table/policy name:** Edge Function `verify-attendance`; `attendance_verifications`; `attendance_records`
- **Existing implementation:** The function authenticates the caller, verifies the caller owns the employee record, creates a signed selfie URL and sends only `image_url` to the external provider. It trusts provider `verified`, `liveness_verified` and optional `confidence`, then updates the attendance record to verified.
- **Security weakness:** There is no employee enrollment reference, provider subject identity or cryptographically recorded enrollment template. Provider liveness/face booleans are not bound to the linked employee. A submitted selfie is only confirmed to be a live/valid image, not proven to belong to the employee.
- **Risk level:** **CRITICAL**
- **Recommended fix:** Store an authorized biometric enrollment/reference in secure storage or a biometric provider identity record. Send a stable employee/provider identity and compare against that enrollment. Require provider identity match plus liveness, enforce provider confidence thresholds, persist provider request/model identifiers and reject negative/ambiguous provider responses.
- **Dependencies:** Biometric provider capability and API, employee enrollment workflow, reference lifecycle and revocation, consent retention policy.
- **New migration required:** Yes.

### SEC-F-002

- **Finding ID:** SEC-F-002
- **File path:** `supabase/migrations/20261127000000_phase12_security_remediation.sql`
- **Exact function/table/policy name:** `public.record_attendance_event`; `attendance_records.latitude/longitude`
- **Existing implementation:** The RPC receives `p_latitude` and `p_longitude`, compares them with configured geofences and stores them on the attendance record.
- **Security weakness:** Browser/device coordinates are entirely client-supplied and not signed or attested. Any caller can provide a fabricated location inside a geofence.
- **Risk level:** **HIGH**
- **Recommended fix:** Add server-verifiable location attestation or signed location/time/nonce proofs from a trusted device SDK. Persist attestation status, timestamp and verification provenance. Reject stale, unsigned or unverifiable proofs where high-integrity attendance is required.
- **Dependencies:** Device attestation provider, clock/nonce infrastructure, mobile/native client support and key management.
- **New migration required:** Yes.

### SEC-F-003

- **Finding ID:** SEC-F-003
- **File path:** `supabase/migrations/20261129000700_employee_access_deactivation.sql`
- **Exact function/table/policy name:** `public.set_employee_access_status`
- **Existing implementation:** On deactivation, it updates `employees.employment_status` and only sets `company_members.is_active=false` when the membership role is exactly `EMPLOYEE`. Reactivation inserts or reactivates only an `EMPLOYEE` membership.
- **Security weakness:** A linked MANAGER or COMPANY_ADMIN retains active membership when the corresponding employee record is deactivated. Reactivation can leave an existing privileged role unchanged or replace role semantics.
- **Risk level:** **HIGH**
- **Recommended fix:** Deactivate every linked `company_members` row regardless of role. Reactivate only through an explicit company-admin role policy and never automatically assign privileged roles. Add an authorization invariant tying `employment_status='ACTIVE'` to employee-linked membership.
- **Dependencies:** Existing membership audit, privileged-role review, employee deactivation workflow.
- **New migration required:** Yes.

### SEC-F-004

- **Finding ID:** SEC-F-004
- **File path:** `supabase/migrations/20261127000000_phase12_security_remediation.sql`
- **Exact function/table/policy name:** `public.record_attendance_event`
- **Existing implementation:** Attendance events are inserted with a unique `(company_id, idempotency_key)`, while the RPC mutates record/check-in/check-out fields and break records.
- **Security weakness:** There is no complete state-machine validation. CHECK_OUT can occur without CHECK_IN, CHECK_IN can be repeated and breaks can be submitted for a record that does not exist or is malformed. The break implementation was later made safer, but the base RPC still lacks state/sequence invariants.
- **Risk level:** **HIGH**
- **Recommended fix:** Enforce legal transitions: valid CHECK_IN -> BREAK_START/END -> CHECK_OUT; reject out-of-sequence events; prevent repeated CHECK_IN/CHECK_OUT; lock the attendance record before mutation; and return the existing event/record result for idempotent retries.
- **Dependencies:** Attendance policy configuration, timezone handling, shift rules and admin corrections.
- **New migration required:** Yes.

### SEC-F-005

- **Finding ID:** SEC-F-005
- **File path:** `supabase/migrations/20261127000000_phase12_security_remediation.sql`
- **Exact function/table/policy name:** `public.record_attendance_event`; `public.qr_tokens`
- **Existing implementation:** A QR token is consumed inside the attendance RPC before the idempotent event lookup. The token's state is updated by a trigger in `20261129000500_qr_attendance_and_leave_permissions.sql`.
- **Security weakness:** A network retry of an already-processed QR attendance event can see `used_at` consumed and be rejected as an invalid/used QR token, even though the original event completed. Conversely, QR consumption and event insertion are not represented by a unified, retry-safe transaction/claim record.
- **Risk level:** **HIGH**
- **Recommended fix:** Check existing `(company_id, idempotency_key)` first and immediately return the existing event/record. Atomically claim or validate QR state only for a new event; store claim metadata keyed by idempotency key; add a transaction-safe unique replay result.
- **Dependencies:** QR token schema, attendance event schema and offline replay logic.
- **New migration required:** Yes.

### SEC-F-006

- **Finding ID:** SEC-F-006
- **File path:** `src/lib/offlineAttendanceQueue.js`
- **Exact function/table/policy name:** IndexedDB `attendance_events`; `getPendingAttendanceEvents`; `markAttendanceEventSynced`
- **Existing implementation:** Offline events are stored by user and company, synchronized on network recovery and removed after RPC success.
- **Security weakness:** RPC replay is not fully safe for QR events. IndexedDB stores GPS, QR token and idempotency key locally. The current DB migration removes records only if `userId` or `companyId` is absent and no additional expiry, integrity or queue size control exists.
- **Risk level:** **MEDIUM**
- **Recommended fix:** Store QR attendance as online-only (already enforced), add queue expiry and size limits, scrub stale location data, and ensure server RPC replay is handled by idempotency before QR or geofence processing.
- **Dependencies:** SEC-F-005 and the attendance replay API.
- **New migration required:** No; primarily frontend/database replay hardening. Server migration may be required for idempotency guarantee.

### SEC-F-007

- **Finding ID:** SEC-F-007
- **File path:** `supabase/migrations/20261126000000_multi_tenant_foundation.sql`
- **Exact function/table/policy name:** `company_applications`; `submit_company_application`
- **Existing implementation:** The insert policy requires `applicant_id=auth.uid()` and PENDING status. The SECURITY DEFINER function inserts one application per call.
- **Security weakness:** No database uniqueness constraint prevents duplicate pending applications for the same applicant/company details. Direct RPC calls or concurrent submissions can create duplicates.
- **Risk level:** **MEDIUM**
- **Recommended fix:** Add a partial unique index on pending applications by normalized applicant and company identity, and explicitly lock/check existing applications inside the function.
- **Dependencies:** Company application review workflow and frontend duplicate handling.
- **New migration required:** Yes.

### SEC-F-008

- **Finding ID:** SEC-F-008
- **File path:** `supabase/migrations/20261126000000_multi_tenant_foundation.sql`
- **Exact function/table/policy name:** Tenant table definitions and foreign-key relationships
- **Existing implementation:** Many cross-table relationships exist, and later trigger `validate_tenant_foreign_keys()` enforces selected tenant links.
- **Security weakness:** Constraints are uneven: no overlap protection for shifts/employee-shifts, no unique constraint for active employee email in a company, no negative leave-balance constraint or general invariant for payroll totals, and some tenant relationships rely only on application/RPC logic. Missing foreign-key indexes can also cause expensive RLS/tenant queries.
- **Risk level:** **MEDIUM**
- **Recommended fix:** Add database constraints for date ranges, active employee uniqueness where required, leave balance rules, payroll totals and overlapping shifts. Add indexes for foreign keys and RLS query columns.
- **Dependencies:** Domain policy decisions for overlapping shifts, leave and payroll.
- **New migration required:** Yes.

### SEC-F-009

- **Finding ID:** SEC-F-009
- **File path:** `supabase/functions/verify-attendance/index.ts` and `supabase/functions/delete-attendance-verification/index.ts`
- **Exact function/table/policy name:** Edge Function CORS configuration
- **Existing implementation:** Both functions return `Access-Control-Allow-Origin: *` and allow bearer, x-client-info, apikey and content-type headers.
- **Security weakness:** Wildcard CORS does not authenticate or authorize requests by origin; in combination with bearer credentials and browser behavior it creates an overly broad origin policy. The Supabase user/role checks do restrict operations, but CORS is not defense-in-depth.
- **Risk level:** **MEDIUM**
- **Recommended fix:** Restrict allowed origins to configured production and approved development origins, return CORS only for browser environments and reject disallowed origins. Avoid wildcard in public-facing responses.
- **Dependencies:** Production/development domain configuration and secret-free environment settings.
- **New migration required:** No.

### SEC-F-010

- **Finding ID:** SEC-F-010
- **File path:** `supabase/migrations/20261127000000_phase12_security_remediation.sql`
- **Exact function/table/policy name:** Storage bucket `attendance-verifications`; `attendance_verifications_insert_owner`
- **Existing implementation:** The bucket is private, size-limited and MIME-limited. Only an owner insert policy is defined.
- **Security weakness:** No explicit storage SELECT or DELETE policy is defined in migrations, and deletion is delegated to service-role Edge Functions. This is safe if service-role paths remain correct, but there is no migration-defined read/delete policy review, signed URL lifecycle audit or filename/record ownership constraint beyond insert.
- **Risk level:** **MEDIUM**
- **Recommended fix:** Document the intended storage policy matrix, restrict storage reads to signed URL/server paths, add explicit storage delete policy only if direct deletion is required, and use short signed-URL expiry. Ensure cleanup and delete functions cannot delete objects outside the recorded company/attendance path.
- **Dependencies:** Edge deletion/cleanup functions and attendance photo retention policy.
- **New migration required:** Potentially yes, to define complete storage policy matrix.

### SEC-F-011

- **Finding ID:** SEC-F-011
- **File path:** `supabase/functions/verify-attendance/index.ts`
- **Exact function/table/policy name:** `providerPayload` response validation
- **Existing implementation:** Provider payload must be an object. `verified` and `liveness_verified` must equal boolean `true`; confidence must be finite if numeric.
- **Security weakness:** If provider returns `verified=true` and `liveness_verified=true` but omits employee identity or anti-replay fields, a successful response is accepted. Confidence thresholds are not enforced and payload schema/version is not validated.
- **Risk level:** **MEDIUM**
- **Recommended fix:** Validate provider response schema, request/correlation ID, employee identity, timestamp/expiry and confidence threshold. Pin provider/model and reject unknown payload fields or inconsistent statuses.
- **Dependencies:** Provider contract and credential rotation policy.
- **New migration required:** Yes, if provider evidence fields are stored.

### SEC-F-012

- **Finding ID:** SEC-F-012
- **File path:** `supabase/migrations/20261129000800_super_admin_company_creation.sql`
- **Exact function/table/policy name:** `public.create_company_as_super_admin`
- **Existing implementation:** The function checks `is_super_admin()`, finds a confirmed auth user by email and creates company, membership and trial subscription in one transaction.
- **Security weakness:** The function can create or reuse a company admin membership for an arbitrary confirmed account. Email is a mutable identity identifier and the application does not bind this operation to a separate admin-approval workflow or super-admin audit UI confirmation.
- **Risk level:** **MEDIUM**
- **Recommended fix:** Require super-admin reauthentication/step-up authentication where available, confirm target auth identity in audit UI, cap/validate name and timezone fields and add an immutable approval record. Ensure duplicate company creation by same request is blocked.
- **Dependencies:** Super-admin MFA/step-up auth and company application workflow.
- **New migration required:** Recommended.

### SEC-F-013

- **Finding ID:** SEC-F-013
- **File path:** `.env.example`; `.env.local`
- **Exact function/table/policy name:** `VITE_SUPABASE_ANON_KEY`; `VITE_SUPABASE_URL`
- **Existing implementation:** The repository contains a live project URL and public anon key in `.env.local` and `.env.example`. `.env.local` is ignored; `.env.example` is tracked. No Supabase service-role key was found in frontend or repository files.
- **Security weakness:** The anon key is public by design and is not a secret, but using a live project endpoint in an example file makes repository/environment configuration drift and key rotation harder. It can also encourage copying public project configuration into wrong environments.
- **Risk level:** **LOW**
- **Recommended fix:** Replace live values with placeholders such as `https://PROJECT_REF.supabase.co` and `YOUR_SUPABASE_ANON_KEY`. Add secret scanning and keep the actual local `.env.local` untracked. Service-role and SMTP/provider secrets remain in Supabase/Vault only.
- **Dependencies:** Secret scanner and deployment environment configuration.
- **New migration required:** No.

### SEC-F-014

- **Finding ID:** SEC-F-014
- **File path:** `supabase/migrations/20261126000000_multi_tenant_foundation.sql`
- **Exact function/table/policy name:** `public.is_super_admin`; `public.has_company_access`; `public.has_company_role`
- **Existing implementation:** Helper functions are `SECURITY DEFINER`, use `set search_path=public`, and enforce `auth.uid()` by membership lookup. Super-admins receive global access.
- **Security weakness:** Function execute privileges are not explicitly revoked for helper functions in the migrations. Default PUBLIC execute could allow any role to call them, although they accept no untrusted identity parameter and return only a boolean for `auth.uid()`. For long-term least privilege, helper access is broad.
- **Risk level:** **LOW**
- **Recommended fix:** Explicitly revoke helper functions from public/anon and grant execute to authenticated where required. Audit Super Admin membership table and define an explicit break-glass/revocation process.
- **Dependencies:** RLS policy execution and platform-role management.
- **New migration required:** Yes.

## 6. RLS and Policy Review

All tenant tables in the foundation migration have RLS enabled and forced. Later migrations replace or narrow select policies for employee-, attendance-, payroll- and leave-specific records.

Positive controls:

- Anonymous access is broadly revoked for protected tables.
- Employee self-access is separated from company-admin/manager access.
- Direct insert/update/delete DML is revoked or constrained for payroll and sensitive attendance tables.
- Super Admin access is explicit.
- Storage insert policy validates bucket, UUID path and linked employee record.

Areas to improve:

- Employee and payroll select policies rely on active membership but do not uniformly require employee `employment_status='ACTIVE'`.
- Company application update/delete is revoked from authenticated and review is RPC-only.
- Platform role and company admin mutations are not exposed as direct-table operations.
- Some broad table grants remain where RPC-only writes would be safer, even when RLS narrows access.
- Storage read/delete policy ownership is not fully visible through migrations and is delegated to service-role code.

## 7. RPC Security Review

Security-definer functions generally validate authentication, Super Admin or Company Admin role and tenant membership. Search paths are largely fixed, including later QR and crypto migrations.

Positive controls:

- `auth.uid()` validation appears in attendance and sensitive mutation RPCs.
- Tenant foreign-key trigger validation exists.
- Public/anon execute is revoked for many sensitive functions.
- Transactional application review and attendance corrections use row locks or state checks.

Weaknesses:

- Employee deactivation does not revoke all membership roles.
- Attendance lacks a robust state machine and replay-before-consumption guarantee.
- Location data is caller-controlled.
- Super-admin and company-admin operations depend on central membership tables that can become inconsistent.
- Several functions return generic PostgreSQL errors that may disclose implementation details to authenticated users.

## 8. Authentication and Employee Linking Review

Registration, login and confirmation use Supabase Auth. The employee linker checks `email_confirmed_at`, exact normalized employee email, active employee status and active company status before linking.

Review findings:

- Employee linking has a race-safe update for `user_id IS NULL`, but multiple active employee matches must be resolved and raise an exception.
- Deactivated employee access is improved for EMPLOYEE role but incomplete for privileged membership roles.
- Password recovery and session management rely on Supabase configuration and were not executable against a live Supabase instance in this audit.
- Login minimum password length is weaker in frontend than signup/config; server-side Supabase minimum password settings are the authoritative control.
- Frontend route guards are UX controls only; RLS and RPC role checks remain authoritative.

## 9. Storage Security Review

- The `attendance-verifications` bucket is private.
- Upload size is limited to 5 MB.
- Allowed MIME types are JPEG, PNG and WebP.
- Upload filename and tenant/record ownership are constrained in RLS.
- Edge deletion/cleanup operations use the service-role key only server-side.
- Public URLs are not configured in migrations.

Remaining concerns:

- Provider verification accepts a signed URL that may expose the employee selfie to the provider for 60 seconds.
- There is no explicit migration for storage SELECT/DELETE policies.
- Provider identity binding is missing.
- Cleanup is not transactional across storage deletion and database metadata deletion.

## 10. Edge Function Review

### `verify-attendance`

- Verifies JWT user via anon-key Supabase client.
- Uses service-role key only server-side.
- Validates UUIDs and storage path.
- Verifies attendance record, employee link and photo registration.
- CORS is wildcard.
- Provider response schema is insufficient for identity binding.

### `delete-attendance-verification`

- Verifies JWT user.
- Uses service-role key server-side.
- Verifies record and employee ownership.
- Deletes registered photos and can withdraw all biometric metadata.
- CORS is wildcard.
- Storage/database operations are not fully transactional.

### `cleanup-attendance-verifications`

- Accepts only a matching service-role bearer header.
- Deletes expired storage objects and metadata.
- It has a batch loop but no scheduled-function identity, webhook signature or external scheduler signature beyond the service-role bearer token.
- Errors are logged and generic 500 responses are returned.

## 11. Secret Management Review

- No frontend service-role key was found.
- Supabase service-role key is read from Deno environment variables in Edge Functions.
- Face provider secret is read from Deno environment variables.
- `.env.local` contains live public Supabase URL and public anon key but is ignored by Git.
- `.env.example` contains live public values rather than placeholders.
- No private credentials were found in application source or tracked environment files.
- Browser-visible values are limited to public URL and public anon/publishable key.

## 12. Duplicate and Conflicting Migration Review

The migration history contains deliberate `create or replace` replacements and policy drops:

- `record_attendance_event` is replaced by the Phase 12 remediation migration.
- `record_attendance_biometric` is replaced by the same remediation migration.
- Tenant select policies are dropped and replaced with scoped policies.
- QR function and search path definitions are modified in later migrations.
- Payroll insert/update/delete policies are dropped and direct grants revoked.

No exact duplicate migration filename or date was observed. A staging database should be recreated from migration history before any remediation because policy/function replacement order is security-critical.

## 13. Database Constraint and Index Review

Positive constraints and indexes include:

- Tenant unique constraints for company membership, employees and attendance.
- Attendance, event and QR idempotency uniqueness.
- Leave date ordering constraint.
- Payroll date ordering constraint.
- QR use limits.
- Retention index for expired attendance photos.
- Base indexes for attendance, leave, payroll and audit queries.

Recommended additional constraints/indexes:

- Pending company application uniqueness by applicant and normalized company identity.
- Unique active employee email within a company where business rules require it.
- Overlap protection for employee shifts.
- CHECK constraints for attendance sequence/epoch fields.
- Foreign-key indexes on high-volume tenant relationships.
- Unique constraints on active subscriptions or explicit model rule.
- Constraints for leave type/year balances and payroll total consistency.

## 14. Inspected Files

### Root and configuration

- `package.json`
- `vite.config.js`
- `vercel.json`
- `tailwind.config.js`
- `postcss.config.js`
- `.gitignore`
- `.env.example`
- `.env.local`
- `index.html`
- `README.md`
- `USER_MANUAL.md`
- `AUDIT_REPORT_HI.md`

### Supabase migrations

- `supabase/migrations/20261126000000_multi_tenant_foundation.sql`
- `supabase/migrations/20261126000100_auth_role_context.sql`
- `supabase/migrations/20261126000200_company_application_hardening.sql`
- `supabase/migrations/20261126000300_employee_organization_hardening.sql`
- `supabase/migrations/20261126000400_secure_attendance_rpc.sql`
- `supabase/migrations/20261126000500_biometric_verification_hardening.sql`
- `supabase/migrations/20261126000600_shift_leave_hardening.sql`
- `supabase/migrations/20261126000700_payroll_hardening.sql`
- `supabase/migrations/20261126000800_subscription_white_label_hardening.sql`
- `supabase/migrations/20261127000000_phase12_security_remediation.sql`
- `supabase/migrations/20261128000000_employee_verified_email_link.sql`
- `supabase/migrations/20261128000100_admin_attendance_corrections.sql`
- `supabase/migrations/20261128000200_backfill_approved_company_admin_memberships.sql`
- `supabase/migrations/20261128000300_authorization_table_grants.sql`
- `supabase/migrations/20261128000400_employee_attendance_table_grants.sql`
- `supabase/migrations/20261129000000_organization_record_management.sql`
- `supabase/migrations/20261129000100_leave_shift_record_management.sql`
- `supabase/migrations/20261129000200_company_application_management.sql`
- `supabase/migrations/20261129000300_payroll_record_management.sql`
- `supabase/migrations/20261129000400_subscription_plan_management.sql`
- `supabase/migrations/20261129000500_qr_attendance_and_leave_permissions.sql`
- `supabase/migrations/20261129000600_qr_token_crypto_search_path.sql`
- `supabase/migrations/20261129000700_employee_access_deactivation.sql`
- `supabase/migrations/20261129000800_super_admin_company_creation.sql`

### Supabase Edge Functions

- `supabase/functions/verify-attendance/index.ts`
- `supabase/functions/delete-attendance-verification/index.ts`
- `supabase/functions/cleanup-attendance-verifications/index.ts`

### Frontend source

- `src/App.jsx`
- `src/main.jsx`
- `src/index.css`
- `src/lib/supabase.js`
- `src/lib/offlineAttendanceQueue.js`
- `src/context/AuthContext.jsx`
- `src/context/AuthStore.jsx`
- `src/context/useAuth.js`
- `src/context/ThemeContext.jsx`
- `src/layouts/AppLayout.jsx`
- `src/components/AppIcon.jsx`
- `src/components/auth/ProtectedRoute.jsx`
- `src/components/auth/PublicOnlyRoute.jsx`
- `src/components/pwa/OfflineStatus.jsx`
- `src/components/attendance/TeamAttendanceManager.jsx`
- `src/pages/auth/LoginPage.jsx`
- `src/pages/auth/SignUpPage.jsx`
- `src/pages/app/DashboardPage.jsx`
- `src/pages/app/AttendancePage.jsx`
- `src/pages/app/CompanyApplicationPage.jsx`
- `src/pages/app/LeaveShiftPage.jsx`
- `src/pages/app/OrganizationPage.jsx`
- `src/pages/app/PayrollPage.jsx`
- `src/pages/app/SubscriptionPage.jsx`
- `src/pages/app/PlatformPlansPage.jsx`
- `src/pages/app/PlatformCompaniesPage.jsx`
- `src/pages/app/SuperAdminApplicationsPage.jsx`

### Public assets

- `public/favicon.svg`
- `public/icons.svg`

## 15. Files That Could Not Be Inspected

No application source or migration file in the workspace was identified as inaccessible. A live Supabase database, live Auth configuration, live SMTP configuration and live Edge Function deployment could not be inspected in this read-only repository audit. Storage object contents and provider credential values were not available and therefore could not be verified. No private `.env` value or Supabase service-role key was used or disclosed.

## 16. Fix Implementation Status

The following repository changes were implemented after the audit:

- Added `supabase/migrations/20261130000000_security_hardening.sql` for:
  - privileged-role membership revocation,
  - active employee attendance enforcement,
  - attendance state validation,
  - replay-aware event lookup,
  - active email uniqueness,
  - pending application uniqueness,
  - leave balance non-negative constraints,
  - payroll/attendance/leave foreign-key indexes,
  - helper execute privilege restrictions,
  - biometric enrollment subject support,
  - stricter biometric RPC requirements.
- Hardened `verify-attendance` and `delete-attendance-verification` CORS origin handling.
- Added employee/provider subject binding fields and provider evidence validation to the verification flow.
- Replaced live public configuration values in `.env.example` with placeholders.
- Updated README and USER_MANUAL deployment guidance.

Remaining deployment-dependent work:

- Configure `ALLOWED_APP_ORIGINS`, `FACE_VERIFICATION_URL`, `FACE_VERIFICATION_SECRET` and provider enrollment subjects in Supabase.
- Deploy the updated Edge Functions.
- Apply the new migration to a staging database and run tenant-isolation tests before production.
- Add a real device-attestation provider if caller-provided GPS coordinates must be treated as high-trust evidence.
- Run a live Supabase database lint/reset only with Docker Desktop or Podman available.

## 17. Phase 2 Remediation Status

The Phase 2 remediation is documented in `PHASE1_SECURITY_FIXES.md`. Implemented repository changes include:

- A new timestamped migration for helper authorization, employee backfill, attendance state/idempotency, and storage ownership.
- A backward-compatible attendance RPC overload that accepts an original occurrence timestamp.
- Offline queue fields for original event time, retry timing and retry errors.
- Chronological offline replay and per-event failed synchronization handling.
- CORS origin restrictions and employee-subject biometric evidence validation from the Phase 1 follow-up.

No migration or Edge Function was deployed. Live database/RLS/attendance/storage tests remain mandatory.

## 18. Phase 3 Verification Status

The final verification report is `PHASE1_FINAL_TEST_REPORT.md`.

- `npm ci`: PASS
- `npm run build`: PASS
- `npm run lint`: PASS with existing warnings
- Live Supabase migration and security tests: BLOCKED because Docker/Podman is unavailable
- Production readiness: NOT CLAIMED
