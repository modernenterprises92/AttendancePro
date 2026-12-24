alter table public.qr_tokens
  add column if not exists location_radius_meters integer;

do $$
begin
  if not exists (
    select 1
    from pg_constraint
    where conname = 'qr_tokens_location_radius_meters_check'
      and conrelid = 'public.qr_tokens'::regclass
  ) then
    alter table public.qr_tokens
      add constraint qr_tokens_location_radius_meters_check
      check (location_radius_meters is null or location_radius_meters between 1 and 100000);
  end if;
end;
$$;

alter table public.company_settings
  add column if not exists allow_web_qr_pin_punch boolean not null default false,
  add column if not exists allow_supervisor_kiosk_mode boolean not null default false;

alter table public.employees
  add column if not exists allow_web_qr_pin boolean not null default false;

create unique index if not exists company_branches_id_company_unique_idx
  on public.company_branches(id, company_id);

alter table public.attendance_attempts
  alter column user_id drop not null,
  add column if not exists source text,
  add column if not exists site_id uuid,
  add column if not exists site_name text,
  add column if not exists actor_user_id uuid references auth.users(id);

alter table public.attendance_attempts
  drop constraint if exists attendance_attempts_source_check;
alter table public.attendance_attempts
  add constraint attendance_attempts_source_check
  check (source is null or source in ('web_qr_pin', 'supervisor_kiosk'));

alter table public.attendance_attempts
  drop constraint if exists attendance_attempts_site_company_fkey;
alter table public.attendance_attempts
  add constraint attendance_attempts_site_company_fkey
  foreign key (site_id, company_id)
  references public.company_branches(id, company_id) on delete restrict;

alter table public.attendance_records
  add column if not exists site_id uuid,
  add column if not exists site_name text;

alter table public.attendance_records
  drop constraint if exists attendance_records_site_company_fkey,
  drop constraint if exists attendance_records_source_check;
alter table public.attendance_records
  add constraint attendance_records_site_company_fkey
    foreign key (site_id, company_id)
    references public.company_branches(id, company_id) on delete restrict,
  add constraint attendance_records_source_check
    check (source in ('self', 'admin_manual', 'web_qr_pin', 'supervisor_kiosk'));

create table if not exists public.employee_qr_credentials (
  id uuid primary key default gen_random_uuid(),
  company_id uuid not null references public.companies(id) on delete cascade,
  employee_id uuid not null,
  attendance_pin_hash text,
  badge_token_hash text unique,
  pin_failed_attempts integer not null default 0,
  pin_locked_until timestamptz,
  pin_updated_at timestamptz,
  badge_generated_at timestamptz,
  badge_revoked_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (employee_id),
  unique (employee_id, company_id),
  foreign key (employee_id, company_id)
    references public.employees(id, company_id) on delete cascade,
  check (pin_failed_attempts between 0 and 5)
);

alter table public.employee_qr_credentials enable row level security;
alter table public.employee_qr_credentials force row level security;
revoke all on public.employee_qr_credentials from public, anon, authenticated;
grant select, insert, update, delete on public.employee_qr_credentials to service_role;

create or replace function public.update_company_zero_login_features(
  p_company_id uuid,
  p_allow_web_qr_pin_punch boolean,
  p_allow_supervisor_kiosk_mode boolean
)
returns boolean
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_before public.company_settings%rowtype;
begin
  if auth.uid() is null
     or not public.has_company_role(p_company_id, array['COMPANY_ADMIN']::public.company_role[]) then
    raise exception 'Company admin permission required';
  end if;
  if p_allow_web_qr_pin_punch is null or p_allow_supervisor_kiosk_mode is null then
    raise exception 'Both QR attendance switches must be specified';
  end if;

  select * into v_before
  from public.company_settings
  where company_id = p_company_id
  for update;
  if not found then raise exception 'Company settings were not found'; end if;

  update public.company_settings
  set allow_web_qr_pin_punch = p_allow_web_qr_pin_punch,
      allow_supervisor_kiosk_mode = p_allow_supervisor_kiosk_mode,
      updated_at = now()
  where company_id = p_company_id;

  insert into public.audit_logs (
    company_id, actor_id, action, entity_type, entity_id, before_state, after_state
  ) values (
    p_company_id, auth.uid(), 'UPDATE_ZERO_LOGIN_QR_FEATURES',
    'company_settings', p_company_id,
    jsonb_build_object(
      'allow_web_qr_pin_punch', v_before.allow_web_qr_pin_punch,
      'allow_supervisor_kiosk_mode', v_before.allow_supervisor_kiosk_mode
    ),
    jsonb_build_object(
      'allow_web_qr_pin_punch', p_allow_web_qr_pin_punch,
      'allow_supervisor_kiosk_mode', p_allow_supervisor_kiosk_mode
    )
  );
  return true;
end;
$$;

revoke all on function public.update_company_zero_login_features(uuid, boolean, boolean)
  from public, anon;
grant execute on function public.update_company_zero_login_features(uuid, boolean, boolean)
  to authenticated;

create or replace function public.update_employee_web_qr_pin_access(
  p_company_id uuid,
  p_employee_id uuid,
  p_enabled boolean
)
returns boolean
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_before boolean;
begin
  if auth.uid() is null or p_enabled is null
     or not public.has_company_role(p_company_id, array['COMPANY_ADMIN']::public.company_role[]) then
    raise exception 'Company admin permission required';
  end if;
  select allow_web_qr_pin into v_before
  from public.employees
  where id = p_employee_id and company_id = p_company_id
  for update;
  if not found then raise exception 'Employee does not belong to this company'; end if;
  update public.employees
  set allow_web_qr_pin = p_enabled
  where id = p_employee_id and company_id = p_company_id;
  insert into public.audit_logs (
    company_id, actor_id, action, entity_type, entity_id, before_state, after_state
  ) values (
    p_company_id, auth.uid(), 'UPDATE_EMPLOYEE_WEB_QR_PIN_ACCESS',
    'employee', p_employee_id,
    jsonb_build_object('allow_web_qr_pin', v_before),
    jsonb_build_object('allow_web_qr_pin', p_enabled)
  );
  return true;
end;
$$;

revoke all on function public.update_employee_web_qr_pin_access(uuid, uuid, boolean)
  from public, anon;
grant execute on function public.update_employee_web_qr_pin_access(uuid, uuid, boolean)
  to authenticated;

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

revoke all on function public.manage_zero_login_qr_credentials(uuid, uuid, text, text, uuid)
  from public, anon, authenticated;
grant execute on function public.manage_zero_login_qr_credentials(uuid, uuid, text, text, uuid)
  to service_role;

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
    return jsonb_build_object('available', false);
  end if;
  select * into v_qr
  from public.qr_tokens
  where token_hash = encode(digest(p_qr_token, 'sha256'), 'hex');
  if not found or v_qr.status <> 'ACTIVE' or v_qr.revoked_at is not null
     or v_qr.valid_from > now() or v_qr.expires_at <= now()
     or (v_qr.max_uses is not null and v_qr.use_count >= v_qr.max_uses) then
    return jsonb_build_object('available', false);
  end if;
  select company.name, coalesce(
    nullif(btrim(v_qr.location_name), ''),
    nullif(btrim(v_qr.name), ''),
    branch.name
  )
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
  if not found then return jsonb_build_object('available', false); end if;
  return jsonb_build_object(
    'available', true,
    'company_name', v_company_name,
    'branch_id', v_qr.branch_id,
    'site_name', v_site_name
  );
