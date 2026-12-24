# Supabase SQL inventory and safe application guide

This is the feature-ownership index for the SQL in this repository. The
workspace contains 68 timestamped migrations, six database tests, and two
operator-only SQL helpers. The requested `migrations.zip` was not present, so
this inventory reflects the checked-in source. The timestamped files under
`migrations/` remain the only canonical deployment order.

The groups below assign feature ownership; they are not independent replay
bundles. Migrations intentionally depend on earlier schema and security work,
so do not concatenate or manually replay them against a database with migration
history. Use `npx supabase db push` to apply pending versions once.

## Functional groups

| Domain | Source SQL files | Purpose / dependency notes |
|---|---|---|
| 01 Core auth, roles, and multi-tenant foundation | `20261126000000_multi_tenant_foundation.sql`; `20261126000100_auth_role_context.sql`; `20261126000200_company_application_hardening.sql`; `20261127000000_phase12_security_remediation.sql`; `20261128000000_employee_verified_email_link.sql`; `20261128000200_backfill_approved_company_admin_memberships.sql`; `20261128000300_authorization_table_grants.sql`; `20261129000000_organization_record_management.sql`; `20261129000200_company_application_management.sql`; `20261129000700_employee_access_deactivation.sql`; `20261129000800_super_admin_company_creation.sql`; `20261130000000_security_hardening.sql`; `20261130000100_phase2_security_remediation.sql` | Defines `company_members`, `company_settings`, role helpers, RLS, access RPCs, and explicit table/function grants. Foundation must be applied first. |
| 02 Employee profile and authorized geofences | `20261126000300_employee_organization_hardening.sql`; `20261215000000_employee_authorized_geofences.sql`; `20261218000100_site_visit_and_geofence_alignment.sql` | One active profile per linked user/company; synchronized single/multiple assignments; active, company-scoped geofence matching. |
| 03 Attendance sequence, breaks, branches, and site visits | `20261126000400_secure_attendance_rpc.sql`; `20261128000100_admin_attendance_corrections.sql`; `20261130000200_enterprise_qr_attendance.sql`; `20261130000500_attendance_read_permission_remediation.sql`; `20261202000000_admin_feature_controls_and_enrollment.sql`; `20261207000000_refine_attendance_modes.sql`; `20261208000200_admin_manual_attendance.sql`; `20261211000100_zero_login_qr_attendance.sql`; `20261212000100_super_admin_zero_login_qr_controls.sql`; `20261212000200_company_kiosk_manager_access.sql`; `20261213000000_remote_field_attendance.sql`; `20261218000000_attendance_site_visit_snapshots.sql`; `20261218000100_site_visit_and_geofence_alignment.sql` | Enforces check-in/break/check-out through RPC/attempt flows, authenticated timeline reads, site visit snapshots, and one payroll day per employee/date. |
| 04 Site QR, public QR/PIN, GPS, and face controls | `20261126000500_biometric_verification_hardening.sql`; `20261130000400_qr_face_remediation.sql`; `20261130000600_attendance_attempts.sql`; `20261130000700_mandatory_face_attendance.sql`; `20261130000800_admin_face_verification_exemptions.sql`; `20261206000000_fix_attendance_evidence_trigger.sql`; `20261206000200_fix_attempt_scoped_evidence_tenant.sql`; `20261211000100_zero_login_qr_attendance.sql`; `20261213000100_web_qr_punch_status_errors.sql`; `20261218000100_site_visit_and_geofence_alignment.sql`; `20261218000200_public_qr_site_coordinates.sql`; `20261219000000_qr_lifecycle_and_site_qr_consistency.sql`; `20261220000000_qr_lifecycle_metadata_guard.sql`; biometric/attendance SQL tests | Public QR still validates credentials, GPS, company policy, and face/liveness requirements server-side. Site QR metadata (including site GPS) is exposed only through the trusted service-role RPC called by the Edge Function. QR lifecycle audit state is kept out of `qr_metadata`. |
| 05 Shifts, leaves, payroll, advances, and reports | `20261126000600_shift_leave_hardening.sql`; `20261126000700_payroll_hardening.sql`; `20261128000400_employee_attendance_table_grants.sql`; `20261129000100_leave_shift_record_management.sql`; `20261129000300_payroll_record_management.sql`; `20261130000300_attendance_and_leave_grants.sql`; `20261207000100_employee_slip_access.sql`; `20261207000200_payroll_read_grants.sql`; `20261207000300_audited_payroll_unlock.sql`; `20261207000400_salary_advance_ledger.sql`; `20261209000000_attendance_shift_rules_and_on_duty.sql`; `20261209000100_payroll_lifecycle_archive.sql`; `20261209000200_salary_advance_installments.sql`; `20261209000300_attendance_payroll_reports.sql`; `20261209000400_reports_advance_status_alignment.sql`; `20261210000000_leave_entitlements_half_days_payroll.sql` | Shift attendance and half-day leave calculations feed payroll; archived/locked period and audited unlock behavior stays server-enforced. |
| 06 Subscription, billing, and Razorpay | `20261126000800_subscription_white_label_hardening.sql`; `20261129000400_subscription_plan_management.sql`; `20261206000100_subscription_plans_read_grant.sql`; `20261208000000_razorpay_subscription_billing.sql`; `20261208000100_manual_attendance_statuses.sql`; `20261208000101_subscription_plans_service_role_read.sql` | Company subscription, plans, payment orders/webhooks, and service-role reads. |
| 07 Google Drive backup and Edge integration | `20261205000000_edge_function_service_role_grants.sql`; `20261210000100_google_drive_connection.sql`; `20261214000000_dynamic_google_drive_backups.sql` | Dynamic schema/data catalog and JSON snapshot export to `AttendancePro_Backups`; secrets, credentials, PINs, and biometric evidence remain excluded. |
| Operator-only SQL | `supabase/ops/clean_company_data.sql`; `setup_initial_super_admin.sql` | Never run as a migration. Cleanup preview is read-only and actual cleanup requires its explicit confirmation token. The whole-public-schema reset option remains commented out. |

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
| `20261126000800_subscription_white_label_hardening.sql` | 06 Subscription/billing; current plan details in usage RPC |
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
| `20261213000100_web_qr_punch_status_errors.sql` | 04 Public QR error mapping and service-role-only QR info |
| `20261214000000_dynamic_google_drive_backups.sql` | 07 Dynamic backup catalog |
| `20261215000000_employee_authorized_geofences.sql` | 02 Multi-geofence employee assignments |
| `20261218000000_attendance_site_visit_snapshots.sql` | 03 Multi-site visit snapshots |
| `20261218000100_site_visit_and_geofence_alignment.sql` | 02/03/04 Active assignments, visit auto-close, QR GPS snapshots, and explicit grants |
| `20261218000200_public_qr_site_coordinates.sql` | 04 Service-role-only public QR site GPS metadata |
| `20261219000000_qr_lifecycle_and_site_qr_consistency.sql` | 04 QR lifecycle, token renew/rotate, and branch/site consistency |
| `20261220000000_qr_lifecycle_metadata_guard.sql` | 04 QR metadata cleanup and write-time lifecycle key guard |
| `20261221000000_fail_closed_face_verification.sql` | 04 Fail-closed biometric provider response validation |
| `20261222000000_face_verification_tenant_binding.sql` | 04 Company-bound face verification attempts |
| `site-visit-auto-close.test.sql` | 03 Site visit auto-close regression test |
| `site-qr-public-info.test.sql` | 04 Public QR location fields and service-role boundary test |
| `attempt-scoped-evidence-triggers.test.sql` | 04 Biometric/evidence test |
| `mandatory-attendance-guards.test.sql` | 04 Face/attendance test |
| `setup_initial_super_admin.sql` | 99 Operator helper; not a migration |
| `ops/clean_company_data.sql` | 99 Operator-only help, preview, token-guarded cleanup functions, and commented full-public-schema reset option |

