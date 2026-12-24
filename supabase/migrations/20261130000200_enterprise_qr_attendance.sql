alter table public.qr_tokens
  add column if not exists name text,
  add column if not exists valid_from timestamptz,
  add column if not exists status text not null default 'ACTIVE',
  add column if not exists attendance_mode text not null default 'BOTH',
  add column if not exists location_name text,
  add column if not exists location_lat double precision,
  add column if not exists location_lng double precision,
  add column if not exists location_radius_meters integer,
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
  drop constraint if exists qr_tokens_location_radius_meters_check,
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
  add constraint qr_tokens_location_radius_meters_check
    check (location_radius_meters is null or location_radius_meters between 1 and 100000),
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
