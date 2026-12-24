export const manualRegistry = [
  {
    key: 'qr-policies',
    title: 'Attendance & QR Policies',
    summary: 'Create and manage QR codes for the whole company or for one site.',
    sections: [
      {
        title: 'QR management actions',
        items: [
          { name: 'Edit GPS', description: 'Move the pin to the right attendance location. Check the map and site name before saving.' },
          { name: 'Reprint', description: 'Open an A4 print sheet. If this browser still has the QR code, it can print it; otherwise the sheet explains how to make a replacement.' },
          { name: 'Renew in place', description: 'Extend the expiry date and keep the same QR code, so existing printed copies still work.' },
          { name: 'Rotate token', description: 'Make a replacement QR code. All older printed copies stop working.' },
          { name: 'Scan history', description: 'See recent attendance scans made with this QR.' },
          { name: 'Delete / Archive', description: 'Retire this QR so it is no longer used.' },
          { name: 'Revoke', description: 'Turn off this QR immediately. Scans with it will no longer be accepted.' },
        ],
      },
    ],
    notes: [
      'A company QR works at authorized company sites. A site QR is limited to its assigned branch.',
      'For safety, the database stores a one-way fingerprint of the QR code, not the code itself. That fingerprint cannot recreate an old print.',
      'Rotating turns off old prints. To keep existing prints working, use Renew in place instead.',
      'QR validity and usage limits do not change the one-day payroll calculation rules.',
    ],
    troubleshooting: [
      'Can’t reprint this old code? Choose Rotate & Print to make a new one, then replace old copies.',
      'Location rejected? Check the pin, branch, employee site access, and allowed radius.',
      'Expired or turned-off QR? Renew it if available, or create a new QR.',
    ],
  },
  {
    key: 'qr-card',
    title: 'QR card',
    summary: 'Check this QR’s location, expiry date, and scan count, then choose what to do next.',
    sections: [
      {
        title: 'Card actions',
        items: [
          { name: 'Edit GPS', description: 'Adjust the saved coordinates for this QR location. Check the displayed GPS metadata before confirming.' },
          { name: 'Reprint', description: 'Open the print sheet with this QR’s name, ID, location, dates, and scan count.' },
          { name: 'Renew in place', description: 'Extend the expiry date and keep this QR code working on existing prints.' },
          { name: 'Rotate token', description: 'Replace this QR. Old printed copies stop working.' },
          { name: 'Scan history', description: 'Inspect recent scans associated with this QR.' },
          { name: 'Delete / Archive', description: 'Retire this QR from use.' },
          { name: 'Revoke', description: 'Turn this QR off immediately.' },
        ],
      },
    ],
    notes: [
      'Can’t reprint the old code? It is not saved in a form that can be printed again.',
      'Rotate & Print makes a new code and turns off old copies. The code itself is never shown in this help panel.',
      'This panel only shows basic details like name, location, dates, and scan count.',
    ],
    troubleshooting: [
      'If the old code is unavailable, choose Rotate & Print only if you can replace any existing copies.',
      'If the print sheet does not open, allow pop-ups for this site and try again.',
    ],
  },
  {
    key: 'employees',
    title: 'Employees',
    summary: 'Connect each employee to the right sign-in account and choose which attendance options they can use.',
    sections: [
      {
        title: 'Employee profile and access',
        items: [
          { name: 'Employee profile', description: 'Use one profile for each person. Check their branch, department, job title, and employment status.' },
          { name: 'Sign-in email', description: 'Use the employee’s verified, active sign-in email. Never ask for or share their password.' },
          { name: 'Attendance access', description: 'Choose which attendance methods this employee may use, including face checks, GPS, and QR/PIN access.' },
          { name: 'Site access', description: 'Give access only to the branches where the employee is allowed to work.' },
        ],
      },
    ],
    notes: [
      'Employee records and attendance details belong to the selected company.',
      'Both company settings and employee permissions apply. Turning on a company option does not automatically give every employee access.',
    ],
    troubleshooting: [
      'Can’t sign in? Check that the profile uses the employee’s verified active email.',
      'Attendance option missing? Check company settings and that employee’s own permissions.',
    ],
  },
  {
    key: 'branches-geofences',
    title: 'Branches & Geofences',
    summary: 'Add each work site with a correct map pin and a sensible attendance radius.',
    sections: [
      {
        title: 'Site setup',
        items: [
          { name: 'Add a branch', description: 'Give the site a clear name, then assign its employees and site QR to the right branch.' },
          { name: 'Set the map pin', description: 'Use the actual work location. Check the map so the pin is not on a nearby road or another building.' },
          { name: 'Choose a radius', description: 'Cover the work area, but avoid including nearby places that are not part of the site.' },
          { name: 'Assign employees', description: 'Allow only employees who are meant to work at that site.' },
        ],
      },
    ],
    notes: [
      'GPS can be less accurate indoors. Do not use a larger radius to compensate for a pin in the wrong place.',
      'A correct QR does not replace the employee’s site access; both checks may apply.',
    ],
    troubleshooting: [
      'Location rejected? Check phone location permission, the map pin, radius, employee access, and QR branch.',
      'GPS looks wrong indoors? Move near an open area and try again.',
    ],
  },
  {
    key: 'face-enrollment',
    title: 'Face enrollment & verification',
    summary: 'Learn when face enrollment is available and what to do if a face check cannot be completed.',
    sections: [
      {
        title: 'Enrollment and checks',
        items: [
          { name: 'Consent', description: 'The employee must agree before face enrollment. Enrollment consent and attendance selfie consent are separate choices.' },
          { name: 'Provider status', description: 'The company’s face-check service must be set up and available. A working camera preview alone is not enough.' },
          { name: 'Match quality', description: 'The service checks the match against its configured minimum score (0.8 by default). A weak or uncertain match is not accepted.' },
          { name: 'When a check fails', description: 'If the service is unavailable or cannot confirm identity and liveness, attendance is not marked as successful.' },
          { name: 'Withdraw consent', description: 'Use the withdrawal option to ask the provider to delete the saved face template. Check whether the request is still pending.' },
        ],
      },
    ],
    notes: [
      'For a clearer match, face the camera, use good lighting, and keep the whole face in view.',
      'A camera preview does not mean the face check has passed.',
    ],
    troubleshooting: [
      'Face service unavailable? Ask an administrator to check it. Do not skip the face check.',
      'Match failed? Improve lighting, make sure the right person is in frame, and try again.',
      'No attendance recorded yet? Wait for the face check to finish. A failed check does not count as a punch.',
    ],
  },
  {
    key: 'public-punch',
    title: 'Public QR punch',
    summary: 'Scan a current QR code and follow the on-screen steps to record attendance.',
    sections: [
      {
        title: 'Punch flow',
        items: [
          { name: 'QR check', description: 'The system checks that the QR is current, active, and allowed for this company or site.' },
          { name: 'Face framing', description: 'Keep the whole face inside the circle and use good lighting.' },
          { name: 'Consent', description: 'Read the prompt and agree before taking an attendance selfie. Face enrollment has a separate consent step.' },
          { name: 'Location', description: 'Allow location access when asked and be at a site where you are authorized to work.' },
        ],
      },
    ],
    notes: [
      'Scanning the QR is only the first step. Company rules, employee access, location, and face checks still apply.',
      'Do not use an old print after an administrator replaces or turns off that QR.',
    ],
    troubleshooting: [
      'QR not accepted? Ask an administrator whether it expired or was replaced.',
      'Face check unavailable? Follow the screen or contact an administrator; do not skip the check.',
    ],
  },
]

export function getManualEntry(contextKey) {
  return manualRegistry.find((entry) => entry.key === contextKey) ?? null
}