## Audit findings and changes

- Fixed a duplicate migration version: the service-role plan grant now has
  version `20261208000101`. That migration repeats the three
  `attendance_status` additions using `IF NOT EXISTS` and repeats the `GRANT`,
  so whichever same-version file a remote database recorded, the next migration
  converges both changes.
- Hardened `20261126000800_subscription_white_label_hardening.sql`: added
  prerequisite checks, safe empty-result behavior for usage, an explicit
  missing-settings error, repeatable RLS policies, and current subscription
  plan pricing, billing dates, trial length, limits, and features in the
  `get_company_usage` response.
- Static DDL review found historical migrations with bare `CREATE TYPE`,
  `CREATE TABLE`, `CREATE INDEX`, `CREATE POLICY`, and/or `CREATE TRIGGER`
  statements. These are not safe to manually replay as one-off SQL. They are
  not otherwise changed because changing applied migration bodies can make
  fresh installs diverge from deployed history. The requested plan-details
  update is confined to the existing subscription migration noted above.
- `20261205000000_edge_function_service_role_grants.sql` is a zero-byte
  migration. It is an effective no-op; it is retained so existing history is
  not rewritten.
- `20261220000000_qr_lifecycle_metadata_guard.sql` is additive. It removes
  lifecycle-only keys from existing `qr_metadata` and prevents later inserts or
  updates from reintroducing those keys; this QR migration was not changed.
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
If `20261126000800_subscription_white_label_hardening.sql` is already applied,
`supabase db push` will not rerun it after this edit. For that database, execute
only its updated `get_company_usage` function definition and grant statements
manually; do not rerun the entire historical migration.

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
