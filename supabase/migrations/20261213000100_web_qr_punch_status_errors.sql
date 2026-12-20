create or replace function public.get_public_attendance_qr_info(p_qr_token text)
returns jsonb
language plpgsql
security definer
set search_path = public, extensions, pg_temp
as $$
declare
  v_qr public.qr_tokens%rowtype;
  v_company_name text;
  v_site_name text;
begin
  if coalesce(auth.role(), '') <> 'service_role' then
    raise exception 'Trusted attendance service required';
  end if;
  if p_qr_token !~ '^[a-f0-9]{64}$' then
    return jsonb_build_object('available', false, 'error', 'INVALID_QR');
  end if;

  select * into v_qr
  from public.qr_tokens
  where token_hash = encode(digest(p_qr_token, 'sha256'), 'hex');
  if not found then
    return jsonb_build_object('available', false, 'error', 'INVALID_QR');
  end if;
  if v_qr.status = 'REVOKED' or v_qr.revoked_at is not null then
    return jsonb_build_object('available', false, 'error', 'REVOKED');
  end if;
  if v_qr.expires_at <= now() then
    return jsonb_build_object('available', false, 'error', 'EXPIRED');
  end if;
  if v_qr.max_uses is not null and v_qr.use_count >= v_qr.max_uses then
    return jsonb_build_object('available', false, 'error', 'USAGE_LIMIT_EXCEEDED');
  end if;
  if v_qr.valid_from > now() then
    return jsonb_build_object('available', false, 'error', 'NOT_YET_VALID');
  end if;
  if v_qr.status = 'EXPIRED' then
    return jsonb_build_object('available', false, 'error', 'EXPIRED');
  end if;
  if v_qr.status <> 'ACTIVE' then
    return jsonb_build_object('available', false, 'error', 'INVALID_QR');
  end if;

  select company.name, coalesce(branch.name, v_qr.location_name, v_qr.name)
  into v_company_name, v_site_name
  from public.companies company
  join public.company_settings settings on settings.company_id = company.id
  left join public.company_branches branch
    on branch.id = v_qr.branch_id and branch.company_id = company.id
  where company.id = v_qr.company_id
    and company.status = 'ACTIVE'
    and settings.qr_attendance_enabled
    and settings.allow_web_qr_pin_punch
    and (v_qr.branch_id is null or branch.is_active);
  if not found then
    return jsonb_build_object('available', false, 'error', 'ATTENDANCE_METHOD_DISABLED');
  end if;

  return jsonb_build_object(
    'available', true,
    'company_name', v_company_name,
    'site_name', v_site_name,
    'attendance_mode', v_qr.attendance_mode
  );
end;
$$;

revoke all on function public.get_public_attendance_qr_info(text) from public, anon, authenticated;
grant execute on function public.get_public_attendance_qr_info(text) to service_role;

create or replace function public.resolve_web_qr_punch_employee_code(
  p_qr_token text,
  p_employee_identifier text
)
returns text
language plpgsql
security definer
set search_path = public, extensions, pg_temp
as $$
declare
  v_company_id uuid;
  v_employee_count integer;
  v_employee_code text;
  v_identifier text := nullif(btrim(coalesce(p_employee_identifier, '')), '');
begin
  if coalesce(auth.role(), '') <> 'service_role' then
    raise exception 'Trusted attendance service required';
  end if;
  if p_qr_token !~ '^[a-f0-9]{64}$' or v_identifier is null or length(v_identifier) > 100 then
    return null;
  end if;

  select qr.company_id into v_company_id
  from public.qr_tokens qr
  join public.companies company on company.id = qr.company_id
  join public.company_settings settings on settings.company_id = qr.company_id
  left join public.company_branches branch
    on branch.id = qr.branch_id and branch.company_id = qr.company_id
  where qr.token_hash = encode(digest(p_qr_token, 'sha256'), 'hex')
    and qr.status = 'ACTIVE'
    and qr.revoked_at is null
    and qr.valid_from <= now()
    and qr.expires_at > now()
    and (qr.max_uses is null or qr.use_count < qr.max_uses)
    and company.status = 'ACTIVE'
    and settings.qr_attendance_enabled
    and settings.allow_web_qr_pin_punch
    and (qr.branch_id is null or branch.is_active);
  if not found then return null; end if;

  select count(*), min(employee.employee_code)
  into v_employee_count, v_employee_code
  from public.employees employee
  where employee.company_id = v_company_id
    and employee.employment_status = 'ACTIVE'
    and employee.allow_web_qr_pin
    and (
      upper(btrim(employee.employee_code)) = upper(v_identifier)
      or lower(btrim(employee.full_name)) = lower(v_identifier)
    );
  if v_employee_count <> 1 then return null; end if;
  return v_employee_code;
end;
$$;

revoke all on function public.resolve_web_qr_punch_employee_code(text, text)
  from public, anon, authenticated;
grant execute on function public.resolve_web_qr_punch_employee_code(text, text)
  to service_role;

notify pgrst, 'reload schema';
