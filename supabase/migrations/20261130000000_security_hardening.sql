alter table public.employees
  add column if not exists biometric_subject_id text;

alter table public.attendance_verifications
  add column if not exists provider_request_id text,
  add column if not exists provider_subject_id text,
  add column if not exists provider_model text;

alter table public.attendance_records
  drop constraint if exists attendance_records_check_times_check;
alter table public.attendance_records
  add constraint attendance_records_check_times_check
  check (
    (check_out_at is null or check_in_at is not null)
    and (check_out_at is null or check_in_at is null or check_out_at > check_in_at)
  );

create unique index if not exists company_applications_pending_unique_idx
  on public.company_applications(applicant_id, lower(btrim(company_name)))
  where status = 'PENDING';

create unique index if not exists employees_active_email_unique_idx
  on public.employees(company_id, lower(btrim(email)))
  where employment_status = 'ACTIVE' and email is not null;

alter table public.leave_balances
  drop constraint if exists leave_balances_non_negative_check;
alter table public.leave_balances
  add constraint leave_balances_non_negative_check
  check (used >= 0 and accrued >= 0 and opening_balance >= 0);

create index if not exists company_members_active_user_company_idx
  on public.company_members(user_id, company_id)
  where is_active;

create index if not exists employees_company_active_user_idx
  on public.employees(company_id, user_id)
  where employment_status = 'ACTIVE';

create index if not exists attendance_events_company_employee_occurred_idx
  on public.attendance_events(company_id, employee_id, occurred_at desc);

create index if not exists leave_requests_company_status_dates_idx
  on public.leave_requests(company_id, status, start_date, end_date);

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
set search_path = public, extensions
as $$
declare
  v_employee public.employees%rowtype;
  v_record public.attendance_records%rowtype;
  v_event_id uuid;
  v_existing_event public.attendance_events%rowtype;
  v_today date := (now() at time zone coalesce((
    select timezone from public.company_settings where company_id = p_company_id
  ), 'Asia/Kolkata'))::date;
  v_inside_geofence boolean := false;
  v_has_active_geofence boolean := false;
  v_remote_allowed boolean := false;
  v_qr_valid boolean := false;
  v_qr_token_id uuid;
