-- Generated consolidated SQL. Original files in supabase/migrations are unchanged.

-- 03 ? Attendance RPCs, QR, attendance modes, manual attendance, and corrections

-- Do not run this entire file inside an explicit transaction: existing enum upgrades

-- require a commit boundary before later statements use newly added enum labels.



-- BEGIN SOURCE: 20261126000400_secure_attendance_rpc.sql

create or replace function public.record_attendance_event(
  p_company_id uuid,
  p_event_type text,
  p_idempotency_key text,
  p_latitude double precision default null,
  p_longitude double precision default null,
  p_qr_token text default null
)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  v_employee public.employees%rowtype;
  v_record public.attendance_records%rowtype;
  v_event_id uuid;
  v_today date := (now() at time zone coalesce((
    select timezone from public.company_settings where company_id = p_company_id
  ), 'Asia/Kolkata'))::date;
  v_inside_geofence boolean := false;
  v_remote_allowed boolean := false;
  v_qr_valid boolean := false;
  v_attendance_status public.attendance_status;
begin
  if auth.uid() is null then raise exception 'Authentication required'; end if;
  if p_event_type not in ('CHECK_IN','CHECK_OUT','BREAK_START','BREAK_END') then
    raise exception 'Unsupported attendance event';
  end if;
  if p_idempotency_key is null or length(trim(p_idempotency_key)) < 16 then
    raise exception 'A valid idempotency key is required';
  end if;

  if not public.has_company_access(p_company_id) then
    raise exception 'No access to company';
  end if;

  select *
  into v_employee
  from public.employees
  where company_id = p_company_id
    and user_id = auth.uid()
  limit 1;

  if not found then raise exception 'No employee profile is linked to this account'; end if;

  select remote_attendance_enabled
  into v_remote_allowed
  from public.company_settings
  where company_id = p_company_id;

  if p_latitude is not null and p_longitude is not null then
    select exists (
      select 1
      from public.geofences g
      where g.company_id = p_company_id
        and g.is_active
        and 6371000 * 2 * asin(
          sqrt(
            sin(radians(p_latitude - g.latitude) / 2)^2 +
            cos(radians(g.latitude)) * cos(radians(p_latitude)) *
            sin(radians(p_longitude - g.longitude) / 2)^2
          )
        ) <= g.radius_meters
    ) into v_inside_geofence;
  end if;

  if p_qr_token is not null then
    select exists (
      select 1
      from public.qr_tokens
      where company_id = p_company_id
        and token_hash = encode(public.pgcrypto_digest(trim(p_qr_token), 'sha256'), 'hex')
        and expires_at > now()
        and used_at is null
    ) into v_qr_valid;

    if v_qr_valid then
      update public.qr_tokens
      set used_at = now()
      where company_id = p_company_id
        and token_hash = encode(public.pgcrypto_digest(trim(p_qr_token), 'sha256'), 'hex')
        and used_at is null;
    end if;
  end if;

  if p_event_type = 'CHECK_IN' or p_event_type = 'CHECK_OUT' then
    insert into public.attendance_records (
      company_id, employee_id, attendance_date, status,
      check_in_at, check_out_at,
      check_in_lat, check_in_lng, check_out_lat, check_out_lng,
      verified, verification_status, idempotency_key, sync_status
    )
    values (
      p_company_id, v_employee.id, v_today,
      'PRESENT',
      case when p_event_type = 'CHECK_IN' then now() else null end,
      case when p_event_type = 'CHECK_OUT' then now() else null end,
      case when p_event_type = 'CHECK_IN' then p_latitude else null end,
      case when p_event_type = 'CHECK_IN' then p_longitude else null end,
      case when p_event_type = 'CHECK_OUT' then p_latitude else null end,
      case when p_event_type = 'CHECK_OUT' then p_longitude else null end,
      false, 'UNAVAILABLE', p_idempotency_key, 'SYNCED'
    )
    on conflict (company_id, employee_id, attendance_date)
    do update set
      check_in_at = coalesce(attendance_records.check_in_at,
        case when p_event_type = 'CHECK_IN' then now() else null end),
      check_out_at = coalesce(attendance_records.check_out_at,
        case when p_event_type = 'CHECK_OUT' then now() else null end),
      check_in_lat = coalesce(attendance_records.check_in_lat,
        case when p_event_type = 'CHECK_IN' then p_latitude else null end),
      check_in_lng = coalesce(attendance_records.check_in_lng,
        case when p_event_type = 'CHECK_IN' then p_longitude else null end),
      check_out_lat = coalesce(attendance_records.check_out_lat,
        case when p_event_type = 'CHECK_OUT' then p_latitude else null end),
      check_out_lng = coalesce(attendance_records.check_out_lng,
        case when p_event_type = 'CHECK_OUT' then p_longitude else null end),
      sync_status = 'SYNCED',
      updated_at = now()
    returning * into v_record;
  else
    select *
    into v_record
    from public.attendance_records
    where company_id = p_company_id
      and employee_id = v_employee.id
      and attendance_date = v_today;
  end if;

  insert into public.attendance_events (
    company_id, employee_id, event_type, occurred_at,
    latitude, longitude, idempotency_key,
    payload, sync_status
  )
  values (
    p_company_id, v_employee.id, p_event_type, now(),
    p_latitude, p_longitude, p_idempotency_key,
    jsonb_build_object(
      'inside_geofence', v_inside_geofence,
      'remote_allowed', v_remote_allowed,
      'qr_valid', v_qr_valid
    ),
    'SYNCED'
  )
  on conflict (company_id, idempotency_key) do nothing
  returning id into v_event_id;

  if p_event_type = 'BREAK_START' and v_record.id is not null then
    insert into public.attendance_breaks (
      company_id, attendance_record_id, started_at
    ) values (p_company_id, v_record.id, now());
  elsif p_event_type = 'BREAK_END' and v_record.id is not null then
    update public.attendance_breaks
    set ended_at = now()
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

  if v_event_id is null then
    select id into v_event_id
    from public.attendance_events
    where company_id = p_company_id and idempotency_key = p_idempotency_key;
  end if;
  return v_event_id;
