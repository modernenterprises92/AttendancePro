# Attendance Pro Enterprise – UI/Feature Audit

## Current UI changes in this revision

- Added a shared responsive application shell for authenticated `/app` routes.
- Added desktop sidebar and mobile slide-out navigation.
- Added role-aware navigation using the existing `isSuperAdmin` and active membership values.
- Added company switcher in the top bar when the account has multiple memberships.
- Added signed-in user and role display plus a safer sign-out error message.
- Reworked the dashboard into a consistent enterprise-style overview with account status cards and links only to existing routes.
- Updated the user guide to explain the current screens and clearly call out incomplete integrations.
- Added `.vs/` to `.gitignore` and removed editor cache / empty accidental archive entries from this source copy.

## Existing routes/modules found

| Module | Route | Current scope |
|---|---|---|
| Dashboard | `/app` | Account, role and company overview; navigation to available modules |
| Company application | `/app/company/application` | Submit company registration |
| Company approvals | `/app/platform/applications` | Super Admin review of applications |
| Attendance | `/app/attendance` | Check-in/out, breaks, GPS capture, QR token entry, selfie capture, offline event queue, team attendance correction |
| Shifts & Leave | `/app/leave` | Leave requests and current shift/holiday UI |
| Organization | `/app/company/organization` | Branches, departments, designations, employee records |
| Payroll | `/app/payroll` | Basic salary setup and payroll-period workflow |
| Subscription | `/app/subscription` | Plan display/request, usage and branding settings |

## Important incomplete features identified from current UI/source

- Employee invitation emails and bulk employee import.
- Geofence administration UI and QR token generator UI.
- Complete shift roster and employee shift assignment.
- Comprehensive leave balance administration.
- Full reporting/export centre.
- Full Super Admin company, billing and audit-log consoles.
- Payment gateway integration and verified payment webhook.
- Real face matching and liveness provider configuration.
- Push/email/WhatsApp notification centre.
- Complete payroll components, statutory compliance calculations and salary disbursement workflow.
- White-label branding applied consistently across all screens.

## Verification limitation

The project dependency installation was attempted with `npm ci --no-audit --no-fund`, but the command timed out in this environment. Therefore `npm run build` and `npm run lint` could not be executed here. No live Supabase project was connected, so database policies, authentication, attendance RPCs, Edge Functions and tenant isolation were not live-tested. Do not treat this revision as production-certified until those tests pass.

## Files changed

- `src/App.jsx`
- `src/layouts/AppLayout.jsx` (new)
- `src/pages/app/DashboardPage.jsx`
- `src/index.css`
- `.gitignore`
- `USER_MANUAL.md`

No Supabase migration, Edge Function, attendance RPC or business calculation was intentionally changed in this UI-focused revision.