end;
$$;

revoke all on function public.get_public_attendance_qr_info(text) from public, anon, authenticated;
grant execute on function public.get_public_attendance_qr_info(text) to service_role;

create or replace function public.begin_zero_login_attendance_attempt(
  p_mode text,
  p_qr_token text,
  p_employee_code text,
  p_pin text,
  p_badge_token text,
  p_site_id uuid,
  p_latitude double precision,
  p_longitude double precision,
  p_actor_user_id uuid,
  p_request_id uuid
)
returns jsonb
language plpgsql
security definer
set search_path = public, extensions, pg_temp
as $$
declare
  v_now timestamptz := clock_timestamp();
  v_source text;
  v_company_id uuid;
  v_employee public.employees%rowtype;
  v_settings public.company_settings%rowtype;
  v_qr public.qr_tokens%rowtype;
  v_credential public.employee_qr_credentials%rowtype;
  v_site public.company_branches%rowtype;
  v_record public.attendance_records%rowtype;
  v_timezone text;
  v_today date;
  v_site_id uuid;
  v_site_name text;
  v_event_type text;
  v_idempotency_key text;
  v_attempt_id uuid;
  v_existing public.attendance_attempts%rowtype;
  v_face_required boolean;
  v_gps_required boolean;
  v_geofence_required boolean;
  v_pin_valid boolean := false;
  v_employee_count integer;