end;
$$;

revoke all on function public.record_attendance_event(uuid, text, text, double precision, double precision, text) from public, anon;

grant execute on function public.record_attendance_event(uuid, text, text, double precision, double precision, text) to authenticated;

-- END SOURCE: 20261126000400_secure_attendance_rpc.sql

-- BEGIN SOURCE: 20261128000100_admin_attendance_corrections.sql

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
set search_path = public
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
    select 1
    from public.company_members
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
  if p_status not in (
    'PRESENT', 'ABSENT', 'HALF_DAY', 'LATE', 'EARLY_DEPARTURE', 'ON_LEAVE'
  ) then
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

  perform 1
  from public.employees
  where id = p_employee_id and company_id = p_company_id
  for update;
  if not found then
    raise exception 'Employee does not belong to this company';
  end if;

  select *
  into v_record
  from public.attendance_records
  where company_id = p_company_id
    and employee_id = p_employee_id
    and attendance_date = p_attendance_date
  for update;
  v_exists := found;

  if v_exists then
    v_before_state := jsonb_build_object(
      'status', v_record.status,
      'check_in_at', v_record.check_in_at,
      'check_out_at', v_record.check_out_at,
      'attendance_date', v_record.attendance_date
    );
    update public.attendance_records
    set status = p_status,
        check_in_at = p_check_in_at,
        check_out_at = p_check_out_at,
        check_in_lat = null,
        check_in_lng = null,
        check_out_lat = null,
        check_out_lng = null,
        verified = false,
        verification_status = 'UNAVAILABLE',
        correction_requested = false,
        sync_status = 'SYNCED',
        updated_at = now()
    where id = v_record.id
    returning * into v_record;
  else
    v_idempotency_key := 'admin-correction-' || gen_random_uuid()::text;
    insert into public.attendance_records (
      company_id, employee_id, attendance_date, status,
      check_in_at, check_out_at, verified, verification_status,
      idempotency_key, sync_status, correction_requested
    ) values (
      p_company_id, p_employee_id, p_attendance_date, p_status,
      p_check_in_at, p_check_out_at, false, 'UNAVAILABLE',
      v_idempotency_key, 'SYNCED', false
    )
    returning * into v_record;
  end if;

  insert into public.audit_logs (
    company_id, actor_id, action, entity_type, entity_id,
    before_state, after_state
  ) values (
    p_company_id, auth.uid(), 'ADMIN_CORRECT_ATTENDANCE',
    'attendance_record', v_record.id, v_before_state,
    jsonb_build_object(
      'attendance_date', p_attendance_date,
      'status', p_status,
      'check_in_at', p_check_in_at,
      'check_out_at', p_check_out_at,
      'reason', trim(p_reason)
    )
  );

  return v_record.id;
