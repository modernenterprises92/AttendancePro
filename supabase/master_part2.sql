-- Master bootstrap bundle, part 2 of 2. Run after master_part1.sql.
-- >>> BEGIN MIGRATION: 20261130000100_phase2_security_remediation.sql
-- Backfill existing deactivated employees so no stale membership remains active.
update public.company_members cm
set is_active = false
from public.employees e
where e.company_id = cm.company_id
  and e.user_id = cm.user_id
  and e.employment_status <> 'ACTIVE';

create or replace function public.is_super_admin()
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select coalesce(
    exists (
      select 1
      from public.platform_roles
      where user_id = auth.uid()
        and role = 'SUPER_ADMIN'
    ),
    false
  );
$$;

create or replace function public.has_company_access(target_company_id uuid)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select public.is_super_admin() or exists (
    select 1
    from public.company_members cm
    join public.companies c on c.id = cm.company_id
    where cm.company_id = target_company_id
      and cm.user_id = auth.uid()
      and cm.is_active = true
      and c.status = 'ACTIVE'
  );
$$;

create or replace function public.has_company_role(
  target_company_id uuid,
  required_roles public.company_role[]
)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select public.is_super_admin() or exists (
    select 1
    from public.company_members cm
    join public.companies c on c.id = cm.company_id
    where cm.company_id = target_company_id
      and cm.user_id = auth.uid()
      and cm.is_active = true
      and c.status = 'ACTIVE'
      and cm.role = any(required_roles)
  );
$$;

revoke execute on function public.is_super_admin() from public, anon;
revoke execute on function public.has_company_access(uuid) from public, anon;
revoke execute on function public.has_company_role(uuid, public.company_role[]) from public, anon;
grant execute on function public.is_super_admin() to authenticated;
grant execute on function public.has_company_access(uuid) to authenticated;
grant execute on function public.has_company_role(uuid, public.company_role[]) to authenticated;

drop policy if exists employees_scoped_select on public.employees;
create policy employees_scoped_select on public.employees
for select to authenticated using (
  public.has_company_access(company_id)
  and (
    (user_id = auth.uid() and employment_status = 'ACTIVE')
    or public.has_company_role(company_id, array['COMPANY_ADMIN','MANAGER']::public.company_role[])
  )
);

create or replace function public.record_attendance_event(
  p_company_id uuid,
  p_event_type text,
  p_idempotency_key text,
  p_latitude double precision default null,
  p_longitude double precision default null,
  p_qr_token text default null,
  p_occurred_at timestamptz default null
)
returns uuid
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  v_employee public.employees%rowtype;
  v_record public.attendance_records%rowtype;
  v_event public.attendance_events%rowtype;
  v_event_id uuid;
  v_occurred_at timestamptz := coalesce(p_occurred_at, now());
  v_server_now timestamptz := now();
  v_today date;
  v_inside_geofence boolean := false;
  v_has_active_geofence boolean := false;
  v_remote_allowed boolean := false;
  v_qr_valid boolean := false;
begin
  if auth.uid() is null then
    raise exception 'Authentication required';
  end if;

  if p_event_type not in ('CHECK_IN','CHECK_OUT','BREAK_START','BREAK_END') then
    raise exception 'Unsupported attendance event';
  end if;
  if p_idempotency_key is null or char_length(btrim(p_idempotency_key)) < 16 then
    raise exception 'A valid idempotency key is required';
  end if;
  if p_occurred_at is not null
     and (p_occurred_at < v_server_now - interval '24 hours'
          or p_occurred_at > v_server_now + interval '5 minutes') then
    raise exception 'Attendance timestamp is outside the accepted window';
  end if;
  if (p_latitude is null) <> (p_longitude is null)
     or p_latitude is not null and (p_latitude < -90 or p_latitude > 90)
     or p_longitude is not null and (p_longitude < -180 or p_longitude > 180) then
    raise exception 'Invalid GPS coordinates';
  end if;
  if not public.has_company_access(p_company_id) then
    raise exception 'No access to company';
  end if;

  select *
  into v_employee
  from public.employees
  where company_id = p_company_id
    and user_id = auth.uid()
    and employment_status = 'ACTIVE'
  for update;
  if not found then
    raise exception 'No active employee profile is linked to this account';
  end if;

  select *
  into v_event
  from public.attendance_events
  where company_id = p_company_id
    and idempotency_key = btrim(p_idempotency_key)
  for update;
  if found then
    if v_event.employee_id <> v_employee.id then
      raise exception 'Idempotency key belongs to another employee';
    end if;
    return v_event.id;
  end if;

  v_today := (v_occurred_at at time zone coalesce((
    select timezone
    from public.company_settings
    where company_id = p_company_id
  ), 'UTC'))::date;

  select coalesce(remote_attendance_enabled, false)
  into v_remote_allowed
  from public.company_settings
  where company_id = p_company_id;

  select exists (
    select 1
    from public.geofences
    where company_id = p_company_id
      and is_active
  ) into v_has_active_geofence;

  if p_latitude is not null and p_longitude is not null then
    select exists (
      select 1
      from public.geofences g
      where g.company_id = p_company_id
        and g.is_active
        and 6371000 * 2 * asin(sqrt(
          sin(radians(p_latitude - g.latitude) / 2)^2 +
          cos(radians(g.latitude)) * cos(radians(p_latitude)) *
          sin(radians(p_longitude - g.longitude) / 2)^2
        )) <= g.radius_meters
    ) into v_inside_geofence;
  end if;

  if p_qr_token is not null
     and p_event_type in ('CHECK_IN','CHECK_OUT') then
    update public.qr_tokens
    set used_at = v_server_now
    where company_id = p_company_id
      and token_hash = encode(digest(btrim(p_qr_token), 'sha256'), 'hex')
      and expires_at > v_server_now
      and (used_at is null or use_count < max_uses)
    returning id into v_event_id;
    v_qr_valid := found;
  end if;

  if p_qr_token is not null
     and p_event_type in ('CHECK_IN','CHECK_OUT')
     and not v_qr_valid then
    raise exception 'QR attendance token is invalid, expired, or already used';
  end if;

  if p_event_type in ('CHECK_IN','CHECK_OUT')
     and v_has_active_geofence
     and not v_remote_allowed
     and not v_inside_geofence
     and not v_qr_valid then
    raise exception 'Attendance requires an active geofence, a valid QR token, or remote attendance permission';
  end if;

  select *
  into v_record
  from public.attendance_records
  where company_id = p_company_id
    and employee_id = v_employee.id
    and attendance_date = v_today
  for update;

  if p_event_type = 'CHECK_IN' then
    if found and v_record.check_in_at is not null then
      raise exception 'Duplicate check-in: employee has already checked in';
    end if;
    insert into public.attendance_records (
      company_id, employee_id, attendance_date, status,
      check_in_at, check_in_lat, check_in_lng,
      verified, verification_status, idempotency_key, sync_status
    ) values (
      p_company_id, v_employee.id, v_today, 'PRESENT',
      v_occurred_at, p_latitude, p_longitude,
      false, 'UNAVAILABLE', p_idempotency_key, 'SYNCED'
    )
    on conflict (company_id, employee_id, attendance_date)
    do update set
      check_in_at = coalesce(attendance_records.check_in_at, v_occurred_at),
      check_in_lat = coalesce(attendance_records.check_in_lat, p_latitude),
      check_in_lng = coalesce(attendance_records.check_in_lng, p_longitude),
      sync_status = 'SYNCED',
      updated_at = v_server_now
    returning * into v_record;
  elsif p_event_type = 'CHECK_OUT' then
    if not found or v_record.check_in_at is null then
      raise exception 'Check-out requires a preceding check-in';
    end if;
    if v_record.check_out_at is not null then
      raise exception 'Duplicate check-out: employee has already checked out';
    end if;
    if v_occurred_at <= v_record.check_in_at then
      raise exception 'Check-out timestamp must be after check-in';
    end if;
    if exists (
      select 1
      from public.attendance_breaks
      where attendance_record_id = v_record.id
        and ended_at is null
    ) then
      raise exception 'Check-out is not allowed while a break is active';
    end if;
    update public.attendance_records
    set check_out_at = v_occurred_at,
        check_out_lat = p_latitude,
        check_out_lng = p_longitude,
        sync_status = 'SYNCED',
        updated_at = v_server_now
    where id = v_record.id
    returning * into v_record;
  elsif p_event_type = 'BREAK_START' then
    if not found or v_record.check_in_at is null or v_record.check_out_at is not null then
      raise exception 'BREAK_START requires an active check-in session';
    end if;
    if exists (
      select 1
      from public.attendance_breaks
      where attendance_record_id = v_record.id
        and ended_at is null
    ) then
      raise exception 'An active break already exists';
    end if;
  elsif p_event_type = 'BREAK_END' then
    if not found or v_record.check_in_at is null or v_record.check_out_at is not null then
      raise exception 'BREAK_END requires an active check-in session';
    end if;
    if not exists (
      select 1
      from public.attendance_breaks
      where attendance_record_id = v_record.id
        and ended_at is null
    ) then
      raise exception 'BREAK_END requires an active break';
    end if;
  end if;

  insert into public.attendance_events (
    company_id, employee_id, event_type, occurred_at, latitude, longitude,
    idempotency_key, payload, sync_status
  ) values (
    p_company_id, v_employee.id, p_event_type, v_occurred_at,
    p_latitude, p_longitude, btrim(p_idempotency_key),
    jsonb_build_object(
      'original_occurred_at', v_occurred_at,
      'inside_geofence', v_inside_geofence,
      'remote_allowed', v_remote_allowed,
      'qr_valid', v_qr_valid
    ),
    'SYNCED'
  )
  returning id into v_event_id;

  if p_event_type = 'BREAK_START' then
    insert into public.attendance_breaks (
      company_id, attendance_record_id, started_at
    ) values (
      p_company_id, v_record.id, v_occurred_at
    );
  elsif p_event_type = 'BREAK_END' then
    update public.attendance_breaks
    set ended_at = v_occurred_at
    where attendance_record_id = v_record.id
      and ended_at is null
      and id = (
        select id
        from public.attendance_breaks
        where attendance_record_id = v_record.id
          and ended_at is null
        order by started_at desc
        limit 1
      );
  end if;

  return v_event_id;
end;
$$;

create or replace function public.record_attendance_event(
  p_company_id uuid,
  p_event_type text,
  p_idempotency_key text,
  p_latitude double precision default null,
  p_longitude double precision default null,
  p_qr_token text default null
)
returns uuid
language sql
security definer
set search_path = public, extensions
as $$
  select public.record_attendance_event(
    p_company_id,
    p_event_type,
    p_idempotency_key,
    p_latitude,
    p_longitude,
    p_qr_token,
    null
  );
$$;

revoke all on function public.record_attendance_event(uuid, text, text, double precision, double precision, text) from public, anon;
revoke all on function public.record_attendance_event(uuid, text, text, double precision, double precision, text, timestamptz) from public, anon;
grant execute on function public.record_attendance_event(uuid, text, text, double precision, double precision, text) to authenticated;
grant execute on function public.record_attendance_event(uuid, text, text, double precision, double precision, text, timestamptz) to authenticated;

drop policy if exists attendance_verifications_insert_owner on storage.objects;
create policy attendance_verifications_insert_owner on storage.objects
for insert to authenticated
with check (
  bucket_id = 'attendance-verifications'
  and name ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\.jpg$'
  and exists (
    select 1
    from public.attendance_records ar
    join public.employees e on e.id = ar.employee_id
    where ar.id::text = split_part(name, '/', 2)
      and ar.company_id::text = split_part(name, '/', 1)
      and e.company_id = ar.company_id
      and e.user_id = auth.uid()
      and e.employment_status = 'ACTIVE'
      and public.has_company_access(ar.company_id)
  )
);

drop policy if exists attendance_verifications_select_owner on storage.objects;
create policy attendance_verifications_select_owner on storage.objects
for select to authenticated
using (
  bucket_id = 'attendance-verifications'
  and exists (
    select 1
    from public.attendance_photos ap
    join public.attendance_records ar on ar.id = ap.attendance_record_id
    join public.employees e on e.id = ar.employee_id
    where ap.storage_path = name
      and ap.company_id = ar.company_id
      and (
        (e.user_id = auth.uid() and e.employment_status = 'ACTIVE')
        or public.has_company_role(ar.company_id, array['COMPANY_ADMIN']::public.company_role[])
      )
  )
);

drop policy if exists attendance_verifications_delete_owner on storage.objects;
create policy attendance_verifications_delete_owner on storage.objects
for delete to authenticated
using (
  bucket_id = 'attendance-verifications'
  and exists (
    select 1
    from public.attendance_photos ap
    join public.attendance_records ar on ar.id = ap.attendance_record_id
    join public.employees e on e.id = ar.employee_id
    where ap.storage_path = name
      and ap.company_id = ar.company_id
      and (
        (e.user_id = auth.uid() and e.employment_status = 'ACTIVE')
        or public.has_company_role(ar.company_id, array['COMPANY_ADMIN']::public.company_role[])
      )
  )
);

-- <<< END MIGRATION: 20261130000100_phase2_security_remediation.sql

-- >>> BEGIN MIGRATION: 20261130000200_enterprise_qr_attendance.sql
alter table public.qr_tokens
  add column if not exists name text,
  add column if not exists valid_from timestamptz,
  add column if not exists status text not null default 'ACTIVE',
  add column if not exists attendance_mode text not null default 'BOTH',
  add column if not exists location_name text,
  add column if not exists location_lat double precision,
  add column if not exists location_lng double precision,
  add column if not exists revoked_at timestamptz,
  add column if not exists revoked_by uuid references auth.users(id),
  add column if not exists validity_days integer not null default 0,
  add column if not exists validity_months integer not null default 0,
  add column if not exists validity_years integer not null default 0,
  add column if not exists qr_metadata jsonb not null default '{}'::jsonb;

update public.qr_tokens
set name = coalesce(nullif(btrim(name), ''), 'Attendance QR'),
    valid_from = coalesce(valid_from, created_at),
    status = case
      when revoked_at is not null then 'REVOKED'
      when public.qr_tokens.expires_at <= now() then 'EXPIRED'
      else 'ACTIVE'
    end,
    attendance_mode = case
      when upper(coalesce(attendance_mode, '')) in ('CHECK_IN','CHECK_OUT','BOTH')
        then upper(attendance_mode)
      else 'BOTH'
    end
where name is null
   or valid_from is null
   or status <> 'ACTIVE'
   or upper(coalesce(attendance_mode, '')) not in ('CHECK_IN','CHECK_OUT','BOTH');

alter table public.qr_tokens
  alter column name set not null,
  alter column valid_from set not null;
alter table public.qr_tokens
  alter column name set default 'Attendance QR',
  alter column valid_from set default now();

alter table public.qr_tokens
  drop constraint if exists qr_tokens_status_check,
  drop constraint if exists qr_tokens_attendance_mode_check,
  drop constraint if exists qr_tokens_location_coordinates_check,
  drop constraint if exists qr_tokens_validity_check;

alter table public.qr_tokens
  add constraint qr_tokens_status_check
    check (status in ('ACTIVE','EXPIRED','REVOKED')),
  add constraint qr_tokens_attendance_mode_check
    check (attendance_mode in ('CHECK_IN','CHECK_OUT','BOTH')),
  add constraint qr_tokens_location_coordinates_check
    check (
      (location_lat is null and location_lng is null)
      or (location_lat between -90 and 90 and location_lng between -180 and 180)
    ),
  add constraint qr_tokens_validity_check
    check (
      validity_days >= 0
      and validity_months >= 0
      and validity_years >= 0
    );

create index if not exists qr_tokens_company_status_expiry_idx
  on public.qr_tokens(company_id, status, expires_at);
create index if not exists qr_tokens_company_branch_validity_idx
  on public.qr_tokens(company_id, branch_id, valid_from, expires_at);

create or replace function public.add_calendar_months(
  p_start timestamptz,
  p_months integer,
  p_timezone text default 'UTC'
)
returns timestamptz
language plpgsql
immutable
set search_path = public
as $$
declare
  v_zone text := coalesce(nullif(btrim(p_timezone), ''), 'UTC');
  v_local timestamp := p_start at time zone v_zone;
  v_month_index integer;
  v_target_year integer;
  v_target_month integer;
  v_target_day integer;
  v_last_day integer;
  v_local_result timestamp;
begin
  if not exists (select 1 from pg_timezone_names where name = v_zone) then
    raise exception 'Unknown timezone';
  end if;
  v_month_index :=
    (extract(year from v_local)::integer * 12)
    + (extract(month from v_local)::integer - 1)
    + p_months;
  v_target_year := floor(v_month_index / 12.0)::integer;
  v_target_month := (v_month_index % 12) + 1;
  v_last_day := extract(
    day from (
      (make_date(v_target_year, v_target_month, 1) + interval '1 month'
       - interval '1 day')::date
    )
  )::integer;
  v_target_day := least(extract(day from v_local)::integer, v_last_day);
  v_local_result := make_timestamp(
    v_target_year,
    v_target_month,
    v_target_day,
    extract(hour from v_local)::integer,
    extract(minute from v_local)::integer,
    extract(second from v_local)::double precision
  );
  return v_local_result at time zone v_zone;
end;
$$;

revoke all on function public.add_calendar_months(timestamptz, integer, text) from public, anon;
grant execute on function public.add_calendar_months(timestamptz, integer, text) to authenticated;

create or replace function public.calculate_qr_expiry(
  p_valid_from timestamptz,
  p_valid_days integer,
  p_valid_months integer,
  p_valid_years integer,
  p_timezone text default 'UTC'
)
returns timestamptz
language plpgsql
immutable
set search_path = public
as $$
declare
  v_expiry timestamptz;
begin
  if p_valid_from is null then
    raise exception 'Valid-from date is required';
  end if;
  if coalesce(p_valid_days, 0) < 0
     or coalesce(p_valid_months, 0) < 0
     or coalesce(p_valid_years, 0) < 0
     or coalesce(p_valid_days, 0) + coalesce(p_valid_months, 0) + coalesce(p_valid_years, 0) = 0 then
    raise exception 'A positive validity duration is required';
  end if;
  v_expiry := public.add_calendar_months(
    p_valid_from,
    coalesce(p_valid_months, 0) + (coalesce(p_valid_years, 0) * 12),
    p_timezone
  );
  v_expiry := v_expiry + make_interval(days => coalesce(p_valid_days, 0));
  return v_expiry;
end;
$$;

revoke all on function public.calculate_qr_expiry(timestamptz, integer, integer, integer, text) from public, anon;
grant execute on function public.calculate_qr_expiry(timestamptz, integer, integer, integer, text) to authenticated;

create or replace function public.create_enterprise_attendance_qr(
  p_company_id uuid,
  p_name text,
  p_branch_id uuid,
  p_location_name text,
  p_location_lat double precision,
  p_location_lng double precision,
  p_valid_from timestamptz,
  p_valid_days integer default 0,
  p_valid_months integer default 0,
  p_valid_years integer default 0,
  p_max_uses integer default 500,
  p_attendance_mode text default 'BOTH',
  p_prevent_duplicate boolean default true
)
returns table(qr_id uuid, token text, valid_from timestamptz, expires_at timestamptz)
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  v_token text;
  v_hash text;
  v_valid_from timestamptz := coalesce(p_valid_from, now());
  v_timezone text;
  v_expires_at timestamptz;
  v_qr_id uuid;
