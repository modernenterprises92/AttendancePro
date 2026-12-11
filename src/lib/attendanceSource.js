const attendanceSourceLabels = {
  self: 'Self / verified',
  admin_manual: 'Admin manual',
  web_qr_pin: 'Web QR + PIN',
  supervisor_kiosk: 'Supervisor Kiosk',
}

export function getAttendanceSourceLabel(source) {
  return attendanceSourceLabels[source] || source || '—'
}
