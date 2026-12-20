revoke all on table
  public.payroll_periods,
  public.salary_structures,
  public.payroll_records
from anon, public;

grant select on table
  public.payroll_periods,
  public.salary_structures,
  public.payroll_records
to authenticated;