begin
  if auth.uid() is null then
    raise exception 'Authentication required';
  end if;
  if not public.has_company_role(p_company_id, array['COMPANY_ADMIN']::public.company_role[]) then
    raise exception 'Company admin permission required';
  end if;
  if char_length(btrim(coalesce(p_name, ''))) < 2 then
    raise exception 'QR name is required';
  end if;
  if p_max_uses is null or p_max_uses < 1 or p_max_uses > 1000000 then
    raise exception 'Maximum uses must be between 1 and 1000000';
  end if;
  if upper(coalesce(p_attendance_mode, '')) not in ('CHECK_IN','CHECK_OUT','BOTH') then
    raise exception 'Invalid attendance mode';
  end if;
  if (p_location_lat is null) <> (p_location_lng is null)
     or p_location_lat is not null and (p_location_lat < -90 or p_location_lat > 90)
     or p_location_lng is not null and (p_location_lng < -180 or p_location_lng > 180) then
    raise exception 'Invalid attendance location coordinates';
  end if;
  if p_branch_id is not null and not exists (
    select 1
    from public.company_branches
    where id = p_branch_id
      and company_id = p_company_id
      and is_active
  ) then
    raise exception 'Branch does not belong to this active company';
  end if;

  select timezone into v_timezone
  from public.company_settings
  where company_id = p_company_id;
  v_timezone := coalesce(nullif(v_timezone, ''), 'UTC');

  v_expires_at := public.calculate_qr_expiry(
    v_valid_from,
    coalesce(p_valid_days, 0),
    coalesce(p_valid_months, 0),
    coalesce(p_valid_years, 0),
    v_timezone
  );
  if v_expires_at <= v_valid_from then
    raise exception 'QR expiry must be after valid-from time';
  end if;

  if p_prevent_duplicate and p_branch_id is not null then
    perform pg_advisory_xact_lock(
      hashtextextended(p_company_id::text || ':' || p_branch_id::text, 0)
    );
  end if;

  if p_prevent_duplicate and p_branch_id is not null and exists (
    select 1
    from public.qr_tokens
    where company_id = p_company_id
      and branch_id = p_branch_id
      and status = 'ACTIVE'
      and public.qr_tokens.expires_at > now()
      and revoked_at is null
  ) then
    raise exception 'An active QR already exists for this branch';
  end if;

  v_token := encode(gen_random_bytes(32), 'hex');
  v_hash := encode(digest(v_token, 'sha256'), 'hex');

  insert into public.qr_tokens (
    company_id, branch_id, name, token_hash, valid_from, expires_at,
    use_count, max_uses, status, attendance_mode, location_name,
    location_lat, location_lng, validity_days, validity_months,
    validity_years, qr_metadata
  ) values (
    p_company_id, p_branch_id, btrim(p_name), v_hash, v_valid_from, v_expires_at,
    0, p_max_uses, 'ACTIVE', upper(p_attendance_mode),
    nullif(btrim(coalesce(p_location_name, '')), ''),
    p_location_lat, p_location_lng,
    coalesce(p_valid_days, 0), coalesce(p_valid_months, 0), coalesce(p_valid_years, 0),
    jsonb_build_object(
      'created_by', auth.uid(),
      'timezone', v_timezone,
      'prevent_duplicate', coalesce(p_prevent_duplicate, true)
    )
  ) returning id into v_qr_id;

  insert into public.audit_logs (
    company_id, actor_id, action, entity_type, entity_id, after_state
  ) values (
    p_company_id, auth.uid(), 'CREATE_ENTERPRISE_ATTENDANCE_QR',
    'qr_token', v_qr_id,
    jsonb_build_object(
      'name', btrim(p_name),
      'branch_id', p_branch_id,
      'valid_from', v_valid_from,
      'expires_at', v_expires_at,
      'max_uses', p_max_uses,
      'attendance_mode', upper(p_attendance_mode)
    )
  );

  return query
  select v_qr_id, v_token, v_valid_from, v_expires_at;
end;
$$;

revoke all on function public.create_enterprise_attendance_qr(
  uuid, text, uuid, text, double precision, double precision,
  timestamptz, integer, integer, integer, integer, text, boolean
) from public, anon;
grant execute on function public.create_enterprise_attendance_qr(
  uuid, text, uuid, text, double precision, double precision,
  timestamptz, integer, integer, integer, integer, text, boolean
) to authenticated;

create or replace function public.revoke_attendance_qr(p_qr_id uuid)
returns boolean
language plpgsql
security definer
set search_path = public
as $$
declare
  v_qr public.qr_tokens%rowtype;
begin
  if auth.uid() is null then
    raise exception 'Authentication required';
  end if;
  select *
  into v_qr
  from public.qr_tokens
  where id = p_qr_id
  for update;
  if not found then
    raise exception 'QR not found';
  end if;
  if not public.has_company_role(
    v_qr.company_id,
    array['COMPANY_ADMIN']::public.company_role[]
  ) then
    raise exception 'Company admin permission required';
  end if;
  if v_qr.status = 'REVOKED' then
    return true;
  end if;

  update public.qr_tokens
  set status = 'REVOKED',
      revoked_at = now(),
      revoked_by = auth.uid(),
      used_at = null,
      qr_metadata = qr_metadata || jsonb_build_object('revoked_by', auth.uid(), 'revoked_at', now())
  where id = p_qr_id;

  insert into public.audit_logs (
    company_id, actor_id, action, entity_type, entity_id, before_state, after_state
  ) values (
    v_qr.company_id, auth.uid(), 'REVOKE_ATTENDANCE_QR',
    'qr_token', p_qr_id, to_jsonb(v_qr),
    jsonb_build_object('status', 'REVOKED', 'revoked_at', now())
  );
  return true;
end;
$$;

revoke all on function public.revoke_attendance_qr(uuid) from public, anon;
grant execute on function public.revoke_attendance_qr(uuid) to authenticated;

create or replace function public.count_attendance_qr_token_use()
returns trigger
language plpgsql
set search_path = public
as $$
begin
  if old.use_count = new.use_count
     and old.used_at is null
     and new.used_at is not null then
    new.use_count := old.use_count + 1;
    if new.use_count < new.max_uses then
      new.used_at := null;
    elsif new.status = 'ACTIVE' then
      new.status := 'EXPIRED';
    end if;
  end if;
  return new;
end;
$$;

create or replace function public.record_attendance_event(
  p_company_id uuid,
  p_event_type text,
  p_idempotency_key text,
  p_latitude double precision default null,
  p_longitude double precision default null,
  p_qr_token text default null,
  p_occurred_at timestamptz default null
)
returns uuid
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  v_employee public.employees%rowtype;
  v_record public.attendance_records%rowtype;
  v_event public.attendance_events%rowtype;
  v_qr public.qr_tokens%rowtype;
  v_event_id uuid;
  v_occurred_at timestamptz := coalesce(p_occurred_at, now());
  v_server_now timestamptz := now();
  v_today date;
  v_inside_geofence boolean := false;
  v_has_active_geofence boolean := false;
  v_remote_allowed boolean := false;
  v_qr_valid boolean := false;
begin
  if auth.uid() is null then raise exception 'Authentication required'; end if;
  if p_event_type not in ('CHECK_IN','CHECK_OUT','BREAK_START','BREAK_END') then
    raise exception 'Unsupported attendance event';
  end if;
  if p_idempotency_key is null or char_length(btrim(p_idempotency_key)) < 16 then
    raise exception 'A valid idempotency key is required';
  end if;
  if p_occurred_at is not null
     and (p_occurred_at < v_server_now - interval '24 hours'
          or p_occurred_at > v_server_now + interval '5 minutes') then
    raise exception 'Attendance timestamp is outside the accepted window';
  end if;
  if (p_latitude is null) <> (p_longitude is null)
     or p_latitude is not null and (p_latitude < -90 or p_latitude > 90)
     or p_longitude is not null and (p_longitude < -180 or p_longitude > 180) then
    raise exception 'Invalid GPS coordinates';
  end if;
  if not public.has_company_access(p_company_id) then
    raise exception 'No access to company';
  end if;

  select *
  into v_employee
  from public.employees
  where company_id = p_company_id
    and user_id = auth.uid()
    and employment_status = 'ACTIVE'
  for update;
  if not found then raise exception 'No active employee profile is linked to this account'; end if;

  select *
  into v_event
  from public.attendance_events
  where company_id = p_company_id
    and idempotency_key = btrim(p_idempotency_key)
  for update;
  if found then
    if v_event.employee_id <> v_employee.id then
      raise exception 'Idempotency key belongs to another employee';
    end if;
    return v_event.id;
  end if;

  v_today := (v_occurred_at at time zone coalesce((
    select timezone from public.company_settings where company_id = p_company_id
  ), 'UTC'))::date;

  select coalesce(remote_attendance_enabled, false)
  into v_remote_allowed
  from public.company_settings
  where company_id = p_company_id;

  if p_qr_token is not null
     and p_event_type in ('CHECK_IN','CHECK_OUT') then
    select *
    into v_qr
    from public.qr_tokens
    where company_id = p_company_id
      and token_hash = encode(digest(btrim(p_qr_token), 'sha256'), 'hex')
    for update;
    if not found then
      raise exception 'Invalid QR attendance token';
    end if;
    if v_qr.status = 'REVOKED' or v_qr.revoked_at is not null then
      raise exception 'QR attendance token is revoked';
    end if;
    if v_qr.status = 'EXPIRED' or v_qr.expires_at <= v_server_now then
      raise exception 'QR attendance token is expired';
    end if;
    if v_qr.valid_from > v_server_now then
      raise exception 'QR attendance token is not active yet';
    end if;
    if v_qr.use_count >= v_qr.max_uses then
      raise exception 'QR attendance token usage limit reached';
    end if;
    if v_qr.attendance_mode <> 'BOTH'
       and v_qr.attendance_mode <> p_event_type then
      raise exception 'QR attendance token does not allow this event';
    end if;
    if v_qr.branch_id is not null
       and v_employee.branch_id is distinct from v_qr.branch_id then
      raise exception 'Employee does not belong to the QR branch';
    end if;

    update public.qr_tokens
    set use_count = use_count + 1,
        used_at = case
          when use_count + 1 >= max_uses then v_server_now
          else null
        end,
        status = case
          when use_count + 1 >= max_uses then 'EXPIRED'
          else status
        end,
        qr_metadata = qr_metadata || jsonb_build_object(
          'last_used_at', v_server_now,
          'last_used_by', auth.uid()
        )
    where id = v_qr.id;
    v_qr_valid := true;
  end if;

  select exists (
    select 1
    from public.geofences
    where company_id = p_company_id and is_active
  ) into v_has_active_geofence;

  if p_latitude is not null and p_longitude is not null then
    select exists (
      select 1
      from public.geofences g
      where g.company_id = p_company_id
        and g.is_active
        and 6371000 * 2 * asin(sqrt(
          sin(radians(p_latitude - g.latitude) / 2)^2 +
          cos(radians(g.latitude)) * cos(radians(p_latitude)) *
          sin(radians(p_longitude - g.longitude) / 2)^2
        )) <= g.radius_meters
    ) into v_inside_geofence;
  end if;

  if p_event_type in ('CHECK_IN','CHECK_OUT')
     and v_has_active_geofence
     and not v_remote_allowed
     and not v_inside_geofence
     and not v_qr_valid then
    raise exception 'Attendance requires an active geofence, a valid QR token, or remote attendance permission';
  end if;

  select *
  into v_record
  from public.attendance_records
  where company_id = p_company_id
    and employee_id = v_employee.id
    and attendance_date = v_today
  for update;

  if p_event_type = 'CHECK_IN' then
    if found and v_record.check_in_at is not null then
      raise exception 'Duplicate check-in';
    end if;
    insert into public.attendance_records (
      company_id, employee_id, attendance_date, status, check_in_at,
      check_in_lat, check_in_lng, verified, verification_status,
      idempotency_key, sync_status
    ) values (
      p_company_id, v_employee.id, v_today, 'PRESENT', v_occurred_at,
      p_latitude, p_longitude, false, 'UNAVAILABLE', p_idempotency_key, 'SYNCED'
    )
    on conflict (company_id, employee_id, attendance_date)
    do update set
      check_in_at = coalesce(attendance_records.check_in_at, v_occurred_at),
      check_in_lat = coalesce(attendance_records.check_in_lat, p_latitude),
      check_in_lng = coalesce(attendance_records.check_in_lng, p_longitude),
      sync_status = 'SYNCED',
      updated_at = v_server_now
    returning * into v_record;
  elsif p_event_type = 'CHECK_OUT' then
    if not found or v_record.check_in_at is null then
      raise exception 'Check-out requires a preceding check-in';
    end if;
    if v_record.check_out_at is not null then
      raise exception 'Duplicate check-out';
    end if;
    if v_occurred_at <= v_record.check_in_at then
      raise exception 'Check-out timestamp must be after check-in';
    end if;
    if exists (
      select 1 from public.attendance_breaks
      where attendance_record_id = v_record.id and ended_at is null
    ) then
      raise exception 'Check-out is not allowed while a break is active';
    end if;
    update public.attendance_records
    set check_out_at = v_occurred_at,
        check_out_lat = p_latitude,
        check_out_lng = p_longitude,
        sync_status = 'SYNCED',
        updated_at = v_server_now
    where id = v_record.id
    returning * into v_record;
  elsif p_event_type = 'BREAK_START' then
    if not found or v_record.check_in_at is null or v_record.check_out_at is not null then
      raise exception 'BREAK_START requires an active check-in session';
    end if;
    if exists (
      select 1 from public.attendance_breaks
      where attendance_record_id = v_record.id and ended_at is null
    ) then
      raise exception 'An active break already exists';
    end if;
  elsif p_event_type = 'BREAK_END' then
    if not found or v_record.check_in_at is null or v_record.check_out_at is not null then
      raise exception 'BREAK_END requires an active check-in session';
    end if;
    if not exists (
      select 1 from public.attendance_breaks
      where attendance_record_id = v_record.id and ended_at is null
    ) then
      raise exception 'BREAK_END requires an active break';
    end if;
  end if;

  insert into public.attendance_events (
    company_id, employee_id, event_type, occurred_at, latitude, longitude,
    idempotency_key, payload, sync_status
  ) values (
    p_company_id, v_employee.id, p_event_type, v_occurred_at,
    p_latitude, p_longitude, btrim(p_idempotency_key),
    jsonb_build_object(
      'original_occurred_at', v_occurred_at,
      'inside_geofence', v_inside_geofence,
      'remote_allowed', v_remote_allowed,
      'qr_valid', v_qr_valid,
      'qr_id', v_qr.id
    ),
    'SYNCED'
  )
  returning id into v_event_id;

  if p_event_type = 'BREAK_START' then
    insert into public.attendance_breaks (
      company_id, attendance_record_id, started_at
    ) values (p_company_id, v_record.id, v_occurred_at);
  elsif p_event_type = 'BREAK_END' then
    update public.attendance_breaks
    set ended_at = v_occurred_at
    where attendance_record_id = v_record.id
      and ended_at is null
      and id = (
        select id
        from public.attendance_breaks
        where attendance_record_id = v_record.id and ended_at is null
        order by started_at desc
        limit 1
      );
  end if;

  return v_event_id;
end;
$$;

revoke all on function public.record_attendance_event(
  uuid, text, text, double precision, double precision, text, timestamptz
) from public, anon;
grant execute on function public.record_attendance_event(
  uuid, text, text, double precision, double precision, text, timestamptz
) to authenticated;

-- <<< END MIGRATION: 20261130000200_enterprise_qr_attendance.sql

-- >>> BEGIN MIGRATION: 20261130000300_attendance_and_leave_grants.sql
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

-- <<< END MIGRATION: 20261130000300_attendance_and_leave_grants.sql

-- >>> BEGIN MIGRATION: 20261130000400_qr_face_remediation.sql
alter table public.employees
  add column if not exists biometric_consent_at timestamptz,
  add column if not exists biometric_consent_revoked_at timestamptz,
  add column if not exists biometric_enrollment_status text not null default 'NOT_ENROLLED',
  add column if not exists biometric_deletion_pending boolean not null default false;

update public.employees
set biometric_enrollment_status = 'CONSENT_REQUIRED'
where biometric_subject_id is not null
  and biometric_enrollment_status = 'NOT_ENROLLED';

alter table public.employees
  drop constraint if exists employees_biometric_enrollment_status_check;
alter table public.employees
  add constraint employees_biometric_enrollment_status_check
  check (biometric_enrollment_status in ('NOT_ENROLLED','CONSENT_REQUIRED','ACTIVE','REVOKED'));

do $$
begin
  if exists (
    select 1
    from public.employees
    where biometric_subject_id is not null
    group by biometric_subject_id
    having count(*) > 1
  ) then
    raise exception 'Duplicate biometric_subject_id values exist; resolve them before applying QR/face remediation';
  end if;

  if exists (
    select 1
    from public.attendance_verifications
    where provider_request_id is not null
    group by provider_request_id
    having count(*) > 1
  ) then
    raise exception 'Duplicate provider_request_id values exist; resolve them before applying QR/face remediation';
  end if;
end;
$$;

create unique index if not exists employees_biometric_subject_unique_idx
  on public.employees(biometric_subject_id)
  where biometric_subject_id is not null;

create unique index if not exists attendance_verifications_provider_request_unique_idx
  on public.attendance_verifications(provider_request_id)
  where provider_request_id is not null;

alter table public.attendance_verifications
  add column if not exists photo_id uuid references public.attendance_photos(id) on delete cascade,
  add column if not exists verification_started_at timestamptz;

create unique index if not exists attendance_verifications_photo_unique_idx
  on public.attendance_verifications(photo_id)
  where photo_id is not null;

alter table public.qr_tokens
  drop constraint if exists qr_tokens_use_limits_check;
alter table public.qr_tokens
  alter column max_uses drop not null;
alter table public.qr_tokens
  add constraint qr_tokens_use_limits_check
  check (use_count >= 0 and (max_uses is null or (max_uses > 0 and use_count <= max_uses)));

create or replace function public.calculate_qr_expiry(
  p_valid_from timestamptz,
  p_valid_days integer,
  p_valid_months integer,
  p_valid_years integer,
  p_timezone text default 'UTC'
)
returns timestamptz
language plpgsql
immutable
set search_path = public
as $$
declare
  v_timezone text := coalesce(nullif(btrim(p_timezone), ''), 'UTC');
  v_local_expiry timestamp;
begin
  if p_valid_from is null then
    raise exception 'Valid-from date is required';
  end if;
  if coalesce(p_valid_days, 0) < 0
     or coalesce(p_valid_months, 0) < 0
     or coalesce(p_valid_years, 0) < 0
     or coalesce(p_valid_days, 0) + coalesce(p_valid_months, 0) + coalesce(p_valid_years, 0) = 0 then
    raise exception 'A positive validity duration is required';
  end if;

  v_local_expiry := public.add_calendar_months(
    p_valid_from,
    coalesce(p_valid_months, 0) + (coalesce(p_valid_years, 0) * 12),
    v_timezone
  ) at time zone v_timezone;
  v_local_expiry := v_local_expiry + make_interval(days => coalesce(p_valid_days, 0));
  return v_local_expiry at time zone v_timezone;
end;
$$;

revoke all on function public.calculate_qr_expiry(timestamptz, integer, integer, integer, text) from public, anon;
grant execute on function public.calculate_qr_expiry(timestamptz, integer, integer, integer, text) to authenticated;

revoke all on public.qr_tokens from public, anon, authenticated;
grant select (
  id, company_id, branch_id, expires_at, used_at, created_at, use_count, max_uses,
  name, valid_from, status, attendance_mode, location_name, location_lat, location_lng,
  revoked_at, revoked_by, validity_days, validity_months, validity_years, qr_metadata
) on public.qr_tokens to authenticated;

create or replace function public.create_enterprise_attendance_qr(
  p_company_id uuid,
  p_name text,
  p_branch_id uuid,
  p_location_name text,
  p_location_lat double precision,
  p_location_lng double precision,
  p_valid_from timestamptz,
  p_valid_days integer default 0,
  p_valid_months integer default 0,
  p_valid_years integer default 0,
  p_max_uses integer default 500,
  p_attendance_mode text default 'BOTH',
  p_prevent_duplicate boolean default true
)
returns table(qr_id uuid, token text, valid_from timestamptz, expires_at timestamptz)
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  v_token text;
  v_hash text;
  v_valid_from timestamptz := coalesce(p_valid_from, now());
  v_timezone text;
  v_expires_at timestamptz;
  v_qr_id uuid;