begin
  if coalesce(auth.role(), '') <> 'service_role' then
    raise exception 'Trusted attendance service required';
  end if;
  if p_mode not in ('web_pin', 'kiosk_pin', 'kiosk_badge') then
    raise exception 'Unsupported attendance mode';
  end if;
  if p_request_id is null then raise exception 'A request ID is required'; end if;
  if (p_latitude is null) <> (p_longitude is null)
     or p_latitude is not null and (p_latitude < -90 or p_latitude > 90)
     or p_longitude is not null and (p_longitude < -180 or p_longitude > 180) then
    raise exception 'Invalid GPS coordinates';
  end if;

  if p_mode = 'web_pin' then
    v_source := 'web_qr_pin';
    if p_qr_token !~ '^[a-f0-9]{64}$' then
      return jsonb_build_object('ok', false, 'error', 'Attendance credentials could not be verified');
    end if;
    select * into v_qr
    from public.qr_tokens
    where token_hash = encode(digest(p_qr_token, 'sha256'), 'hex')
    for update;
    if not found then
      return jsonb_build_object('ok', false, 'error', 'Attendance credentials could not be verified');
    end if;
    v_company_id := v_qr.company_id;
  else
    v_source := 'supervisor_kiosk';
    select * into v_site
    from public.company_branches
    where id = p_site_id and is_active
    for share;
    if not found then
      return jsonb_build_object('ok', false, 'error', 'Attendance credentials could not be verified');
    end if;
    v_company_id := v_site.company_id;
    if p_actor_user_id is null or not exists (
      select 1
      from public.company_members member
      join public.companies company on company.id = member.company_id
      where member.company_id = v_company_id
        and member.user_id = p_actor_user_id
        and member.role in ('COMPANY_ADMIN', 'MANAGER')
        and member.is_active
        and company.status = 'ACTIVE'
    ) then
      return jsonb_build_object('ok', false, 'error', 'Supervisor authorization is required');
    end if;
  end if;

  select * into v_settings
  from public.company_settings
  where company_id = v_company_id;
  if not found or v_settings.qr_attendance_enabled is distinct from true
     or not exists (
       select 1 from public.companies company
       where company.id = v_company_id and company.status = 'ACTIVE'
     ) then
    return jsonb_build_object('ok', false, 'error', 'Attendance credentials could not be verified');
  end if;
  if (p_mode = 'web_pin' and v_settings.allow_web_qr_pin_punch is distinct from true)
     or (p_mode <> 'web_pin' and v_settings.allow_supervisor_kiosk_mode is distinct from true) then
    return jsonb_build_object('ok', false, 'error', 'This attendance method is disabled');
  end if;

  if p_mode = 'web_pin' then
    if v_qr.status <> 'ACTIVE' or v_qr.revoked_at is not null
       or v_qr.valid_from > v_now or v_qr.expires_at <= v_now
       or (v_qr.max_uses is not null and v_qr.use_count >= v_qr.max_uses) then
      return jsonb_build_object('ok', false, 'error', 'Attendance QR is expired or unavailable');
    end if;
  end if;

  if p_mode = 'kiosk_badge' then
    if p_badge_token !~ '^[a-f0-9]{64}$' then
      return jsonb_build_object('ok', false, 'error', 'Attendance credentials could not be verified');
    end if;
    select employee.* into v_employee
    from public.employee_qr_credentials credential
    join public.employees employee
      on employee.id = credential.employee_id
     and employee.company_id = credential.company_id
    where credential.company_id = v_company_id
      and credential.badge_token_hash = encode(digest(p_badge_token, 'sha256'), 'hex')
      and credential.badge_revoked_at is null
    for update of credential, employee;
    if not found then
      return jsonb_build_object('ok', false, 'error', 'Attendance credentials could not be verified');
    end if;
  else
    select count(*) into v_employee_count
    from public.employees employee
    where employee.company_id = v_company_id
      and upper(employee.employee_code) = upper(btrim(coalesce(p_employee_code, '')));
    if v_employee_count <> 1 then
      return jsonb_build_object('ok', false, 'error', 'Attendance credentials could not be verified');
    end if;
    select * into v_employee
    from public.employees
    where company_id = v_company_id
      and upper(employee_code) = upper(btrim(p_employee_code))
    for update;
    if not found or v_employee.employment_status <> 'ACTIVE'
       or v_employee.allow_web_qr_pin is distinct from true then
      return jsonb_build_object('ok', false, 'error', 'Attendance credentials could not be verified');
    end if;
    select * into v_credential
    from public.employee_qr_credentials
    where employee_id = v_employee.id and company_id = v_company_id
    for update;
    if not found or v_credential.attendance_pin_hash is null then
      insert into public.audit_logs (
        company_id, actor_id, action, entity_type, entity_id, after_state
      ) values (
        v_company_id, p_actor_user_id, 'ZERO_LOGIN_ATTENDANCE_CREDENTIAL_REJECTED',
        'employee', v_employee.id, jsonb_build_object('reason', 'PIN_NOT_CONFIGURED')
      );
      return jsonb_build_object('ok', false, 'error', 'Attendance credentials could not be verified');
    end if;
    if v_credential.pin_locked_until > v_now then
      return jsonb_build_object('ok', false, 'error', 'Attendance credentials could not be verified');
    end if;
    if p_pin ~ '^[0-9]{4}$' then
      v_pin_valid := crypt(p_pin, v_credential.attendance_pin_hash) = v_credential.attendance_pin_hash;
    end if;
    if not v_pin_valid then
      update public.employee_qr_credentials
      set pin_failed_attempts = least(pin_failed_attempts + 1, 5),
          pin_locked_until = case when pin_failed_attempts + 1 >= 5
            then v_now + interval '15 minutes' else pin_locked_until end,
          updated_at = v_now
      where id = v_credential.id;
      insert into public.audit_logs (
        company_id, actor_id, action, entity_type, entity_id, after_state
      ) values (
        v_company_id, p_actor_user_id, 'ZERO_LOGIN_ATTENDANCE_CREDENTIAL_REJECTED',
        'employee', v_employee.id,
        jsonb_build_object('reason', 'INVALID_PIN', 'locked', v_credential.pin_failed_attempts + 1 >= 5)
      );
      return jsonb_build_object('ok', false, 'error', 'Attendance credentials could not be verified');
    end if;
    update public.employee_qr_credentials
    set pin_failed_attempts = 0, pin_locked_until = null, updated_at = v_now
    where id = v_credential.id;
  end if;

  if v_employee.company_id <> v_company_id or v_employee.employment_status <> 'ACTIVE' then
    return jsonb_build_object('ok', false, 'error', 'Attendance credentials could not be verified');
  end if;
  if p_mode <> 'kiosk_badge' and v_employee.allow_web_qr_pin is distinct from true then
    return jsonb_build_object('ok', false, 'error', 'Attendance credentials could not be verified');
  end if;
  if p_mode <> 'web_pin'
     and not public.employee_is_authorized_for_site(v_company_id, v_employee.id, p_site_id) then
    return jsonb_build_object('ok', false, 'error', 'You are not authorized for this branch QR');
  end if;
  if v_employee.branch_id is not null and not exists (
    select 1 from public.company_branches branch
    where branch.id = v_employee.branch_id
      and branch.company_id = v_company_id and branch.is_active
  ) then
    return jsonb_build_object('ok', false, 'error', 'Employee site is inactive');
  end if;
  if p_mode = 'web_pin' and v_qr.branch_id is not null
     and not public.employee_is_authorized_for_site(v_company_id, v_employee.id, v_qr.branch_id) then
    return jsonb_build_object('ok', false, 'error', 'You are not authorized for this branch QR');
  end if;

  v_site_id := case when p_mode = 'web_pin'
    then coalesce(v_qr.branch_id, v_employee.branch_id)
    else p_site_id end;
  select branch.name into v_site_name
  from public.company_branches branch
  where branch.id = v_site_id and branch.company_id = v_company_id;
  if p_mode = 'web_pin' then
    v_site_name := coalesce(
      nullif(btrim(v_qr.location_name), ''),
      nullif(btrim(v_qr.name), ''),
      v_site_name,
      v_site.name
    );
  elsif v_site_name is null then
    v_site_name := v_site.name;
  end if;

  if p_mode = 'kiosk_badge' then
    select * into v_credential
    from public.employee_qr_credentials
    where employee_id = v_employee.id and company_id = v_company_id;
  end if;
  if p_mode = 'kiosk_badge' and v_credential.badge_token_hash is null then
    return jsonb_build_object('ok', false, 'error', 'Attendance credentials could not be verified');
  end if;

  v_gps_required := p_mode = 'web_pin'
    or v_employee.gps_attendance_required
    or v_employee.geofence_required
    or v_employee.assigned_geofence_id is not null;
  if v_gps_required and (p_latitude is null or p_longitude is null) then
    return jsonb_build_object('ok', false, 'error', 'A current GPS location is required');
  end if;
  if v_settings.gps_attendance_enabled is distinct from true then
    return jsonb_build_object('ok', false, 'error', 'GPS attendance is disabled');
  end if;
  if v_employee.attendance_mode = 'SELFIE_GPS'
     and v_employee.attendance_face_verification_required
     and v_settings.face_verification_enabled is distinct from true then
    return jsonb_build_object('ok', false, 'error', 'Face verification is disabled by the company');
  end if;

  v_geofence_required := v_settings.geofencing_enabled
    and (
      v_employee.geofence_required
      or v_employee.assigned_geofence_id is not null
      or (not v_settings.remote_attendance_enabled and exists (
        select 1 from public.geofences fence
        where fence.company_id = v_company_id and fence.is_active
      ))
      or p_mode = 'web_pin'
    );
  if v_geofence_required then
    if p_mode = 'web_pin' and v_qr.branch_id is not null then
      if exists (
        select 1
        from public.geofences fence
        where fence.company_id = v_company_id
          and fence.is_active
          and fence.branch_id = v_qr.branch_id
      ) then
        if not exists (
          select 1
          from public.geofences fence
          where fence.company_id = v_company_id
            and fence.is_active
            and fence.branch_id = v_qr.branch_id
            and 6371000 * 2 * asin(sqrt(
              sin(radians(p_latitude - fence.latitude) / 2)^2 +
              cos(radians(fence.latitude)) * cos(radians(p_latitude)) *
              sin(radians(p_longitude - fence.longitude) / 2)^2
            )) <= fence.radius_meters
        ) then
          return jsonb_build_object('ok', false, 'error', 'OUTSIDE_GEOFENCE');
        end if;
      elsif v_qr.location_lat is null or v_qr.location_lng is null
         or 6371000 * 2 * asin(sqrt(
          sin(radians(p_latitude - v_qr.location_lat) / 2)^2 +
          cos(radians(v_qr.location_lat)) * cos(radians(p_latitude)) *
          sin(radians(p_longitude - v_qr.location_lng) / 2)^2
        )) > coalesce(v_qr.location_radius_meters, 100) then
        return jsonb_build_object('ok', false, 'error', 'OUTSIDE_GEOFENCE');
      end if;
    elsif not exists (
      select 1
      from public.geofences fence
      where fence.company_id = v_company_id
        and fence.is_active
        and (
          (v_employee.assigned_geofence_id is not null
            and fence.id = v_employee.assigned_geofence_id)
          or (
            v_employee.assigned_geofence_id is null
            and fence.branch_id = v_site_id
          )
        )
        and 6371000 * 2 * asin(sqrt(
          sin(radians(p_latitude - fence.latitude) / 2)^2 +
          cos(radians(fence.latitude)) * cos(radians(p_latitude)) *
          sin(radians(p_longitude - fence.longitude) / 2)^2
        )) <= fence.radius_meters
    ) then
      return jsonb_build_object('ok', false, 'error', 'OUTSIDE_GEOFENCE');
    end if;
  end if;

  v_face_required := v_employee.attendance_face_verification_required is true;
  perform pg_advisory_xact_lock(hashtextextended(v_company_id::text || ':' || v_employee.id::text, 0));
  v_idempotency_key := 'zero-login-' || p_request_id::text;
  select * into v_existing
  from public.attendance_attempts
  where company_id = v_company_id
    and idempotency_key = v_idempotency_key
  for update;
  if found then
    if v_existing.employee_id <> v_employee.id
       or v_existing.source <> v_source
       or v_existing.actor_user_id is distinct from p_actor_user_id
       or v_existing.site_id is distinct from v_site_id
       or v_existing.latitude is distinct from p_latitude
       or v_existing.longitude is distinct from p_longitude
       or v_existing.qr_token_id is distinct from v_qr.id then
      raise exception 'Request ID was already used for different attendance data';
    end if;
    if v_existing.state in ('REJECTED', 'EXPIRED') then
      return jsonb_build_object('ok', false, 'error', 'This attendance attempt expired or was rejected; start again');
    end if;
    if v_existing.state = 'FINALIZED' then
      return jsonb_build_object(
        'ok', true,
        'finalized', true,
        'attempt_id', v_existing.id,
        'event_type', v_existing.event_type,
        'employee_name', v_employee.full_name,
        'site_name', v_existing.site_name
      );
    end if;
    return jsonb_build_object(
      'ok', true,
      'attempt_id', v_existing.id,
      'requires_face', v_face_required,
      'employee_name', v_employee.full_name,
      'employee_code', v_employee.employee_code,
      'event_type', v_existing.event_type,
      'site_name', v_existing.site_name
    );
  end if;

  if v_face_required and (
    v_settings.face_verification_enabled is distinct from true
    or v_employee.attendance_mode <> 'SELFIE_GPS'
    or v_employee.biometric_enrollment_status <> 'ACTIVE'
    or v_employee.biometric_consent_at is null
    or v_employee.biometric_consent_revoked_at is not null
    or v_employee.biometric_deletion_pending
    or v_employee.biometric_subject_id is null
  ) then
    return jsonb_build_object(
      'ok', false,
      'error', 'Active face enrollment and consent are required; contact your company admin'
    );
  end if;

  select coalesce(nullif(settings.timezone, ''), 'UTC')
  into v_timezone
  from public.company_settings settings
  where settings.company_id = v_company_id;
  v_today := (v_now at time zone coalesce(v_timezone, 'UTC'))::date;
  select * into v_record
  from public.attendance_records
  where company_id = v_company_id
    and employee_id = v_employee.id
    and attendance_date = v_today
  for update;
  if not found or v_record.check_in_at is null then
    v_event_type := 'CHECK_IN';
  elsif v_record.check_out_at is null then
    if exists (
      select 1 from public.attendance_breaks
      where attendance_record_id = v_record.id and ended_at is null
    ) then
      return jsonb_build_object('ok', false, 'error', 'Check-out is unavailable while a break is active');
    end if;
    v_event_type := 'CHECK_OUT';
  else
    if p_mode = 'web_pin' or p_mode = 'kiosk_badge' then
      v_event_type := 'CHECK_OUT';
    else
      return jsonb_build_object('ok', false, 'error', 'Today already has both attendance punches');
    end if;
  end if;

  if p_mode = 'web_pin' and v_qr.attendance_mode <> 'BOTH'
     and v_qr.attendance_mode <> v_event_type
     and v_record.check_out_at is null then
    return jsonb_build_object('ok', false, 'error', 'This attendance QR does not allow the next punch');
  end if;
  insert into public.attendance_attempts (
    company_id, employee_id, user_id, event_type, idempotency_key,
    qr_token_id, latitude, longitude, state, created_at, expires_at,
    source, site_id, site_name, actor_user_id
  ) values (
    v_company_id, v_employee.id, null, v_event_type, v_idempotency_key,
    case when p_mode = 'web_pin' then v_qr.id else null end,
    p_latitude, p_longitude, 'STARTED', v_now, v_now + interval '10 minutes',
    v_source, v_site_id, v_site_name, p_actor_user_id
  ) returning id into v_attempt_id;

  insert into public.audit_logs (
    company_id, actor_id, action, entity_type, entity_id, after_state
  ) values (
    v_company_id, p_actor_user_id,
    case when p_mode = 'web_pin' then 'BEGIN_WEB_QR_PIN_ATTENDANCE'
      else 'BEGIN_SUPERVISOR_KIOSK_ATTENDANCE' end,
    'attendance_attempt', v_attempt_id,
    jsonb_build_object(
      'employee_id', v_employee.id,
      'event_type', v_event_type,
      'site_id', v_site_id,
      'source', v_source
    )
  );
  return jsonb_build_object(
    'ok', true,
    'attempt_id', v_attempt_id,
    'requires_face', v_face_required,
    'employee_name', v_employee.full_name,
    'employee_code', v_employee.employee_code,
    'event_type', v_event_type,
    'site_name', v_site_name
  );
