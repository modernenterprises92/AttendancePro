# QR Attendance Admin Guide

## Set up geofences first

1. Sign in as a Company Admin and choose the company.
2. Open **Organization → Geofences**.
3. Add a geofence name, choose **Company-wide** or a branch, enter latitude/longitude and a radius in meters, then save.
4. Verify the geofence is active and its branch is in the same company.

QR check-in/check-out never bypasses geofencing. A company QR is accepted within the employee’s matching active company/branch geofence. A site QR is accepted only for an employee assigned to that site and inside a geofence for that site.

## Generate a QR

1. Open **Attendance → Company attendance QR**.
2. Select the company if you administer more than one.
3. Choose **Company QR** for all authorized sites or **Site QR** and its branch.
4. Enter a name, optional location label/coordinates, and the valid-from date/time in the displayed company timezone.
5. Select a preset or enter custom days, months and years. The expiry preview is calculated by PostgreSQL using calendar arithmetic and the company timezone.
6. Optionally enable a maximum scan/usage count. When disabled, the QR has no configured use cap.
7. Choose check-in, check-out, or both, and generate the QR.
8. The raw token is shown only in the authorized generation result. Download, print, or share it as needed; the database stores only its cryptographic hash.

Preset durations include 1, 7, 15, and 30 days; 1, 2, 3, 6, 9, or 12 calendar months; and 2 years. Calendar months clamp to the last valid target date (for example, January 31 to February’s final day).

## Manage QR codes

The management list supports search and filters for scope, site, validity class, status, creation month, and creation year. It shows creator ID, created time, valid-from, expiry, usage, remaining uses, and scope.

- **Scan history** displays up to 100 attendance events accepted with that QR.
- **Revoke** invalidates a code immediately.
- **Regenerate** atomically revokes the old code and creates a new code with the existing configuration. The new raw token is shown once; download or print it before leaving the page.

Only Company Admins can create, revoke, or replace a QR. Managers and employees do not receive QR management privileges.

## Employee use

1. Employee opens **Attendance**, scans the QR or enters its token, and captures GPS.
2. The server verifies authentication, active company membership, employee status, QR scope, branch, validity, usage limit, event sequence, idempotency, and geofence.
3. QR-based check-in/check-out requires an internet connection. Break events do not consume QR usage.

Selfie verification is optional. If the employee enrolled and the provider is configured, they may consent to attendance selfie verification. Provider failure/unavailability never causes a verified result; attendance remains unverified.

## Troubleshooting

- **Wrong branch:** confirm the employee’s active branch and QR site match.
- **Outside geofence:** confirm GPS permission, active geofence coordinates/radius, and the site assignment.
- **Expired/not yet valid/revoked/usage exhausted:** create or replace the QR and distribute the new token.
- **Permission denied:** confirm the full migration history was applied and the user has Company Admin membership.
- **Face verification unavailable:** configure/deploy the provider adapter; do not treat an uploaded image as a match.

Production deployment is manual. Review Supabase migration history and test the complete flow in staging before applying changes to production.