begin
  if auth.uid() is null then
    raise exception 'Authentication required';
  end if;
  if not public.has_company_role(p_company_id, array['COMPANY_ADMIN']::public.company_role[]) then
    raise exception 'Company admin permission required';
  end if;
  if char_length(btrim(coalesce(p_name, ''))) < 2 then
    raise exception 'QR name is required';
  end if;
  if p_max_uses is not null and (p_max_uses < 1 or p_max_uses > 1000000) then
    raise exception 'Maximum uses must be between 1 and 1000000';
  end if;
  if upper(coalesce(p_attendance_mode, '')) not in ('CHECK_IN','CHECK_OUT','BOTH') then
    raise exception 'Invalid attendance mode';
  end if;
  if (p_location_lat is null) <> (p_location_lng is null)
     or p_location_lat is not null and (p_location_lat < -90 or p_location_lat > 90)
     or p_location_lng is not null and (p_location_lng < -180 or p_location_lng > 180) then
    raise exception 'Invalid attendance location coordinates';
  end if;
  if p_branch_id is not null and not exists (
    select 1
    from public.company_branches
    where id = p_branch_id
      and company_id = p_company_id
      and is_active
  ) then
    raise exception 'Branch does not belong to this active company';
  end if;

  select timezone into v_timezone
  from public.company_settings
  where company_id = p_company_id;
  v_timezone := coalesce(nullif(v_timezone, ''), 'UTC');

  v_expires_at := public.calculate_qr_expiry(
    v_valid_from,
    coalesce(p_valid_days, 0),
    coalesce(p_valid_months, 0),
    coalesce(p_valid_years, 0),
    v_timezone
  );
  if v_expires_at <= v_valid_from then
    raise exception 'QR expiry must be after valid-from time';
  end if;

  if p_prevent_duplicate and p_branch_id is not null then
    perform pg_advisory_xact_lock(
      hashtextextended(p_company_id::text || ':' || p_branch_id::text, 0)
    );
  end if;

  if p_prevent_duplicate and p_branch_id is not null and exists (
    select 1
    from public.qr_tokens
    where company_id = p_company_id
      and branch_id = p_branch_id
      and status = 'ACTIVE'
      and public.qr_tokens.expires_at > now()
      and revoked_at is null
  ) then
    raise exception 'An active QR already exists for this branch';
  end if;

  v_token := encode(gen_random_bytes(32), 'hex');
  v_hash := encode(digest(v_token, 'sha256'), 'hex');

  insert into public.qr_tokens (
    company_id, branch_id, name, token_hash, valid_from, expires_at,
    use_count, max_uses, status, attendance_mode, location_name,
    location_lat, location_lng, validity_days, validity_months,
    validity_years, qr_metadata
  ) values (
    p_company_id, p_branch_id, btrim(p_name), v_hash, v_valid_from, v_expires_at,
    0, p_max_uses, 'ACTIVE', upper(p_attendance_mode),
    nullif(btrim(coalesce(p_location_name, '')), ''),
    p_location_lat, p_location_lng,
    coalesce(p_valid_days, 0), coalesce(p_valid_months, 0), coalesce(p_valid_years, 0),
    jsonb_build_object(
      'created_by', auth.uid(),
      'timezone', v_timezone,
      'prevent_duplicate', coalesce(p_prevent_duplicate, true)
    )
  ) returning id into v_qr_id;

  insert into public.audit_logs (
    company_id, actor_id, action, entity_type, entity_id, after_state
  ) values (
    p_company_id, auth.uid(), 'CREATE_ENTERPRISE_ATTENDANCE_QR',
    'qr_token', v_qr_id,
    jsonb_build_object(
      'name', btrim(p_name),
      'branch_id', p_branch_id,
      'valid_from', v_valid_from,
      'expires_at', v_expires_at,
      'max_uses', p_max_uses,
      'attendance_mode', upper(p_attendance_mode)
    )
  );

  return query
  select v_qr_id, v_token, v_valid_from, v_expires_at;
end;
$$;

revoke all on function public.create_enterprise_attendance_qr(
  uuid, text, uuid, text, double precision, double precision,
  timestamptz, integer, integer, integer, integer, text, boolean
) from public, anon;
grant execute on function public.create_enterprise_attendance_qr(
  uuid, text, uuid, text, double precision, double precision,
  timestamptz, integer, integer, integer, integer, text, boolean
) to authenticated;

create or replace function public.regenerate_enterprise_attendance_qr(p_qr_id uuid)
returns table(qr_id uuid, token text, valid_from timestamptz, expires_at timestamptz)
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  v_old public.qr_tokens%rowtype;
  v_new record;
begin
  if auth.uid() is null then
    raise exception 'Authentication required';
  end if;

  select *
  into v_old
  from public.qr_tokens
  where id = p_qr_id
  for update;
  if not found then
    raise exception 'QR not found';
  end if;
  if not public.has_company_role(v_old.company_id, array['COMPANY_ADMIN']::public.company_role[]) then
    raise exception 'Company admin permission required';
  end if;

  if v_old.status <> 'REVOKED' then
    update public.qr_tokens
    set status = 'REVOKED',
        revoked_at = now(),
        revoked_by = auth.uid(),
        qr_metadata = qr_metadata || jsonb_build_object('revoked_by', auth.uid(), 'revoked_at', now(), 'replaced_by', true)
    where id = p_qr_id;

    insert into public.audit_logs (
      company_id, actor_id, action, entity_type, entity_id, before_state, after_state
    ) values (
      v_old.company_id, auth.uid(), 'REVOKE_ATTENDANCE_QR_FOR_REGENERATION',
      'qr_token', p_qr_id, to_jsonb(v_old),
      jsonb_build_object('status', 'REVOKED', 'revoked_at', now())
    );
  end if;

  select *
  into v_new
  from public.create_enterprise_attendance_qr(
    v_old.company_id,
    v_old.name,
    v_old.branch_id,
    v_old.location_name,
    v_old.location_lat,
    v_old.location_lng,
    now(),
    v_old.validity_days,
    v_old.validity_months,
    v_old.validity_years,
    v_old.max_uses,
    v_old.attendance_mode,
    true
  );

  return query select v_new.qr_id, v_new.token, v_new.valid_from, v_new.expires_at;
end;
$$;

revoke all on function public.regenerate_enterprise_attendance_qr(uuid) from public, anon;
grant execute on function public.regenerate_enterprise_attendance_qr(uuid) to authenticated;

create or replace function public.record_attendance_biometric(
  p_company_id uuid,
  p_attendance_record_id uuid,
  p_storage_path text,
  p_consent boolean
)
returns uuid
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_record public.attendance_records%rowtype;
  v_employee public.employees%rowtype;
  v_retention_days integer;
  v_photo_id uuid;
  v_verification_id uuid;
begin
  if auth.uid() is null then
    raise exception 'Authentication required';
  end if;
  if p_consent is distinct from true then
    raise exception 'Explicit biometric consent is required';
  end if;
  if p_storage_path is null or p_storage_path !~* (
    '^' || p_company_id::text || '/' || p_attendance_record_id::text ||
    '/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\.jpg$'
  ) then
    raise exception 'Verification image path is invalid';
  end if;
  if not public.has_company_access(p_company_id) then
    raise exception 'No active access to company';
  end if;

  select *
  into v_record
  from public.attendance_records
  where id = p_attendance_record_id
    and company_id = p_company_id
  for update;
  if not found then
    raise exception 'Attendance record not found';
  end if;

  select *
  into v_employee
  from public.employees
  where id = v_record.employee_id
    and company_id = p_company_id
    and user_id = auth.uid()
    and employment_status = 'ACTIVE'
    and biometric_enrollment_status = 'ACTIVE'
    and biometric_consent_at is not null
    and biometric_consent_revoked_at is null
    and biometric_deletion_pending = false
    and biometric_subject_id is not null
  for update;
  if not found then
    raise exception 'Active employee biometric enrollment and consent are required';
  end if;

  if not exists (
    select 1
    from storage.objects
    where bucket_id = 'attendance-verifications'
      and name = p_storage_path
  ) then
    raise exception 'Verification image was not uploaded to the attendance record';
  end if;

  select least(greatest(coalesce(biometric_retention_days, 30), 1), 365)
  into v_retention_days
  from public.company_settings
  where company_id = p_company_id;
  v_retention_days := coalesce(v_retention_days, 30);

  insert into public.attendance_photos (
    company_id, attendance_record_id, storage_path, consent_at, retained_until
  ) values (
    p_company_id, p_attendance_record_id, p_storage_path, now(),
    now() + make_interval(days => v_retention_days)
  ) returning id into v_photo_id;

  insert into public.attendance_verifications (
    company_id, attendance_record_id, photo_id, provider, verification_status,
    confidence, liveness_verified, verified_at, provider_subject_id
  ) values (
    p_company_id, p_attendance_record_id, v_photo_id, 'CONFIGURED_PROVIDER', 'PENDING',
    null, false, null, v_employee.biometric_subject_id
  ) returning id into v_verification_id;

  update public.attendance_records
  set verified = false,
      verification_status = 'PENDING',
      updated_at = now()
  where id = p_attendance_record_id
    and company_id = p_company_id;

  insert into public.audit_logs (
    company_id, actor_id, action, entity_type, entity_id, after_state
  ) values (
    p_company_id, auth.uid(), 'SUBMIT_BIOMETRIC_CONSENT',
    'attendance_record', p_attendance_record_id,
    jsonb_build_object(
      'photo_id', v_photo_id,
      'verification_id', v_verification_id,
      'verification_status', 'PENDING',
      'retention_days', v_retention_days
    )
  );
  return v_verification_id;
end;
$$;

revoke all on function public.record_attendance_biometric(uuid, uuid, text, boolean) from public, anon;
grant execute on function public.record_attendance_biometric(uuid, uuid, text, boolean) to authenticated;

create or replace function public.enforce_qr_geofence()
returns trigger
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_employee_branch_id uuid;
  v_qr_branch_id uuid;
begin
  if new.payload->>'qr_id' is null then
    return new;
  end if;

  if new.payload->>'qr_id' !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' then
    raise exception 'QR attendance reference is invalid';
  end if;

  if new.event_type not in ('CHECK_IN','CHECK_OUT') then
    return new;
  end if;

  if new.latitude is null or new.longitude is null then
    raise exception 'QR attendance requires GPS coordinates inside an active geofence';
  end if;

  select branch_id
  into v_qr_branch_id
  from public.qr_tokens
  where id = (new.payload->>'qr_id')::uuid
    and company_id = new.company_id;
  if not found then
    raise exception 'Attendance QR does not belong to this company';
  end if;

  select branch_id
  into v_employee_branch_id
  from public.employees
  where id = new.employee_id
    and company_id = new.company_id
    and employment_status = 'ACTIVE';

  if not found or not exists (
    select 1
    from public.geofences g
    where g.company_id = new.company_id
      and g.is_active
      and (
        (v_qr_branch_id is not null and g.branch_id = v_qr_branch_id)
        or (
          v_qr_branch_id is null
          and (g.branch_id is null or g.branch_id = v_employee_branch_id)
        )
      )
      and 6371000 * 2 * asin(sqrt(
        sin(radians(new.latitude - g.latitude) / 2)^2 +
        cos(radians(g.latitude)) * cos(radians(new.latitude)) *
        sin(radians(new.longitude - g.longitude) / 2)^2
      )) <= g.radius_meters
  ) then
    raise exception 'QR attendance requires GPS inside an active geofence for the employee branch';
  end if;

  return new;
end;
$$;

drop trigger if exists attendance_events_enforce_qr_geofence on public.attendance_events;
create trigger attendance_events_enforce_qr_geofence
before insert on public.attendance_events
for each row execute function public.enforce_qr_geofence();

revoke all on function public.enforce_qr_geofence() from public, anon, authenticated;

do $$
begin
  if exists (
    select 1
    from public.geofences
    where latitude not between -90 and 90
       or longitude not between -180 and 180
  ) then
    raise exception 'Invalid geofence coordinates exist; correct them before applying QR/face remediation';
  end if;
end;
$$;

alter table public.geofences
  drop constraint if exists geofences_coordinates_check;
alter table public.geofences
  add constraint geofences_coordinates_check
  check (latitude between -90 and 90 and longitude between -180 and 180);

create or replace function public.validate_geofence_tenant_branch()
returns trigger
language plpgsql
security definer
set search_path = public, pg_temp
as $$
begin
  if new.branch_id is not null and not exists (
    select 1
    from public.company_branches b
    where b.id = new.branch_id
      and b.company_id = new.company_id
  ) then
    raise exception 'Geofence branch must belong to the same company';
  end if;
  return new;
end;
$$;

drop trigger if exists geofences_validate_tenant_branch on public.geofences;
create trigger geofences_validate_tenant_branch
before insert or update of company_id, branch_id on public.geofences
for each row execute function public.validate_geofence_tenant_branch();

revoke all on function public.validate_geofence_tenant_branch() from public, anon, authenticated;

grant select, insert, update, delete on public.geofences to authenticated;
revoke all on public.geofences from anon;

drop policy if exists geofences_admin_insert on public.geofences;
create policy geofences_admin_insert on public.geofences
for insert to authenticated
with check (public.has_company_role(company_id, array['COMPANY_ADMIN']::public.company_role[]));

drop policy if exists geofences_admin_update on public.geofences;
create policy geofences_admin_update on public.geofences
for update to authenticated
using (public.has_company_role(company_id, array['COMPANY_ADMIN']::public.company_role[]))
with check (public.has_company_role(company_id, array['COMPANY_ADMIN']::public.company_role[]));

drop policy if exists geofences_admin_delete on public.geofences;
create policy geofences_admin_delete on public.geofences
for delete to authenticated
using (public.has_company_role(company_id, array['COMPANY_ADMIN']::public.company_role[]));

create or replace function public.audit_geofence_change()
returns trigger
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_company_id uuid;
  v_geofence_id uuid;
  v_action text;
  v_before jsonb;
  v_after jsonb;
begin
  if tg_op = 'DELETE' then
    v_company_id := old.company_id;
    v_geofence_id := old.id;
    v_action := 'DELETE_GEOFENCE';
    v_before := to_jsonb(old);
  elsif tg_op = 'UPDATE' then
    v_company_id := new.company_id;
    v_geofence_id := new.id;
    v_action := 'UPDATE_GEOFENCE';
    v_before := to_jsonb(old);
    v_after := to_jsonb(new);
  else
    v_company_id := new.company_id;
    v_geofence_id := new.id;
    v_action := 'CREATE_GEOFENCE';
    v_after := to_jsonb(new);
  end if;

  insert into public.audit_logs (
    company_id, actor_id, action, entity_type, entity_id, before_state, after_state
  ) values (
    v_company_id, auth.uid(), v_action, 'geofence', v_geofence_id, v_before, v_after
  );

  if tg_op = 'DELETE' then return old; end if;
  return new;
end;
$$;

drop trigger if exists geofences_audit_changes on public.geofences;
create trigger geofences_audit_changes
after insert or update or delete on public.geofences
for each row execute function public.audit_geofence_change();

revoke all on function public.audit_geofence_change() from public, anon, authenticated;

create or replace function public.revoke_biometric_enrollment_on_deactivation()
returns trigger
language plpgsql
security definer
set search_path = public, pg_temp
as $$
begin
  if old.employment_status = 'ACTIVE' and new.employment_status <> 'ACTIVE' then
    new.biometric_consent_revoked_at := coalesce(new.biometric_consent_revoked_at, now());
    new.biometric_enrollment_status := case
      when new.biometric_subject_id is null then 'NOT_ENROLLED'
      else 'REVOKED'
    end;
    new.biometric_deletion_pending := new.biometric_subject_id is not null;
  end if;
  return new;
end;
$$;

drop trigger if exists employees_revoke_biometric_on_deactivation on public.employees;
create trigger employees_revoke_biometric_on_deactivation
before update of employment_status on public.employees
for each row execute function public.revoke_biometric_enrollment_on_deactivation();

revoke all on function public.revoke_biometric_enrollment_on_deactivation() from public, anon, authenticated;

notify pgrst, 'reload schema';

-- <<< END MIGRATION: 20261130000400_qr_face_remediation.sql

-- >>> BEGIN MIGRATION: 20261130000500_attendance_read_permission_remediation.sql
-- Restore direct authenticated reads while preserving the existing RLS policies.
-- These tables are read by Company Admin team attendance and QR timezone screens.

revoke all on table public.attendance_verifications from anon, public;
revoke all on table public.company_settings from anon, public;

grant select on table public.attendance_verifications to authenticated;
grant select on table public.company_settings to authenticated;

-- <<< END MIGRATION: 20261130000500_attendance_read_permission_remediation.sql

-- >>> BEGIN MIGRATION: 20261130000600_attendance_attempts.sql
create unique index if not exists employees_id_company_unique_idx
  on public.employees(id, company_id);

create unique index if not exists qr_tokens_id_company_unique_idx
  on public.qr_tokens(id, company_id);

create unique index if not exists attendance_records_id_company_unique_idx
  on public.attendance_records(id, company_id);

create table public.attendance_attempts (
  id uuid primary key default gen_random_uuid(),
  company_id uuid not null references public.companies(id) on delete cascade,
  employee_id uuid not null,
  user_id uuid not null references auth.users(id) on delete cascade,
  event_type text not null check (event_type in ('CHECK_IN', 'CHECK_OUT')),
  idempotency_key text not null,
  qr_token_id uuid,
  latitude double precision,
  longitude double precision,
  state text not null default 'STARTED'
    check (state in ('STARTED', 'VERIFYING', 'VERIFIED', 'REJECTED', 'FINALIZED', 'EXPIRED')),
  created_at timestamptz not null default now(),
  expires_at timestamptz not null,
  verified_at timestamptz,
  finalized_at timestamptz,
  unique (company_id, idempotency_key),
  unique (id, company_id),
  constraint attendance_attempts_employee_company_fkey
    foreign key (employee_id, company_id)
    references public.employees(id, company_id) on delete cascade,
  constraint attendance_attempts_qr_company_fkey
    foreign key (qr_token_id, company_id)
    references public.qr_tokens(id, company_id) on delete restrict,
  constraint attendance_attempts_gps_check check (
    (latitude is null and longitude is null)
    or (
      latitude between -90 and 90
      and longitude between -180 and 180
    )
  ),
  constraint attendance_attempts_expiry_check check (expires_at > created_at),
  constraint attendance_attempts_finalized_state_check check (
    (state = 'FINALIZED') = (finalized_at is not null)
  )
);

create index attendance_attempts_employee_created_idx
  on public.attendance_attempts(company_id, employee_id, created_at desc);
create index attendance_attempts_expiry_idx
  on public.attendance_attempts(state, expires_at)
  where state in ('STARTED', 'VERIFYING', 'VERIFIED');

alter table public.attendance_photos
  add column employee_id uuid,
  add column attendance_attempt_id uuid;

update public.attendance_photos photo
set employee_id = record.employee_id
from public.attendance_records record
where record.id = photo.attendance_record_id
  and record.company_id = photo.company_id;

alter table public.attendance_photos
  alter column attendance_record_id drop not null,
  alter column employee_id set not null,
  add constraint attendance_photos_employee_company_fkey
    foreign key (employee_id, company_id)
    references public.employees(id, company_id) on delete cascade,
  add constraint attendance_photos_attempt_company_fkey
    foreign key (attendance_attempt_id, company_id)
    references public.attendance_attempts(id, company_id) on delete restrict,
  add constraint attendance_photos_record_company_fkey
    foreign key (attendance_record_id, company_id)
    references public.attendance_records(id, company_id) on delete cascade,
  add constraint attendance_photos_record_or_attempt_check
    check (attendance_record_id is not null or attendance_attempt_id is not null);

create unique index attendance_photos_attempt_unique_idx
  on public.attendance_photos(attendance_attempt_id)
  where attendance_attempt_id is not null;

alter table public.attendance_verifications
  add column employee_id uuid,
  add column attendance_attempt_id uuid,
  add column identity_verified boolean,
  add column minimum_confidence_used numeric,
  add column challenge_id text;

update public.attendance_verifications verification
set employee_id = record.employee_id
from public.attendance_records record
where record.id = verification.attendance_record_id
  and record.company_id = verification.company_id;

alter table public.attendance_verifications
  alter column attendance_record_id drop not null,
  alter column employee_id set not null,
  add constraint attendance_verifications_employee_company_fkey
    foreign key (employee_id, company_id)
    references public.employees(id, company_id) on delete cascade,
  add constraint attendance_verifications_attempt_company_fkey
    foreign key (attendance_attempt_id, company_id)
    references public.attendance_attempts(id, company_id) on delete restrict,
  add constraint attendance_verifications_record_company_fkey
    foreign key (attendance_record_id, company_id)
    references public.attendance_records(id, company_id) on delete cascade,
  add constraint attendance_verifications_record_or_attempt_check
    check (attendance_record_id is not null or attendance_attempt_id is not null),
  add constraint attendance_verifications_confidence_check
    check (confidence is null or confidence between 0 and 1),
  add constraint attendance_verifications_minimum_confidence_check
    check (minimum_confidence_used is null or minimum_confidence_used between 0 and 1);

