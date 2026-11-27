create or replace function public.link_employee_account()
returns text
language plpgsql
security definer
set search_path = public
as $$
declare
  v_user_id uuid := auth.uid();
  v_email text;
  v_email_confirmed boolean;
  v_match_count integer;
  v_employee_id uuid;
  v_company_id uuid;
  v_employee_user_id uuid;
  v_membership_active boolean;
  v_was_linked boolean := false;
begin
  if v_user_id is null then
    raise exception 'Authentication required';
  end if;

  select lower(btrim(email)), email_confirmed_at is not null
  into v_email, v_email_confirmed
  from auth.users
  where id = v_user_id;

  if v_email is null or not coalesce(v_email_confirmed, false) then
    return 'EMAIL_NOT_VERIFIED';
  end if;

  select count(*)
  into v_match_count
  from public.employees e
  join public.companies c on c.id = e.company_id
  where lower(btrim(e.email)) = v_email
    and e.employment_status = 'ACTIVE'
    and c.status = 'ACTIVE';

  if v_match_count = 0 then
    return 'NO_MATCH';
  end if;
  if v_match_count > 1 then
    raise exception 'Multiple active employee records use this email; ask the company admin to resolve them';
  end if;

  select e.id, e.company_id, e.user_id
  into v_employee_id, v_company_id, v_employee_user_id
  from public.employees e
  join public.companies c on c.id = e.company_id
  where lower(btrim(e.email)) = v_email
    and e.employment_status = 'ACTIVE'
    and c.status = 'ACTIVE'
  for update of e;

  if v_employee_user_id is not null and v_employee_user_id <> v_user_id then
    raise exception 'This employee record is already linked to another account';
  end if;

  if v_employee_user_id is null then
    update public.employees
    set user_id = v_user_id, updated_at = now()
    where id = v_employee_id and user_id is null;

    if not found then
      raise exception 'Employee account was linked concurrently; sign in again';
    end if;
    v_was_linked := true;
  end if;

  insert into public.company_members (company_id, user_id, role)
  values (v_company_id, v_user_id, 'EMPLOYEE')
  on conflict (company_id, user_id) do nothing;

  select is_active
  into v_membership_active
  from public.company_members
  where company_id = v_company_id and user_id = v_user_id;

  if not found or not v_membership_active then
    raise exception 'Company membership is inactive; contact the company admin';
  end if;

  if v_was_linked then
    return 'LINKED';
  end if;
  return 'ALREADY_LINKED';
end;
$$;

revoke all on function public.link_employee_account() from public, anon;
grant execute on function public.link_employee_account() to authenticated;
