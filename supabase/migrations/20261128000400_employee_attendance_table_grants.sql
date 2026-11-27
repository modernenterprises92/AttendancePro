revoke all on table
  public.company_branches,
  public.departments,
  public.designations,
  public.employees,
  public.attendance_records,
  public.attendance_events
from anon;

revoke delete on table
  public.company_branches,
  public.departments,
  public.designations,
  public.employees
from authenticated;
revoke update on table public.employees, public.attendance_records, public.attendance_events
from authenticated;
revoke insert, delete on table public.attendance_records, public.attendance_events
from authenticated;

grant select, insert, update on table
  public.company_branches,
  public.departments,
  public.designations
to authenticated;
grant select, insert on table public.employees to authenticated;
grant select on table public.attendance_records, public.attendance_events
to authenticated;