begin
  if auth.uid() is null then
    raise exception 'Authentication required';
  end if;
  if p_event_type not in ('CHECK_IN','CHECK_OUT','BREAK_START','BREAK_END') then
    raise exception 'Unsupported attendance event';
  end if;
  if p_idempotency_key is null or char_length(trim(p_idempotency_key)) < 16 then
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
    and employment_status = 'ACTIVE'
  limit 1;
  if not found then
    raise exception 'No active employee profile is linked to this account';
  end if;

  select *
  into v_existing_event
  from public.attendance_events
  where company_id = p_company_id
    and idempotency_key = p_idempotency_key
  for update;
  if found then
    if v_existing_event.employee_id <> v_employee.id then
      raise exception 'Idempotency key belongs to another employee';
    end if;
    return v_existing_event.id;
  end if;

  select remote_attendance_enabled
  into v_remote_allowed
  from public.company_settings
  where company_id = p_company_id;
  v_remote_allowed := coalesce(v_remote_allowed, false);

  select exists (
    select 1
    from public.geofences
    where company_id = p_company_id and is_active
  ) into v_has_active_geofence;

  if p_latitude is not null and p_longitude is not null
     and p_latitude between -90 and 90
     and p_longitude between -180 and 180 then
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
  else
    v_inside_geofence := false;
  end if;

  if p_qr_token is not null and p_event_type in ('CHECK_IN','CHECK_OUT') then
    update public.qr_tokens
    set used_at = now()
    where company_id = p_company_id
      and token_hash = encode(digest(trim(p_qr_token), 'sha256'), 'hex')
      and expires_at > now()
      and used_at is null
    returning id into v_qr_token_id;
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
      raise exception 'Employee has already checked in today';
    end if;
    insert into public.attendance_records (
      company_id, employee_id, attendance_date, status,
      check_in_at, check_in_lat, check_in_lng,
      verified, verification_status, idempotency_key, sync_status
    ) values (
      p_company_id, v_employee.id, v_today, 'PRESENT', now(),
      p_latitude, p_longitude, false, 'UNAVAILABLE', p_idempotency_key, 'SYNCED'
    )
    on conflict (company_id, employee_id, attendance_date)
    do update set
      check_in_at = coalesce(attendance_records.check_in_at, now()),
      check_in_lat = coalesce(attendance_records.check_in_lat, p_latitude),
      check_in_lng = coalesce(attendance_records.check_in_lng, p_longitude),
      sync_status = 'SYNCED',
      updated_at = now()
    returning * into v_record;
  elsif p_event_type = 'CHECK_OUT' then
    if not found or v_record.check_in_at is null then
      raise exception 'Check-in is required before check-out';
    end if;
    if v_record.check_out_at is not null then
      raise exception 'Employee has already checked out today';
    end if;
    if exists (
      select 1 from public.attendance_breaks
      where attendance_record_id = v_record.id and ended_at is null
    ) then
      raise exception 'All breaks must be ended before check-out';
    end if;
    update public.attendance_records
    set check_out_at = now(),
        check_out_lat = p_latitude,
        check_out_lng = p_longitude,
        sync_status = 'SYNCED',
        updated_at = now()
    where id = v_record.id
    returning * into v_record;
  elsif p_event_type = 'BREAK_START' then
    if not found or v_record.check_in_at is null or v_record.check_out_at is not null then
      raise exception 'A valid active check-in is required before starting a break';
    end if;
  elsif p_event_type = 'BREAK_END' then
    if not found or v_record.check_in_at is null or v_record.check_out_at is not null then
      raise exception 'A valid active check-in is required before ending a break';
    end if;
  end if;

  insert into public.attendance_events (
    company_id, employee_id, event_type, occurred_at, latitude, longitude,
    idempotency_key, payload, sync_status
  ) values (
    p_company_id, v_employee.id, p_event_type, now(), p_latitude, p_longitude,
    p_idempotency_key,
    jsonb_build_object(
      'inside_geofence', v_inside_geofence,
      'remote_allowed', v_remote_allowed,
      'qr_valid', v_qr_valid
    ),
    'SYNCED'
  )
  returning id into v_event_id;

  if p_event_type = 'BREAK_START' then
    insert into public.attendance_breaks (company_id, attendance_record_id, started_at)
    select p_company_id, v_record.id, now()
    where not exists (
      select 1
      from public.attendance_breaks
      where attendance_record_id = v_record.id and ended_at is null
    );
  elsif p_event_type = 'BREAK_END' then
    update public.attendance_breaks
    set ended_at = now()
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

revoke all on function public.record_attendance_event(uuid, text, text, double precision, double precision, text) from public, anon;
grant execute on function public.record_attendance_event(uuid, text, text, double precision, double precision, text) to authenticated;

create or replace function public.set_employee_access_status(
  p_company_id uuid,
  p_employee_id uuid,
  p_is_active boolean
)
returns boolean
language plpgsql
security definer
set search_path = public
as $$
declare
  v_employee public.employees%rowtype;
begin
  if auth.uid() is null then
    raise exception 'Authentication required';
  end if;
  if not public.has_company_role(p_company_id, array['COMPANY_ADMIN']::public.company_role[]) then
    raise exception 'Company admin permission required';
  end if;
  if p_is_active is null then
    raise exception 'Active status is required';
  end if;

  select * into v_employee
  from public.employees
  where id = p_employee_id and company_id = p_company_id
  for update;
  if not found then
    raise exception 'Employee not found';
  end if;

  update public.employees
  set employment_status = case when p_is_active then 'ACTIVE' else 'INACTIVE' end,
      updated_at = now()
  where id = p_employee_id and company_id = p_company_id;

  if v_employee.user_id is not null then
    if p_is_active then
      update public.company_members
      set is_active = true
      where company_id = p_company_id
        and user_id = v_employee.user_id
        and role = 'EMPLOYEE';
      if not found then
        insert into public.company_members (company_id, user_id, role, is_active)
        values (p_company_id, v_employee.user_id, 'EMPLOYEE', true)
        on conflict (company_id, user_id) do update
        set is_active = true
        where company_members.role = 'EMPLOYEE';
      end if;
    else
      update public.company_members
      set is_active = false
      where company_id = p_company_id
        and user_id = v_employee.user_id;
    end if;
  end if;

  insert into public.audit_logs (
    company_id, actor_id, action, entity_type, entity_id, before_state, after_state
  ) values (
    p_company_id, auth.uid(),
    case when p_is_active then 'REACTIVATE_EMPLOYEE_ACCESS' else 'DEACTIVATE_EMPLOYEE_ACCESS' end,
    'employee', p_employee_id,
    jsonb_build_object('employment_status', v_employee.employment_status),
    jsonb_build_object(
      'employment_status', case when p_is_active then 'ACTIVE' else 'INACTIVE' end,
      'all_company_memberships_revoked', not p_is_active
    )
  );
  return true;
