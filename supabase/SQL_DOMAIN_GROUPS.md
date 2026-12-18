# Supabase SQL inventory and safe application guide

This is a functional index of the repository's 62 SQL files (58 migrations, two
database tests, one operator helper, and one manual cleanup helper). The timestamped files under
`migrations/` remain the canonical deployment order. The groups below are for
review and ownership; do not concatenate or manually replay them against a
database that already has migration history.

## Functional groups

| Group | Source SQL files | Purpose / dependency notes |
|---|---|---|
| 01 Core org, auth, and tenancy | `20261126000000_multi_tenant_foundation.sql`; `20261126000100_auth_role_context.sql`; `20261126000200_company_application_hardening.sql`; `20261126000300_employee_organization_hardening.sql`; `20261128000000_employee_verified_email_link.sql`; `20261128000200_backfill_approved_company_admin_memberships.sql`; `20261128000300_authorization_table_grants.sql`; `20261129000000_organization_record_management.sql`; `20261129000200_company_application_management.sql`; `20261129000700_employee_access_deactivation.sql`; `20261129000800_super_admin_company_creation.sql`; `setup_initial_super_admin.sql` (operator-only) | Foundation creates core tables, enums, and authorization helpers and must be first. Remaining files depend on it. The operator helper is not a migration. |
| 02 Shifts and leave | `20261126000600_shift_leave_hardening.sql`; `20261129000100_leave_shift_record_management.sql`; `20261129000500_qr_attendance_and_leave_permissions.sql`; `20261209000000_attendance_shift_rules_and_on_duty.sql`; `20261210000000_leave_entitlements_half_days_payroll.sql` | Depends on core organization and employee schema; `20261210000000` also contains payroll behavior. |
| 03 Attendance, QR, kiosk, and location | `20261126000400_secure_attendance_rpc.sql`; `20261128000100_admin_attendance_corrections.sql`; `20261130000200_enterprise_qr_attendance.sql`; `20261130000500_attendance_read_permission_remediation.sql`; `20261202000000_admin_feature_controls_and_enrollment.sql`; `20261206000000_fix_attendance_evidence_trigger.sql`; `20261207000000_refine_attendance_modes.sql`; `20261208000200_admin_manual_attendance.sql`; `20261211000100_zero_login_qr_attendance.sql`; `20261212000100_super_admin_zero_login_qr_controls.sql`; `20261212000200_company_kiosk_manager_access.sql`; `20261213000000_remote_field_attendance.sql` | Depends on core tables, attendance RPCs, and relevant security/face migrations. Several files intentionally replace earlier attendance behavior. |
| 04 Biometric, face verification, and evidence | `20261126000500_biometric_verification_hardening.sql`; `20261130000400_qr_face_remediation.sql`; `20261130000600_attendance_attempts.sql`; `20261130000700_mandatory_face_attendance.sql`; `20261130000800_admin_face_verification_exemptions.sql`; `20261206000200_fix_attempt_scoped_evidence_tenant.sql`; `supabase/tests/attempt-scoped-evidence-triggers.test.sql`; `supabase/tests/mandatory-attendance-guards.test.sql` | Depends on core attendance tables, storage, and RLS. Tests require the full migration state and pgTAP. |
| 05 Payroll, payslips, and advances | `20261126000700_payroll_hardening.sql`; `20261128000400_employee_attendance_table_grants.sql`; `20261129000300_payroll_record_management.sql`; `20261130000300_attendance_and_leave_grants.sql`; `20261207000100_employee_slip_access.sql`; `20261207000200_payroll_read_grants.sql`; `20261207000300_audited_payroll_unlock.sql`; `20261207000400_salary_advance_ledger.sql`; `20261209000100_payroll_lifecycle_archive.sql`; `20261209000200_salary_advance_installments.sql`; `20261209000300_attendance_payroll_reports.sql`; `20261209000400_reports_advance_status_alignment.sql` | Depends on organization, leave, and payroll foundation. Grant/remediation files are cross-cutting; `20261210000000_leave_entitlements_half_days_payroll.sql` is listed under shifts/leave. |
| 06 Subscription plans and billing | `20261126000800_subscription_white_label_hardening.sql`; `20261129000400_subscription_plan_management.sql`; `20261206000100_subscription_plans_read_grant.sql`; `20261208000000_razorpay_subscription_billing.sql`; `20261208000100_manual_attendance_statuses.sql`; `20261208000101_subscription_plans_service_role_read.sql` | Depends on core company, plan, subscription, and payment tables. The `00101` migration also reapplies the guarded attendance enum additions to resolve uncertainty from the duplicate historical version. |
| 07 Google Drive and edge/service-role integration | `20261205000000_edge_function_service_role_grants.sql`; `20261210000100_google_drive_connection.sql` | Google Drive connection depends on core company/auth schema. The edge-function grant migration is currently empty (no-op). |
| 08 Cross-cutting security and permissions | `20261127000000_phase12_security_remediation.sql`; `20261128000300_authorization_table_grants.sql`; `20261130000000_security_hardening.sql`; `20261130000100_phase2_security_remediation.sql`; `20261130000300_attendance_and_leave_grants.sql`; `20261130000500_attendance_read_permission_remediation.sql`; `20261205000000_edge_function_service_role_grants.sql`; `20261206000100_subscription_plans_read_grant.sql`; `20261207000200_payroll_read_grants.sql`; `20261208000101_subscription_plans_service_role_read.sql` | This is an ownership overlay, not a second execution group. These files stay in timestamp order because they revoke/replace policies and privileges from earlier domains. |
| 99 Manual cleanup and operator-only SQL | `supabase/ops/clean_company_data.sql`; `setup_initial_super_admin.sql` | Never run as a migration. Installing the functions deletes nothing; preview is read-only and cleanup needs its exact confirmation token. |

