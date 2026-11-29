-- Grant table-level read access required for QR and Leave & Shifts dashboards.
-- Row access remains restricted by qr_tokens_admin_select RLS policy.
revoke all on table public.qr_tokens from anon;
grant select on table public.qr_tokens to authenticated;

-- The 6-argument legacy attendance RPC remains available for existing clients.
grant execute on function public.record_attendance_event(
  uuid, text, text, double precision, double precision, text
) to authenticated;
revoke execute on function public.record_attendance_event(
  uuid, text, text, double precision, double precision, text
) from anon, public;

-- The 7-argument timestamp-aware overload used by offline replay.
grant execute on function public.record_attendance_event(
  uuid, text, text, double precision, double precision, text, timestamptz
) to authenticated;
revoke execute on function public.record_attendance_event(
  uuid, text, text, double precision, double precision, text, timestamptz
) from anon, public;

-- Existing Leave & Shifts direct reads; RLS continues to enforce row-level access.
revoke all on table
  public.leave_requests,
  public.leave_types,
  public.leave_balances,
  public.leave_approvals,
  public.shifts,
  public.company_holidays,
  public.employee_shifts
from anon;

grant select on table
  public.leave_requests,
  public.leave_types,
  public.leave_balances,
  public.leave_approvals,
  public.shifts,
  public.company_holidays,
  public.employee_shifts
to authenticated;

revoke all on function public.submit_leave_request(uuid, uuid, date, date, text) from public, anon;
grant execute on function public.submit_leave_request(uuid, uuid, date, date, text) to authenticated;
revoke all on function public.decide_leave_request(uuid, public.leave_status, text) from public, anon;
grant execute on function public.decide_leave_request(uuid, public.leave_status, text) to authenticated;
revoke all on function public.update_leave_request(uuid, uuid, date, date, text) from public, anon;
grant execute on function public.update_leave_request(uuid, uuid, date, date, text) to authenticated;
revoke all on function public.delete_leave_request(uuid) from public, anon;
grant execute on function public.delete_leave_request(uuid) to authenticated;
