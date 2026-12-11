create or replace function public.list_company_kiosk_managers(p_company_id uuid)
returns table(user_id uuid, email text, full_name text, joined_at timestamptz)
language plpgsql
stable
security definer
set search_path = public, auth, pg_temp
as $$
begin
  if auth.uid() is null
     or not public.has_company_role(p_company_id, array['COMPANY_ADMIN']::public.company_role[])
     or not exists (
       select 1 from public.companies
       where id = p_company_id and status = 'ACTIVE'
     ) then
    raise exception 'Company admin permission required';
  end if;

  return query
  select member.user_id, account.email::text, profile.full_name, member.joined_at
  from public.company_members member
  join auth.users account on account.id = member.user_id
  left join public.profiles profile on profile.id = member.user_id
  where member.company_id = p_company_id
    and member.role = 'MANAGER'
    and member.is_active
  order by coalesce(profile.full_name, account.email), account.email;
end;
$$;

revoke all on function public.list_company_kiosk_managers(uuid) from public, anon;
grant execute on function public.list_company_kiosk_managers(uuid) to authenticated;

create or replace function public.assign_company_kiosk_manager(
  p_company_id uuid,
  p_email text
)
returns uuid
language plpgsql
security definer
set search_path = public, auth, pg_temp
as $$
declare
  v_user_id uuid;
  v_existing_role public.company_role;
  v_was_active boolean;
  v_member_id uuid;
begin
  if auth.uid() is null
     or not public.has_company_role(p_company_id, array['COMPANY_ADMIN']::public.company_role[])
     or not exists (
       select 1 from public.companies
       where id = p_company_id and status = 'ACTIVE'
     ) then
    raise exception 'Company admin permission required';
  end if;
  if p_email is null or length(trim(p_email)) = 0 then
    raise exception 'Enter the manager login email';
  end if;

  select account.id into v_user_id
  from auth.users account
  where lower(btrim(account.email)) = lower(btrim(p_email))
    and account.email_confirmed_at is not null;
  if v_user_id is null then
    raise exception 'No verified account exists for this email. Ask the person to sign up and verify their email first.';
  end if;

  select member.id, member.role, member.is_active
  into v_member_id, v_existing_role, v_was_active
  from public.company_members member
  where member.company_id = p_company_id
    and member.user_id = v_user_id
  for update;

  if v_existing_role = 'COMPANY_ADMIN' then
    raise exception 'This account is already a Company Admin and cannot be changed to a kiosk manager here.';
  end if;
  if v_existing_role = 'MANAGER' and v_was_active then
    return v_user_id;
  end if;

  insert into public.company_members(company_id, user_id, role, is_active)
  values (p_company_id, v_user_id, 'MANAGER', true)
  on conflict (company_id, user_id) do update
    set role = 'MANAGER',
        is_active = true;

  insert into public.audit_logs(
    company_id, actor_id, action, entity_type, entity_id, before_state, after_state
  ) values (
    p_company_id, auth.uid(), 'ASSIGN_COMPANY_KIOSK_MANAGER',
    'company_member', coalesce(v_member_id, v_user_id),
    case when v_member_id is null then null
      else jsonb_build_object('role', v_existing_role, 'is_active', v_was_active)
    end,
    jsonb_build_object('role', 'MANAGER', 'is_active', true, 'user_id', v_user_id)
  );
  return v_user_id;
end;
$$;

revoke all on function public.assign_company_kiosk_manager(uuid, text) from public, anon;
grant execute on function public.assign_company_kiosk_manager(uuid, text) to authenticated;

create or replace function public.revoke_company_kiosk_manager(
  p_company_id uuid,
  p_user_id uuid
)
returns boolean
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_member public.company_members%rowtype;
  v_next_role public.company_role;
  v_next_active boolean;
begin
  if auth.uid() is null
     or not public.has_company_role(p_company_id, array['COMPANY_ADMIN']::public.company_role[])
     or not exists (
       select 1 from public.companies
       where id = p_company_id and status = 'ACTIVE'
     ) then
    raise exception 'Company admin permission required';
  end if;

  select * into v_member
  from public.company_members
  where company_id = p_company_id
    and user_id = p_user_id
    and role = 'MANAGER'
    and is_active
  for update;
  if not found then
    raise exception 'Active kiosk manager was not found';
  end if;

  if exists (
    select 1 from public.employees employee
    where employee.company_id = p_company_id
      and employee.user_id = p_user_id
      and employee.employment_status = 'ACTIVE'
  ) then
    v_next_role := 'EMPLOYEE';
    v_next_active := true;
  else
    v_next_role := 'MANAGER';
    v_next_active := false;
  end if;

  update public.company_members
  set role = v_next_role, is_active = v_next_active
  where id = v_member.id;

  insert into public.audit_logs(
    company_id, actor_id, action, entity_type, entity_id, before_state, after_state
  ) values (
    p_company_id, auth.uid(), 'REVOKE_COMPANY_KIOSK_MANAGER',
    'company_member', v_member.id,
    jsonb_build_object('role', v_member.role, 'is_active', v_member.is_active),
    jsonb_build_object('role', v_next_role, 'is_active', v_next_active, 'user_id', p_user_id)
  );
  return true;
end;
$$;

revoke all on function public.revoke_company_kiosk_manager(uuid, uuid) from public, anon;
grant execute on function public.revoke_company_kiosk_manager(uuid, uuid) to authenticated;
