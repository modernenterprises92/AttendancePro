export const HELP_REGISTRY = {
  'app-general': {
    title: 'Attendance Pro help',
    sections: [
      { id: 'workspace', title: 'Workspace navigation', body: 'Use the main navigation to switch available workspace areas. Company-specific access depends on your active company and role.' },
      { id: 'company', title: 'Company switching', body: 'Use the active-company control to switch between companies you are authorized to access. Platform Admin users can exit a selected company from the Platform Admin Console.' },
      { id: 'status', title: 'Connection status', body: 'The Online indicator confirms browser connectivity. Offline, pending-sync, and attendance actions may require an active internet connection.' },
    ],
  },
  'qr-card': {
    title: 'QR card guide',
    sections: [
      {
        id: 'edit-gps',
        title: 'Edit GPS',
        body: 'Update the QR card location name and coordinates. The building-level geofence remains the presence check; each site QR remains uniquely associated with its branch.',
      },
      {
        id: 'download',
        title: 'Download',
        body: 'Download exports the live session QR when the raw token is available. A hash-only saved card cannot be reconstructed; rotate the token to generate a downloadable replacement.',
      },
      {
        id: 'renew',
        title: 'Renew in place',
        body: 'Renew in place preserves the existing QR id and token hash; existing printed copies remain valid where the renewed validity and usage policy allows.',
      },
      {
        id: 'rotate',
        title: 'Rotate token',
        body: 'Rotation replaces the QR token and secure hash. Discard every previously printed copy and print the replacement.',
      },
      {
        id: 'hash-only',
        title: 'Hash-only token storage',
        body: 'The database stores only a secure hash of the raw QR token, not the printable raw token. Renew in place preserves the existing hash; rotation changes it.',
      },
      {
        id: 'revoke',
        title: 'Revoke',
        body: 'Revoking an active QR stops new attendance scans immediately. Existing printed copies should be discarded.',
      },
      {
        id: 'history',
        title: 'Scan history',
        body: 'Scan history shows attendance events recorded with this QR. It is an audit view and does not re-enable revoked or expired codes.',
      },
      {
        id: 'archive',
        title: 'Delete / Archive',
        body: 'Archive the QR card to remove it from active use according to the existing archive policy.',
      },
    ],
  },
  'org-attendance': {
    title: 'Attendance & QR Policies manual',
    sections: [
      { id: 'policies', title: 'Attendance policies', body: 'Review company feature controls, QR, GPS, geofence, face, and kiosk settings before changing employee workflows.' },
      { id: 'qr', title: 'Attendance QR', body: 'Create, renew, rotate, revoke, print, and audit company or site QR cards. Raw tokens are available only in the active preview.' },
      { id: 'kiosk', title: 'Kiosk access', body: 'Assign verified Manager accounts for kiosk operation. A kiosk operator must retain the required company role and feature access.' },
    ],
  },
  'org-employees': {
    title: 'Employees manual',
    sections: [
      { id: 'scope', title: 'Company scope', body: 'Employee records and actions are isolated to the active company. Confirm the active company before creating or editing records.' },
      { id: 'profiles', title: 'Employee profiles', body: 'Maintain employee identity, email, attendance mode, branch, and assigned geofences. Keep payroll and employment records consistent.' },
      { id: 'manage', title: 'One Manage entry', body: 'Use the employee Manage control for profile and credential actions; avoid adding duplicate management entry points.' },
    ],
  },
  'org-locations': {
    title: 'Branches & Geofences manual',
    sections: [
      { id: 'branches', title: 'Branches', body: 'Create and maintain company branches. Branch/site identity is used for QR scope and assigned work locations.' },
      { id: 'geofences', title: 'Geofences', body: 'Configure geofence coordinates and radius carefully. Verify employee assignments and active company scope.' },
      { id: 'qr', title: 'QR and payroll integrity', body: 'Location changes affect attendance policies, not payroll 1-day integrity. Review downstream attendance records after edits.' },
    ],
  },
}

export function getHelpSections(registryKey, context = {}) {
  const entry = HELP_REGISTRY[registryKey]
  if (!entry) return []
  if (registryKey !== 'qr-card') return entry.sections

  const orderedIds = ['edit-gps', 'download', 'renew', 'rotate', 'hash-only', 'history', 'archive', 'revoke']
  const byId = new Map(entry.sections.map((section) => [section.id, section]))
  const prioritized = orderedIds.map((id) => byId.get(id)).filter(Boolean)
  const remainder = entry.sections.filter((section) => !orderedIds.includes(section.id))
  return [...prioritized, ...remainder]
}