end;
$$;

revoke all on function public.admin_correct_attendance(
  uuid, uuid, date, public.attendance_status, timestamptz, timestamptz, text
) from public, anon;

grant execute on function public.admin_correct_attendance(
  uuid, uuid, date, public.attendance_status, timestamptz, timestamptz, text
) to authenticated;

-- END SOURCE: 20261128000100_admin_attendance_corrections.sql

-- BEGIN SOURCE: 20261129000500_qr_attendance_and_leave_permissions.sql

grant select, insert, update on table public.shifts to authenticated;

grant select, insert, update on table public.leave_types to authenticated;

grant select, insert, update, delete on table public.company_holidays to authenticated;

alter table public.qr_tokens
  add column if not exists use_count integer not null default 0,
  add column if not exists max_uses integer not null default 1;

alter table public.qr_tokens
  drop constraint if exists qr_tokens_use_limits_check;

alter table public.qr_tokens
  DROP CONSTRAINT IF EXISTS qr_tokens_use_limits_check, ADD CONSTRAINT qr_tokens_use_limits_check
  check (use_count >= 0 and max_uses > 0 and use_count <= max_uses);

create or replace function public.count_attendance_qr_token_use()
returns trigger
language plpgsql
set search_path = public
as $$
begin
  -- The attendance RPC claims a token by setting used_at; keep it active until its use limit.
  if old.used_at is null and new.used_at is not null then
    new.use_count := old.use_count + 1;
    if new.use_count < new.max_uses then
      new.used_at := null;
    end if;
  end if;
  return new;
end;
$$;

drop trigger if exists qr_tokens_count_use on public.qr_tokens;

DROP TRIGGER IF EXISTS qr_tokens_count_use ON public.qr_tokens;
create trigger qr_tokens_count_use
before update of used_at on public.qr_tokens
for each row
execute function public.count_attendance_qr_token_use();

drop policy if exists shifts_admin_insert on public.shifts;

DROP POLICY IF EXISTS shifts_admin_insert ON public.shifts;
create policy shifts_admin_insert on public.shifts
for insert to authenticated
with check (public.has_company_role(company_id, array['COMPANY_ADMIN']::public.company_role[]));

drop policy if exists shifts_admin_update on public.shifts;

DROP POLICY IF EXISTS shifts_admin_update ON public.shifts;
create policy shifts_admin_update on public.shifts
for update to authenticated
using (public.has_company_role(company_id, array['COMPANY_ADMIN']::public.company_role[]))
with check (public.has_company_role(company_id, array['COMPANY_ADMIN']::public.company_role[]));

drop policy if exists leave_types_admin_insert on public.leave_types;

DROP POLICY IF EXISTS leave_types_admin_insert ON public.leave_types;
create policy leave_types_admin_insert on public.leave_types
for insert to authenticated
with check (public.has_company_role(company_id, array['COMPANY_ADMIN']::public.company_role[]));

drop policy if exists leave_types_admin_update on public.leave_types;

DROP POLICY IF EXISTS leave_types_admin_update ON public.leave_types;
create policy leave_types_admin_update on public.leave_types
for update to authenticated
using (public.has_company_role(company_id, array['COMPANY_ADMIN']::public.company_role[]))
with check (public.has_company_role(company_id, array['COMPANY_ADMIN']::public.company_role[]));

drop policy if exists company_holidays_admin_insert on public.company_holidays;

DROP POLICY IF EXISTS company_holidays_admin_insert ON public.company_holidays;
create policy company_holidays_admin_insert on public.company_holidays
for insert to authenticated
with check (public.has_company_role(company_id, array['COMPANY_ADMIN']::public.company_role[]));

drop policy if exists company_holidays_admin_update on public.company_holidays;

DROP POLICY IF EXISTS company_holidays_admin_update ON public.company_holidays;
create policy company_holidays_admin_update on public.company_holidays
for update to authenticated
using (public.has_company_role(company_id, array['COMPANY_ADMIN']::public.company_role[]))
with check (public.has_company_role(company_id, array['COMPANY_ADMIN']::public.company_role[]));

drop policy if exists company_holidays_admin_delete on public.company_holidays;