end;
$$;

revoke all on function public.begin_zero_login_attendance_attempt(
  text, text, text, text, text, uuid, double precision, double precision, uuid, uuid
) from public, anon, authenticated;
grant execute on function public.begin_zero_login_attendance_attempt(
  text, text, text, text, text, uuid, double precision, double precision, uuid, uuid
) to service_role;

create or replace function public.complete_zero_login_face_verification(
  p_attempt_id uuid,
  p_verification_id uuid,
  p_status text,
  p_identity_verified boolean,
  p_liveness_verified boolean,
  p_confidence numeric,
  p_minimum_confidence numeric,
  p_subject_id text,
  p_provider_request_id text,
  p_provider_model text,
  p_challenge_id text,
  p_provider_payload jsonb,
  p_failure_reason text default null
)
returns text
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_attempt public.attendance_attempts%rowtype;
  v_verification public.attendance_verifications%rowtype;
  v_employee public.employees%rowtype;
  v_status text := p_status;
begin
  if coalesce(auth.role(), '') <> 'service_role' then
    raise exception 'Trusted verification service required';
  end if;
  if p_status not in ('VERIFIED', 'FAILED', 'UNAVAILABLE') then
    raise exception 'Invalid verification result';
  end if;
  select * into v_attempt from public.attendance_attempts
  where id = p_attempt_id and user_id is null
    and source in ('web_qr_pin', 'supervisor_kiosk')
  for update;
  if not found or v_attempt.state not in ('VERIFYING', 'REJECTED')
     or v_attempt.expires_at <= now() then
    raise exception 'Zero-login attendance attempt is not awaiting verification';
  end if;
  select * into v_verification from public.attendance_verifications
  where id = p_verification_id
    and company_id = v_attempt.company_id
    and employee_id = v_attempt.employee_id
    and attendance_attempt_id = v_attempt.id
  for update;
  if not found then raise exception 'Verification does not belong to this attempt'; end if;
  select * into v_employee from public.employees
  where id = v_attempt.employee_id and company_id = v_attempt.company_id;
  if not found then raise exception 'Attendance employee no longer exists'; end if;

  if v_status = 'VERIFIED' and (
    v_employee.employment_status <> 'ACTIVE'
    or v_employee.attendance_face_verification_required is distinct from true
    or v_employee.biometric_enrollment_status <> 'ACTIVE'
    or v_employee.biometric_consent_at is null
    or v_employee.biometric_consent_revoked_at is not null
    or v_employee.biometric_deletion_pending
    or v_employee.biometric_subject_id is null
    or p_identity_verified is distinct from true
    or p_liveness_verified is distinct from true
    or p_subject_id is distinct from v_employee.biometric_subject_id
    or p_confidence is null
    or p_minimum_confidence is null
    or p_minimum_confidence not between 0 and 1
    or p_confidence not between p_minimum_confidence and 1
    or nullif(btrim(coalesce(p_challenge_id, '')), '') is null
    or nullif(btrim(coalesce(p_provider_request_id, '')), '') is null
    or coalesce((p_provider_payload->>'verified')::boolean, false) is distinct from true
  ) then
    v_status := 'FAILED';
  end if;

  update public.attendance_verifications
  set verification_status = v_status,
      identity_verified = coalesce(p_identity_verified, false),
      liveness_verified = coalesce(p_liveness_verified, false),
      confidence = p_confidence,
      minimum_confidence_used = p_minimum_confidence,
      provider_subject_id = p_subject_id,
      provider_request_id = p_provider_request_id,
      provider_model = p_provider_model,
      challenge_id = p_challenge_id,
      provider_payload = coalesce(p_provider_payload, '{}'::jsonb)
        || jsonb_build_object('failure_reason', left(coalesce(p_failure_reason, ''), 500)),
      verified_at = case when v_status = 'VERIFIED' then now() else null end,
      verification_started_at = null
  where id = v_verification.id;

  update public.attendance_attempts
  set state = case when v_status = 'VERIFIED' then 'VERIFIED' else 'REJECTED' end,
      verified_at = case when v_status = 'VERIFIED' then now() else null end
  where id = v_attempt.id;

  insert into public.audit_logs (
    company_id, actor_id, action, entity_type, entity_id, after_state
  ) values (
    v_attempt.company_id, v_attempt.actor_user_id,
    'ZERO_LOGIN_FACE_' || v_status, 'attendance_attempt', v_attempt.id,
    jsonb_build_object(
      'verification_id', v_verification.id,
      'verification_status', v_status,
      'identity_verified', p_identity_verified,
      'liveness_verified', p_liveness_verified
    )
  );
  return v_status;
