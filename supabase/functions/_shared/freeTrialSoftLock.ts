export async function isFreeTrialExpired(admin: { rpc: (name: string, args: Record<string, unknown>) => Promise<{ data: unknown; error: unknown }> }, companyId: string) {
  const { data, error } = await admin.rpc('is_free_trial_expired', { p_company_id: companyId })
  if (error) throw error
  return data === true
}