DROP POLICY IF EXISTS company_holidays_admin_delete ON public.company_holidays;
create policy company_holidays_admin_delete on public.company_holidays
for delete to authenticated
using (public.has_company_role(company_id, array['COMPANY_ADMIN']::public.company_role[]));

create or replace function public.create_attendance_qr_token(
  p_company_id uuid,
  p_valid_for_seconds integer default 120,
  p_max_uses integer default 500
)
returns table (token text, expires_at timestamptz)
language plpgsql
security definer
set search_path = public
as $$
declare
  v_token text;
  v_expires_at timestamptz;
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
  if p_valid_for_seconds is null or p_valid_for_seconds not between 30 and 900 then
    raise exception 'QR token validity must be between 30 and 900 seconds';
  end if;
  if p_max_uses is null or p_max_uses not between 1 and 1000 then
    raise exception 'QR token usage limit must be between 1 and 1000';
  end if;

  v_token := encode(public.pgcrypto_random_bytes(32), 'hex');
  v_expires_at := now() + make_interval(secs => p_valid_for_seconds);

  insert into public.qr_tokens (company_id, token_hash, expires_at, max_uses)
  values (
    p_company_id,
    encode(public.pgcrypto_digest(v_token, 'sha256'), 'hex'),
    v_expires_at,
    p_max_uses
  );

  insert into public.audit_logs (
    company_id, actor_id, action, entity_type, after_state
  ) values (
    p_company_id,
    auth.uid(),
    'CREATE_ATTENDANCE_QR_TOKEN',
    'qr_token',
    jsonb_build_object('expires_at', v_expires_at, 'max_uses', p_max_uses)
  );

  return query select v_token, v_expires_at;
end;
$$;

revoke all on function public.create_attendance_qr_token(uuid, integer, integer) from public, anon;

grant execute on function public.create_attendance_qr_token(uuid, integer, integer) to authenticated;

alter function public.record_attendance_event(uuid, text, text, double precision, double precision, text)
  set search_path = public;

notify pgrst, 'reload schema';

-- END SOURCE: 20261129000500_qr_attendance_and_leave_permissions.sql

-- BEGIN SOURCE: 20261129000600_qr_token_crypto_search_path.sql

alter function public.create_attendance_qr_token(uuid, integer, integer)
  set search_path = public;

alter function public.record_attendance_event(uuid, text, text, double precision, double precision, text)
  set search_path = public;

notify pgrst, 'reload schema';

-- END SOURCE: 20261129000600_qr_token_crypto_search_path.sql

-- BEGIN SOURCE: 20261130000200_enterprise_qr_attendance.sql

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
  DROP CONSTRAINT IF EXISTS qr_tokens_status_check, ADD CONSTRAINT qr_tokens_status_check
    check (status in ('ACTIVE','EXPIRED','REVOKED')),
  DROP CONSTRAINT IF EXISTS qr_tokens_attendance_mode_check, ADD CONSTRAINT qr_tokens_attendance_mode_check
    check (attendance_mode in ('CHECK_IN','CHECK_OUT','BOTH')),
  DROP CONSTRAINT IF EXISTS qr_tokens_location_coordinates_check, ADD CONSTRAINT qr_tokens_location_coordinates_check
    check (
      (location_lat is null and location_lng is null)
      or (location_lat between -90 and 90 and location_lng between -180 and 180)
    ),
  DROP CONSTRAINT IF EXISTS qr_tokens_validity_check, ADD CONSTRAINT qr_tokens_validity_check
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
set search_path = public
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

  v_token := encode(public.pgcrypto_random_bytes(32), 'hex');
  v_hash := encode(public.pgcrypto_digest(v_token, 'sha256'), 'hex');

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
set search_path = public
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
      and token_hash = encode(public.pgcrypto_digest(btrim(p_qr_token), 'sha256'), 'hex')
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

-- END SOURCE: 20261130000200_enterprise_qr_attendance.sql

-- BEGIN SOURCE: 20261208000100_manual_attendance_statuses.sql

alter type public.attendance_status add value if not exists 'REMOTE';

alter type public.attendance_status add value if not exists 'LEAVE';

alter type public.attendance_status add value if not exists 'REGULARIZED';

-- END SOURCE: 20261208000100_manual_attendance_statuses.sql

-- BEGIN SOURCE: 20261208000200_admin_manual_attendance.sql

