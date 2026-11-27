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
        and token_hash = encode(digest(trim(p_qr_token), 'sha256'), 'hex')
        and expires_at > now()
        and used_at is null
    ) into v_qr_valid;

    if v_qr_valid then
      update public.qr_tokens
      set used_at = now()
      where company_id = p_company_id
        and token_hash = encode(digest(trim(p_qr_token), 'sha256'), 'hex')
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
