grant update on table public.employees to authenticated;
grant delete on table
  public.company_branches,
  public.departments,
  public.designations
to authenticated;

create or replace function public.delete_employee_if_unreferenced(
  p_company_id uuid,
  p_employee_id uuid
)
returns boolean
language plpgsql
security definer
set search_path = public
as $$
declare
  v_employee public.employees%rowtype;
begin
  if auth.uid() is null then
    raise exception 'Authentication required';
  end if;
  if not public.has_company_role(
    p_company_id,
    array['COMPANY_ADMIN']::public.company_role[]
  ) then
    raise exception 'Company admin permission required';
  end if;

  select * into v_employee
  from public.employees
  where id = p_employee_id and company_id = p_company_id
  for update;
  if not found then
    raise exception 'Employee not found';
  end if;

  if exists (select 1 from public.attendance_records where employee_id = p_employee_id)
    or exists (select 1 from public.attendance_events where employee_id = p_employee_id)
    or exists (select 1 from public.leave_requests where employee_id = p_employee_id)
    or exists (select 1 from public.leave_balances where employee_id = p_employee_id)
    or exists (select 1 from public.employee_shifts where employee_id = p_employee_id)
    or exists (select 1 from public.salary_structures where employee_id = p_employee_id)
    or exists (select 1 from public.payroll_records where employee_id = p_employee_id) then
    raise exception 'Employee has linked history and cannot be permanently deleted. Deactivate the employee instead.';
  end if;

  insert into public.audit_logs (
    company_id, actor_id, action, entity_type, entity_id, before_state
  ) values (
    p_company_id, auth.uid(), 'DELETE_EMPLOYEE', 'employee', p_employee_id,
    to_jsonb(v_employee)
  );

  update public.company_members
  set is_active = false
  where company_id = p_company_id
    and user_id = v_employee.user_id
    and role = 'EMPLOYEE';

  delete from public.employees
  where id = p_employee_id and company_id = p_company_id;

  return true;
end;
$$;

revoke all on function public.delete_employee_if_unreferenced(uuid, uuid) from public, anon;
grant execute on function public.delete_employee_if_unreferenced(uuid, uuid) to authenticated;
