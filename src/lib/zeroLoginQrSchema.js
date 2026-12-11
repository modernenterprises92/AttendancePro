export function isZeroLoginQrSchemaError(error) {
  const message = `${typeof error === 'string' ? error : error?.message ?? ''} ${error?.details ?? ''} ${error?.hint ?? ''}`.toLowerCase()
  return /allow_web_qr_pin_punch|allow_supervisor_kiosk_mode|allow_web_qr_pin|employee_qr_credentials|update_company_zero_login_features|update_employee_web_qr_pin_access|manage_zero_login_qr_credentials|list_company_kiosk_managers|assign_company_kiosk_manager|revoke_company_kiosk_manager|schema cache|does not exist/.test(message)
}

export const ZERO_LOGIN_QR_MIGRATION_NOTICE =
  'Zero-Login QR/Kiosk schema is missing. Apply pending Supabase migrations, then reload this page.'