alter table public.attendance_verifications
  drop constraint if exists attendance_verifications_photo_id_fkey;
alter table public.attendance_verifications
  add constraint attendance_verifications_photo_id_fkey
    foreign key (photo_id) references public.attendance_photos(id) on delete set null;

create unique index attendance_verifications_attempt_unique_idx
  on public.attendance_verifications(attendance_attempt_id)
  where attendance_attempt_id is not null;

alter table public.attendance_events
  add column attendance_attempt_id uuid,
  add column verification_id uuid,
  add constraint attendance_events_attempt_company_fkey
    foreign key (attendance_attempt_id, company_id)
    references public.attendance_attempts(id, company_id) on delete restrict,
  add constraint attendance_events_verification_fkey
    foreign key (verification_id) references public.attendance_verifications(id) on delete restrict,
  add constraint attendance_events_attempt_verification_check
    check ((attendance_attempt_id is null) = (verification_id is null));

create unique index attendance_events_attempt_unique_idx
  on public.attendance_events(attendance_attempt_id)
  where attendance_attempt_id is not null;

create or replace function public.validate_attendance_evidence_tenant()
returns trigger
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_new jsonb;
  v_record_employee_id uuid;
  v_attempt_employee_id uuid;
  v_attempt_user_id uuid;
  v_photo record;
  v_company_id uuid;
  v_employee_id uuid;
  v_record_id uuid;
  v_attempt_id uuid;
  v_photo_id uuid;
begin
  v_new := to_jsonb(new);
  v_company_id := nullif(v_new->>'company_id', '')::uuid;
  v_employee_id := nullif(v_new->>'employee_id', '')::uuid;
  v_record_id := nullif(v_new->>'attendance_record_id', '')::uuid;
  v_attempt_id := nullif(v_new->>'attendance_attempt_id', '')::uuid;
  v_photo_id := nullif(v_new->>'photo_id', '')::uuid;

  if v_record_id is not null then
    select employee_id into v_record_employee_id
    from public.attendance_records
    where id = v_record_id
      and company_id = v_company_id;
    if not found or v_record_employee_id <> v_employee_id then
      raise exception 'Attendance evidence record does not match its company and employee';
    end if;
  end if;

  if v_attempt_id is not null then
    select employee_id, user_id
    into v_attempt_employee_id, v_attempt_user_id
    from public.attendance_attempts
    where id = v_attempt_id
      and company_id = v_company_id;
    if not found or v_attempt_employee_id <> v_employee_id then
      raise exception 'Attendance evidence attempt does not match its company and employee';
    end if;
  end if;

  if tg_table_name = 'attendance_verifications' and v_photo_id is not null then
    select company_id, employee_id, attendance_record_id, attendance_attempt_id
    into v_photo
    from public.attendance_photos
    where id = v_photo_id;
    if not found
       or v_photo.company_id <> v_company_id
       or v_photo.employee_id <> v_employee_id
       or v_photo.attendance_attempt_id is distinct from v_attempt_id
       or (v_record_id is not null
           and v_photo.attendance_record_id is distinct from v_record_id) then
      raise exception 'Verification photo does not match its attendance evidence';
    end if;
  end if;
  return new;
end;
$$;

create trigger attendance_photos_validate_tenant
before insert or update on public.attendance_photos
for each row execute function public.validate_attendance_evidence_tenant();

create trigger attendance_verifications_validate_tenant
before insert or update on public.attendance_verifications
for each row execute function public.validate_attendance_evidence_tenant();

create or replace function public.enforce_attempt_attendance_event()
returns trigger
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_attempt public.attendance_attempts%rowtype;
  v_verification public.attendance_verifications%rowtype;
begin
  if new.event_type not in ('CHECK_IN', 'CHECK_OUT') then
    return new;
  end if;
  if new.attendance_attempt_id is null or new.verification_id is null then
    raise exception 'Check-in and check-out require a finalized face-verified attendance attempt';
  end if;

  select * into v_attempt
  from public.attendance_attempts
  where id = new.attendance_attempt_id
    and company_id = new.company_id
  for update;
  if not found
     or v_attempt.employee_id <> new.employee_id
     or v_attempt.event_type <> new.event_type
     or v_attempt.idempotency_key <> new.idempotency_key
     or new.occurred_at <> v_attempt.created_at
     or new.latitude is distinct from v_attempt.latitude
     or new.longitude is distinct from v_attempt.longitude
     or v_attempt.state <> 'VERIFIED'
     or v_attempt.expires_at <= now() then
    raise exception 'Attendance attempt is invalid or not face verified';
  end if;

  select * into v_verification
  from public.attendance_verifications
  where id = new.verification_id
    and company_id = new.company_id
    and employee_id = new.employee_id
    and attendance_attempt_id = new.attendance_attempt_id
    and verification_status = 'VERIFIED'
  for update;
  if not found
     or v_verification.photo_id is null
     or v_verification.identity_verified is distinct from true
     or v_verification.liveness_verified is distinct from true
     or v_verification.confidence is null
     or v_verification.minimum_confidence_used is null
     or v_verification.confidence < v_verification.minimum_confidence_used
     or v_verification.provider_subject_id is null
     or v_verification.challenge_id is null then
    raise exception 'Attendance event verification evidence is incomplete';
  end if;
  return new;
end;
$$;

create trigger attendance_events_require_verified_attempt
before insert on public.attendance_events
for each row execute function public.enforce_attempt_attendance_event();

alter table public.attendance_attempts enable row level security;
alter table public.attendance_attempts force row level security;
revoke all on public.attendance_attempts from public, anon, authenticated;
grant select on public.attendance_attempts to authenticated;
grant select, insert, update, delete on public.attendance_attempts to service_role;

create policy attendance_attempts_scoped_select
on public.attendance_attempts
for select to authenticated
using (
  public.has_company_access(company_id)
  and (
    user_id = auth.uid()
    or public.has_company_role(company_id, array['COMPANY_ADMIN', 'MANAGER']::public.company_role[])
  )
);

revoke insert, update, delete on public.attendance_photos, public.attendance_verifications
  from public, anon, authenticated;
grant select, insert, update, delete on public.attendance_photos, public.attendance_verifications
  to service_role;

drop policy if exists attendance_photos_owner_select on public.attendance_photos;
drop policy if exists attendance_photos_scoped_select on public.attendance_photos;
create policy attendance_photos_attempt_scoped_select
on public.attendance_photos
for select to authenticated
using (
  public.has_company_access(company_id)
  and (
    exists (
      select 1 from public.employees employee
      where employee.id = attendance_photos.employee_id
        and employee.company_id = attendance_photos.company_id
        and employee.user_id = auth.uid()
        and employee.employment_status = 'ACTIVE'
    )
    or public.has_company_role(company_id, array['COMPANY_ADMIN', 'MANAGER']::public.company_role[])
  )
);

drop policy if exists attendance_verifications_owner_select on public.attendance_verifications;
drop policy if exists attendance_verifications_scoped_select on public.attendance_verifications;
create policy attendance_verifications_attempt_scoped_select
on public.attendance_verifications
for select to authenticated
using (
  public.has_company_access(company_id)
  and (
    exists (
      select 1 from public.employees employee
      where employee.id = attendance_verifications.employee_id
        and employee.company_id = attendance_verifications.company_id
        and employee.user_id = auth.uid()
        and employee.employment_status = 'ACTIVE'
    )
    or public.has_company_role(company_id, array['COMPANY_ADMIN', 'MANAGER']::public.company_role[])
  )
);

drop policy if exists attendance_verifications_insert_owner on storage.objects;
create policy attendance_verifications_insert_owner on storage.objects
for insert to authenticated
with check (
  bucket_id = 'attendance-verifications'
  and (
    (
      name ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\.jpg$'
      and exists (
        select 1
        from public.attendance_attempts attempt
        join public.employees employee
          on employee.id = attempt.employee_id
         and employee.company_id = attempt.company_id
        where attempt.id::text = split_part(name, '/', 2)
          and attempt.company_id::text = split_part(name, '/', 1)
          and attempt.user_id = auth.uid()
          and attempt.state in ('STARTED', 'VERIFYING')
          and attempt.expires_at > now()
          and employee.user_id = auth.uid()
          and employee.employment_status = 'ACTIVE'
          and public.has_company_access(attempt.company_id)
      )
    )
    or (
      name ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\.jpg$'
      and exists (
        select 1
        from public.attendance_records record
        join public.employees employee on employee.id = record.employee_id
        where record.id::text = split_part(name, '/', 2)
          and record.company_id::text = split_part(name, '/', 1)
          and employee.user_id = auth.uid()
          and employee.employment_status = 'ACTIVE'
          and public.has_company_access(record.company_id)
      )
    )
  )
);

drop policy if exists attendance_verifications_select_owner on storage.objects;
create policy attendance_verifications_select_owner on storage.objects
for select to authenticated
using (
  bucket_id = 'attendance-verifications'
  and exists (
    select 1
    from public.attendance_photos photo
    where photo.storage_path = name
      and public.has_company_access(photo.company_id)
      and (
        exists (
          select 1 from public.employees employee
          where employee.id = photo.employee_id
            and employee.company_id = photo.company_id
            and employee.user_id = auth.uid()
            and employee.employment_status = 'ACTIVE'
        )
        or public.has_company_role(photo.company_id, array['COMPANY_ADMIN', 'MANAGER']::public.company_role[])
      )
  )
);

drop policy if exists attendance_verifications_delete_owner on storage.objects;
create policy attendance_verifications_delete_owner on storage.objects
for delete to authenticated
using (
  bucket_id = 'attendance-verifications'
  and exists (
    select 1
    from public.attendance_photos photo
    where photo.storage_path = name
      and public.has_company_access(photo.company_id)
      and (
        exists (
          select 1 from public.employees employee
          where employee.id = photo.employee_id
            and employee.company_id = photo.company_id
            and employee.user_id = auth.uid()
            and employee.employment_status = 'ACTIVE'
        )
        or public.has_company_role(photo.company_id, array['COMPANY_ADMIN', 'MANAGER']::public.company_role[])
      )
  )
);

revoke all on function public.validate_attendance_evidence_tenant() from public, anon, authenticated;
revoke all on function public.enforce_attempt_attendance_event() from public, anon, authenticated;

-- <<< END MIGRATION: 20261130000600_attendance_attempts.sql

-- >>> BEGIN MIGRATION: 20261130000700_mandatory_face_attendance.sql
create or replace function public.begin_attendance_attempt(
  p_company_id uuid,
  p_event_type text,
  p_idempotency_key text,
  p_latitude double precision,
  p_longitude double precision,
  p_qr_token text
)
returns uuid
language plpgsql
security definer
set search_path = public, extensions, pg_temp
as $$
declare
  v_now timestamptz := clock_timestamp();
  v_employee public.employees%rowtype;
  v_qr public.qr_tokens%rowtype;
  v_existing public.attendance_attempts%rowtype;
  v_record public.attendance_records%rowtype;
  v_attempt_id uuid;
  v_qr_id uuid;
  v_timezone text;
  v_today date;
  v_remote_allowed boolean := false;
  v_inside_geofence boolean := false;
  v_has_active_geofence boolean := false;
begin
  if auth.uid() is null then
    raise exception 'Authentication required';
  end if;
  if p_event_type is null or p_event_type not in ('CHECK_IN', 'CHECK_OUT') then
    raise exception 'Only CHECK_IN and CHECK_OUT can begin a face-verified attempt';
  end if;
  if p_idempotency_key is null
     or char_length(btrim(p_idempotency_key)) < 16
     or char_length(btrim(p_idempotency_key)) > 200 then
    raise exception 'A valid idempotency key is required';
  end if;
  if (p_latitude is null) <> (p_longitude is null)
     or p_latitude is not null and (p_latitude < -90 or p_latitude > 90)
     or p_longitude is not null and (p_longitude < -180 or p_longitude > 180) then
    raise exception 'Invalid GPS coordinates';
  end if;
  if not exists (
    select 1
    from public.companies company
    join public.company_members member on member.company_id = company.id
    where company.id = p_company_id
      and company.status = 'ACTIVE'
      and member.user_id = auth.uid()
      and member.is_active
  ) then
    raise exception 'Active company membership is required';
  end if;

  perform pg_advisory_xact_lock(
    hashtextextended(p_company_id::text || ':' || btrim(p_idempotency_key), 0)
  );

  select *
  into v_employee
  from public.employees
  where company_id = p_company_id
    and user_id = auth.uid()
    and employment_status = 'ACTIVE'
  for update;
  if not found then
    raise exception 'No active employee profile is linked to this account';
  end if;
  if v_employee.branch_id is not null and not exists (
    select 1 from public.company_branches branch
    where branch.id = v_employee.branch_id
      and branch.company_id = p_company_id
      and branch.is_active
  ) then
    raise exception 'Employee branch is not active';
  end if;

  if nullif(btrim(coalesce(p_qr_token, '')), '') is not null then
    select *
    into v_qr
    from public.qr_tokens
    where company_id = p_company_id
      and token_hash = encode(digest(btrim(p_qr_token), 'sha256'), 'hex')
    for update;
    if not found then
      raise exception 'Invalid QR attendance token';
    end if;
    if v_qr.status <> 'ACTIVE' or v_qr.revoked_at is not null then
      raise exception 'QR attendance token is revoked or inactive';
    end if;
    if v_qr.expires_at <= v_now or v_qr.valid_from > v_now then
      raise exception 'QR attendance token is not currently valid';
    end if;
    if v_qr.max_uses is not null and v_qr.use_count >= v_qr.max_uses then
      raise exception 'QR attendance token usage limit reached';
    end if;
    if v_qr.attendance_mode <> 'BOTH' and v_qr.attendance_mode <> p_event_type then
      raise exception 'QR attendance token does not allow this event';
    end if;
    if v_qr.branch_id is not null and (
      v_employee.branch_id is distinct from v_qr.branch_id
      or not exists (
        select 1 from public.company_branches branch
        where branch.id = v_qr.branch_id
          and branch.company_id = p_company_id
          and branch.is_active
      )
    ) then
      raise exception 'Employee does not belong to the active QR branch';
    end if;
    v_qr_id := v_qr.id;

    if p_latitude is null or p_longitude is null then
      raise exception 'QR attendance requires GPS coordinates inside an active geofence';
    end if;
    if not exists (
      select 1
      from public.geofences fence
      where fence.company_id = p_company_id
        and fence.is_active
        and (
          (v_qr.branch_id is not null and fence.branch_id = v_qr.branch_id)
          or (
            v_qr.branch_id is null
            and (fence.branch_id is null or fence.branch_id = v_employee.branch_id)
          )
        )
        and (
          fence.branch_id is null
          or exists (
            select 1 from public.company_branches branch
            where branch.id = fence.branch_id
              and branch.company_id = p_company_id
              and branch.is_active
          )
        )
        and 6371000 * 2 * asin(sqrt(
          sin(radians(p_latitude - fence.latitude) / 2)^2 +
          cos(radians(fence.latitude)) * cos(radians(p_latitude)) *
          sin(radians(p_longitude - fence.longitude) / 2)^2
        )) <= fence.radius_meters
    ) then
      raise exception 'QR attendance requires GPS inside a matching active company/site geofence';
    end if;
  end if;

  select attempt.*
  into v_existing
  from public.attendance_attempts attempt
  where attempt.company_id = p_company_id
    and attempt.idempotency_key = btrim(p_idempotency_key)
  for update;
  if found then
    if v_existing.user_id <> auth.uid()
       or v_existing.employee_id <> v_employee.id
       or v_existing.event_type <> p_event_type
       or v_existing.qr_token_id is distinct from v_qr_id
       or v_existing.latitude is distinct from p_latitude
       or v_existing.longitude is distinct from p_longitude then
      raise exception 'Idempotency key was already used with different attendance data';
    end if;
    if v_existing.expires_at <= v_now or v_existing.state in ('REJECTED', 'EXPIRED') then
      raise exception 'This attendance attempt expired or was rejected; start a new attempt';
    end if;
    return v_existing.id;
  end if;

  if exists (
    select 1 from public.attendance_events event
    where event.company_id = p_company_id
      and event.idempotency_key = btrim(p_idempotency_key)
  ) then
    raise exception 'Idempotency key was already used by an attendance event';
  end if;

  select coalesce(nullif(settings.timezone, ''), 'UTC'),
         coalesce(settings.remote_attendance_enabled, false)
  into v_timezone, v_remote_allowed
  from public.company_settings settings
  where settings.company_id = p_company_id;
  v_timezone := coalesce(v_timezone, 'UTC');
  v_today := (v_now at time zone v_timezone)::date;

  select *
  into v_record
  from public.attendance_records
  where company_id = p_company_id
    and employee_id = v_employee.id
    and attendance_date = v_today
  for update;

  if p_event_type = 'CHECK_IN' then
    if found and v_record.check_in_at is not null then
      raise exception 'Duplicate check-in';
    end if;
  else
    if not found or v_record.check_in_at is null then
      raise exception 'Check-out requires a preceding check-in';
    end if;
    if v_record.check_out_at is not null then
      raise exception 'Duplicate check-out';
    end if;
    if exists (
      select 1 from public.attendance_breaks
      where attendance_record_id = v_record.id and ended_at is null
    ) then
      raise exception 'Check-out is not allowed while a break is active';
    end if;
  end if;

  if v_qr_id is null then
    select exists (
      select 1 from public.geofences fence
      where fence.company_id = p_company_id and fence.is_active
    ) into v_has_active_geofence;
    if p_latitude is not null and p_longitude is not null then
      select exists (
        select 1
        from public.geofences fence
        where fence.company_id = p_company_id
          and fence.is_active
          and 6371000 * 2 * asin(sqrt(
            sin(radians(p_latitude - fence.latitude) / 2)^2 +
            cos(radians(fence.latitude)) * cos(radians(p_latitude)) *
            sin(radians(p_longitude - fence.longitude) / 2)^2
          )) <= fence.radius_meters
      ) into v_inside_geofence;
    end if;
    if v_has_active_geofence and not v_remote_allowed and not v_inside_geofence then
      raise exception 'Attendance requires an active geofence or remote attendance permission';
    end if;
  end if;

  insert into public.attendance_attempts (
    company_id, employee_id, user_id, event_type, idempotency_key,
    qr_token_id, latitude, longitude, created_at, expires_at
  ) values (
    p_company_id, v_employee.id, auth.uid(), p_event_type,
    btrim(p_idempotency_key), v_qr_id, p_latitude, p_longitude,
    v_now, v_now + interval '10 minutes'
  )
  returning id into v_attempt_id;

  insert into public.audit_logs (
    company_id, actor_id, action, entity_type, entity_id, after_state
  ) values (
    p_company_id, auth.uid(), 'BEGIN_ATTENDANCE_ATTEMPT',
    'attendance_attempt', v_attempt_id,
    jsonb_build_object(
      'employee_id', v_employee.id,
      'event_type', p_event_type,
      'qr_token_id', v_qr_id,
      'expires_at', v_now + interval '10 minutes'
    )
  );
  return v_attempt_id;
end;
$$;

drop function public.record_attendance_biometric(uuid, uuid, text, boolean);

create function public.record_attendance_biometric(
  p_company_id uuid,
  p_attendance_attempt_id uuid,
  p_storage_path text,
  p_consent boolean
)
returns uuid
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_attempt public.attendance_attempts%rowtype;
  v_employee public.employees%rowtype;
  v_retention_days integer;
  v_photo_id uuid;
  v_verification_id uuid;