## Inventory details

| Source file | Functional group |
|---|---|
| `20261126000000_multi_tenant_foundation.sql` | 01 Core org/auth |
| `20261126000100_auth_role_context.sql` | 01 Core org/auth |
| `20261126000200_company_application_hardening.sql` | 01 Core org/auth; subscription-plan seed |
| `20261126000300_employee_organization_hardening.sql` | 01 Core org/auth |
| `20261126000400_secure_attendance_rpc.sql` | 03 Attendance |
| `20261126000500_biometric_verification_hardening.sql` | 04 Biometric/evidence |
| `20261126000600_shift_leave_hardening.sql` | 02 Shifts/leave |
| `20261126000700_payroll_hardening.sql` | 05 Payroll |
| `20261126000800_subscription_white_label_hardening.sql` | 06 Subscription/billing |
| `20261127000000_phase12_security_remediation.sql` | 08 Security; cross-domain policies |
| `20261128000000_employee_verified_email_link.sql` | 01 Core org/auth |
| `20261128000100_admin_attendance_corrections.sql` | 03 Attendance |
| `20261128000200_backfill_approved_company_admin_memberships.sql` | 01 Core org/auth; data backfill |
| `20261128000300_authorization_table_grants.sql` | 08 Security/grants |
| `20261128000400_employee_attendance_table_grants.sql` | 05 Payroll/attendance grants |
| `20261129000000_organization_record_management.sql` | 01 Core org/auth |
| `20261129000100_leave_shift_record_management.sql` | 02 Shifts/leave |
| `20261129000200_company_application_management.sql` | 01 Core org/auth |
| `20261129000300_payroll_record_management.sql` | 05 Payroll |
| `20261129000400_subscription_plan_management.sql` | 06 Subscription/billing |
| `20261129000500_qr_attendance_and_leave_permissions.sql` | 02 Shifts/leave; QR permissions |
| `20261129000600_qr_token_crypto_search_path.sql` | 03 Attendance/QR |
| `20261129000700_employee_access_deactivation.sql` | 01 Core org/auth |
| `20261129000800_super_admin_company_creation.sql` | 01 Core org/auth |
| `20261130000000_security_hardening.sql` | 08 Security |
| `20261130000100_phase2_security_remediation.sql` | 08 Security |
| `20261130000200_enterprise_qr_attendance.sql` | 03 Attendance/QR |
| `20261130000300_attendance_and_leave_grants.sql` | 08 Security/grants |
| `20261130000400_qr_face_remediation.sql` | 04 Biometric; QR/geofence changes |
| `20261130000500_attendance_read_permission_remediation.sql` | 08 Security/attendance grants |
| `20261130000600_attendance_attempts.sql` | 04 Biometric/evidence |
| `20261130000700_mandatory_face_attendance.sql` | 04 Biometric/face |
| `20261130000800_admin_face_verification_exemptions.sql` | 04 Biometric/face |
| `20261202000000_admin_feature_controls_and_enrollment.sql` | 03 Attendance; feature/enrollment controls |
| `20261205000000_edge_function_service_role_grants.sql` | 07 Integration; empty no-op |
| `20261206000000_fix_attendance_evidence_trigger.sql` | 04 Biometric/evidence |
| `20261206000100_subscription_plans_read_grant.sql` | 08 Security/subscription grants |
| `20261206000200_fix_attempt_scoped_evidence_tenant.sql` | 04 Biometric/evidence |
| `20261207000000_refine_attendance_modes.sql` | 03 Attendance |
| `20261207000100_employee_slip_access.sql` | 05 Payroll/payslip access |
| `20261207000200_payroll_read_grants.sql` | 05 Payroll grants |
| `20261207000300_audited_payroll_unlock.sql` | 05 Payroll |
| `20261207000400_salary_advance_ledger.sql` | 05 Payroll/advances |
| `20261208000000_razorpay_subscription_billing.sql` | 06 Subscription/billing |
| `20261208000100_manual_attendance_statuses.sql` | 06 version-order slot; attendance enum |
| `20261208000101_subscription_plans_service_role_read.sql` | 06 Subscription/billing; duplicate-version resolution |
| `20261208000200_admin_manual_attendance.sql` | 03 Attendance |
| `20261209000000_attendance_shift_rules_and_on_duty.sql` | 02 Shifts; attendance/on-duty |
| `20261209000100_payroll_lifecycle_archive.sql` | 05 Payroll |
| `20261209000200_salary_advance_installments.sql` | 05 Payroll/advances |
| `20261209000300_attendance_payroll_reports.sql` | 05 Payroll reports |
| `20261209000400_reports_advance_status_alignment.sql` | 05 Payroll reports |
| `20261210000000_leave_entitlements_half_days_payroll.sql` | 02 Leave; payroll dependency |
| `20261210000100_google_drive_connection.sql` | 07 Google Drive |
| `20261211000100_zero_login_qr_attendance.sql` | 03 Attendance/QR |
| `20261212000100_super_admin_zero_login_qr_controls.sql` | 03 Attendance/QR controls |
| `20261212000200_company_kiosk_manager_access.sql` | 03 Attendance/kiosk access |
| `20261213000000_remote_field_attendance.sql` | 03 Attendance/remote |
| `attempt-scoped-evidence-triggers.test.sql` | 04 Biometric/evidence test |
| `mandatory-attendance-guards.test.sql` | 04 Face/attendance test |
| `setup_initial_super_admin.sql` | 99 Operator helper; not a migration |
| `ops/clean_company_data.sql` | 99 Operator-only help, preview, and token-guarded cleanup functions |

