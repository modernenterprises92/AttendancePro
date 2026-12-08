# Consolidated Supabase SQL

This bundle combines all 51 files currently present in `supabase/migrations/` into eight dependency-ordered feature files and `supabase/master_consolidated.sql`. The original migrations remain unchanged and are the canonical backup/source history.

## Feature order

1. `01_foundation_tenant_auth.sql` ? tenant foundation, auth context, company application workflows, and platform company helpers.
2. `02_organization_employees.sql` ? organization, verified email linking, employee lifecycle, company/employee attendance controls. The source enrollment/control migration also defines biometric enrollment support; later evidence guards are in file 04.
3. `03_attendance_core_qr_field.sql` ? attendance RPCs, QR, attendance mode status values, admin manual attendance, corrections.
4. `04_biometric_evidence_guards.sql` ? biometric evidence/enrollment hardening, attempts, verification triggers, and final attendance mode refinement.
5. `05_shifts_grace_leaves.sql` ? shifts, grace/late/half-day/overtime rules, weekly offs, holidays, leave, and on-duty request support.
6. `06_payroll_salary_advance.sql` ? payroll records and lifecycle, audited unlock/archive, salary advance ledger/installments, payslip access, and balance reporting RPC.
7. `07_subscription_razorpay_billing.sql` ? plans, company subscription management, Razorpay order/payment/webhook tracking.
8. `08_security_rls_grants_final.sql` ? security remediation and a final replay of policy, trigger, function/search-path, RLS-state, and grant statements in original migration order.

Cross-cutting security migrations are included in the feature file where their schema prerequisites are available; file 08 reapplies the final security-sensitive definitions after every feature schema exists.

## Duplicate timestamp resolution

The two `20261208000100_*` sources are both retained: `20261208000100_manual_attendance_statuses.sql` is in file 03, and `20261208000100_subscription_plans_service_role_read.sql` is in file 07. They change independent areas, so feature dependencies determine their order. The zero-byte `20261205000000_edge_function_service_role_grants.sql` is recorded as an intentional no-op in file 08.

## Run safely

- Use a fresh Supabase project for a first-install test and a disposable clone/backup of the existing project for an upgrade test.
- The master file is inlined (no `\i` / psql include commands), so it can be run as one SQL script using a PostgreSQL client.
- **Do not wrap the entire master script in one explicit transaction.** Existing databases may need new attendance enum labels; PostgreSQL requires those labels to be committed before later statements use them. With `psql`, run in default autocommit mode and fail immediately on errors:

  ```powershell
  $env:DATABASE_URL = "<Supabase direct PostgreSQL connection string>"
  psql -v ON_ERROR_STOP=1 "$env:DATABASE_URL" -f "supabase/consolidated/master_consolidated.sql"
  ```

- To execute feature files separately, run them in numeric order with the same autocommit rule. Do not run original migrations and the consolidated master concurrently.
- The bundle is additive/replay-oriented: it uses idempotent table/index/type/column/policy/trigger/function operations, seed upserts, and constraint replacement. It does not drop application tables or delete existing attendance/payroll/customer data.
- Existing rows must satisfy newly enforced checks/unique constraints. Before rollout, inspect existing duplicate tenant keys or invalid coordinates/status/time values; resolve business data explicitly rather than deleting it automatically.

## Verification checklist ? fresh project

1. Create a fresh Supabase project with Auth, Storage, standard Supabase roles (`anon`, `authenticated`, `service_role`), and the `auth` / `storage` schemas available.
2. Run the master with `psql -v ON_ERROR_STOP=1` and default autocommit; confirm exit code 0.
3. Run the master a second time; confirm it completes without duplicate-object/policy/trigger/index errors.
4. Verify required tables/types/functions/triggers and RLS are present; review `pg_policies`, `pg_trigger`, `pg_proc`, and `pg_class.relrowsecurity`.
5. Smoke-test tenant isolation as two company users, employee self-payslip access, service-role Edge Function operations, QR/face attendance guards, shift/grace classification, payroll lock/unlock, and Razorpay payment state RPCs.

## Verification checklist ? existing project with data

1. Take a Supabase backup and test first against a restored staging clone; do not use `supabase db reset` against production.
2. Confirm the current project uses the Supabase core schemas and that the `pgcrypto` extension is installed. Crypto wrappers resolve its installed schema dynamically.
3. Run the master in psql autocommit mode; inspect every result and stop on the first failure. Never disable RLS or drop tenant data to make a migration pass.
4. Run the master a second time on the same clone to test idempotency.
5. Compare row counts for `companies`, `company_members`, `employees`, `attendance_records`, `payroll_periods`, `payroll_records`, `salary_advances`, and `salary_advance_applications` before/after; expected data-row deletions are zero.
6. Verify final policies/grants and function `proconfig` (`search_path=public`), test both an authenticated cross-company read/write denial and authorized admin/employee paths, then review Edge Function logs.
7. Only after staging passes, apply during a maintenance window to production and monitor Supabase logs. Keep `supabase/migrations/` untouched as the migration-history backup.

## Important migration workflow note

Supabase CLI `db push` discovers files under `supabase/migrations/`, not `supabase/consolidated/`. This bundle is an alternative manual consolidation artifact; do not assume `supabase db push` applies `master_consolidated.sql`. Existing migration history can also make `db push` skip source files already marked applied.