begin
  if auth.uid() is null or p_consent is distinct from true then
    raise exception 'Authentication and explicit attendance selfie consent are required';
  end if;
  if p_storage_path is null or p_storage_path !~* (
    '^' || p_company_id::text || '/' || p_attendance_attempt_id::text ||
    '/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\.jpg$'
  ) then
    raise exception 'Verification image path is invalid';
  end if;

  select *
  into v_attempt
  from public.attendance_attempts
  where id = p_attendance_attempt_id
    and company_id = p_company_id
    and user_id = auth.uid()
    and state = 'STARTED'
    and expires_at > now()
  for update;
  if not found then
    raise exception 'An active attendance attempt is required';
  end if;
  if not exists (
    select 1
    from public.company_members member
    join public.companies company on company.id = member.company_id
    where member.company_id = p_company_id
      and member.user_id = auth.uid()
      and member.is_active
      and company.status = 'ACTIVE'
  ) then
    raise exception 'Active company membership is required';
  end if;

  select *
  into v_employee
  from public.employees
  where id = v_attempt.employee_id
    and company_id = p_company_id
    and user_id = auth.uid()
    and employment_status = 'ACTIVE'
    and biometric_enrollment_status = 'ACTIVE'
    and biometric_consent_at is not null
    and biometric_consent_revoked_at is null
    and biometric_deletion_pending = false
    and biometric_subject_id is not null
  for update;
  if not found then
    raise exception 'Active employee biometric enrollment and consent are required';
  end if;
  if not exists (
    select 1 from storage.objects
    where bucket_id = 'attendance-verifications'
      and name = p_storage_path
  ) then
    raise exception 'Verification image was not uploaded to this attendance attempt';
  end if;

  select least(greatest(coalesce(settings.biometric_retention_days, 30), 1), 365)
  into v_retention_days
  from public.company_settings settings
  where settings.company_id = p_company_id;
  v_retention_days := coalesce(v_retention_days, 30);

  insert into public.attendance_photos (
    company_id, employee_id, attendance_attempt_id, storage_path,
    consent_at, retained_until
  ) values (
    p_company_id, v_employee.id, p_attendance_attempt_id, p_storage_path,
    now(), now() + make_interval(days => v_retention_days)
  ) returning id into v_photo_id;

  insert into public.attendance_verifications (
    company_id, employee_id, attendance_attempt_id, photo_id, provider,
    verification_status, confidence, liveness_verified, verified_at, provider_subject_id
  ) values (
    p_company_id, v_employee.id, p_attendance_attempt_id, v_photo_id,
    'CONFIGURED_PROVIDER', 'PENDING', null, false, null,
    v_employee.biometric_subject_id
  ) returning id into v_verification_id;

  update public.attendance_attempts
  set state = 'VERIFYING'
  where id = p_attendance_attempt_id
    and company_id = p_company_id;

  insert into public.audit_logs (
    company_id, actor_id, action, entity_type, entity_id, after_state
  ) values (
    p_company_id, auth.uid(), 'SUBMIT_ATTENDANCE_ATTEMPT_SELFIE',
    'attendance_attempt', p_attendance_attempt_id,
    jsonb_build_object(
      'photo_id', v_photo_id,
      'verification_id', v_verification_id,
      'retention_days', v_retention_days
    )
  );
  return v_verification_id;
end;
$$;

create or replace function public.complete_attendance_attempt_verification(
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

  select * into v_attempt
  from public.attendance_attempts
  where id = p_attempt_id
  for update;
  if not found or v_attempt.state not in ('VERIFYING', 'REJECTED') then
    raise exception 'Attendance attempt is not awaiting verification';
  end if;
  select * into v_verification
  from public.attendance_verifications
  where id = p_verification_id
    and attendance_attempt_id = v_attempt.id
    and company_id = v_attempt.company_id
  for update;
  if not found then
    raise exception 'Verification does not belong to this attendance attempt';
  end if;
  select * into v_employee
  from public.employees
  where id = v_attempt.employee_id
    and company_id = v_attempt.company_id;
  if not found then
    raise exception 'Attendance employee no longer exists';
  end if;
  if v_attempt.expires_at <= now() then
    v_status := 'UNAVAILABLE';
  end if;
  if v_status = 'VERIFIED' and (
    v_employee.user_id <> v_attempt.user_id
    or v_employee.employment_status <> 'ACTIVE'
    or v_employee.biometric_enrollment_status <> 'ACTIVE'
    or v_employee.biometric_consent_at is null
    or v_employee.biometric_consent_revoked_at is not null
    or v_employee.biometric_deletion_pending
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
    v_attempt.company_id, v_attempt.user_id, 'ATTENDANCE_ATTEMPT_FACE_' || v_status,
    'attendance_attempt', v_attempt.id,
    jsonb_build_object(
      'verification_id', v_verification.id,
      'verification_status', v_status,
      'provider_request_id', p_provider_request_id,
      'confidence', p_confidence,
      'minimum_confidence_used', p_minimum_confidence,
      'identity_verified', p_identity_verified,
      'liveness_verified', p_liveness_verified
    )
  );
  return v_status;
end;
$$;

create or replace function public.finalize_attendance_attempt(p_attempt_id uuid)
returns uuid
language plpgsql
security definer
set search_path = public, extensions, pg_temp
as $$
declare
  v_now timestamptz := clock_timestamp();
  v_attempt public.attendance_attempts%rowtype;
  v_employee public.employees%rowtype;
  v_verification public.attendance_verifications%rowtype;
  v_photo public.attendance_photos%rowtype;
  v_qr public.qr_tokens%rowtype;
  v_record public.attendance_records%rowtype;
  v_event_id uuid;
  v_timezone text;
  v_today date;
  v_remote_allowed boolean := false;
  v_has_active_geofence boolean := false;
  v_inside_geofence boolean := false;
  v_checkin_verified boolean := false;
begin
  if auth.uid() is null then
    raise exception 'Authentication required';
  end if;

  select * into v_attempt
  from public.attendance_attempts
  where id = p_attempt_id
  for update;
  if not found or v_attempt.user_id <> auth.uid() then
    raise exception 'Attendance attempt was not found for this user';
  end if;
  if v_attempt.state = 'FINALIZED' then
    select id into v_event_id
    from public.attendance_events
    where attendance_attempt_id = v_attempt.id
      and company_id = v_attempt.company_id;
    if v_event_id is null then
      raise exception 'Finalized attendance attempt has no linked event';
    end if;
    return v_event_id;
  end if;
  if v_attempt.expires_at <= v_now then
    update public.attendance_attempts
    set state = 'EXPIRED'
    where id = v_attempt.id
      and state <> 'FINALIZED';
    insert into public.audit_logs (
      company_id, actor_id, action, entity_type, entity_id, after_state
    ) values (
      v_attempt.company_id, auth.uid(), 'EXPIRE_ATTENDANCE_ATTEMPT',
      'attendance_attempt', v_attempt.id, jsonb_build_object('expired_at', v_now)
    );
    return null;
  end if;
  if v_attempt.state <> 'VERIFIED' or v_attempt.verified_at is null then
    raise exception 'A successful face identity and liveness verification is required';
  end if;
  if not exists (
    select 1
    from public.companies company
    join public.company_members member on member.company_id = company.id
    where company.id = v_attempt.company_id
      and company.status = 'ACTIVE'
      and member.user_id = auth.uid()
      and member.is_active
  ) then
    raise exception 'Active company membership is required';
  end if;

  select * into v_employee
  from public.employees
  where id = v_attempt.employee_id
    and company_id = v_attempt.company_id
    and user_id = auth.uid()
    and employment_status = 'ACTIVE'
  for update;
  if not found then
    raise exception 'Active employee profile is required';
  end if;
  if v_employee.branch_id is not null and not exists (
    select 1 from public.company_branches branch
    where branch.id = v_employee.branch_id
      and branch.company_id = v_attempt.company_id
      and branch.is_active
  ) then
    raise exception 'Employee branch is not active';
  end if;
  if v_employee.biometric_enrollment_status <> 'ACTIVE'
     or v_employee.biometric_consent_at is null
     or v_employee.biometric_consent_revoked_at is not null
     or v_employee.biometric_deletion_pending
     or v_employee.biometric_subject_id is null then
    raise exception 'Fresh active biometric consent and enrollment are required';
  end if;

  select * into v_verification
  from public.attendance_verifications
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
     or v_verification.minimum_confidence_used not between 0 and 1
     or v_verification.confidence < v_verification.minimum_confidence_used
     or v_verification.challenge_id is null
     or v_verification.provider_request_id is null
     or coalesce((v_verification.provider_payload->>'verified')::boolean, false) is distinct from true
     or coalesce((v_verification.provider_payload->>'identity_verified')::boolean, false) is distinct from true
     or coalesce((v_verification.provider_payload->>'liveness_verified')::boolean, false) is distinct from true
     or v_verification.provider_payload->>'subject_id' is distinct from v_employee.biometric_subject_id
     or v_verification.provider_payload->>'challenge_id' is distinct from v_verification.challenge_id then
    raise exception 'Exact verified photo and provider evidence are required';
  end if;

  select * into v_photo
  from public.attendance_photos
  where id = v_verification.photo_id
    and attendance_attempt_id = v_attempt.id
    and company_id = v_attempt.company_id
    and employee_id = v_attempt.employee_id
    and consent_at is not null
    and retained_until > v_now
  for update;
  if not found or not exists (
    select 1 from storage.objects
    where bucket_id = 'attendance-verifications'
      and name = v_photo.storage_path
  ) then
    raise exception 'The verified attendance photo is missing or expired';
  end if;

  select coalesce(nullif(settings.timezone, ''), 'UTC'),
         coalesce(settings.remote_attendance_enabled, false)
  into v_timezone, v_remote_allowed
  from public.company_settings settings
  where settings.company_id = v_attempt.company_id;
  v_timezone := coalesce(v_timezone, 'UTC');
  v_today := (v_attempt.created_at at time zone v_timezone)::date;

  select * into v_record
  from public.attendance_records
  where company_id = v_attempt.company_id
    and employee_id = v_attempt.employee_id
    and attendance_date = v_today
  for update;

  if v_attempt.event_type = 'CHECK_IN' then
    if found and v_record.check_in_at is not null then
      raise exception 'Duplicate check-in';
    end if;
  else
    if not found or v_record.check_in_at is null then
      raise exception 'Check-out requires a preceding check-in';
    end if;
    if v_record.check_out_at is not null then
      raise exception 'Duplicate check-out';
    end if;
    if v_attempt.created_at <= v_record.check_in_at then
      raise exception 'Check-out must occur after check-in';
    end if;
    if exists (
      select 1 from public.attendance_breaks
      where attendance_record_id = v_record.id and ended_at is null
    ) then
      raise exception 'Check-out is not allowed while a break is active';
    end if;
    select exists (
      select 1
      from public.attendance_events event
      join public.attendance_verifications verification
        on verification.id = event.verification_id
      where event.company_id = v_attempt.company_id
        and event.employee_id = v_attempt.employee_id
        and event.event_type = 'CHECK_IN'
        and event.occurred_at = v_record.check_in_at
        and event.occurred_at <= v_attempt.created_at
        and verification.verification_status = 'VERIFIED'
        and verification.identity_verified
        and verification.liveness_verified
        and verification.confidence >= verification.minimum_confidence_used
    ) into v_checkin_verified;
  end if;

  if v_attempt.qr_token_id is not null then
    select * into v_qr
    from public.qr_tokens
    where id = v_attempt.qr_token_id
      and company_id = v_attempt.company_id
    for update;
    if not found
       or v_qr.status <> 'ACTIVE'
       or v_qr.revoked_at is not null
       or v_qr.valid_from > v_now
       or v_qr.expires_at <= v_now
       or (v_qr.max_uses is not null and v_qr.use_count >= v_qr.max_uses)
       or (v_qr.attendance_mode <> 'BOTH' and v_qr.attendance_mode <> v_attempt.event_type) then
      raise exception 'QR attendance token is no longer valid';
    end if;
    if v_qr.branch_id is not null and (
      v_employee.branch_id is distinct from v_qr.branch_id
      or not exists (
        select 1 from public.company_branches branch
        where branch.id = v_qr.branch_id
          and branch.company_id = v_attempt.company_id
          and branch.is_active
      )
    ) then
      raise exception 'Employee is not authorized for this active QR site';
    end if;
    if v_attempt.latitude is null or v_attempt.longitude is null
       or not exists (
         select 1
         from public.geofences fence
         where fence.company_id = v_attempt.company_id
           and fence.is_active
           and (
             (v_qr.branch_id is not null and fence.branch_id = v_qr.branch_id)
             or (
               v_qr.branch_id is null
               and (fence.branch_id is null or fence.branch_id = v_employee.branch_id)
             )
           )
           and (
             fence.branch_id is null
             or exists (
               select 1 from public.company_branches branch
               where branch.id = fence.branch_id
                 and branch.company_id = v_attempt.company_id
                 and branch.is_active
             )
           )
           and 6371000 * 2 * asin(sqrt(
             sin(radians(v_attempt.latitude - fence.latitude) / 2)^2 +
             cos(radians(fence.latitude)) * cos(radians(v_attempt.latitude)) *
             sin(radians(v_attempt.longitude - fence.longitude) / 2)^2
           )) <= fence.radius_meters
       ) then
      raise exception 'QR attendance requires GPS inside a matching active company/site geofence';
    end if;
  else
    select exists (
      select 1 from public.geofences fence
      where fence.company_id = v_attempt.company_id and fence.is_active
    ) into v_has_active_geofence;
    if v_attempt.latitude is not null and v_attempt.longitude is not null then
      select exists (
        select 1
        from public.geofences fence
        where fence.company_id = v_attempt.company_id
          and fence.is_active
          and 6371000 * 2 * asin(sqrt(
            sin(radians(v_attempt.latitude - fence.latitude) / 2)^2 +
            cos(radians(fence.latitude)) * cos(radians(v_attempt.latitude)) *
            sin(radians(v_attempt.longitude - fence.longitude) / 2)^2
          )) <= fence.radius_meters
      ) into v_inside_geofence;
    end if;
    if v_has_active_geofence and not v_remote_allowed and not v_inside_geofence then
      raise exception 'Attendance requires an active geofence or remote attendance permission';
    end if;
  end if;

  if v_attempt.qr_token_id is not null then
    update public.qr_tokens
    set use_count = use_count + 1,
        used_at = case
          when max_uses is not null and use_count + 1 >= max_uses then v_now
          else null
        end,
        status = case
          when max_uses is not null and use_count + 1 >= max_uses then 'EXPIRED'
          else status
        end,
        qr_metadata = qr_metadata || jsonb_build_object(
          'last_used_at', v_now,
          'last_used_by', auth.uid()
        )
    where id = v_qr.id;
  end if;

  perform set_config('app.attendance_attempt_id', v_attempt.id::text, true);
  if v_attempt.event_type = 'CHECK_IN' then
    insert into public.attendance_records (
      company_id, employee_id, attendance_date, status, check_in_at,
      check_in_lat, check_in_lng, verified, verification_status,
      idempotency_key, sync_status
    ) values (
      v_attempt.company_id, v_attempt.employee_id, v_today, 'PRESENT',
      v_attempt.created_at, v_attempt.latitude, v_attempt.longitude,
      true, 'VERIFIED', v_attempt.idempotency_key, 'SYNCED'
    )
    on conflict (company_id, employee_id, attendance_date)
    do update set
      check_in_at = v_attempt.created_at,
      check_in_lat = v_attempt.latitude,
      check_in_lng = v_attempt.longitude,
      verified = true,
      verification_status = 'VERIFIED',
      idempotency_key = v_attempt.idempotency_key,
      sync_status = 'SYNCED',
      updated_at = v_now
    returning * into v_record;
  else
    update public.attendance_records
    set check_out_at = v_attempt.created_at,
        check_out_lat = v_attempt.latitude,
        check_out_lng = v_attempt.longitude,
        verified = v_checkin_verified,
        verification_status = case when v_checkin_verified then 'VERIFIED' else 'UNAVAILABLE' end,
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
      'inside_geofence', v_attempt.qr_token_id is not null,
      'remote_allowed', case when v_attempt.qr_token_id is null then v_remote_allowed else false end,
      'qr_valid', v_attempt.qr_token_id is not null,
      'qr_id', v_attempt.qr_token_id,
      'verification_id', v_verification.id,
      'attempt_id', v_attempt.id
    ),
    'SYNCED', v_attempt.id, v_verification.id
  )
  returning id into v_event_id;

  update public.attendance_photos
  set attendance_record_id = v_record.id
  where id = v_photo.id
    and attendance_attempt_id = v_attempt.id;
  update public.attendance_verifications
  set attendance_record_id = v_record.id
  where id = v_verification.id
    and attendance_attempt_id = v_attempt.id;

  update public.attendance_attempts
  set state = 'FINALIZED',
      finalized_at = v_now
  where id = v_attempt.id;

  insert into public.audit_logs (
    company_id, actor_id, action, entity_type, entity_id, after_state
  ) values (
    v_attempt.company_id, auth.uid(), 'FINALIZE_ATTENDANCE_ATTEMPT',
    'attendance_attempt', v_attempt.id,
    jsonb_build_object(
      'attendance_record_id', v_record.id,
      'attendance_event_id', v_event_id,
      'verification_id', v_verification.id,
      'event_type', v_attempt.event_type,
      'qr_token_id', v_attempt.qr_token_id
    )
  );
  return v_event_id;
end;
$$;

create or replace function public.record_attendance_event(
  p_company_id uuid,
  p_event_type text,
  p_idempotency_key text,
  p_latitude double precision default null,
  p_longitude double precision default null,
  p_qr_token text default null,
  p_occurred_at timestamptz default null
)
returns uuid
language plpgsql
security definer
set search_path = public, extensions, pg_temp
as $$
declare
  v_employee public.employees%rowtype;
  v_record public.attendance_records%rowtype;
  v_event public.attendance_events%rowtype;
  v_event_id uuid;
  v_now timestamptz := clock_timestamp();
  v_occurred_at timestamptz := coalesce(p_occurred_at, clock_timestamp());
  v_today date;
  v_timezone text;
begin
  if auth.uid() is null then
    raise exception 'Authentication required';
  end if;
  if p_event_type in ('CHECK_IN', 'CHECK_OUT') then
    raise exception 'CHECK_IN and CHECK_OUT require begin_attendance_attempt, face verification, and finalization';
  end if;
  if p_event_type not in ('BREAK_START', 'BREAK_END') then
    raise exception 'Unsupported attendance event';
  end if;
  if p_idempotency_key is null or char_length(btrim(p_idempotency_key)) < 16 then
    raise exception 'A valid idempotency key is required';
  end if;
  if p_occurred_at is not null
     and (p_occurred_at < v_now - interval '24 hours'
          or p_occurred_at > v_now + interval '5 minutes') then
    raise exception 'Attendance timestamp is outside the accepted window';
  end if;
  if (p_latitude is null) <> (p_longitude is null)
     or p_latitude is not null and (p_latitude < -90 or p_latitude > 90)
     or p_longitude is not null and (p_longitude < -180 or p_longitude > 180) then
    raise exception 'Invalid GPS coordinates';
  end if;
  if not public.has_company_access(p_company_id) then
    raise exception 'No access to company';
  end if;

  select * into v_employee
  from public.employees
  where company_id = p_company_id
    and user_id = auth.uid()
    and employment_status = 'ACTIVE'
  for update;
  if not found then
    raise exception 'No active employee profile is linked to this account';
  end if;
  select * into v_event
  from public.attendance_events
  where company_id = p_company_id
    and idempotency_key = btrim(p_idempotency_key)
  for update;
  if found then
    if v_event.employee_id <> v_employee.id or v_event.event_type <> p_event_type then
      raise exception 'Idempotency key was already used for a different attendance event';
    end if;
    return v_event.id;
  end if;

  select coalesce(nullif(settings.timezone, ''), 'UTC')
  into v_timezone
  from public.company_settings settings
  where settings.company_id = p_company_id;
  v_today := (v_occurred_at at time zone coalesce(v_timezone, 'UTC'))::date;
  select * into v_record
  from public.attendance_records
  where company_id = p_company_id
    and employee_id = v_employee.id
    and attendance_date = v_today
  for update;
  if not found or v_record.check_in_at is null or v_record.check_out_at is not null then
    raise exception '% requires an active check-in session', p_event_type;
  end if;
  if v_occurred_at <= v_record.check_in_at then
    raise exception 'Break event must occur after check-in';
  end if;

  if p_event_type = 'BREAK_START' then
    if exists (
      select 1 from public.attendance_breaks
      where attendance_record_id = v_record.id and ended_at is null
    ) then
      raise exception 'An active break already exists';
    end if;
    insert into public.attendance_events (
      company_id, employee_id, event_type, occurred_at, latitude, longitude,
      idempotency_key, payload, sync_status
    ) values (
      p_company_id, v_employee.id, p_event_type, v_occurred_at, p_latitude, p_longitude,
      btrim(p_idempotency_key), jsonb_build_object('offline_break', p_occurred_at is not null), 'SYNCED'
    ) returning id into v_event_id;
    insert into public.attendance_breaks (company_id, attendance_record_id, started_at)
    values (p_company_id, v_record.id, v_occurred_at);
  else
    if not exists (
      select 1 from public.attendance_breaks
      where attendance_record_id = v_record.id and ended_at is null
    ) then
      raise exception 'BREAK_END requires an active break';
    end if;
    if v_occurred_at <= (
      select max(started_at) from public.attendance_breaks
      where attendance_record_id = v_record.id and ended_at is null
    ) then
      raise exception 'Break end must occur after break start';
    end if;
    insert into public.attendance_events (
      company_id, employee_id, event_type, occurred_at, latitude, longitude,
      idempotency_key, payload, sync_status
    ) values (
      p_company_id, v_employee.id, p_event_type, v_occurred_at, p_latitude, p_longitude,
      btrim(p_idempotency_key), jsonb_build_object('offline_break', p_occurred_at is not null), 'SYNCED'
    ) returning id into v_event_id;
    update public.attendance_breaks
    set ended_at = v_occurred_at
    where attendance_record_id = v_record.id
      and ended_at is null
      and id = (
        select id from public.attendance_breaks
        where attendance_record_id = v_record.id and ended_at is null
        order by started_at desc limit 1
      );
  end if;
  return v_event_id;