## Audit findings and changes

- Fixed a duplicate migration version: the service-role plan grant now has
  version `20261208000101`. That migration repeats the three
  `attendance_status` additions using `IF NOT EXISTS` and repeats the `GRANT`,
  so whichever same-version file a remote database recorded, the next migration
  converges both changes.
- Hardened `20261126000800_subscription_white_label_hardening.sql`: added
  prerequisite checks, safe empty-result behavior for usage, an explicit
  missing-settings error, and repeatable RLS policies.
- Static DDL review found historical migrations with bare `CREATE TYPE`,
  `CREATE TABLE`, `CREATE INDEX`, `CREATE POLICY`, and/or `CREATE TRIGGER`
  statements. These are not safe to manually replay as one-off SQL. They are
  kept unchanged except for the explicit fixes above because changing applied
  migration bodies can make fresh installs diverge from deployed history.
- `20261205000000_edge_function_service_role_grants.sql` is a zero-byte
  migration. It is an effective no-op; it is retained so existing history is
  not rewritten.
- `ops/clean_company_data.sql` provides a Hinglish help table, read-only
  `company_id` row-count preview, and token-guarded cleanup. Cleanup preserves
  the requested master tables, Auth users, and Storage objects, orders deletes
  child-first, locks discovered tables, and refuses unknown FK dependents before
  deletion. Install it manually; function creation deletes nothing. Each
  cleanup call requires the exact company/all confirmation token.

## Applying and verifying safely

**Existing remote database:** do not run grouped SQL files or re-run historical
migrations in SQL Editor. Check the linked migration history, review pending
migrations, take a backup, then deploy only new versions with `supabase db push`.
Do not delete or rewrite rows in `supabase_migrations.schema_migrations` to
force alignment. The repaired `20261208000101` is intentionally a new version.

**Fresh local/staging database:** use `supabase db reset` only when it is safe
to destroy that local database; it applies the canonical ordered history once.
Then run `supabase test db`. Do not apply a second, consolidated copy of these
migrations. A true grouped baseline would need to be generated and validated
against a clean staging database before being adopted as a new project history.

PowerShell checks for duplicate source versions and whitespace:

```powershell
$versions = Get-ChildItem .\supabase\migrations\*.sql | ForEach-Object {
  if ($_.BaseName -match '^(\d{14})_') {
    [pscustomobject]@{ Version = $Matches[1]; File = $_.Name }
  }
}
$versions | Group-Object Version | Where-Object Count -gt 1
git diff --check
```

Database checks after applying migrations:

```sql
select version, name
from supabase_migrations.schema_migrations
order by version;

select version, count(*)
from supabase_migrations.schema_migrations
group by version
having count(*) > 1;

select n.nspname, c.relname, c.relrowsecurity, c.relforcerowsecurity
from pg_class c
join pg_namespace n on n.oid = c.relnamespace
where n.nspname = 'public'
  and c.relkind in ('r', 'p')
order by c.relname;
```

The duplicate-history query should return no rows. Confirm expected RLS flags and
policies against the intended environment; test RPC behavior using the
repository's pgTAP tests rather than deleting production rows to simulate an
empty table.
