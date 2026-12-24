export const manualRegistry = [
  {
    key: 'qr-policies',
    title: 'Attendance & QR Policies',
    summary: 'Manage company and site QR credentials while preserving employee, company, and attendance policy boundaries.',
    sections: [
      {
        title: 'QR management actions',
        items: [
          { name: 'Edit GPS', description: 'Update the QR location coordinates. Confirm the pin and site assignment before saving so scans are checked against the intended location.' },
          { name: 'Download / Print QR', description: 'Available while a scannable payload is cached in this session. Download the QR image or open its in-page A4 print sheet.' },
          { name: 'Reprint', description: 'Shown only when a session-cached printable URL exists. It opens the in-page A4 print sheet; hash-only cards do not show this button.' },
          { name: 'Renew in place', description: 'Extend validity without changing the QR ID or token, preserving existing printed copies.' },
          { name: 'Rotate token', description: 'Issue a new token. Previously printed copies stop working; the raw token and printable URL are held only in the current session.' },
          { name: 'Rotate & Print', description: 'For an eligible hash-only QR, rotate its token and open an in-page A4 print sheet. Old printed copies stop working.' },
          { name: 'Scan history', description: 'Review recent attendance events linked to this QR. Employee details remain company-scoped.' },
          { name: 'Delete / Archive', description: 'Archive a QR so it is no longer offered as an active credential. Use only when it should be retired.' },
          { name: 'Revoke', description: 'Immediately disable a QR credential. This is destructive to its future scan availability.' },
        ],
      },
    ],
    notes: [
      'QR records are scoped to the active company; a site QR is additionally tied to its assigned branch.',
      'Only a token hash is stored in the database. A hash-only card has no Reprint or Download / Print QR button because its original scannable payload cannot be recovered.',
      'Rotate & Print invalidates old copies. Do not rotate just to extend validity; use Renew in place when the existing printed token should remain valid.',
      'The print preview opens inside the app; use its Print and Close buttons. Browser pop-ups are not needed.',
      'QR validity and usage limits do not change the one-day payroll calculation rules.',
    ],
    troubleshooting: [
      'Hash-only - old printed copy cannot be recovered: use Rotate & Print to create a replacement and discard old copies.',
      'Scannable QR is unavailable in the print sheet: the session payload may have been cleared. Rotate & Print creates a new printable token and invalidates old copies.',
      'GPS or geofence mismatch: verify the QR GPS pin, branch assignment, employee site assignment, and allowed radius.',
      'A revoked or expired QR cannot be used; create a new credential or renew an eligible credential.',
    ],
  },
  {
    key: 'qr-card',
    title: 'QR card',
    summary: 'Review the selected QR card, its validity and location, and choose a safe print or lifecycle action.',
    sections: [
      {
        title: 'Card actions',
        items: [
          { name: 'Edit GPS', description: 'Adjust the saved coordinates for this QR location. Check the displayed GPS metadata before confirming.' },
          { name: 'Download / Print QR', description: 'Shown while a scannable payload is cached in this session; download the image or open the in-page A4 print sheet.' },
          { name: 'Reprint', description: 'Shown only when this session has the printable URL. The A4 sheet includes the QR and site audit details; hash-only cards omit Reprint.' },
          { name: 'Renew in place', description: 'Extend validity without rotating the token, so existing copies can continue to work.' },
          { name: 'Rotate token', description: 'Create a replacement token. Old printed copies stop working; the token and printable URL are kept only in session memory.' },
          { name: 'Rotate & Print', description: 'Rotate a hash-only QR and open the in-page print sheet with its new scannable code. Existing copies are invalidated.' },
          { name: 'Scan history', description: 'Inspect recent scans associated with this QR.' },
          { name: 'Delete / Archive', description: 'Retire this QR from active use.' },
          { name: 'Revoke', description: 'Disable this QR immediately.' },
        ],
      },
    ],
    notes: [
      'Hash-only - old printed copy cannot be recovered. The database stores a token hash, not the original printable token; Reprint is not shown without a session-cached URL.',
      'Use Rotate & Print to issue and print a replacement. The raw token and printable URL are not written to the database or local storage.',
      'The QR preview and print sheet may display the session URL while its scannable payload is available. Do not share it outside the authorized workflow.',
    ],
    troubleshooting: [
      'If Reprint is absent, the raw QR payload is not cached in this session. Use Rotate & Print only when old printed copies may be invalidated.',
      'The print preview opens in the app. Use Print to print the sheet or Close to return to the QR card; no pop-up permission is required.',
    ],
  },
  {
    key: 'employees',
    title: 'Employees',
    summary: 'Link employee records to verified login identities and control each employee’s attendance permissions.',
    sections: [
      {
        title: 'Employee profile and access',
        items: [
          { name: 'Profile linking', description: 'Keep one employee profile per person and assign the correct branch, department, designation, and employment status.' },
          { name: 'Active email mapping', description: 'Map an employee to the person’s verified active login email. Verify the email before linking access; do not share passwords.' },
          { name: 'Attendance permissions', description: 'Set employee-level attendance mode, face verification, GPS, geofence, and allowed web QR/PIN access in line with company policy.' },
          { name: 'Site assignment', description: 'Assign only the geofences and branches where the employee is authorized to attend.' },
        ],
      },
    ],
    notes: [
      'Employee membership and attendance data are isolated to the active company.',
      'Company-level feature controls and employee-level permissions both apply; a company setting does not grant access beyond employee permissions.',
    ],
    troubleshooting: [
      'Login is not linked: confirm the employee email matches the verified account email and that the account is active.',
      'Attendance method unavailable: check both company feature controls and the employee’s attendance permissions.',
    ],
  },
  {
    key: 'branches-geofences',
    title: 'Branches & Geofences',
    summary: 'Set up sites with accurate GPS coordinates and a radius appropriate for the physical attendance area.',
    sections: [
      {
        title: 'Site setup',
        items: [
          { name: 'Branch', description: 'Create a site with a recognizable name and assign employees and site-scoped QR credentials to the correct branch.' },
          { name: 'GPS pin', description: 'Capture or enter the site latitude and longitude. Check the pin on the map and avoid using a nearby street or remote office location.' },
          { name: 'Radius', description: 'Choose a radius that covers the authorized work area without extending into unrelated locations. Review real device GPS accuracy when troubleshooting.' },
          { name: 'Employee assignments', description: 'Assign geofences only to employees authorized at that site; update assignments when roles or work locations change.' },
        ],
      },
    ],
    notes: [
      'GPS accuracy can vary by device, building, and environment; a large radius should not be used to hide a misplaced pin.',
      'Geofence checks and QR company/site scope remain separate restrictions and may both apply.',
    ],
    troubleshooting: [
      'Outside-geofence errors: confirm location permission, GPS pin, radius, employee assignment, and QR site scope.',
      'Poor GPS accuracy indoors: move toward an open area and capture location again.',
    ],
  },
  {
    key: 'face-enrollment',
    title: 'Face enrollment & verification',
    summary: 'Understand consent, provider readiness, confidence requirements, and fail-closed attendance verification.',
    sections: [
      {
        title: 'Enrollment and checks',
        items: [
          { name: 'Explicit consent', description: 'Enrollment requires the employee’s explicit consent. Consent for enrollment and consent for an attendance selfie are separate.' },
          { name: 'Provider availability', description: 'Enrollment and verification are enabled only when the trusted face provider is configured and available. Check the provider status before troubleshooting camera capture.' },
          { name: 'Confidence threshold', description: 'The server uses FACE_VERIFICATION_MIN_CONFIDENCE when configured; otherwise the provider integration uses its documented default. Low-confidence matches are not accepted.' },
          { name: 'Fail-closed rules', description: 'Missing provider evidence, invalid confidence, failed liveness/identity checks, or unavailable verification must not be treated as a successful punch.' },
          { name: 'Withdrawal', description: 'Use the withdrawal flow to request provider-template deletion and check whether deletion confirmation is pending.' },
        ],
      },
    ],
    notes: [
      'Improve lighting, face framing, and camera focus before retrying a low-confidence match.',
      'A successful local camera preview does not prove that the configured provider accepted enrollment or verification.',
    ],
    troubleshooting: [
      'Provider unavailable: ask an administrator to confirm provider configuration and service availability; do not bypass verification.',
      'Low confidence or wrong subject: recapture with clear lighting and the correct employee, then retry.',
      'No attendance recorded while verification is pending: wait for a verified result; failures remain closed rather than becoming an attendance success.',
    ],
  },
  {
    key: 'public-punch',
    title: 'Public QR punch',
    summary: 'Use a valid QR credential and follow the public punch page’s attendance, face-framing, and consent prompts.',
    sections: [
      {
        title: 'Punch flow',
        items: [
          { name: 'QR validation', description: 'The server validates the QR token, expiry, revocation status, usage limits, and company/site scope before accepting a punch.' },
          { name: 'Face framing', description: 'Position the face inside the on-screen circle, keep the full face visible, and use adequate lighting for capture.' },
          { name: 'Consent', description: 'Review and provide the requested attendance selfie consent before capture or verification. Enrollment consent is handled separately.' },
          { name: 'Location', description: 'Allow GPS when required and remain within an authorized geofence for the employee and QR.' },
        ],
      },
    ],
    notes: [
      'A successful QR scan alone does not bypass company policy, employee permissions, GPS/geofence checks, or required face verification.',
      'Do not reuse screenshots or old printed copies after a QR token has been rotated or revoked.',
    ],
    troubleshooting: [
      'Invalid or expired QR: ask an administrator to check status and validity or issue a replacement.',
      'Face or consent step unavailable: check provider availability and follow the on-screen instructions; do not bypass the check.',
    ],
  },
]

export function getManualEntry(contextKey) {
  return manualRegistry.find((entry) => entry.key === contextKey) ?? null
}