end;
$$;

create or replace function public.record_attendance_event(
  p_company_id uuid,
  p_event_type text,
  p_idempotency_key text,
  p_latitude double precision default null,
  p_longitude double precision default null,
  p_qr_token text default null
)
returns uuid
language sql
security definer
set search_path = public, extensions, pg_temp
as $$
  select public.record_attendance_event(
    p_company_id, p_event_type, p_idempotency_key, p_latitude,
    p_longitude, p_qr_token, null
  );
$$;

create or replace function public.admin_correct_attendance(
  p_company_id uuid,
  p_employee_id uuid,
  p_attendance_date date,
  p_status public.attendance_status,
  p_check_in_at timestamptz,
  p_check_out_at timestamptz,
  p_reason text
)
returns uuid
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_record public.attendance_records%rowtype;
  v_before_state jsonb;
  v_idempotency_key text;
  v_exists boolean;
begin
  if auth.uid() is null then
    raise exception 'Authentication required';
  end if;
  if not exists (
    select 1 from public.company_members
    where company_id = p_company_id
      and user_id = auth.uid()
      and role = 'COMPANY_ADMIN'
      and is_active
  ) then
    raise exception 'Company admin permission required';
  end if;
  if p_reason is null or length(trim(p_reason)) < 5 or length(trim(p_reason)) > 500 then
    raise exception 'Correction reason must be between 5 and 500 characters';
  end if;
  if p_status not in ('PRESENT', 'ABSENT', 'HALF_DAY', 'LATE', 'EARLY_DEPARTURE', 'ON_LEAVE') then
    raise exception 'Unsupported attendance status for correction';
  end if;
  if p_check_out_at is not null and p_check_in_at is null then
    raise exception 'Check-in time is required when a check-out time is set';
  end if;
  if p_check_in_at is not null and p_check_out_at is not null
     and p_check_out_at <= p_check_in_at then
    raise exception 'Check-out time must be after check-in time';
  end if;
  if p_status in ('ABSENT', 'ON_LEAVE')
     and (p_check_in_at is not null or p_check_out_at is not null) then
    raise exception 'Absent or on-leave records cannot include check-in/out times';
  end if;
  if p_status in ('PRESENT', 'HALF_DAY', 'LATE', 'EARLY_DEPARTURE')
     and p_check_in_at is null then
    raise exception 'A check-in time is required for this attendance status';
  end if;

  perform 1 from public.employees
  where id = p_employee_id and company_id = p_company_id
  for update;
  if not found then
    raise exception 'Employee does not belong to this company';
  end if;
  select * into v_record
  from public.attendance_records
  where company_id = p_company_id
    and employee_id = p_employee_id
    and attendance_date = p_attendance_date
  for update;
  v_exists := found;

  if v_exists then
    if p_check_in_at is distinct from v_record.check_in_at
       or p_check_out_at is distinct from v_record.check_out_at then
      raise exception 'Administrators cannot create or change check-in/out times; verified attendance evidence is required';
    end if;
    v_before_state := jsonb_build_object(
      'status', v_record.status,
      'check_in_at', v_record.check_in_at,
      'check_out_at', v_record.check_out_at,
      'attendance_date', v_record.attendance_date
    );
    update public.attendance_records
    set status = p_status,
        correction_requested = false,
        sync_status = 'SYNCED',
        updated_at = now()
    where id = v_record.id
    returning * into v_record;
  else
    if p_check_in_at is not null or p_check_out_at is not null then
      raise exception 'Administrators cannot create check-in/out times; verified attendance evidence is required';
    end if;
    v_idempotency_key := 'admin-correction-' || gen_random_uuid()::text;
    insert into public.attendance_records (
      company_id, employee_id, attendance_date, status,
      verified, verification_status, idempotency_key, sync_status, correction_requested
    ) values (
      p_company_id, p_employee_id, p_attendance_date, p_status,
      false, 'UNAVAILABLE', v_idempotency_key, 'SYNCED', false
    ) returning * into v_record;
  end if;

  insert into public.audit_logs (
    company_id, actor_id, action, entity_type, entity_id, before_state, after_state
  ) values (
    p_company_id, auth.uid(), 'ADMIN_CORRECT_ATTENDANCE',
    'attendance_record', v_record.id, v_before_state,
    jsonb_build_object(
      'attendance_date', p_attendance_date,
      'status', p_status,
      'check_in_at', v_record.check_in_at,
      'check_out_at', v_record.check_out_at,
      'reason', trim(p_reason)
    )
  );
  return v_record.id;
end;
$$;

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
begin
  if tg_op = 'INSERT' then
    v_checkin_changed := new.check_in_at is not null;
    v_checkout_changed := new.check_out_at is not null;
  else
    v_checkin_changed := new.check_in_at is distinct from old.check_in_at;
    v_checkout_changed := new.check_out_at is distinct from old.check_out_at;
  end if;
  if not v_checkin_changed and not v_checkout_changed then
    return new;
  end if;
  begin
    v_attempt_id := nullif(current_setting('app.attendance_attempt_id', true), '')::uuid;
  exception when invalid_text_representation then
    v_attempt_id := null;
  end;
  if v_attempt_id is null then
    raise exception 'Check-in/out timestamps may only be written by a verified attendance finalizer';
  end if;
  select * into v_attempt
  from public.attendance_attempts
  where id = v_attempt_id
    and company_id = new.company_id
    and employee_id = new.employee_id
    and state = 'VERIFIED';
  if not found then
    raise exception 'Attendance finalizer attempt does not match this record';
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
  if new.check_in_at is not null and v_checkin_changed
     and (
       v_attempt.event_type <> 'CHECK_IN'
       or new.check_in_at is distinct from v_attempt.created_at
       or new.idempotency_key <> v_attempt.idempotency_key
     ) then
    raise exception 'Check-in timestamp does not match its verified attempt';
  end if;
  if new.check_out_at is not null and v_checkout_changed
     and (v_attempt.event_type <> 'CHECK_OUT' or new.check_out_at is distinct from v_attempt.created_at) then
    raise exception 'Check-out timestamp does not match its verified attempt';
  end if;
  return new;
end;
$$;

drop trigger if exists attendance_records_require_verified_attempt on public.attendance_records;
create trigger attendance_records_require_verified_attempt
before insert or update of check_in_at, check_out_at on public.attendance_records
for each row execute function public.guard_attendance_record_attempt_write();

revoke all on function public.begin_attendance_attempt(uuid, text, text, double precision, double precision, text) from public, anon;
grant execute on function public.begin_attendance_attempt(uuid, text, text, double precision, double precision, text) to authenticated;

revoke all on function public.finalize_attendance_attempt(uuid) from public, anon;
grant execute on function public.finalize_attendance_attempt(uuid) to authenticated;

revoke all on function public.record_attendance_biometric(uuid, uuid, text, boolean) from public, anon;
grant execute on function public.record_attendance_biometric(uuid, uuid, text, boolean) to authenticated;

revoke all on function public.complete_attendance_attempt_verification(
  uuid, uuid, text, boolean, boolean, numeric, numeric, text, text, text, text, jsonb, text
) from public, anon, authenticated;
grant execute on function public.complete_attendance_attempt_verification(
  uuid, uuid, text, boolean, boolean, numeric, numeric, text, text, text, text, jsonb, text
) to service_role;

revoke all on function public.guard_attendance_record_attempt_write() from public, anon, authenticated;
revoke all on function public.record_attendance_event(
  uuid, text, text, double precision, double precision, text
) from public, anon;
revoke all on function public.record_attendance_event(
  uuid, text, text, double precision, double precision, text, timestamptz
) from public, anon;
grant execute on function public.record_attendance_event(
  uuid, text, text, double precision, double precision, text
) to authenticated;
grant execute on function public.record_attendance_event(
  uuid, text, text, double precision, double precision, text, timestamptz
) to authenticated;
revoke all on function public.admin_correct_attendance(
  uuid, uuid, date, public.attendance_status, timestamptz, timestamptz, text
) from public, anon;
grant execute on function public.admin_correct_attendance(
  uuid, uuid, date, public.attendance_status, timestamptz, timestamptz, text
) to authenticated;

-- <<< END MIGRATION: 20261130000700_mandatory_face_attendance.sql

-- >>> BEGIN MIGRATION: 20261130000800_admin_face_verification_exemptions.sql
alter table public.employees
  add column if not exists attendance_face_verification_required boolean not null default true;

update public.employees
set attendance_face_verification_required = true
where attendance_face_verification_required is null;

alter table public.employees
  alter column attendance_face_verification_required set default true,
  alter column attendance_face_verification_required set not null;

comment on column public.employees.attendance_face_verification_required is
  'Whether attendance check-in/out requires provider-verified face identity and liveness. Only company admins may change this setting.';

create or replace function public.set_employee_face_verification_required(
  p_company_id uuid,
  p_employee_id uuid,
  p_required boolean,
  p_reason text
)
returns boolean
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_employee public.employees%rowtype;
begin
  if auth.uid() is null then
    raise exception 'Authentication required';
  end if;
  if p_required is null then
    raise exception 'Face verification requirement must be specified';
  end if;
  if p_reason is null or length(btrim(p_reason)) < 5 or length(btrim(p_reason)) > 500 then
    raise exception 'A reason between 5 and 500 characters is required';
  end if;
  if not public.has_company_role(
    p_company_id,
    array['COMPANY_ADMIN']::public.company_role[]
  ) then
    raise exception 'Company admin permission required';
  end if;
  if not exists (
    select 1 from public.companies
    where id = p_company_id and status = 'ACTIVE'
  ) then
    raise exception 'Active company is required';
  end if;

  select * into v_employee
  from public.employees
  where id = p_employee_id
    and company_id = p_company_id
    and employment_status = 'ACTIVE'
  for update;
  if not found then
    raise exception 'Active employee not found in this company';
  end if;

  if v_employee.attendance_face_verification_required is distinct from p_required then
    update public.employees
    set attendance_face_verification_required = p_required,
        updated_at = now()
    where id = p_employee_id
      and company_id = p_company_id;

    insert into public.audit_logs (
      company_id, actor_id, action, entity_type, entity_id, before_state, after_state
    ) values (
      p_company_id,
      auth.uid(),
      'CHANGE_EMPLOYEE_ATTENDANCE_FACE_REQUIREMENT',
      'employee',
      p_employee_id,
      jsonb_build_object(
        'attendance_face_verification_required',
        v_employee.attendance_face_verification_required
      ),
      jsonb_build_object(
        'attendance_face_verification_required', p_required,
        'reason', btrim(p_reason)
      )
    );
  end if;

  return p_required;
end;
$$;

revoke all on function public.set_employee_face_verification_required(uuid, uuid, boolean, text)
  from public, anon;
grant execute on function public.set_employee_face_verification_required(uuid, uuid, boolean, text)
  to authenticated;

alter table public.attendance_events
  drop constraint if exists attendance_events_attempt_verification_check;

alter table public.attendance_events
  add constraint attendance_events_attempt_verification_check
  check (verification_id is null or attendance_attempt_id is not null);

create or replace function public.enforce_attempt_attendance_event()
returns trigger
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_attempt public.attendance_attempts%rowtype;
  v_verification public.attendance_verifications%rowtype;
  v_face_required boolean;
begin
  if new.event_type not in ('CHECK_IN', 'CHECK_OUT') then
    return new;
  end if;
  if new.attendance_attempt_id is null then
    raise exception 'Check-in and check-out require a finalized attendance attempt';
  end if;

  select * into v_attempt
  from public.attendance_attempts
  where id = new.attendance_attempt_id
    and company_id = new.company_id
  for update;
  if not found
     or v_attempt.employee_id <> new.employee_id
     or v_attempt.event_type <> new.event_type
     or v_attempt.idempotency_key <> new.idempotency_key
     or new.occurred_at <> v_attempt.created_at
     or new.latitude is distinct from v_attempt.latitude
     or new.longitude is distinct from v_attempt.longitude
     or v_attempt.expires_at <= now() then
    raise exception 'Attendance attempt is invalid or expired';
  end if;

  select employee.attendance_face_verification_required
  into v_face_required
  from public.employees employee
  where employee.id = v_attempt.employee_id
    and employee.company_id = v_attempt.company_id
    and employee.employment_status = 'ACTIVE';
  if not found then
    raise exception 'Active employee is required';
  end if;

  if new.verification_id is null then
    if v_face_required
       or v_attempt.state not in ('STARTED', 'VERIFYING', 'REJECTED')
       or v_attempt.verified_at is not null then
      raise exception 'This employee requires verified face evidence for attendance';
    end if;
  else
    if v_attempt.state <> 'VERIFIED' or v_attempt.verified_at is null then
      raise exception 'Attendance attempt is not face verified';
    end if;
    select * into v_verification
    from public.attendance_verifications
    where id = new.verification_id
      and company_id = new.company_id
      and employee_id = new.employee_id
      and attendance_attempt_id = new.attendance_attempt_id
      and verification_status = 'VERIFIED'
    for update;
    if not found
       or v_verification.photo_id is null
       or v_verification.identity_verified is distinct from true
       or v_verification.liveness_verified is distinct from true
       or v_verification.confidence is null
       or v_verification.minimum_confidence_used is null
       or v_verification.confidence < v_verification.minimum_confidence_used
       or v_verification.provider_subject_id is null
       or v_verification.challenge_id is null then
      raise exception 'Attendance event verification evidence is incomplete';
    end if;
  end if;
  return new;
end;
$$;

revoke all on function public.enforce_attempt_attendance_event() from public, anon, authenticated;

create or replace function public.enforce_photo_face_requirement()
returns trigger
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_face_required boolean;
begin
  select employee.attendance_face_verification_required
  into v_face_required
  from public.employees employee
  join public.attendance_attempts attempt
    on attempt.employee_id = employee.id
   and attempt.company_id = employee.company_id
  where attempt.id = new.attendance_attempt_id
    and attempt.company_id = new.company_id
    and employee.id = new.employee_id
  for update of employee;
  if not found or not v_face_required then
    raise exception 'Attendance selfie verification is disabled for this employee';
  end if;
  return new;
end;
$$;

drop trigger if exists attendance_photos_require_face_requirement on public.attendance_photos;
create trigger attendance_photos_require_face_requirement
before insert on public.attendance_photos
for each row execute function public.enforce_photo_face_requirement();

revoke all on function public.enforce_photo_face_requirement() from public, anon, authenticated;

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
  if not v_checkin_changed and not v_checkout_changed then
    return new;
  end if;
  begin
    v_attempt_id := nullif(current_setting('app.attendance_attempt_id', true), '')::uuid;
  exception when invalid_text_representation then
    v_attempt_id := null;
  end;
  if v_attempt_id is null then
    raise exception 'Check-in/out timestamps may only be written by an attendance finalizer';
  end if;
  select * into v_attempt
  from public.attendance_attempts
  where id = v_attempt_id
    and company_id = new.company_id
    and employee_id = new.employee_id
    and user_id = auth.uid();
  if not found then
    raise exception 'Attendance finalizer attempt does not match this record';
  end if;
  select employee.attendance_face_verification_required
  into v_face_required
  from public.employees employee
  where employee.id = v_attempt.employee_id
    and employee.company_id = v_attempt.company_id
    and employee.employment_status = 'ACTIVE';
  if not found then
    raise exception 'Active employee is required';
  end if;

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
     and (
       v_attempt.event_type <> 'CHECK_IN'
       or new.check_in_at is distinct from v_attempt.created_at
       or new.idempotency_key <> v_attempt.idempotency_key
     ) then
    raise exception 'Check-in timestamp does not match its attendance attempt';
  end if;
  if new.check_out_at is not null and v_checkout_changed
     and (v_attempt.event_type <> 'CHECK_OUT' or new.check_out_at is distinct from v_attempt.created_at) then
    raise exception 'Check-out timestamp does not match its attendance attempt';
  end if;
  return new;
end;
$$;

revoke all on function public.guard_attendance_record_attempt_write() from public, anon, authenticated;

create or replace function public.finalize_attendance_attempt(p_attempt_id uuid)
returns uuid
language plpgsql
security definer
set search_path = public, extensions, pg_temp
as $$
declare
  v_now timestamptz := clock_timestamp();
  v_attempt public.attendance_attempts%rowtype;
  v_employee public.employees%rowtype;
  v_verification public.attendance_verifications%rowtype;
  v_photo public.attendance_photos%rowtype;
  v_qr public.qr_tokens%rowtype;
  v_record public.attendance_records%rowtype;
  v_event_id uuid;
  v_timezone text;
  v_today date;
  v_remote_allowed boolean := false;
  v_has_active_geofence boolean := false;
  v_inside_geofence boolean := false;
  v_checkin_verified boolean := false;
  v_checkin_exempt boolean := false;
  v_face_verified boolean := false;
