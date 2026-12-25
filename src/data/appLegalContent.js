export const APP_LEGAL_CONTENT = {
  terms: {
    title: 'Terms & Conditions',
    paragraphs: [
      'Attendance Pro Enterprise is a workforce attendance and administration application operated for authorized companies and users by Modern Enterprises / wazahulApps, Mumbai, Maharashtra.',
      'Support / Contact: Modern Enterprises (modernenterprises92@gmail.com), Mumbai, Maharashtra.',
      'Access is provided for legitimate company attendance, leave, payroll, and administration workflows. Users must keep account credentials confidential and provide accurate employee, location, and attendance information.',
      'QR, GPS/geofence, biometric face verification, company features, billing, and reporting controls are subject to company policy and applicable law. Where face verification or biometric processing is enabled, consent must be obtained before capture and processing.',
      'Razorpay payment charges are calculated from plan pricing and usage. Payable order amounts must be at least 100 paise. Free Trial availability is a soft-lock status; access can be restricted or require an upgrade/valid subscription according to configured plan enforcement.',
      'The application is provided as configured. Users should retain required payroll and attendance records and follow their organization’s retention policy. Modern Enterprises / wazahulApps may update these terms; continued use means acceptance of the then-current terms.',
    ],
  },
  privacy: {
    title: 'Privacy Policy',
    paragraphs: [
      'Modern Enterprises / wazahulApps, Mumbai (modernenterprises92@gmail.com) operates Attendance Pro Enterprise. This policy explains data handled by the app, including account/profile details, company membership, attendance events, QR interactions, GPS/geofence coordinates, face verification evidence, payroll information, and subscription/billing references.',
      'Company data is scoped using multi-tenant company_id isolation. Authorized users should access only companies and records granted through active membership and role checks.',
      'Attendance QR records use hash-only QR token storage: the database stores a secure token hash rather than relying on a raw token as its authoritative stored secret.',
      'GPS/geofence data may be processed to validate attendance location and configured work areas. Face verification is consent-based and only captures/processes a selfie when the active workflow requires it and the user has confirmed consent.',
      'Razorpay billing and payment status may be processed by configured payment providers. Payment credentials/secrets are not stored by the browser app and sensitive provider configuration must remain in secure server environment/secrets.',
      'Data is used for authentication, attendance and payroll operations, security/audit, subscription management, support, and legal/compliance needs. Users should contact the operator for access, correction, retention, or deletion questions.',
      'Do not use the app for unauthorized monitoring or biometric processing. Applicable workplace notice, consent, and local legal requirements remain the responsibility of the company/operator.',
    ],
  },
  about: {
    title: 'About App',
    paragraphs: [
      'Attendance Pro Enterprise is a multi-company workforce management application for attendance, QR punch workflows, employee administration, branches/geofences, leave, payroll, and subscription billing.',
      'Operated by Modern Enterprises / wazahulApps, Mumbai. Support / Contact: modernenterprises92@gmail.com.',
      'Security and integrity include multi-tenant company_id isolation, hash-only QR token storage, 1-day payroll integrity, consent-based face verification, and GPS/geofence controls.',
      'Subscription features include configured plan entitlements and Razorpay billing. Billing amounts use minor units (paise) and must be at least 100 paise. Free Trial access may use soft-lock behavior: users are informed and an upgrade or valid plan is required for restricted/paid features.',
      'Feature availability can depend on company policy, active subscription state, role, device permissions, network connectivity, and remote provider configuration.',
    ],
  },
}

export const APP_LEGAL_KEYS = [
  { key: 'terms', label: 'Terms & Conditions' },
  { key: 'privacy', label: 'Privacy Policy' },
  { key: 'about', label: 'About App' },
]