end;
$$;

revoke all on function public.set_employee_access_status(uuid, uuid, boolean) from public, anon;
grant execute on function public.set_employee_access_status(uuid, uuid, boolean) to authenticated;

create or replace function public.record_attendance_biometric(
  p_company_id uuid,
  p_attendance_record_id uuid,
  p_storage_path text,
  p_consent boolean
)
returns uuid
language plpgsql
security definer
set search_path = public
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
  if not p_consent then
    raise exception 'Explicit biometric consent is required';
  end if;
  if p_storage_path is null or p_storage_path !~* (
    '^' || p_company_id::text || '/' || p_attendance_record_id::text ||
    '/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\.jpg$'
  ) then
    raise exception 'Verification image path is invalid';
  end if;
  if not public.has_company_access(p_company_id) then
    raise exception 'No access to company';
  end if;

  select * into v_record
  from public.attendance_records
  where id = p_attendance_record_id and company_id = p_company_id;
  if not found then
    raise exception 'Attendance record not found';
  end if;

  select * into v_employee
  from public.employees
  where id = v_record.employee_id
    and company_id = p_company_id
    and user_id = auth.uid()
    and employment_status = 'ACTIVE';
  if not found then
    raise exception 'Cannot attach biometric verification to another or inactive employee';
  end if;
  if v_employee.biometric_subject_id is null or char_length(trim(v_employee.biometric_subject_id)) < 8 then
    raise exception 'Employee biometric enrollment is required';
  end if;

  if not exists (
    select 1
    from storage.objects
    where bucket_id = 'attendance-verifications'
      and name = p_storage_path
  ) then
    raise exception 'Verification image was not uploaded to the attendance record';
  end if;

  select biometric_retention_days
  into v_retention_days
  from public.company_settings
  where company_id = p_company_id;
  v_retention_days := least(greatest(coalesce(v_retention_days, 30), 1), 365);

  insert into public.attendance_photos (
    company_id, attendance_record_id, storage_path, consent_at, retained_until
  ) values (
    p_company_id, p_attendance_record_id, p_storage_path, now(),
    now() + make_interval(days => v_retention_days)
  ) returning id into v_photo_id;

  insert into public.attendance_verifications (
    company_id, attendance_record_id, provider, verification_status,
    confidence, liveness_verified, verified_at,
    provider_subject_id
  ) values (
    p_company_id, p_attendance_record_id, null, 'UNAVAILABLE',
    null, false, null, v_employee.biometric_subject_id
  ) returning id into v_verification_id;

  update public.attendance_records
  set verified = false,
      verification_status = 'UNAVAILABLE',
      updated_at = now()
  where id = p_attendance_record_id;

  insert into public.audit_logs (
    company_id, actor_id, action, entity_type, entity_id, after_state
  ) values (
    p_company_id, auth.uid(), 'SUBMIT_BIOMETRIC_CONSENT',
    'attendance_record', p_attendance_record_id,
    jsonb_build_object(
      'photo_id', v_photo_id,
      'verification_id', v_verification_id,
      'verification_status', 'UNAVAILABLE',
      'retention_days', v_retention_days
    )
  );
  return v_verification_id;
end;
$$;

revoke all on function public.record_attendance_biometric(uuid, uuid, text, boolean) from public, anon;
grant execute on function public.record_attendance_biometric(uuid, uuid, text, boolean) to authenticated;

revoke execute on function public.is_super_admin() from public, anon;
revoke execute on function public.has_company_access(uuid) from public, anon;
revoke execute on function public.has_company_role(uuid, public.company_role[]) from public, anon;
grant execute on function public.is_super_admin() to authenticated;
grant execute on function public.has_company_access(uuid) to authenticated;
grant execute on function public.has_company_role(uuid, public.company_role[]) to authenticated;