begin
  if auth.uid() is null then
    raise exception 'Authentication required';
  end if;

  select * into v_attempt
  from public.attendance_attempts
  where id = p_attempt_id
  for update;
  if not found or v_attempt.user_id <> auth.uid() then
    raise exception 'Attendance attempt was not found for this user';
  end if;
  if v_attempt.state = 'FINALIZED' then
    select id into v_event_id
    from public.attendance_events
    where attendance_attempt_id = v_attempt.id
      and company_id = v_attempt.company_id;
    if v_event_id is null then
      raise exception 'Finalized attendance attempt has no linked event';
    end if;
    return v_event_id;
  end if;
  if v_attempt.expires_at <= v_now then
    update public.attendance_attempts
    set state = 'EXPIRED'
    where id = v_attempt.id
      and state <> 'FINALIZED';
    insert into public.audit_logs (
      company_id, actor_id, action, entity_type, entity_id, after_state
    ) values (
      v_attempt.company_id, auth.uid(), 'EXPIRE_ATTENDANCE_ATTEMPT',
      'attendance_attempt', v_attempt.id, jsonb_build_object('expired_at', v_now)
    );
    return null;
  end if;
  if not exists (
    select 1
    from public.companies company
    join public.company_members member on member.company_id = company.id
    where company.id = v_attempt.company_id
      and company.status = 'ACTIVE'
      and member.user_id = auth.uid()
      and member.is_active
  ) then
    raise exception 'Active company membership is required';
  end if;

  select * into v_employee
  from public.employees
  where id = v_attempt.employee_id
    and company_id = v_attempt.company_id
    and user_id = auth.uid()
    and employment_status = 'ACTIVE'
  for update;
  if not found then
    raise exception 'Active employee profile is required';
  end if;
  if v_employee.branch_id is not null and not exists (
    select 1 from public.company_branches branch
    where branch.id = v_employee.branch_id
      and branch.company_id = v_attempt.company_id
      and branch.is_active
  ) then
    raise exception 'Employee branch is not active';
  end if;

  v_face_verified := v_attempt.state = 'VERIFIED' and v_attempt.verified_at is not null;
  if v_employee.attendance_face_verification_required and not v_face_verified then
    raise exception 'A successful face identity and liveness verification is required';
  end if;
  if not v_employee.attendance_face_verification_required
     and v_attempt.state not in ('STARTED', 'VERIFYING', 'REJECTED', 'VERIFIED') then
    raise exception 'This attendance attempt cannot be finalized; start a new attempt';
  end if;

  if v_face_verified then
    if v_employee.biometric_enrollment_status <> 'ACTIVE'
       or v_employee.biometric_consent_at is null
       or v_employee.biometric_consent_revoked_at is not null
       or v_employee.biometric_deletion_pending
       or v_employee.biometric_subject_id is null then
      raise exception 'Fresh active biometric consent and enrollment are required';
    end if;

    select * into v_verification
    from public.attendance_verifications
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
       or v_verification.minimum_confidence_used not between 0 and 1
       or v_verification.confidence < v_verification.minimum_confidence_used
       or v_verification.challenge_id is null
       or v_verification.provider_request_id is null
       or coalesce((v_verification.provider_payload->>'verified')::boolean, false) is distinct from true
       or coalesce((v_verification.provider_payload->>'identity_verified')::boolean, false) is distinct from true
       or coalesce((v_verification.provider_payload->>'liveness_verified')::boolean, false) is distinct from true
       or v_verification.provider_payload->>'subject_id' is distinct from v_employee.biometric_subject_id
       or v_verification.provider_payload->>'challenge_id' is distinct from v_verification.challenge_id then
      raise exception 'Exact verified photo and provider evidence are required';
    end if;

    select * into v_photo
    from public.attendance_photos
    where id = v_verification.photo_id
      and attendance_attempt_id = v_attempt.id
      and company_id = v_attempt.company_id
      and employee_id = v_attempt.employee_id
      and consent_at is not null
      and retained_until > v_now
    for update;
    if not found or not exists (
      select 1 from storage.objects
      where bucket_id = 'attendance-verifications'
        and name = v_photo.storage_path
    ) then
      raise exception 'The verified attendance photo is missing or expired';
    end if;
  elsif v_attempt.state not in ('STARTED', 'VERIFYING', 'REJECTED')
     or v_attempt.verified_at is not null then
    raise exception 'An unverified or rejected attempt cannot use an admin face-verification exemption';
  end if;

  select coalesce(nullif(settings.timezone, ''), 'UTC'),
         coalesce(settings.remote_attendance_enabled, false)
  into v_timezone, v_remote_allowed
  from public.company_settings settings
  where settings.company_id = v_attempt.company_id;
  v_timezone := coalesce(v_timezone, 'UTC');
  v_today := (v_attempt.created_at at time zone v_timezone)::date;

  select * into v_record
  from public.attendance_records
  where company_id = v_attempt.company_id
    and employee_id = v_attempt.employee_id
    and attendance_date = v_today
  for update;

  if v_attempt.event_type = 'CHECK_IN' then
    if found and v_record.check_in_at is not null then
      raise exception 'Duplicate check-in';
    end if;
  else
    if not found or v_record.check_in_at is null then
      raise exception 'Check-out requires a preceding check-in';
    end if;
    if v_record.check_out_at is not null then
      raise exception 'Duplicate check-out';
    end if;
    if v_attempt.created_at <= v_record.check_in_at then
      raise exception 'Check-out must occur after check-in';
    end if;
    if exists (
      select 1 from public.attendance_breaks
      where attendance_record_id = v_record.id and ended_at is null
    ) then
      raise exception 'Check-out is not allowed while a break is active';
    end if;
    select exists (
      select 1
      from public.attendance_events event
      join public.attendance_verifications verification
        on verification.id = event.verification_id
      where event.company_id = v_attempt.company_id
        and event.employee_id = v_attempt.employee_id
        and event.event_type = 'CHECK_IN'
        and event.occurred_at = v_record.check_in_at
        and event.occurred_at <= v_attempt.created_at
        and verification.verification_status = 'VERIFIED'
        and verification.identity_verified
        and verification.liveness_verified
        and verification.confidence >= verification.minimum_confidence_used
    ) into v_checkin_verified;
    select exists (
      select 1
      from public.attendance_events event
      where event.company_id = v_attempt.company_id
        and event.employee_id = v_attempt.employee_id
        and event.event_type = 'CHECK_IN'
        and event.occurred_at = v_record.check_in_at
        and event.payload->>'face_verification_status' = 'ADMIN_EXEMPT'
    ) into v_checkin_exempt;
  end if;

  if v_attempt.qr_token_id is not null then
    select * into v_qr
    from public.qr_tokens
    where id = v_attempt.qr_token_id
      and company_id = v_attempt.company_id
    for update;
    if not found
       or v_qr.status <> 'ACTIVE'
       or v_qr.revoked_at is not null
       or v_qr.valid_from > v_now
       or v_qr.expires_at <= v_now
       or (v_qr.max_uses is not null and v_qr.use_count >= v_qr.max_uses)
       or (v_qr.attendance_mode <> 'BOTH' and v_qr.attendance_mode <> v_attempt.event_type) then
      raise exception 'QR attendance token is no longer valid';
    end if;
    if v_qr.branch_id is not null and (
      v_employee.branch_id is distinct from v_qr.branch_id
      or not exists (
        select 1 from public.company_branches branch
        where branch.id = v_qr.branch_id
          and branch.company_id = v_attempt.company_id
          and branch.is_active
      )
    ) then
      raise exception 'Employee is not authorized for this active QR site';
    end if;
    if v_attempt.latitude is null or v_attempt.longitude is null
       or not exists (
         select 1
         from public.geofences fence
         where fence.company_id = v_attempt.company_id
           and fence.is_active
           and (
             (v_qr.branch_id is not null and fence.branch_id = v_qr.branch_id)
             or (
               v_qr.branch_id is null
               and (fence.branch_id is null or fence.branch_id = v_employee.branch_id)
             )
           )
           and (
             fence.branch_id is null
             or exists (
               select 1 from public.company_branches branch
               where branch.id = fence.branch_id
                 and branch.company_id = v_attempt.company_id
                 and branch.is_active
             )
           )
           and 6371000 * 2 * asin(sqrt(
             sin(radians(v_attempt.latitude - fence.latitude) / 2)^2 +
             cos(radians(fence.latitude)) * cos(radians(v_attempt.latitude)) *
             sin(radians(v_attempt.longitude - fence.longitude) / 2)^2
           )) <= fence.radius_meters
       ) then
      raise exception 'QR attendance requires GPS inside a matching active company/site geofence';
    end if;
  else
    select exists (
      select 1 from public.geofences fence
      where fence.company_id = v_attempt.company_id and fence.is_active
    ) into v_has_active_geofence;
    if v_attempt.latitude is not null and v_attempt.longitude is not null then
      select exists (
        select 1
        from public.geofences fence
        where fence.company_id = v_attempt.company_id
          and fence.is_active
          and 6371000 * 2 * asin(sqrt(
            sin(radians(v_attempt.latitude - fence.latitude) / 2)^2 +
            cos(radians(fence.latitude)) * cos(radians(v_attempt.latitude)) *
            sin(radians(v_attempt.longitude - fence.longitude) / 2)^2
          )) <= fence.radius_meters
      ) into v_inside_geofence;
    end if;
    if v_has_active_geofence and not v_remote_allowed and not v_inside_geofence then
      raise exception 'Attendance requires an active geofence or remote attendance permission';
    end if;
  end if;

  if v_attempt.qr_token_id is not null then
    update public.qr_tokens
    set use_count = use_count + 1,
        used_at = case
          when max_uses is not null and use_count + 1 >= max_uses then v_now
          else null
        end,
        status = case
          when max_uses is not null and use_count + 1 >= max_uses then 'EXPIRED'
          else status
        end,
        qr_metadata = qr_metadata || jsonb_build_object(
          'last_used_at', v_now,
          'last_used_by', auth.uid()
        )
    where id = v_qr.id;
  end if;

  perform set_config('app.attendance_attempt_id', v_attempt.id::text, true);
  if v_attempt.event_type = 'CHECK_IN' then
    insert into public.attendance_records (
      company_id, employee_id, attendance_date, status, check_in_at,
      check_in_lat, check_in_lng, verified, verification_status,
      idempotency_key, sync_status
    ) values (
      v_attempt.company_id, v_attempt.employee_id, v_today, 'PRESENT',
      v_attempt.created_at, v_attempt.latitude, v_attempt.longitude,
      v_face_verified,
      case when v_face_verified then 'VERIFIED' else 'EXEMPT' end,
      v_attempt.idempotency_key, 'SYNCED'
    )
    on conflict (company_id, employee_id, attendance_date)
    do update set
      check_in_at = v_attempt.created_at,
      check_in_lat = v_attempt.latitude,
      check_in_lng = v_attempt.longitude,
      verified = excluded.verified,
      verification_status = excluded.verification_status,
      idempotency_key = v_attempt.idempotency_key,
      sync_status = 'SYNCED',
      updated_at = v_now
    returning * into v_record;
  else
    update public.attendance_records
    set check_out_at = v_attempt.created_at,
        check_out_lat = v_attempt.latitude,
        check_out_lng = v_attempt.longitude,
    verified = v_checkin_verified and v_face_verified,
    verification_status = case
      when v_checkin_verified and v_face_verified then 'VERIFIED'
      when v_checkin_exempt or not v_face_verified then 'EXEMPT'
      else 'UNAVAILABLE'
    end,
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
      'inside_geofence', v_attempt.qr_token_id is not null,
      'remote_allowed', case when v_attempt.qr_token_id is null then v_remote_allowed else false end,
      'qr_valid', v_attempt.qr_token_id is not null,
      'qr_id', v_attempt.qr_token_id,
      'verification_id', case when v_face_verified then v_verification.id else null end,
      'attempt_id', v_attempt.id,
      'face_verification_status', case when v_face_verified then 'VERIFIED' else 'ADMIN_EXEMPT' end
    ),
    'SYNCED', v_attempt.id,
    case when v_face_verified then v_verification.id else null end
  )
  returning id into v_event_id;

  if v_face_verified then
    update public.attendance_photos
    set attendance_record_id = v_record.id
    where id = v_photo.id
      and attendance_attempt_id = v_attempt.id;
    update public.attendance_verifications
    set attendance_record_id = v_record.id
    where id = v_verification.id
      and attendance_attempt_id = v_attempt.id;
  end if;

  update public.attendance_attempts
  set state = 'FINALIZED',
      finalized_at = v_now
  where id = v_attempt.id;

  insert into public.audit_logs (
    company_id, actor_id, action, entity_type, entity_id, after_state
  ) values (
    v_attempt.company_id, auth.uid(),
    case when v_face_verified then 'FINALIZE_ATTENDANCE_ATTEMPT' else 'FINALIZE_ADMIN_EXEMPT_ATTENDANCE_ATTEMPT' end,
    'attendance_attempt', v_attempt.id,
    jsonb_build_object(
      'attendance_record_id', v_record.id,
      'attendance_event_id', v_event_id,
      'verification_id', case when v_face_verified then v_verification.id else null end,
      'face_verification_status', case when v_face_verified then 'VERIFIED' else 'ADMIN_EXEMPT' end,
      'event_type', v_attempt.event_type,
      'qr_token_id', v_attempt.qr_token_id
    )
  );
  return v_event_id;
end;
$$;

notify pgrst, 'reload schema';

-- <<< END MIGRATION: 20261130000800_admin_face_verification_exemptions.sql

-- >>> BEGIN MIGRATION: 20261202000000_admin_feature_controls_and_enrollment.sql
alter table public.company_settings
  add column if not exists face_verification_enabled boolean not null default true,
  add column if not exists face_enrollment_enabled boolean not null default true,
  add column if not exists gps_attendance_enabled boolean not null default true,
  add column if not exists geofencing_enabled boolean not null default true,
  add column if not exists qr_attendance_enabled boolean not null default true;

alter table public.employees
  add column if not exists attendance_mode text not null default 'SELFIE_GPS',
  add column if not exists geofence_required boolean not null default true,
  add column if not exists assigned_geofence_id uuid
    references public.geofences(id) on delete set null;

alter table public.employees
  drop constraint if exists employees_attendance_mode_check;
alter table public.employees
  add constraint employees_attendance_mode_check
  check (attendance_mode in ('SELFIE_GPS', 'GPS_ONLY'));

comment on column public.employees.attendance_mode is
  'Attendance verification mode: SELFIE_GPS requires verified face evidence; GPS_ONLY uses GPS and the assigned attendance location policy.';
comment on column public.employees.geofence_required is
  'Whether attendance locations must be inside an allowed active geofence when company geofencing is enabled.';
comment on column public.employees.assigned_geofence_id is
  'Optional active company geofence that the employee must use for attendance.';

drop function if exists public.update_company_attendance_features(
  uuid, boolean, boolean, boolean, boolean, boolean, boolean
);

create or replace function public.update_company_attendance_features(
  p_company_id uuid,
  p_face_verification_enabled boolean,
  p_face_enrollment_enabled boolean,
  p_gps_attendance_enabled boolean,
  p_geofencing_enabled boolean,
  p_qr_attendance_enabled boolean,
  p_remote_attendance_enabled boolean
)
returns boolean
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_before public.company_settings%rowtype;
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
  if not exists (
    select 1 from public.companies
    where id = p_company_id and status = 'ACTIVE'
  ) then
    raise exception 'Active company is required';
  end if;
  if p_face_verification_enabled is null
     or p_face_enrollment_enabled is null
     or p_gps_attendance_enabled is null
     or p_geofencing_enabled is null
     or p_qr_attendance_enabled is null
     or p_remote_attendance_enabled is null then
    raise exception 'All attendance feature settings must be specified';
  end if;

  select * into v_before
  from public.company_settings
  where company_id = p_company_id
  for update;
  if not found then
    raise exception 'Company settings were not found';
  end if;

  update public.company_settings
  set face_verification_enabled = p_face_verification_enabled,
      face_enrollment_enabled = p_face_enrollment_enabled,
      gps_attendance_enabled = p_gps_attendance_enabled,
      geofencing_enabled = p_geofencing_enabled,
      qr_attendance_enabled = p_qr_attendance_enabled,
      remote_attendance_enabled = p_remote_attendance_enabled,
      updated_at = now()
  where company_id = p_company_id;

  insert into public.audit_logs (
    company_id, actor_id, action, entity_type, entity_id, before_state, after_state
  ) values (
    p_company_id, auth.uid(), 'UPDATE_COMPANY_ATTENDANCE_FEATURES',
    'company_settings', p_company_id,
    jsonb_build_object(
      'face_verification_enabled', v_before.face_verification_enabled,
      'face_enrollment_enabled', v_before.face_enrollment_enabled,
      'gps_attendance_enabled', v_before.gps_attendance_enabled,
      'geofencing_enabled', v_before.geofencing_enabled,
      'qr_attendance_enabled', v_before.qr_attendance_enabled,
      'remote_attendance_enabled', v_before.remote_attendance_enabled
    ),
    jsonb_build_object(
      'face_verification_enabled', p_face_verification_enabled,
      'face_enrollment_enabled', p_face_enrollment_enabled,
      'gps_attendance_enabled', p_gps_attendance_enabled,
      'geofencing_enabled', p_geofencing_enabled,
      'qr_attendance_enabled', p_qr_attendance_enabled,
      'remote_attendance_enabled', p_remote_attendance_enabled
    )
  );
  return true;
end;
$$;

revoke all on function public.update_company_attendance_features(
  uuid, boolean, boolean, boolean, boolean, boolean, boolean
) from public, anon;
grant execute on function public.update_company_attendance_features(
  uuid, boolean, boolean, boolean, boolean, boolean, boolean
) to authenticated;

create or replace function public.validate_employee_attendance_policy()
returns trigger
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_geofence_company_id uuid;
begin
  if new.attendance_mode not in ('SELFIE_GPS', 'GPS_ONLY') then
    raise exception 'Unsupported employee attendance mode';
  end if;
  if new.assigned_geofence_id is not null then
    select company_id into v_geofence_company_id
    from public.geofences
    where id = new.assigned_geofence_id;
    if not found or v_geofence_company_id <> new.company_id then
      raise exception 'Assigned geofence must belong to the employee company';
    end if;
  end if;
  if new.attendance_mode = 'GPS_ONLY' then
    new.attendance_face_verification_required := false;
  elsif tg_op = 'UPDATE' then
    if old.attendance_mode = 'GPS_ONLY' then
      new.attendance_face_verification_required := true;
    end if;
  end if;
  return new;
end;
$$;

drop trigger if exists employees_validate_attendance_policy on public.employees;
create trigger employees_validate_attendance_policy
before insert or update
on public.employees
for each row execute function public.validate_employee_attendance_policy();
revoke all on function public.validate_employee_attendance_policy() from public, anon, authenticated;

create or replace function public.enforce_employee_attendance_policy(
  p_company_id uuid,
  p_employee_id uuid,
  p_event_type text,
  p_latitude double precision,
  p_longitude double precision,
  p_qr_token_id uuid
)
returns void
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_employee public.employees%rowtype;
  v_settings public.company_settings%rowtype;
begin
  select * into v_employee
  from public.employees
  where id = p_employee_id
    and company_id = p_company_id
    and employment_status = 'ACTIVE';
  if not found then
    raise exception 'Active employee is required';
  end if;

  select * into v_settings
  from public.company_settings
  where company_id = p_company_id;
  if not found then
    raise exception 'Company attendance settings were not found';
  end if;
  if v_settings.gps_attendance_enabled is distinct from true then
    raise exception 'GPS attendance is disabled by the company';
  end if;
  if p_latitude is null or p_longitude is null then
    raise exception 'GPS coordinates are required for attendance';
  end if;
  if p_qr_token_id is not null and v_settings.qr_attendance_enabled is distinct from true then
    raise exception 'QR attendance is disabled by the company';
  end if;
  if v_employee.attendance_mode = 'SELFIE_GPS'
     and v_settings.face_verification_enabled is distinct from true then
    raise exception 'Face verification is disabled; ask a company admin to enable it or assign GPS Only mode';
  end if;

  if v_settings.geofencing_enabled
     and (
       v_employee.geofence_required
       or v_employee.assigned_geofence_id is not null
       or (
         not v_settings.remote_attendance_enabled
         and exists (
           select 1 from public.geofences fence
           where fence.company_id = p_company_id and fence.is_active
         )
       )
     )
     and not exists (
       select 1
       from public.geofences fence
       where fence.company_id = p_company_id
         and fence.is_active
         and (
           (v_employee.assigned_geofence_id is not null
             and fence.id = v_employee.assigned_geofence_id)
           or (
             v_employee.assigned_geofence_id is null
             and (fence.branch_id is null or fence.branch_id = v_employee.branch_id)
           )
         )
         and (
           fence.branch_id is null
           or exists (
             select 1 from public.company_branches branch
             where branch.id = fence.branch_id
               and branch.company_id = p_company_id
               and branch.is_active
           )
         )
         and 6371000 * 2 * asin(sqrt(
           sin(radians(p_latitude - fence.latitude) / 2)^2 +
           cos(radians(fence.latitude)) * cos(radians(p_latitude)) *
           sin(radians(p_longitude - fence.longitude) / 2)^2
         )) <= fence.radius_meters
     ) then
    raise exception 'Attendance requires GPS inside the assigned or required active geofence';
  end if;
end;
$$;
revoke all on function public.enforce_employee_attendance_policy(
  uuid, uuid, text, double precision, double precision, uuid
) from public, anon, authenticated;

create or replace function public.begin_attendance_attempt(
  p_company_id uuid,
  p_event_type text,
  p_idempotency_key text,
  p_latitude double precision,
  p_longitude double precision,
  p_qr_token text
)
returns uuid
language plpgsql
security definer
set search_path = public, extensions, pg_temp
as $$
declare
  v_now timestamptz := clock_timestamp();
  v_employee public.employees%rowtype;
  v_qr public.qr_tokens%rowtype;
  v_existing public.attendance_attempts%rowtype;
  v_record public.attendance_records%rowtype;
  v_attempt_id uuid;
  v_qr_id uuid;
  v_timezone text;
  v_today date;