alter table public.attendance_records
  add column if not exists marked_by uuid references auth.users(id),
  add column if not exists source text not null default 'self',
  add column if not exists reason text;

alter table public.attendance_records
  drop constraint if exists attendance_records_source_check;

alter table public.attendance_records
  DROP CONSTRAINT IF EXISTS attendance_records_source_check, ADD CONSTRAINT attendance_records_source_check
  check (source in ('self', 'admin_manual'));

create or replace function public.admin_mark_attendance(
  p_company_id uuid,
  p_employee_id uuid,
  p_attendance_date date,
  p_punch_type text,
  p_status public.attendance_status,
  p_check_in_time time without time zone,
  p_check_out_time time without time zone,
  p_reason text
)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  v_timezone text;
  v_employee public.employees%rowtype;
  v_record public.attendance_records%rowtype;
  v_before_state jsonb;
  v_check_in_at timestamptz;
  v_check_out_at timestamptz;
  v_record_exists boolean;
begin
  if auth.uid() is null then
    raise exception 'Authentication required';
  end if;
  if not exists (
    select 1
    from public.company_members member
    where member.company_id = p_company_id
      and member.user_id = auth.uid()
      and member.role = 'COMPANY_ADMIN'
      and member.is_active
  ) then
    raise exception 'Company admin permission required';
  end if;
  if p_reason is null or length(btrim(p_reason)) < 5 or length(btrim(p_reason)) > 500 then
    raise exception 'Reason must be between 5 and 500 characters';
  end if;
  if p_punch_type is null or p_punch_type not in ('check_in', 'check_out', 'both') then
    raise exception 'Unsupported punch type';
  end if;
  if p_status is null or p_status not in ('PRESENT', 'HALF_DAY', 'REMOTE', 'LEAVE', 'REGULARIZED') then
    raise exception 'Unsupported attendance status';
  end if;
  if p_attendance_date is null then
    raise exception 'Attendance date is required';
  end if;
  if (p_punch_type = 'check_in' and (p_check_in_time is null or p_check_out_time is not null))
     or (p_punch_type = 'check_out' and (p_check_out_time is null or p_check_in_time is not null)) then
    raise exception 'Enter only the time for the selected punch type';
  end if;
  if p_status = 'LEAVE' and (p_punch_type <> 'both' or p_check_in_time is not null or p_check_out_time is not null) then
    raise exception 'Leave status must not include punch times';
  end if;
  if p_status <> 'LEAVE' and p_punch_type = 'both'
     and (p_check_in_time is null or p_check_out_time is null) then
    raise exception 'Both check-in and check-out times are required for both-punch entry';
  end if;
  if p_attendance_date > (now() at time zone coalesce(
    (select company.timezone from public.companies company where company.id = p_company_id),
    'Asia/Kolkata'
  ))::date then
    raise exception 'Future attendance dates are not allowed';
  end if;

  select *
  into v_employee
  from public.employees
  where id = p_employee_id
    and company_id = p_company_id
    and employment_status = 'ACTIVE'
  for update;
  if not found then
    raise exception 'Active employee does not belong to this company';
  end if;

  select coalesce(company.timezone, 'Asia/Kolkata')
  into v_timezone
  from public.companies company
  where company.id = p_company_id;
  if not found then
    raise exception 'Company not found';
  end if;

  select *
  into v_record
  from public.attendance_records
  where company_id = p_company_id
    and employee_id = p_employee_id
    and attendance_date = p_attendance_date
  for update;
  v_record_exists := found;

  v_check_in_at := case
    when p_status = 'LEAVE' then null
    when p_punch_type = 'both' then
      case when p_check_in_time is null then null
        else (p_attendance_date + p_check_in_time) at time zone v_timezone end
    when p_punch_type = 'check_in' then
      (p_attendance_date + p_check_in_time) at time zone v_timezone
    else v_record.check_in_at
  end;
  v_check_out_at := case
    when p_status = 'LEAVE' then null
    when p_punch_type = 'both' then
      case when p_check_out_time is null then null
        else (p_attendance_date + p_check_out_time) at time zone v_timezone end
    when p_punch_type = 'check_out' then
      (p_attendance_date + p_check_out_time) at time zone v_timezone
    else v_record.check_out_at
  end;

  if p_status <> 'LEAVE' and v_check_in_at is null then
    raise exception 'A check-in time is required for this attendance status';
  end if;
  if v_check_out_at is not null and v_check_in_at is null then
    raise exception 'Check-in time is required when a check-out time is set';
  end if;
  if v_check_in_at is not null and v_check_out_at is not null
     and v_check_out_at <= v_check_in_at then
    raise exception 'Check-out time must be after check-in time';
  end if;

  perform set_config('app.admin_manual_attendance', 'on', true);
  if v_record_exists then
    v_before_state := jsonb_build_object(
      'status', v_record.status,
      'check_in_at', v_record.check_in_at,
      'check_out_at', v_record.check_out_at,
      'source', v_record.source,
      'marked_by', v_record.marked_by,
      'reason', v_record.reason
    );
    update public.attendance_records
    set status = p_status,
        check_in_at = v_check_in_at,
        check_out_at = v_check_out_at,
        check_in_lat = null,
        check_in_lng = null,
        check_out_lat = null,
        check_out_lng = null,
        verified = false,
        verification_status = 'UNAVAILABLE',
        source = 'admin_manual',
        marked_by = auth.uid(),
        reason = btrim(p_reason),
        correction_requested = false,
        sync_status = 'SYNCED',
        updated_at = now()
    where id = v_record.id
    returning * into v_record;
  else
    insert into public.attendance_records (
      company_id, employee_id, attendance_date, status,
      check_in_at, check_out_at, verified, verification_status,
      idempotency_key, sync_status, correction_requested,
      source, marked_by, reason
    ) values (
      p_company_id, p_employee_id, p_attendance_date, p_status,
      v_check_in_at, v_check_out_at, false, 'UNAVAILABLE',
      'admin-manual-' || gen_random_uuid()::text, 'SYNCED', false,
      'admin_manual', auth.uid(), btrim(p_reason)
    )
    on conflict (company_id, employee_id, attendance_date) do nothing
    returning * into v_record;
    if not found then
      select *
      into v_record
      from public.attendance_records
      where company_id = p_company_id
        and employee_id = p_employee_id
        and attendance_date = p_attendance_date
      for update;
      if not found then
        raise exception 'Attendance record changed concurrently; retry the request';
      end if;

      v_check_in_at := case
        when p_status = 'LEAVE' then null
        when p_punch_type = 'both' then
          case when p_check_in_time is null then null
            else (p_attendance_date + p_check_in_time) at time zone v_timezone end
        when p_punch_type = 'check_in' then
          (p_attendance_date + p_check_in_time) at time zone v_timezone
        else v_record.check_in_at
      end;
      v_check_out_at := case
        when p_status = 'LEAVE' then null
        when p_punch_type = 'both' then
          case when p_check_out_time is null then null
            else (p_attendance_date + p_check_out_time) at time zone v_timezone end
        when p_punch_type = 'check_out' then
          (p_attendance_date + p_check_out_time) at time zone v_timezone
        else v_record.check_out_at
      end;

      if p_status <> 'LEAVE' and v_check_in_at is null then
        raise exception 'A check-in time is required for this attendance status';
      end if;
      if v_check_out_at is not null and v_check_in_at is null then
        raise exception 'Check-in time is required when a check-out time is set';
      end if;
      if v_check_in_at is not null and v_check_out_at is not null
         and v_check_out_at <= v_check_in_at then
        raise exception 'Check-out time must be after check-in time';
      end if;

      v_before_state := jsonb_build_object(
        'status', v_record.status,
        'check_in_at', v_record.check_in_at,
        'check_out_at', v_record.check_out_at,
        'source', v_record.source,
        'marked_by', v_record.marked_by,
        'reason', v_record.reason
      );
      update public.attendance_records
      set status = p_status,
          check_in_at = v_check_in_at,
          check_out_at = v_check_out_at,
          check_in_lat = null,
          check_in_lng = null,
          check_out_lat = null,
          check_out_lng = null,
          verified = false,
          verification_status = 'UNAVAILABLE',
          source = 'admin_manual',
          marked_by = auth.uid(),
          reason = btrim(p_reason),
          correction_requested = false,
          sync_status = 'SYNCED',
          updated_at = now()
      where id = v_record.id
      returning * into v_record;
    end if;
  end if;

  insert into public.audit_logs (
    company_id, actor_id, action, entity_type, entity_id, before_state, after_state
  ) values (
    p_company_id, auth.uid(), 'ADMIN_MANUAL_ATTENDANCE',
    'attendance_record', v_record.id, v_before_state,
    jsonb_build_object(
      'attendance_date', p_attendance_date,
      'status', p_status,
      'check_in_at', v_record.check_in_at,
      'check_out_at', v_record.check_out_at,
      'source', v_record.source,
      'marked_by', v_record.marked_by,
      'reason', v_record.reason
    )
  );
  return v_record.id;
