-- Restore direct authenticated reads while preserving the existing RLS policies.
-- These tables are read by Company Admin team attendance and QR timezone screens.

revoke all on table public.attendance_verifications from anon, public;
revoke all on table public.company_settings from anon, public;

grant select on table public.attendance_verifications to authenticated;
grant select on table public.company_settings to authenticated;