begin
  if auth.uid() is null then
    raise exception 'Authentication required';
  end if;
  if p_event_type not in ('CHECK_IN', 'CHECK_OUT') then
    raise exception 'Only CHECK_IN and CHECK_OUT can begin an attendance attempt';
  end if;
  if p_idempotency_key is null
     or char_length(btrim(p_idempotency_key)) < 16
     or char_length(btrim(p_idempotency_key)) > 200 then
    raise exception 'A valid idempotency key is required';
  end if;
  if (p_latitude is null) <> (p_longitude is null)
     or p_latitude is not null and (p_latitude < -90 or p_latitude > 90)
     or p_longitude is not null and (p_longitude < -180 or p_longitude > 180) then
    raise exception 'Invalid GPS coordinates';
  end if;
  if not exists (
    select 1
    from public.companies company
    join public.company_members member on member.company_id = company.id
    where company.id = p_company_id
      and company.status = 'ACTIVE'
      and member.user_id = auth.uid()
      and member.is_active
  ) then
    raise exception 'Active company membership is required';
  end if;

  perform pg_advisory_xact_lock(
    hashtextextended(p_company_id::text || ':' || btrim(p_idempotency_key), 0)
  );
  select * into v_employee
  from public.employees
  where company_id = p_company_id
    and user_id = auth.uid()
    and employment_status = 'ACTIVE'
  for update;
  if not found then
    raise exception 'No active employee profile is linked to this account';
  end if;
  if v_employee.branch_id is not null and not exists (
    select 1 from public.company_branches branch
    where branch.id = v_employee.branch_id
      and branch.company_id = p_company_id
      and branch.is_active
  ) then
    raise exception 'Employee branch is not active';
  end if;

  if nullif(btrim(coalesce(p_qr_token, '')), '') is not null then
    select * into v_qr
    from public.qr_tokens
    where company_id = p_company_id
      and token_hash = encode(digest(btrim(p_qr_token), 'sha256'), 'hex')
    for update;
    if not found or v_qr.status <> 'ACTIVE' or v_qr.revoked_at is not null
       or v_qr.expires_at <= v_now or v_qr.valid_from > v_now
       or (v_qr.max_uses is not null and v_qr.use_count >= v_qr.max_uses)
       or (v_qr.attendance_mode <> 'BOTH' and v_qr.attendance_mode <> p_event_type) then
      raise exception 'QR attendance token is invalid or unavailable';
    end if;
    if v_qr.branch_id is not null and (
      v_employee.branch_id is distinct from v_qr.branch_id
      or not exists (
        select 1 from public.company_branches branch
        where branch.id = v_qr.branch_id
          and branch.company_id = p_company_id
          and branch.is_active
      )
    ) then
      raise exception 'Employee does not belong to the active QR branch';
    end if;
    v_qr_id := v_qr.id;
  end if;

  perform public.enforce_employee_attendance_policy(
    p_company_id, v_employee.id, p_event_type,
    p_latitude, p_longitude, v_qr_id
  );

  if v_qr_id is not null
     and (select geofencing_enabled from public.company_settings where company_id = p_company_id)
     and not exists (
       select 1 from public.geofences fence
       where fence.company_id = p_company_id
         and fence.is_active
         and (
           (v_qr.branch_id is not null and fence.branch_id = v_qr.branch_id)
           or (v_qr.branch_id is null and (fence.branch_id is null or fence.branch_id = v_employee.branch_id))
         )
         and (fence.branch_id is null or exists (
           select 1 from public.company_branches branch
           where branch.id = fence.branch_id and branch.company_id = p_company_id and branch.is_active
         ))
         and 6371000 * 2 * asin(sqrt(
           sin(radians(p_latitude - fence.latitude) / 2)^2 +
           cos(radians(fence.latitude)) * cos(radians(p_latitude)) *
           sin(radians(p_longitude - fence.longitude) / 2)^2
         )) <= fence.radius_meters
     ) then
    raise exception 'QR attendance requires GPS inside a matching active company/site geofence';
  end if;

  select attempt.* into v_existing
  from public.attendance_attempts attempt
  where attempt.company_id = p_company_id
    and attempt.idempotency_key = btrim(p_idempotency_key)
  for update;
  if found then
    if v_existing.user_id <> auth.uid()
       or v_existing.employee_id <> v_employee.id
       or v_existing.event_type <> p_event_type
       or v_existing.qr_token_id is distinct from v_qr_id
       or v_existing.latitude is distinct from p_latitude
       or v_existing.longitude is distinct from p_longitude then
      raise exception 'Idempotency key was already used with different attendance data';
    end if;
    if v_existing.expires_at <= v_now or v_existing.state in ('REJECTED', 'EXPIRED') then
      raise exception 'This attendance attempt expired or was rejected; start a new attempt';
    end if;
    return v_existing.id;
  end if;
  if exists (
    select 1 from public.attendance_events event
    where event.company_id = p_company_id
      and event.idempotency_key = btrim(p_idempotency_key)
  ) then
    raise exception 'Idempotency key was already used by an attendance event';
  end if;

  select coalesce(nullif(settings.timezone, ''), 'UTC')
  into v_timezone
  from public.company_settings settings
  where settings.company_id = p_company_id;
  v_today := (v_now at time zone coalesce(v_timezone, 'UTC'))::date;
  select * into v_record
  from public.attendance_records
  where company_id = p_company_id and employee_id = v_employee.id and attendance_date = v_today
  for update;
  if p_event_type = 'CHECK_IN' then
    if found and v_record.check_in_at is not null then
      raise exception 'Duplicate check-in';
    end if;
  else
    if not found or v_record.check_in_at is null then
      raise exception 'Check-out requires a preceding check-in';
    end if;
    if v_record.check_out_at is not null then
      raise exception 'Duplicate check-out';
    end if;
    if exists (
      select 1 from public.attendance_breaks
      where attendance_record_id = v_record.id and ended_at is null
    ) then
      raise exception 'Check-out is not allowed while a break is active';
    end if;
  end if;

  insert into public.attendance_attempts (
    company_id, employee_id, user_id, event_type, idempotency_key,
    qr_token_id, latitude, longitude, created_at, expires_at
  ) values (
    p_company_id, v_employee.id, auth.uid(), p_event_type,
    btrim(p_idempotency_key), v_qr_id, p_latitude, p_longitude,
    v_now, v_now + interval '10 minutes'
  )
  returning id into v_attempt_id;

  insert into public.audit_logs (
    company_id, actor_id, action, entity_type, entity_id, after_state
  ) values (
    p_company_id, auth.uid(), 'BEGIN_ATTENDANCE_ATTEMPT',
    'attendance_attempt', v_attempt_id,
    jsonb_build_object(
      'employee_id', v_employee.id,
      'event_type', p_event_type,
      'attendance_mode', v_employee.attendance_mode,
      'qr_token_id', v_qr_id,
      'expires_at', v_now + interval '10 minutes'
    )
  );
  return v_attempt_id;
end;
$$;

create or replace function public.finalize_attendance_attempt(p_attempt_id uuid)
returns uuid
language plpgsql
security definer
set search_path = public, extensions, pg_temp
as $$
declare
  v_now timestamptz := clock_timestamp();
  v_attempt public.attendance_attempts%rowtype;
  v_employee public.employees%rowtype;
  v_verification public.attendance_verifications%rowtype;
  v_photo public.attendance_photos%rowtype;
  v_qr public.qr_tokens%rowtype;
  v_record public.attendance_records%rowtype;
  v_settings public.company_settings%rowtype;
  v_event_id uuid;
  v_timezone text;
  v_today date;
  v_checkin_verified boolean := false;
  v_checkin_exempt boolean := false;
  v_face_verified boolean := false;
begin
  if auth.uid() is null then
    raise exception 'Authentication required';
  end if;
  select * into v_attempt from public.attendance_attempts where id = p_attempt_id for update;
  if not found or v_attempt.user_id <> auth.uid() then
    raise exception 'Attendance attempt was not found for this user';
  end if;
  if v_attempt.state = 'FINALIZED' then
    select id into v_event_id from public.attendance_events
    where attendance_attempt_id = v_attempt.id and company_id = v_attempt.company_id;
    if v_event_id is null then
      raise exception 'Finalized attendance attempt has no linked event';
    end if;
    return v_event_id;
  end if;
  if v_attempt.expires_at <= v_now then
    update public.attendance_attempts set state = 'EXPIRED'
    where id = v_attempt.id and state <> 'FINALIZED';
    insert into public.audit_logs (company_id, actor_id, action, entity_type, entity_id, after_state)
    values (v_attempt.company_id, auth.uid(), 'EXPIRE_ATTENDANCE_ATTEMPT',
      'attendance_attempt', v_attempt.id, jsonb_build_object('expired_at', v_now));
    return null;
  end if;
  if not exists (
    select 1
    from public.companies company
    join public.company_members member on member.company_id = company.id
    where company.id = v_attempt.company_id and company.status = 'ACTIVE'
      and member.user_id = auth.uid() and member.is_active
  ) then
    raise exception 'Active company membership is required';
  end if;

  select * into v_employee
  from public.employees
  where id = v_attempt.employee_id and company_id = v_attempt.company_id
    and user_id = auth.uid() and employment_status = 'ACTIVE'
  for update;
  if not found then
    raise exception 'Active employee profile is required';
  end if;
  if v_employee.branch_id is not null and not exists (
    select 1 from public.company_branches branch
    where branch.id = v_employee.branch_id and branch.company_id = v_attempt.company_id and branch.is_active
  ) then
    raise exception 'Employee branch is not active';
  end if;

  perform public.enforce_employee_attendance_policy(
    v_attempt.company_id, v_employee.id, v_attempt.event_type,
    v_attempt.latitude, v_attempt.longitude, v_attempt.qr_token_id
  );
  select * into v_settings from public.company_settings where company_id = v_attempt.company_id;
  v_face_verified := v_attempt.state = 'VERIFIED' and v_attempt.verified_at is not null;
  if v_employee.attendance_mode = 'SELFIE_GPS'
     and v_employee.attendance_face_verification_required
     and not v_face_verified then
    raise exception 'A successful face identity and liveness verification is required';
  end if;
  if v_employee.attendance_mode = 'GPS_ONLY' and v_face_verified then
    raise exception 'GPS Only attendance cannot submit face verification evidence';
  end if;
  if not v_face_verified
     and v_attempt.state not in ('STARTED', 'VERIFYING', 'REJECTED') then
    raise exception 'This attendance attempt cannot be finalized; start a new attempt';
  end if;

  if v_face_verified then
    if v_settings.face_verification_enabled is distinct from true
       or v_employee.attendance_mode <> 'SELFIE_GPS'
       or v_employee.biometric_enrollment_status <> 'ACTIVE'
       or v_employee.biometric_consent_at is null
       or v_employee.biometric_consent_revoked_at is not null
       or v_employee.biometric_deletion_pending
       or v_employee.biometric_subject_id is null then
      raise exception 'Fresh active biometric consent and enrollment are required';
    end if;
    select * into v_verification
    from public.attendance_verifications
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
       or v_verification.minimum_confidence_used not between 0 and 1
       or v_verification.confidence < v_verification.minimum_confidence_used
       or v_verification.challenge_id is null
       or v_verification.provider_request_id is null
       or coalesce((v_verification.provider_payload->>'verified')::boolean, false) is distinct from true
       or coalesce((v_verification.provider_payload->>'identity_verified')::boolean, false) is distinct from true
       or coalesce((v_verification.provider_payload->>'liveness_verified')::boolean, false) is distinct from true
       or v_verification.provider_payload->>'subject_id' is distinct from v_employee.biometric_subject_id
       or v_verification.provider_payload->>'challenge_id' is distinct from v_verification.challenge_id then
      raise exception 'Exact verified photo and provider evidence are required';
    end if;
    select * into v_photo
    from public.attendance_photos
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
  end if;

  select coalesce(nullif(settings.timezone, ''), 'UTC')
  into v_timezone from public.company_settings settings
  where settings.company_id = v_attempt.company_id;
  v_today := (v_attempt.created_at at time zone coalesce(v_timezone, 'UTC'))::date;
  select * into v_record
  from public.attendance_records
  where company_id = v_attempt.company_id
    and employee_id = v_attempt.employee_id and attendance_date = v_today
  for update;
  if v_attempt.event_type = 'CHECK_IN' then
    if found and v_record.check_in_at is not null then
      raise exception 'Duplicate check-in';
    end if;
  else
    if not found or v_record.check_in_at is null then
      raise exception 'Check-out requires a preceding check-in';
    end if;
    if v_record.check_out_at is not null then raise exception 'Duplicate check-out'; end if;
    if v_attempt.created_at <= v_record.check_in_at then
      raise exception 'Check-out must occur after check-in';
    end if;
    if exists (
      select 1 from public.attendance_breaks
      where attendance_record_id = v_record.id and ended_at is null
    ) then
      raise exception 'Check-out is not allowed while a break is active';
    end if;
    select exists (
      select 1 from public.attendance_events event
      join public.attendance_verifications verification on verification.id = event.verification_id
      where event.company_id = v_attempt.company_id
        and event.employee_id = v_attempt.employee_id
        and event.event_type = 'CHECK_IN'
        and event.occurred_at = v_record.check_in_at
        and event.occurred_at <= v_attempt.created_at
        and verification.verification_status = 'VERIFIED'
        and verification.identity_verified and verification.liveness_verified
        and verification.confidence >= verification.minimum_confidence_used
    ) into v_checkin_verified;
    select exists (
      select 1 from public.attendance_events event
      where event.company_id = v_attempt.company_id
        and event.employee_id = v_attempt.employee_id
        and event.event_type = 'CHECK_IN'
        and event.occurred_at = v_record.check_in_at
        and event.payload->>'face_verification_status' = 'ADMIN_EXEMPT'
    ) into v_checkin_exempt;
  end if;

  if v_attempt.qr_token_id is not null then
    select * into v_qr from public.qr_tokens
    where id = v_attempt.qr_token_id and company_id = v_attempt.company_id
    for update;
    if not found or v_qr.status <> 'ACTIVE' or v_qr.revoked_at is not null
       or v_qr.valid_from > v_now or v_qr.expires_at <= v_now
       or (v_qr.max_uses is not null and v_qr.use_count >= v_qr.max_uses)
       or (v_qr.attendance_mode <> 'BOTH' and v_qr.attendance_mode <> v_attempt.event_type) then
      raise exception 'QR attendance token is no longer valid';
    end if;
    if v_qr.branch_id is not null and (
      v_employee.branch_id is distinct from v_qr.branch_id
      or not exists (
        select 1 from public.company_branches branch
        where branch.id = v_qr.branch_id and branch.company_id = v_attempt.company_id and branch.is_active
      )
    ) then
      raise exception 'Employee is not authorized for this active QR site';
    end if;
    if v_settings.geofencing_enabled and not exists (
      select 1 from public.geofences fence
      where fence.company_id = v_attempt.company_id and fence.is_active
        and (
          (v_qr.branch_id is not null and fence.branch_id = v_qr.branch_id)
          or (v_qr.branch_id is null and (fence.branch_id is null or fence.branch_id = v_employee.branch_id))
        )
        and (fence.branch_id is null or exists (
          select 1 from public.company_branches branch
          where branch.id = fence.branch_id and branch.company_id = v_attempt.company_id and branch.is_active
        ))
        and 6371000 * 2 * asin(sqrt(
          sin(radians(v_attempt.latitude - fence.latitude) / 2)^2 +
          cos(radians(fence.latitude)) * cos(radians(v_attempt.latitude)) *
          sin(radians(v_attempt.longitude - fence.longitude) / 2)^2
        )) <= fence.radius_meters
    ) then
      raise exception 'QR attendance requires GPS inside a matching active company/site geofence';
    end if;
  end if;

  if v_attempt.qr_token_id is not null then
    update public.qr_tokens
    set use_count = use_count + 1,
        used_at = case when max_uses is not null and use_count + 1 >= max_uses then v_now else null end,
        status = case when max_uses is not null and use_count + 1 >= max_uses then 'EXPIRED' else status end,
        qr_metadata = qr_metadata || jsonb_build_object('last_used_at', v_now, 'last_used_by', auth.uid())
    where id = v_qr.id;
  end if;

  perform set_config('app.attendance_attempt_id', v_attempt.id::text, true);
  if v_attempt.event_type = 'CHECK_IN' then
    insert into public.attendance_records (
      company_id, employee_id, attendance_date, status, check_in_at,
      check_in_lat, check_in_lng, verified, verification_status, idempotency_key, sync_status
    ) values (
      v_attempt.company_id, v_attempt.employee_id, v_today, 'PRESENT',
      v_attempt.created_at, v_attempt.latitude, v_attempt.longitude,
      v_face_verified, case when v_face_verified then 'VERIFIED' else 'EXEMPT' end,
      v_attempt.idempotency_key, 'SYNCED'
    )
    on conflict (company_id, employee_id, attendance_date)
    do update set
      check_in_at = v_attempt.created_at,
      check_in_lat = v_attempt.latitude,
      check_in_lng = v_attempt.longitude,
      verified = excluded.verified,
      verification_status = excluded.verification_status,
      idempotency_key = v_attempt.idempotency_key,
      sync_status = 'SYNCED',
      updated_at = v_now
    returning * into v_record;
  else
    update public.attendance_records
    set check_out_at = v_attempt.created_at,
        check_out_lat = v_attempt.latitude,
        check_out_lng = v_attempt.longitude,
        verified = v_checkin_verified and v_face_verified,
        verification_status = case
          when v_checkin_verified and v_face_verified then 'VERIFIED'
          when v_checkin_exempt or not v_face_verified then 'EXEMPT'
          else 'UNAVAILABLE'
        end,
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
      'inside_geofence', v_attempt.qr_token_id is not null,
      'remote_allowed', case when v_attempt.qr_token_id is null then v_settings.remote_attendance_enabled else false end,
      'qr_valid', v_attempt.qr_token_id is not null,
      'qr_id', v_attempt.qr_token_id,
      'verification_id', case when v_face_verified then v_verification.id else null end,
      'attempt_id', v_attempt.id,
      'attendance_mode', v_employee.attendance_mode,
      'face_verification_status', case when v_face_verified then 'VERIFIED' else 'ADMIN_EXEMPT' end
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
    v_attempt.company_id, auth.uid(),
    case when v_face_verified then 'FINALIZE_ATTENDANCE_ATTEMPT' else 'FINALIZE_GPS_ATTENDANCE_ATTEMPT' end,
    'attendance_attempt', v_attempt.id,
    jsonb_build_object(
      'attendance_record_id', v_record.id,
      'attendance_event_id', v_event_id,
      'verification_id', case when v_face_verified then v_verification.id else null end,
      'attendance_mode', v_employee.attendance_mode,
      'face_verification_status', case when v_face_verified then 'VERIFIED' else 'GPS_ONLY' end,
      'event_type', v_attempt.event_type,
      'qr_token_id', v_attempt.qr_token_id
    )
  );
  return v_event_id;
end;
$$;

revoke all on function public.begin_attendance_attempt(
  uuid, text, text, double precision, double precision, text
) from public, anon;
grant execute on function public.begin_attendance_attempt(
  uuid, text, text, double precision, double precision, text
) to authenticated;
revoke all on function public.finalize_attendance_attempt(uuid) from public, anon;
grant execute on function public.finalize_attendance_attempt(uuid) to authenticated;

notify pgrst, 'reload schema';

-- <<< END MIGRATION: 20261202000000_admin_feature_controls_and_enrollment.sql

-- >>> BEGIN MIGRATION: 20261205000000_edge_function_service_role_grants.sql
grant usage on schema public to service_role;

grant select on table
  public.company_members,
  public.companies,
  public.company_settings
to service_role;

grant select, update on table public.employees to service_role;
grant insert on table public.audit_logs to service_role;

grant select, update on table public.attendance_attempts to service_role;
grant select, delete on table public.attendance_photos to service_role;
grant select, update on table public.attendance_verifications to service_role;
grant select on table public.attendance_records to service_role;
-- <<< END MIGRATION: 20261205000000_edge_function_service_role_grants.sql