end;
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
set search_path = public
as $$
declare
  v_record public.attendance_records%rowtype;
  v_before_state jsonb;
  v_idempotency_key text;
begin
  if auth.uid() is null then
    raise exception 'Authentication required';
  end if;
  if not exists (
    select 1
    from public.company_members member
    where member.company_id = p_company_id
      and member.user_id = auth.uid()
      and member.role = 'COMPANY_ADMIN'
      and member.is_active
  ) then
    raise exception 'Company admin permission required';
  end if;
  if p_reason is null or length(btrim(p_reason)) < 5 or length(btrim(p_reason)) > 500 then
    raise exception 'Correction reason must be between 5 and 500 characters';
  end if;
  if p_attendance_date is null then
    raise exception 'Attendance date is required';
  end if;
  if p_status is null or p_status not in (
    'PRESENT', 'ABSENT', 'HALF_DAY', 'LATE', 'EARLY_DEPARTURE', 'ON_LEAVE'
  ) then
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

  perform 1
  from public.employees
  where id = p_employee_id
    and company_id = p_company_id
    and employment_status = 'ACTIVE'
  for update;
  if not found then
    raise exception 'Active employee does not belong to this company';
  end if;

  select *
  into v_record
  from public.attendance_records
  where company_id = p_company_id
    and employee_id = p_employee_id
    and attendance_date = p_attendance_date
  for update;

  if found then
    if p_check_in_at is distinct from v_record.check_in_at
       or p_check_out_at is distinct from v_record.check_out_at then
      raise exception 'Status correction cannot change punch times; use manual attendance with an audit reason';
    end if;
    v_before_state := jsonb_build_object(
      'status', v_record.status,
      'check_in_at', v_record.check_in_at,
      'check_out_at', v_record.check_out_at,
      'source', v_record.source,
      'marked_by', v_record.marked_by,
      'reason', v_record.reason
    );
    update public.attendance_records
    set status = p_status,
        source = 'admin_manual',
        marked_by = auth.uid(),
        reason = btrim(p_reason),
        correction_requested = false,
        sync_status = 'SYNCED',
        updated_at = now()
    where id = v_record.id
    returning * into v_record;
  else
    if p_check_in_at is not null or p_check_out_at is not null then
      raise exception 'Status corrections cannot create punch times; use manual attendance with an audit reason';
    end if;
    v_idempotency_key := 'admin-correction-' || gen_random_uuid()::text;
    insert into public.attendance_records (
      company_id, employee_id, attendance_date, status,
      verified, verification_status, idempotency_key, sync_status,
      correction_requested, source, marked_by, reason
    ) values (
      p_company_id, p_employee_id, p_attendance_date, p_status,
      false, 'UNAVAILABLE', v_idempotency_key, 'SYNCED',
      false, 'admin_manual', auth.uid(), btrim(p_reason)
    )
    returning * into v_record;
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
      'source', v_record.source,
      'marked_by', v_record.marked_by,
      'reason', v_record.reason
    )
  );
  return v_record.id;
end;
$$;

create or replace function public.guard_attendance_record_attempt_write()
returns trigger
language plpgsql
security definer
set search_path = public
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

revoke all on function public.admin_mark_attendance(
  uuid, uuid, date, text, public.attendance_status, time without time zone, time without time zone, text
) from public, anon;

grant execute on function public.admin_mark_attendance(
  uuid, uuid, date, text, public.attendance_status, time without time zone, time without time zone, text
) to authenticated;

revoke all on function public.admin_correct_attendance(
  uuid, uuid, date, public.attendance_status, timestamptz, timestamptz, text
) from public, anon;

grant execute on function public.admin_correct_attendance(
  uuid, uuid, date, public.attendance_status, timestamptz, timestamptz, text
) to authenticated;

revoke all on function public.guard_attendance_record_attempt_write() from public, anon, authenticated;

-- END SOURCE: 20261208000200_admin_manual_attendance.sql
