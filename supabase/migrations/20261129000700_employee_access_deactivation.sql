create or replace function public.set_employee_access_status(
  p_company_id uuid,
  p_employee_id uuid,
  p_is_active boolean
)
returns boolean
language plpgsql
security definer
set search_path = public
as $$
declare
  v_employee public.employees%rowtype;
  v_membership_role public.company_role;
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
  if p_is_active is null then
    raise exception 'Active status is required';
  end if;

  select * into v_employee
  from public.employees
  where id = p_employee_id and company_id = p_company_id
  for update;
  if not found then
    raise exception 'Employee not found';
  end if;
  select role into v_membership_role
  from public.company_members
  where company_id = p_company_id and user_id = v_employee.user_id;

  update public.employees
  set employment_status = case when p_is_active then 'ACTIVE' else 'INACTIVE' end,
      updated_at = now()
  where id = p_employee_id and company_id = p_company_id;

  if v_employee.user_id is not null then
    if p_is_active then
      insert into public.company_members (company_id, user_id, role, is_active)
      values (p_company_id, v_employee.user_id, 'EMPLOYEE', true)
      on conflict (company_id, user_id) do update
      set is_active = true
      where company_members.role = 'EMPLOYEE';
    else
      update public.company_members
      set is_active = false
      where company_id = p_company_id
        and user_id = v_employee.user_id
        and role = 'EMPLOYEE';
    end if;
  end if;

  insert into public.audit_logs (
    company_id, actor_id, action, entity_type, entity_id, before_state, after_state
  ) values (
    p_company_id,
    auth.uid(),
    case when p_is_active then 'REACTIVATE_EMPLOYEE_ACCESS' else 'DEACTIVATE_EMPLOYEE_ACCESS' end,
    'employee',
    p_employee_id,
    jsonb_build_object('employment_status', v_employee.employment_status),
    jsonb_build_object(
      'employment_status', case when p_is_active then 'ACTIVE' else 'INACTIVE' end,
      'company_membership_revoked',
      not p_is_active and coalesce(v_membership_role = 'EMPLOYEE', false)
    )
  );

  return true;
end;
$$;

revoke all on function public.set_employee_access_status(uuid, uuid, boolean) from public, anon;
grant execute on function public.set_employee_access_status(uuid, uuid, boolean) to authenticated;
