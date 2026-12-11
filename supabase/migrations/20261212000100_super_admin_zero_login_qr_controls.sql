create or replace function public.manage_zero_login_qr_credentials(
  p_company_id uuid,
  p_employee_id uuid,
  p_action text,
  p_secret text,
  p_actor_user_id uuid
)
returns jsonb
language plpgsql
security definer
set search_path = public, extensions, pg_temp
as $$
declare
  v_employee public.employees%rowtype;
  v_credential public.employee_qr_credentials%rowtype;
  v_before jsonb;
begin
  if coalesce(auth.role(), '') <> 'service_role' then
    raise exception 'Trusted credential service required';
  end if;
  if p_action not in ('status', 'set_pin', 'set_badge', 'revoke_badge') then
    raise exception 'Unsupported credential action';
  end if;
  if not exists (
    select 1
    from public.company_members member
    join public.companies company on company.id = member.company_id
    where member.company_id = p_company_id
      and member.user_id = p_actor_user_id
      and member.role = 'COMPANY_ADMIN'
      and member.is_active
      and company.status = 'ACTIVE'
  ) and not exists (
    select 1
    from public.platform_roles platform_role
    join public.companies company on company.id = p_company_id
    where platform_role.user_id = p_actor_user_id
      and platform_role.role = 'SUPER_ADMIN'
      and company.status = 'ACTIVE'
  ) then
    raise exception 'Company admin permission required';
  end if;

  select * into v_employee
  from public.employees
  where id = p_employee_id and company_id = p_company_id
  for update;
  if not found then raise exception 'Employee does not belong to this company'; end if;
  if p_action <> 'status' and v_employee.employment_status <> 'ACTIVE' then
    raise exception 'Credentials can only be issued to an active employee';
  end if;

  select * into v_credential
  from public.employee_qr_credentials
  where employee_id = p_employee_id and company_id = p_company_id
  for update;
  v_before := jsonb_build_object(
    'pin_configured', v_credential.attendance_pin_hash is not null,
    'badge_active', v_credential.badge_token_hash is not null
      and v_credential.badge_revoked_at is null
  );

  if p_action = 'status' then
    return v_before;
  elsif p_action = 'set_pin' then
    if p_secret !~ '^[0-9]{4}$' then raise exception 'PIN must contain exactly four digits'; end if;
    insert into public.employee_qr_credentials (
      company_id, employee_id, attendance_pin_hash, pin_failed_attempts,
      pin_locked_until, pin_updated_at
    ) values (
      p_company_id, p_employee_id, crypt(p_secret, gen_salt('bf', 12)), 0,
      null, now()
    )
    on conflict (employee_id) do update
      set attendance_pin_hash = excluded.attendance_pin_hash,
          pin_failed_attempts = 0,
          pin_locked_until = null,
          pin_updated_at = now(),
          updated_at = now();
  elsif p_action = 'set_badge' then
    if p_secret !~ '^[a-f0-9]{64}$' then raise exception 'Badge token is invalid'; end if;
    insert into public.employee_qr_credentials (
      company_id, employee_id, badge_token_hash, badge_generated_at, badge_revoked_at
    ) values (
      p_company_id, p_employee_id, encode(digest(p_secret, 'sha256'), 'hex'), now(), null
    )
    on conflict (employee_id) do update
      set badge_token_hash = excluded.badge_token_hash,
          badge_generated_at = now(),
          badge_revoked_at = null,
          updated_at = now();
  else
    if found then
      update public.employee_qr_credentials
      set badge_token_hash = null, badge_revoked_at = now(), updated_at = now()
      where employee_id = p_employee_id and company_id = p_company_id;
    end if;
  end if;

  select * into v_credential
  from public.employee_qr_credentials
  where employee_id = p_employee_id and company_id = p_company_id;
  insert into public.audit_logs (
    company_id, actor_id, action, entity_type, entity_id, before_state, after_state
  ) values (
    p_company_id, p_actor_user_id,
    case p_action
      when 'set_pin' then 'SET_EMPLOYEE_ATTENDANCE_PIN'
      when 'set_badge' then 'GENERATE_EMPLOYEE_ATTENDANCE_BADGE'
      else 'REVOKE_EMPLOYEE_ATTENDANCE_BADGE'
    end,
    'employee_qr_credentials', p_employee_id, v_before,
    jsonb_build_object(
      'pin_configured', v_credential.attendance_pin_hash is not null,
      'badge_active', v_credential.badge_token_hash is not null
        and v_credential.badge_revoked_at is null
    )
  );
  return jsonb_build_object(
    'pin_configured', v_credential.attendance_pin_hash is not null,
    'badge_active', v_credential.badge_token_hash is not null
      and v_credential.badge_revoked_at is null
  );
end;
$$;
