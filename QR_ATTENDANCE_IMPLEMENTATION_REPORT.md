# QR Attendance Implementation Report

**Date:** 2026-11-29
**Scope:** Complete QR attendance generator, management, server validation and existing attendance workflow integration
**Production deployment:** Not performed

**Current-source note (2026-11-30):** This historical report describes the pre-mandatory attendance RPC. The current source blocks CHECK_IN/CHECK_OUT through both legacy RPC overloads and validates QR geofencing in `finalize_attendance_attempt`; see [QR_FACE_MANDATORY_IMPLEMENTATION_REPORT.md](./QR_FACE_MANDATORY_IMPLEMENTATION_REPORT.md). No migration or Edge Function deployment is authorized by this implementation task.

## Implementation Status

The implementation is complete at repository level. It is not marked production-tested because a live PostgreSQL/Supabase environment was unavailable for migration and security execution tests.

## Files Modified

- `src/pages/app/AttendancePage.jsx`
- `supabase/migrations/20261130000200_enterprise_qr_attendance.sql`

## Migrations Created

- `supabase/migrations/20261130000200_enterprise_qr_attendance.sql`

No historical migration was overwritten.

## Existing Schema Reused

The existing `public.qr_tokens` table is reused. Existing columns remain:

- `company_id`
- `branch_id`
- `token_hash`
- `expires_at`
- `used_at`
- `use_count`
- `max_uses`

The migration adds enterprise metadata only where it does not duplicate existing information:

- `name`
- `valid_from`
- `status`
- `attendance_mode`
- `location_name`
- `location_lat`
- `location_lng`
- `revoked_at`
- `revoked_by`
- `validity_days`
- `validity_months`
- `validity_years`
- `qr_metadata`

## QR Generation Flow

1. Company Admin configures QR name, company, branch, location, validity, valid-from time, usage limit and attendance mode.
2. The React UI calls `create_enterprise_attendance_qr`.
3. PostgreSQL validates admin role, company, branch, coordinates and duration.
4. PostgreSQL creates a 32-byte cryptographic random token with `gen_random_bytes`.
5. PostgreSQL stores only `encode(digest(token, 'sha256'), 'hex')`.
6. PostgreSQL returns the raw token once to the authorized browser session.
7. The browser renders the raw token through `QRCodeCanvas`.
8. The raw token can be downloaded as PNG, printed or shared only through authorized browser APIs.
9. The existing token is not recoverable from the database after the browser loses it.

## Validity Options

Supported presets:

- 1 day
- 7 days
- 15 days
- 30 days
- 1 month
- 2 months
- 3 months
- 6 months
- 9 months
- 1 year
- 2 years
- Custom days, months and years

Calendar arithmetic is calculated in PostgreSQL by applying calendar months and years first, then adding custom days. Month ends are clamped to the last valid target month date. Leap-year dates follow PostgreSQL calendar arithmetic. Company timezone is used to construct local calendar results and comparisons use timestamptz values.

## QR Management

The existing Attendance Admin section now includes:

- QR name
- Company selection for multi-company admins
- Branch/company-wide selection
- Location name and GPS coordinates
- Valid-from date/time
- Calendar-based validity presets
- Custom days/months/years
- Maximum uses
- Check-in/check-out/both mode
- Duplicate active QR prevention
- Search
- Status filter
- Month filter
- Year filter
- Used/remaining use counts
- Revocation
- Regeneration
- PNG download for the newly generated QR
- Print
- Browser sharing when supported

## Server-Side Security

- Raw QR tokens are never stored.
- QR validation occurs in `record_attendance_event`.
- The RPC requires authentication.
- The RPC validates active employee status.
- The RPC validates company membership and company status.
- The RPC rejects QR tokens for another company.
- The RPC validates valid-from, expiry, revoked status and exhausted usage.
- The RPC validates branch assignment.
- The RPC validates check-in-only/check-out-only/both mode.
- QR consumption and event replay use database locking and idempotency.
- Duplicate idempotency keys return the existing event before QR consumption.
- The database limits QR usage atomically.
- Revocation is authorized through a Company Admin RPC.
- QR metadata does not contain employee passwords or personal information.

## RLS and Permissions

- `create_enterprise_attendance_qr` requires Company Admin role.
- `revoke_attendance_qr` requires Company Admin role.
- Sensitive RPC public/anon execute privileges are revoked.
- Existing `qr_tokens` admin select policy remains in use.
- QR operations remain tenant-scoped by `company_id`.
- Branch validation requires an active branch belonging to the same company.
- `20261130000300_attendance_and_leave_grants.sql` grants table-level SELECT to authenticated users.
- Anonymous access is revoked; the existing `qr_tokens_admin_select` RLS policy limits visible rows to Company Admin and Super Admin roles.

## Permission Fixes

- `20261130000300_attendance_and_leave_grants.sql` consolidates authenticated SELECT grants for QR management and Leave & Shifts direct reads. RLS continues to scope all returned records.
- RLS policies remain the authorization boundary for employee-, manager-, and admin-scoped rows.

## Build Verification

- `npm run build`: PASS
- `npm run lint`: PASS with existing warnings
- Longitudes and latitudes can be entered manually or populated using the browser GPS button.

## Database and Security Testing

Live database testing was not performed because Docker/Podman was unavailable and no live staging database was available.

The following require a staging Supabase/PostgreSQL database:

- Migration application from full migration history
- 1-day/7-day/1-month/3-month/6-month/1-year/custom duration tests
- Month-end and leap-year tests
- Future valid-from rejection
- Expired/revoked/exhausted QR rejection
- Wrong branch rejection
- Wrong company rejection
- Invalid QR rejection
- Concurrent scan tests
- Maximum-use tests
- Duplicate network retry and idempotency tests
- QR download/print/share browser tests

## Remaining Limitations

- Existing QR tokens cannot be re-downloaded because only token hashes are stored.
- Regeneration intentionally creates a new cryptographically random token.
- Attendance location coordinates are stored and validated at the data level, but no separate QR radius was added because no existing radius contract was available.
- Database migration and live RLS/RPC testing remain required.
- No migration was applied to production.
- No Edge Function or provider deployment is required for this implementation.
