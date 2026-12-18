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