end;
$$;

revoke all on function public.complete_zero_login_face_verification(
  uuid, uuid, text, boolean, boolean, numeric, numeric, text, text, text, text, jsonb, text
) from public, anon, authenticated;
grant execute on function public.complete_zero_login_face_verification(
  uuid, uuid, text, boolean, boolean, numeric, numeric, text, text, text, text, jsonb, text
) to service_role;

create or replace function public.finalize_zero_login_attendance_attempt(p_attempt_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = public, extensions, pg_temp
as $$
declare
  v_now timestamptz := clock_timestamp();
  v_attempt public.attendance_attempts%rowtype;
  v_employee public.employees%rowtype;
  v_settings public.company_settings%rowtype;
  v_qr public.qr_tokens%rowtype;
  v_verification public.attendance_verifications%rowtype;
  v_photo public.attendance_photos%rowtype;
  v_record public.attendance_records%rowtype;
  v_event_id uuid;
  v_timezone text;
  v_today date;
  v_face_verified boolean := false;
  v_geofence_required boolean := false;
  v_post_checkout_visit boolean := false;
begin
  if coalesce(auth.role(), '') <> 'service_role' then
    raise exception 'Trusted attendance service required';
  end if;
  select * into v_attempt from public.attendance_attempts
  where id = p_attempt_id and user_id is null
    and source in ('web_qr_pin', 'supervisor_kiosk')
  for update;
  if not found then raise exception 'Attendance attempt was not found'; end if;
  if v_attempt.state = 'FINALIZED' then
    select id into v_event_id from public.attendance_events
    where attendance_attempt_id = v_attempt.id and company_id = v_attempt.company_id;
    return jsonb_build_object('ok', true, 'event_id', v_event_id, 'event_type', v_attempt.event_type);
  end if;
  if v_attempt.expires_at <= v_now then
    update public.attendance_attempts set state = 'EXPIRED' where id = v_attempt.id;
    insert into public.audit_logs (
      company_id, actor_id, action, entity_type, entity_id, after_state
    ) values (
      v_attempt.company_id, v_attempt.actor_user_id, 'EXPIRE_ZERO_LOGIN_ATTENDANCE',
      'attendance_attempt', v_attempt.id, jsonb_build_object('expired_at', v_now)
    );
    return jsonb_build_object('ok', false, 'error', 'Attendance attempt expired');
  end if;

  select * into v_employee from public.employees
  where id = v_attempt.employee_id and company_id = v_attempt.company_id
    and employment_status = 'ACTIVE'
  for update;
  if not found then raise exception 'Active employee is required'; end if;
  select * into v_settings from public.company_settings
  where company_id = v_attempt.company_id;
  if not found or v_settings.qr_attendance_enabled is distinct from true
     or not exists (
       select 1 from public.companies company
       where company.id = v_attempt.company_id and company.status = 'ACTIVE'
     )
     or (v_attempt.source = 'web_qr_pin'
       and v_settings.allow_web_qr_pin_punch is distinct from true)
     or (v_attempt.source = 'supervisor_kiosk'
       and v_settings.allow_supervisor_kiosk_mode is distinct from true) then
    raise exception 'Attendance method was disabled before punch finalization';
  end if;
  if v_attempt.source = 'web_qr_pin' then
    if v_employee.allow_web_qr_pin is distinct from true then
      raise exception 'Employee web QR access is disabled';
    end if;
    select * into v_qr from public.qr_tokens
    where id = v_attempt.qr_token_id and company_id = v_attempt.company_id
    for update;
    if not found or v_qr.status <> 'ACTIVE' or v_qr.revoked_at is not null
       or v_qr.valid_from > v_now or v_qr.expires_at <= v_now
       or (v_qr.max_uses is not null and v_qr.use_count >= v_qr.max_uses)
       or (
         v_qr.attendance_mode <> 'BOTH'
         and v_qr.attendance_mode <> v_attempt.event_type
         and not exists (
           select 1
           from public.attendance_records record
           where record.company_id = v_attempt.company_id
             and record.employee_id = v_attempt.employee_id
             and record.attendance_date =
               (v_attempt.created_at at time zone coalesce(v_settings.timezone, 'UTC'))::date
             and record.check_out_at is not null
         )
       ) then
      raise exception 'Attendance QR is no longer valid';
    end if;
    if v_qr.branch_id is not null
       and not public.employee_is_authorized_for_site(
         v_attempt.company_id, v_attempt.employee_id, v_qr.branch_id
       ) then
      raise exception 'You are not authorized for this branch QR';
    end if;
    if v_attempt.site_id is distinct from v_qr.branch_id then
      raise exception 'The attendance punch branch does not match the scanned QR';
    end if;
  else
    if v_attempt.actor_user_id is null or not exists (
      select 1 from public.company_members member
      where member.company_id = v_attempt.company_id
        and member.user_id = v_attempt.actor_user_id
        and member.role in ('COMPANY_ADMIN', 'MANAGER')
        and member.is_active
    ) then
      raise exception 'Supervisor authorization is no longer active';
    end if;
    if not public.employee_is_authorized_for_site(
      v_attempt.company_id, v_attempt.employee_id, v_attempt.site_id
    ) then
      raise exception 'You are not authorized for this branch QR';
    end if;
  end if;
  if v_attempt.site_id is not null and not exists (
    select 1 from public.company_branches branch
    where branch.id = v_attempt.site_id
      and branch.company_id = v_attempt.company_id
      and branch.is_active
  ) then
    raise exception 'Attendance site is no longer active';
  end if;
  if (v_employee.gps_attendance_required
      or v_employee.geofence_required
      or v_employee.assigned_geofence_id is not null
      or v_attempt.source = 'web_qr_pin')
     and (v_attempt.latitude is null or v_attempt.longitude is null) then
    raise exception 'A current GPS location is required';
  end if;
  if v_settings.gps_attendance_enabled is distinct from true then
    raise exception 'GPS attendance was disabled before punch finalization';
  end if;
  v_geofence_required := v_settings.geofencing_enabled
    and (
      v_employee.geofence_required
      or v_employee.assigned_geofence_id is not null
      or (not v_settings.remote_attendance_enabled and exists (
        select 1 from public.geofences fence
        where fence.company_id = v_attempt.company_id and fence.is_active
      ))
      or v_attempt.source = 'web_qr_pin'
    );
  if v_geofence_required then
    if v_attempt.source = 'web_qr_pin' and v_attempt.site_id is not null then
      if exists (
        select 1
        from public.geofences fence
        where fence.company_id = v_attempt.company_id
          and fence.is_active
          and fence.branch_id = v_attempt.site_id
      ) then
        if not exists (
          select 1
          from public.geofences fence
          where fence.company_id = v_attempt.company_id
            and fence.is_active
            and fence.branch_id = v_attempt.site_id
            and 6371000 * 2 * asin(sqrt(
              sin(radians(v_attempt.latitude - fence.latitude) / 2)^2 +
              cos(radians(fence.latitude)) * cos(radians(v_attempt.latitude)) *
              sin(radians(v_attempt.longitude - fence.longitude) / 2)^2
            )) <= fence.radius_meters
        ) then
          raise exception 'Live GPS is outside the scanned branch geofence';
        end if;
      elsif v_qr.location_lat is null or v_qr.location_lng is null
         or 6371000 * 2 * asin(sqrt(
          sin(radians(v_attempt.latitude - v_qr.location_lat) / 2)^2 +
          cos(radians(v_qr.location_lat)) * cos(radians(v_attempt.latitude)) *
          sin(radians(v_attempt.longitude - v_qr.location_lng) / 2)^2
        )) > coalesce(v_qr.location_radius_meters, 100) then
        raise exception 'Live GPS is outside the scanned branch QR location';
      end if;
    elsif not exists (
      select 1
      from public.geofences fence
      where fence.company_id = v_attempt.company_id
        and fence.is_active
        and (
          (v_employee.assigned_geofence_id is not null
            and fence.id = v_employee.assigned_geofence_id)
          or (
            v_employee.assigned_geofence_id is null
            and fence.branch_id = v_attempt.site_id
          )
        )
        and 6371000 * 2 * asin(sqrt(
          sin(radians(v_attempt.latitude - fence.latitude) / 2)^2 +
          cos(radians(fence.latitude)) * cos(radians(v_attempt.latitude)) *
          sin(radians(v_attempt.longitude - fence.longitude) / 2)^2
        )) <= fence.radius_meters
    ) then
      raise exception 'Live GPS is outside the authorized branch geofence';
    end if;
  end if;

  if v_employee.attendance_face_verification_required then
    if v_attempt.state <> 'VERIFIED' or v_attempt.verified_at is null
       or v_employee.attendance_mode <> 'SELFIE_GPS'
       or v_settings.face_verification_enabled is distinct from true
       or v_employee.biometric_enrollment_status <> 'ACTIVE'
       or v_employee.biometric_consent_at is null
       or v_employee.biometric_consent_revoked_at is not null
       or v_employee.biometric_deletion_pending
       or v_employee.biometric_subject_id is null then
      raise exception 'Verified face identity and liveness are required';
    end if;
    select * into v_verification from public.attendance_verifications
    where attendance_attempt_id = v_attempt.id
      and company_id = v_attempt.company_id
      and employee_id = v_attempt.employee_id
      and verification_status = 'VERIFIED'
    for update;
    if not found or v_verification.photo_id is null
       or v_verification.identity_verified is distinct from true
       or v_verification.liveness_verified is distinct from true
       or v_verification.provider_subject_id is distinct from v_employee.biometric_subject_id
       or v_verification.confidence is null
       or v_verification.minimum_confidence_used is null
       or v_verification.confidence < v_verification.minimum_confidence_used
       or v_verification.challenge_id is null then
      raise exception 'Verified face evidence is incomplete';
    end if;
    select * into v_photo from public.attendance_photos
    where id = v_verification.photo_id
      and attendance_attempt_id = v_attempt.id
      and company_id = v_attempt.company_id
      and employee_id = v_attempt.employee_id
      and consent_at is not null
      and retained_until > v_now
    for update;
    if not found or not exists (
      select 1 from storage.objects
      where bucket_id = 'attendance-verifications' and name = v_photo.storage_path
    ) then
      raise exception 'The verified attendance photo is missing or expired';
    end if;
    v_face_verified := true;
  elsif v_attempt.state not in ('STARTED', 'VERIFYING', 'REJECTED') then
    raise exception 'Attendance attempt cannot be finalized';
  end if;

  select coalesce(nullif(settings.timezone, ''), 'UTC')
  into v_timezone
  from public.company_settings settings
  where settings.company_id = v_attempt.company_id;
  v_today := (v_attempt.created_at at time zone coalesce(v_timezone, 'UTC'))::date;
  select * into v_record from public.attendance_records
  where company_id = v_attempt.company_id
    and employee_id = v_attempt.employee_id
    and attendance_date = v_today
  for update;
  if v_attempt.event_type = 'CHECK_IN' then
    if found and v_record.check_in_at is not null then raise exception 'Duplicate check-in'; end if;
  else
    if not found or v_record.check_in_at is null then
      raise exception 'Check-out requires a preceding check-in';
    end if;
    if v_record.check_out_at is not null then
      if v_attempt.qr_token_id is null then
        raise exception 'Duplicate check-out';
      end if;
    else
      if v_attempt.created_at <= v_record.check_in_at then
        raise exception 'Check-out must occur after check-in';
      end if;
      if exists (
        select 1 from public.attendance_breaks
        where attendance_record_id = v_record.id and ended_at is null
      ) then raise exception 'Check-out is not allowed while a break is active'; end if;
    end if;
  end if;

  v_post_checkout_visit :=
    v_attempt.event_type = 'CHECK_OUT'
    and found
    and v_record.check_out_at is not null
    and v_attempt.qr_token_id is not null;

  if v_post_checkout_visit then
    insert into public.attendance_site_visits (
      company_id, employee_id, attendance_record_id, attendance_date,
      site_id, qr_token_id, geofence_id, site_name,
      site_gps_lat, site_gps_lng, gps_lat, gps_lng, check_in_at,
      check_out_at, check_out_gps_lat, check_out_gps_lng,
      check_out_qr_token_id, check_out_geofence_id,
      check_out_verification_method, check_out_verification_status,
      check_out_verified_at, duration_minutes, verification_method,
      verification_status, verified_at, closure_reason, actor_user_id
    ) values (
      v_attempt.company_id, v_attempt.employee_id, v_record.id, v_today,
      v_attempt.site_id, v_attempt.qr_token_id, null,
      coalesce(nullif(btrim(v_attempt.site_name), ''), v_qr.location_name, v_qr.name),
      coalesce(v_qr.location_lat, v_attempt.latitude),
      coalesce(v_qr.location_lng, v_attempt.longitude),
      v_attempt.latitude, v_attempt.longitude, v_attempt.created_at,
      v_attempt.created_at, v_attempt.latitude, v_attempt.longitude,
      v_attempt.qr_token_id, null, 'QR_SITE', 'VERIFIED',
      v_attempt.created_at, 0, 'QR_SITE', 'VERIFIED',
      v_attempt.created_at, 'EXPLICIT_CHECK_OUT', v_attempt.actor_user_id
    );

    update public.attendance_attempts
    set state = 'FINALIZED', finalized_at = v_now
    where id = v_attempt.id;

    update public.qr_tokens
    set use_count = use_count + 1,
        used_at = case when max_uses is not null and use_count + 1 >= max_uses then v_now else used_at end,
        status = case when max_uses is not null and use_count + 1 >= max_uses then 'EXPIRED' else status end,
        qr_metadata = qr_metadata || jsonb_build_object('last_post_checkout_site_visit_at', v_now)
    where id = v_attempt.qr_token_id
      and company_id = v_attempt.company_id;

    insert into public.audit_logs (
      company_id, actor_id, action, entity_type, entity_id, after_state
    ) values (
      v_attempt.company_id, v_attempt.actor_user_id,
      'LOG_POST_CHECKOUT_QR_SITE_VISIT',
      'attendance_attempt', v_attempt.id,
      jsonb_build_object(
        'attendance_record_id', v_record.id,
        'employee_id', v_attempt.employee_id,
        'event_type', 'SITE_VISIT',
        'site_id', v_attempt.site_id,
        'site_name', coalesce(v_attempt.site_name, v_qr.location_name, v_qr.name),
        'qr_token_id', v_attempt.qr_token_id,
        'second_attendance_record_created', false
      )
    );

    return jsonb_build_object(
      'ok', true,
      'event_type', 'SITE_VISIT',
      'employee_name', v_employee.full_name,
      'site_name', coalesce(v_attempt.site_name, v_qr.location_name, v_qr.name),
      'occurred_at', v_attempt.created_at,
      'second_attendance_record_created', false
    );
  end if;

  if v_attempt.qr_token_id is not null then
    update public.qr_tokens
    set use_count = use_count + 1,
        used_at = case when max_uses is not null and use_count + 1 >= max_uses then v_now else null end,
        status = case when max_uses is not null and use_count + 1 >= max_uses then 'EXPIRED' else status end,
        qr_metadata = qr_metadata || jsonb_build_object('last_used_at', v_now)
    where id = v_qr.id;
  end if;

  perform set_config('app.attendance_attempt_id', v_attempt.id::text, true);
  if v_attempt.event_type = 'CHECK_IN' then
    insert into public.attendance_records (
      company_id, employee_id, attendance_date, status, check_in_at,
      check_in_lat, check_in_lng, verified, verification_status,
      idempotency_key, sync_status, source, marked_by, site_id, site_name
    ) values (
      v_attempt.company_id, v_attempt.employee_id, v_today, 'PRESENT',
      v_attempt.created_at, v_attempt.latitude, v_attempt.longitude,
      v_face_verified, case when v_face_verified then 'VERIFIED' else 'UNAVAILABLE' end,
      v_attempt.idempotency_key, 'SYNCED', v_attempt.source,
      v_attempt.actor_user_id, v_attempt.site_id, v_attempt.site_name
    )
    on conflict (company_id, employee_id, attendance_date)
    do update set
      check_in_at = excluded.check_in_at,
      check_in_lat = excluded.check_in_lat,
      check_in_lng = excluded.check_in_lng,
      verified = excluded.verified,
      verification_status = excluded.verification_status,
      idempotency_key = excluded.idempotency_key,
      source = excluded.source,
      marked_by = excluded.marked_by,
      site_id = excluded.site_id,
      site_name = excluded.site_name,
      sync_status = 'SYNCED',
      updated_at = v_now
    returning * into v_record;
  else
    update public.attendance_records
    set check_out_at = v_attempt.created_at,
        check_out_lat = v_attempt.latitude,
        check_out_lng = v_attempt.longitude,
        verified = v_face_verified,
        verification_status = case when v_face_verified then 'VERIFIED' else 'UNAVAILABLE' end,
        idempotency_key = v_attempt.idempotency_key,
        source = v_attempt.source,
        marked_by = v_attempt.actor_user_id,
        site_id = v_attempt.site_id,
        site_name = v_attempt.site_name,
        sync_status = 'SYNCED',
        updated_at = v_now
    where id = v_record.id
    returning * into v_record;
  end if;
  perform set_config('app.attendance_attempt_id', '', true);

  insert into public.attendance_events (
    company_id, employee_id, event_type, occurred_at, latitude, longitude,
    idempotency_key, payload, sync_status, attendance_attempt_id, verification_id
  ) values (
    v_attempt.company_id, v_attempt.employee_id, v_attempt.event_type,
    v_attempt.created_at, v_attempt.latitude, v_attempt.longitude,
    v_attempt.idempotency_key,
    jsonb_build_object(
      'source', v_attempt.source,
      'site_id', v_attempt.site_id,
      'site_name', v_attempt.site_name,
      'actor_user_id', v_attempt.actor_user_id,
      'qr_id', v_attempt.qr_token_id,
      'verification_id', case when v_face_verified then v_verification.id else null end,
      'attempt_id', v_attempt.id,
      'face_verification_status', case when v_face_verified then 'VERIFIED' else 'NOT_REQUIRED' end
    ),
    'SYNCED', v_attempt.id, case when v_face_verified then v_verification.id else null end
  ) returning id into v_event_id;

  if v_face_verified then
    update public.attendance_photos set attendance_record_id = v_record.id
    where id = v_photo.id and attendance_attempt_id = v_attempt.id;
    update public.attendance_verifications set attendance_record_id = v_record.id
    where id = v_verification.id and attendance_attempt_id = v_attempt.id;
  end if;
  update public.attendance_attempts
  set state = 'FINALIZED', finalized_at = v_now
  where id = v_attempt.id;
  insert into public.audit_logs (
    company_id, actor_id, action, entity_type, entity_id, after_state
  ) values (
    v_attempt.company_id, v_attempt.actor_user_id,
    case when v_attempt.source = 'web_qr_pin' then 'FINALIZE_WEB_QR_PIN_ATTENDANCE'
      else 'FINALIZE_SUPERVISOR_KIOSK_ATTENDANCE' end,
    'attendance_attempt', v_attempt.id,
    jsonb_build_object(
      'attendance_record_id', v_record.id,
      'attendance_event_id', v_event_id,
      'employee_id', v_employee.id,
      'event_type', v_attempt.event_type,
      'site_id', v_attempt.site_id,
      'source', v_attempt.source,
      'face_verified', v_face_verified
    )
  );
  return jsonb_build_object(
    'ok', true,
    'event_id', v_event_id,
    'event_type', v_attempt.event_type,
    'employee_name', v_employee.full_name,
    'site_name', v_attempt.site_name,
    'occurred_at', v_attempt.created_at
  );
end;
$$;

revoke all on function public.finalize_zero_login_attendance_attempt(uuid) from public, anon, authenticated;
grant execute on function public.finalize_zero_login_attendance_attempt(uuid) to service_role;

create or replace function public.guard_attendance_record_attempt_write()
returns trigger
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_attempt_id uuid;
  v_attempt public.attendance_attempts%rowtype;
  v_checkin_changed boolean;
  v_checkout_changed boolean;
  v_face_required boolean;
begin
  if tg_op = 'INSERT' then
    v_checkin_changed := new.check_in_at is not null;
    v_checkout_changed := new.check_out_at is not null;
  else
    v_checkin_changed := new.check_in_at is distinct from old.check_in_at;
    v_checkout_changed := new.check_out_at is distinct from old.check_out_at;
  end if;
  if not v_checkin_changed and not v_checkout_changed then return new; end if;

  if current_setting('app.admin_manual_attendance', true) = 'on'
     and new.source = 'admin_manual'
     and new.marked_by = auth.uid()
     and exists (
       select 1
       from public.company_members member
       join public.employees employee on employee.company_id = member.company_id
       where member.company_id = new.company_id
         and member.user_id = auth.uid()
         and member.role = 'COMPANY_ADMIN'
         and member.is_active
         and employee.id = new.employee_id
         and employee.employment_status = 'ACTIVE'
     ) then
    return new;
  end if;

  begin
    v_attempt_id := nullif(current_setting('app.attendance_attempt_id', true), '')::uuid;
  exception when invalid_text_representation then
    v_attempt_id := null;
  end;
  if v_attempt_id is null then
    raise exception 'Check-in/out timestamps may only be written by a verified attendance attempt or authorized admin RPC';
  end if;
  select * into v_attempt
  from public.attendance_attempts
  where id = v_attempt_id
    and company_id = new.company_id
    and employee_id = new.employee_id;
  if not found then raise exception 'Attendance finalizer attempt does not match this record'; end if;

  if v_attempt.user_id is null then
    if coalesce(auth.role(), '') <> 'service_role'
       or v_attempt.source not in ('web_qr_pin', 'supervisor_kiosk')
       or new.source is distinct from v_attempt.source
       or new.site_id is distinct from v_attempt.site_id
       or new.site_name is distinct from v_attempt.site_name then
      raise exception 'Trusted zero-login attendance finalization is required';
    end if;
  elsif v_attempt.user_id is distinct from auth.uid() then
    raise exception 'Attendance finalizer attempt does not match the signed-in user';
  end if;

  select employee.attendance_face_verification_required
  into v_face_required
  from public.employees employee
  where employee.id = v_attempt.employee_id
    and employee.company_id = v_attempt.company_id
    and employee.employment_status = 'ACTIVE';
  if not found then raise exception 'Active employee is required'; end if;

  if v_face_required or v_attempt.state = 'VERIFIED' then
    if v_attempt.state <> 'VERIFIED' or v_attempt.verified_at is null then
      raise exception 'Verified face evidence is required for this attendance write';
    end if;
    if not exists (
      select 1
      from public.attendance_verifications verification
      join public.employees employee
        on employee.id = verification.employee_id
       and employee.company_id = verification.company_id
      where verification.attendance_attempt_id = v_attempt.id
        and verification.company_id = v_attempt.company_id
        and verification.employee_id = v_attempt.employee_id
        and verification.verification_status = 'VERIFIED'
        and verification.identity_verified
        and verification.liveness_verified
        and verification.provider_subject_id = employee.biometric_subject_id
        and verification.confidence >= verification.minimum_confidence_used
    ) then
      raise exception 'Verified identity, liveness, subject, and confidence evidence is required';
    end if;
  elsif v_attempt.state not in ('STARTED', 'VERIFYING', 'REJECTED')
     or v_attempt.verified_at is not null then
    raise exception 'An unverified or rejected attempt cannot use a face-verification exemption';
  end if;

  if new.check_in_at is not null and v_checkin_changed
     and (v_attempt.event_type <> 'CHECK_IN'
       or new.check_in_at is distinct from v_attempt.created_at
       or new.idempotency_key <> v_attempt.idempotency_key) then
    raise exception 'Check-in timestamp does not match its attendance attempt';
  end if;
  if new.check_out_at is not null and v_checkout_changed
     and (v_attempt.event_type <> 'CHECK_OUT'
       or new.check_out_at is distinct from v_attempt.created_at) then
    raise exception 'Check-out timestamp does not match its attendance attempt';
  end if;
  return new;
end;
$$;

revoke all on function public.guard_attendance_record_attempt_write() from public, anon, authenticated;

create or replace function public.guard_attendance_site_snapshot()
returns trigger
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_attempt_id uuid;
begin
  if tg_op = 'UPDATE'
     and new.site_id is not distinct from old.site_id
     and new.site_name is not distinct from old.site_name then
    return new;
  end if;
  if new.site_id is null and new.site_name is null then return new; end if;
  begin
    v_attempt_id := nullif(current_setting('app.attendance_attempt_id', true), '')::uuid;
  exception when invalid_text_representation then
    v_attempt_id := null;
  end;
  if coalesce(auth.role(), '') <> 'service_role' or v_attempt_id is null
     or not exists (
       select 1
       from public.attendance_attempts attempt
       where attempt.id = v_attempt_id
         and attempt.company_id = new.company_id
         and attempt.employee_id = new.employee_id
         and attempt.user_id is null
         and attempt.source in ('web_qr_pin', 'supervisor_kiosk')
         and attempt.source = new.source
         and attempt.site_id is not distinct from new.site_id
         and attempt.site_name is not distinct from new.site_name
     ) then
    raise exception 'Attendance site snapshots may only be set by the trusted QR attendance finalizer';
  end if;
  return new;
end;
$$;

drop trigger if exists attendance_records_guard_site_snapshot on public.attendance_records;
create trigger attendance_records_guard_site_snapshot
before insert or update of site_id, site_name on public.attendance_records
for each row execute function public.guard_attendance_site_snapshot();
revoke all on function public.guard_attendance_site_snapshot() from public, anon, authenticated;

notify pgrst, 'reload schema';
