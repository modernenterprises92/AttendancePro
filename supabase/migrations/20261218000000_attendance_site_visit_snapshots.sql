do $$
begin
  if exists (
    select 1
    from public.employees
    where user_id is not null
      and employment_status = 'ACTIVE'
    group by company_id, user_id
    having count(*) > 1
  ) then
    raise exception 'An account is linked to multiple active employee profiles in one company; resolve the duplicates before applying site visits';
  end if;
end;
$$;

create unique index if not exists employees_one_active_profile_per_company_user_idx
  on public.employees(company_id, user_id)
  where user_id is not null and employment_status = 'ACTIVE';

create table if not exists public.attendance_site_visits (
  id uuid primary key default gen_random_uuid(),
  company_id uuid not null references public.companies(id) on delete cascade,
  employee_id uuid not null,
  attendance_record_id uuid references public.attendance_records(id) on delete set null,
  attendance_date date not null,
  site_id uuid,
  qr_token_id uuid references public.qr_tokens(id) on delete set null,
  geofence_id uuid references public.geofences(id) on delete set null,
  site_name text,
  site_gps_lat double precision,
  site_gps_lng double precision,
  gps_lat double precision not null,
  gps_lng double precision not null,
  check_in_at timestamptz not null,
  check_out_at timestamptz,
  check_out_gps_lat double precision,
  check_out_gps_lng double precision,
  check_out_qr_token_id uuid references public.qr_tokens(id) on delete set null,
  check_out_geofence_id uuid references public.geofences(id) on delete set null,
  duration_minutes integer,
  verification_method text not null,
  verification_status text not null default 'VERIFIED',
  verified_at timestamptz not null,
  check_out_verification_method text,
  check_out_verification_status text,
  check_out_verified_at timestamptz,
  note text,
  check_out_note text,
  actor_user_id uuid references auth.users(id) on delete set null,
  closure_reason text check (
    closure_reason is null
    or closure_reason in ('EXPLICIT_CHECK_OUT', 'AUTO_CLOSED_ON_NEXT_CHECK_IN')
  ),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint attendance_site_visits_employee_company_fkey
    foreign key (employee_id, company_id)
    references public.employees(id, company_id) on delete cascade,
  constraint attendance_site_visits_site_company_fkey
    foreign key (site_id, company_id)
    references public.company_branches(id, company_id) on delete restrict,
  constraint attendance_site_visits_site_coordinates_check
    check (
      (site_gps_lat is null and site_gps_lng is null)
      or (
        site_gps_lat between -90 and 90
        and site_gps_lng between -180 and 180
      )
    ),
  constraint attendance_site_visits_check_in_coordinates_check
    check (gps_lat between -90 and 90 and gps_lng between -180 and 180),
  constraint attendance_site_visits_check_out_coordinates_check
    check (
      (check_out_gps_lat is null and check_out_gps_lng is null)
      or (
        check_out_gps_lat between -90 and 90
        and check_out_gps_lng between -180 and 180
      )
    ),
  constraint attendance_site_visits_verification_check
    check (
      verification_method in ('QR_SITE', 'QR_GEOFENCE', 'REMOTE_GPS', 'REMOTE_GEOFENCE')
      and verification_status = 'VERIFIED'
    ),
  constraint attendance_site_visits_checkout_verification_check
    check (
      check_out_verification_method is null
      or check_out_verification_method in ('QR_SITE', 'QR_GEOFENCE', 'REMOTE_GPS', 'REMOTE_GEOFENCE')
    ),
  constraint attendance_site_visits_close_state_check
    check ((check_out_at is null) = (closure_reason is null)),
  constraint attendance_site_visits_duration_check
    check (
      (check_out_at is null and duration_minutes is null)
      or (check_out_at is not null and duration_minutes >= 0)
    ),
  constraint attendance_site_visits_close_time_check
    check (check_out_at is null or check_out_at >= check_in_at),
  constraint attendance_site_visits_note_check
    check (
      (note is null or length(btrim(note)) between 1 and 500)
      and (check_out_note is null or length(btrim(check_out_note)) between 1 and 500)
    )
);

create index if not exists attendance_site_visits_record_started_idx
  on public.attendance_site_visits(company_id, attendance_record_id, check_in_at);
create index if not exists attendance_site_visits_employee_started_idx
  on public.attendance_site_visits(company_id, employee_id, attendance_date, check_in_at desc);
create unique index if not exists attendance_site_visits_one_open_per_employee_idx
  on public.attendance_site_visits(company_id, employee_id)
  where check_out_at is null;

alter table public.attendance_site_visits enable row level security;
alter table public.attendance_site_visits force row level security;
revoke all on table public.attendance_site_visits from public, anon, authenticated;
grant select on table public.attendance_site_visits to authenticated;
grant select, insert, update, delete on table public.attendance_site_visits to service_role;

do $$
declare
  v_policy record;
begin
  for v_policy in
    select policyname
    from pg_policies
    where schemaname = 'public'
      and tablename = 'attendance_site_visits'
  loop
    execute format('drop policy if exists %I on public.attendance_site_visits', v_policy.policyname);
  end loop;
end;
$$;

create policy attendance_site_visits_scoped_select
on public.attendance_site_visits
for select to authenticated
using (
  public.has_company_access(company_id)
  and (
    exists (
      select 1
      from public.employees employee
      where employee.id = attendance_site_visits.employee_id
        and employee.company_id = attendance_site_visits.company_id
        and employee.user_id = auth.uid()
    )
    or public.has_company_role(
      company_id,
      array['COMPANY_ADMIN', 'MANAGER']::public.company_role[]
    )
  )
);

create or replace function public.record_attendance_site_visit(
  p_company_id uuid,
  p_action text,
  p_qr_token text,
  p_latitude double precision,
  p_longitude double precision,
  p_note text default null
)
returns public.attendance_site_visits
language plpgsql
security definer
set search_path = public, extensions, pg_temp
as $$
declare
  v_now timestamptz := clock_timestamp();
  v_timezone text;
  v_today date;
  v_employee public.employees%rowtype;
  v_settings public.company_settings%rowtype;
  v_qr public.qr_tokens%rowtype;
  v_site_id uuid;
  v_site_name text;
  v_geofence_id uuid;
  v_geofence_latitude double precision;
  v_geofence_longitude double precision;
  v_site_latitude double precision;
  v_site_longitude double precision;
  v_require_geofence boolean := false;
  v_verification_method text;
  v_open_visit public.attendance_site_visits%rowtype;
  v_visit public.attendance_site_visits%rowtype;
  v_attendance_record_id uuid;
begin
  if auth.uid() is null then
    raise exception 'Authentication required';
  end if;
  if p_action not in ('SITE_CHECK_IN', 'SITE_CHECK_OUT') then
    raise exception 'Action must be SITE_CHECK_IN or SITE_CHECK_OUT';
  end if;
  if p_company_id is null or not exists (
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
  if p_latitude is null or p_longitude is null
     or p_latitude not between -90 and 90
     or p_longitude not between -180 and 180 then
    raise exception 'Valid current GPS coordinates are required for a site visit';
  end if;
  if p_note is not null
     and (length(btrim(p_note)) < 1 or length(btrim(p_note)) > 500) then
    raise exception 'Site visit note must be at most 500 characters';
  end if;

  select * into v_settings
  from public.company_settings settings
  where settings.company_id = p_company_id
  for share;
  if not found or v_settings.gps_attendance_enabled is distinct from true then
    raise exception 'GPS attendance is disabled by the company';
  end if;

  select * into v_employee
  from public.employees employee
  where employee.company_id = p_company_id
    and employee.user_id = auth.uid()
    and employee.employment_status = 'ACTIVE'
  for update;
  if not found then
    raise exception 'One active employee profile linked to this account is required';
  end if;

  perform pg_advisory_xact_lock(
    hashtextextended(p_company_id::text || ':' || v_employee.id::text, 0)
  );

  v_timezone := coalesce(
    nullif(v_settings.timezone, ''),
    (select nullif(company.timezone, '') from public.companies company where company.id = p_company_id),
    'Asia/Kolkata'
  );
  v_today := (v_now at time zone v_timezone)::date;

  if nullif(btrim(coalesce(p_qr_token, '')), '') is not null then
    select * into v_qr
    from public.qr_tokens qr
    where qr.company_id = p_company_id
      and qr.token_hash = encode(digest(btrim(p_qr_token), 'sha256'), 'hex')
    for update;
    if not found
       or v_qr.status <> 'ACTIVE'
       or v_qr.revoked_at is not null
       or v_qr.valid_from > v_now
       or v_qr.expires_at <= v_now
       or (v_qr.max_uses is not null and v_qr.use_count >= v_qr.max_uses) then
      raise exception 'Attendance QR is invalid or unavailable';
    end if;
    if (p_action = 'SITE_CHECK_IN' and v_qr.attendance_mode not in ('CHECK_IN', 'BOTH'))
       or (p_action = 'SITE_CHECK_OUT' and v_qr.attendance_mode not in ('CHECK_OUT', 'BOTH')) then
      raise exception 'Attendance QR does not allow this site visit action';
    end if;
    v_site_id := v_qr.branch_id;
    if v_site_id is not null then
      if not exists (
        select 1
        from public.company_branches branch
        where branch.id = v_site_id
          and branch.company_id = p_company_id
          and branch.is_active
      ) then
        raise exception 'QR attendance site is no longer active';
      end if;
      if not public.employee_is_authorized_for_site(
        p_company_id, v_employee.id, v_site_id
      ) then
        raise exception 'Employee is not authorized for this active QR site';
      end if;
    end if;
  elsif p_action = 'SITE_CHECK_IN' then
    if v_settings.remote_attendance_enabled is distinct from true then
      raise exception 'A valid site QR or company-enabled remote attendance is required';
    end if;
    if v_employee.attendance_mode = 'QR_GPS' then
      raise exception 'This employee attendance mode requires a valid QR site';
    end if;
  end if;

  if p_action = 'SITE_CHECK_OUT' then
    select * into v_open_visit
    from public.attendance_site_visits visit
    where visit.company_id = p_company_id
      and visit.employee_id = v_employee.id
      and visit.attendance_date = v_today
      and visit.check_out_at is null
    for update;
    if not found then
      raise exception 'No open site visit exists for this employee today';
    end if;
  end if;

  v_require_geofence := v_settings.geofencing_enabled and (
    v_employee.geofence_required
    or cardinality(coalesce(v_employee.assigned_geofence_ids, '{}'::uuid[])) > 0
    or v_employee.assigned_geofence_id is not null
    or v_qr.id is not null
    or (
      v_settings.remote_attendance_enabled is distinct from true
      and exists (
        select 1
        from public.geofences fence
        where fence.company_id = p_company_id
          and fence.is_active
      )
    )
  );

  if v_require_geofence then
    select fence.id, fence.latitude, fence.longitude
    into v_geofence_id, v_geofence_latitude, v_geofence_longitude
    from public.geofences fence
    where fence.company_id = p_company_id
      and fence.is_active
      and (
        v_site_id is null
        or fence.branch_id is null
        or fence.branch_id = v_site_id
      )
      and (
        fence.branch_id is null
        or exists (
          select 1
          from public.company_branches branch
          where branch.id = fence.branch_id
            and branch.company_id = p_company_id
            and branch.is_active
        )
      )
      and (
        (
          cardinality(coalesce(v_employee.assigned_geofence_ids, '{}'::uuid[])) = 0
          and v_employee.assigned_geofence_id is null
          and (fence.branch_id is null or fence.branch_id = v_employee.branch_id)
        )
        or fence.id = any(coalesce(v_employee.assigned_geofence_ids, '{}'::uuid[]))
        or (
          cardinality(coalesce(v_employee.assigned_geofence_ids, '{}'::uuid[])) = 0
          and fence.id = v_employee.assigned_geofence_id
        )
      )
      and 6371000 * 2 * asin(sqrt(
        sin(radians(p_latitude - fence.latitude) / 2)^2 +
        cos(radians(fence.latitude)) * cos(radians(p_latitude)) *
        sin(radians(p_longitude - fence.longitude) / 2)^2
      )) <= fence.radius_meters
    order by 6371000 * 2 * asin(sqrt(
      sin(radians(p_latitude - fence.latitude) / 2)^2 +
      cos(radians(fence.latitude)) * cos(radians(p_latitude)) *
      sin(radians(p_longitude - fence.longitude) / 2)^2
    )), fence.id
    limit 1;
    if v_geofence_id is null then
      raise exception 'Site visit GPS is outside the employee authorized active geofences';
    end if;
  end if;

  if v_qr.id is not null then
    v_site_name := coalesce(
      nullif(v_qr.location_name, ''),
      nullif(v_qr.name, '')
    );
    if v_site_id is not null then
      select coalesce(nullif(v_site_name, ''), branch.name)
      into v_site_name
      from public.company_branches branch
      where branch.id = v_site_id
        and branch.company_id = p_company_id;
    end if;
    v_site_latitude := coalesce(v_qr.location_lat, v_geofence_latitude);
    v_site_longitude := coalesce(v_qr.location_lng, v_geofence_longitude);
    v_verification_method := case
      when v_geofence_id is not null then 'QR_GEOFENCE'
      else 'QR_SITE'
    end;
  else
    v_site_name := case
      when v_geofence_id is not null then 'Remote / roving site'
      else 'Remote site'
    end;
    v_site_latitude := p_latitude;
    v_site_longitude := p_longitude;
    v_verification_method := case
      when v_geofence_id is not null then 'REMOTE_GEOFENCE'
      else 'REMOTE_GPS'
    end;
  end if;

  if p_action = 'SITE_CHECK_IN' then
    update public.attendance_site_visits visit
    set check_out_at = v_now,
        check_out_gps_lat = p_latitude,
        check_out_gps_lng = p_longitude,
        check_out_qr_token_id = v_qr.id,
        check_out_geofence_id = v_geofence_id,
        check_out_verification_method = v_verification_method,
        check_out_verification_status = 'VERIFIED',
        check_out_verified_at = v_now,
        duration_minutes = greatest(
          floor(extract(epoch from (v_now - visit.check_in_at)) / 60)::integer,
          0
        ),
        closure_reason = 'AUTO_CLOSED_ON_NEXT_CHECK_IN',
        updated_at = v_now
    where visit.company_id = p_company_id
      and visit.employee_id = v_employee.id
      and visit.check_out_at is null;

    select record.id into v_attendance_record_id
    from public.attendance_records record
    where record.company_id = p_company_id
      and record.employee_id = v_employee.id
      and record.attendance_date = v_today;

    insert into public.attendance_site_visits (
      company_id, employee_id, attendance_record_id, attendance_date,
      site_id, qr_token_id, geofence_id, site_name,
      site_gps_lat, site_gps_lng, gps_lat, gps_lng, check_in_at,
      verification_method, verification_status, verified_at,
      note, actor_user_id
    ) values (
      p_company_id, v_employee.id, v_attendance_record_id, v_today,
      v_site_id, v_qr.id, v_geofence_id, v_site_name,
      v_site_latitude, v_site_longitude, p_latitude, p_longitude, v_now,
      v_verification_method, 'VERIFIED', v_now,
      nullif(btrim(p_note), ''), auth.uid()
    )
    returning * into v_visit;

    if v_qr.id is not null then
      update public.qr_tokens
      set use_count = use_count + 1,
          used_at = case
            when max_uses is not null and use_count + 1 >= max_uses then v_now
            else used_at
          end,
          status = case
            when max_uses is not null and use_count + 1 >= max_uses then 'EXPIRED'
            else status
          end,
          qr_metadata = qr_metadata || jsonb_build_object('last_site_visit_at', v_now)
      where id = v_qr.id
        and company_id = p_company_id;
    end if;
  else
    update public.attendance_site_visits visit
    set check_out_at = v_now,
        check_out_gps_lat = p_latitude,
        check_out_gps_lng = p_longitude,
        check_out_qr_token_id = v_qr.id,
        check_out_geofence_id = v_geofence_id,
        check_out_verification_method = v_verification_method,
        check_out_verification_status = 'VERIFIED',
        check_out_verified_at = v_now,
        check_out_note = nullif(btrim(p_note), ''),
        duration_minutes = greatest(
          floor(extract(epoch from (v_now - visit.check_in_at)) / 60)::integer,
          0
        ),
        closure_reason = 'EXPLICIT_CHECK_OUT',
        updated_at = v_now
    where visit.id = v_open_visit.id
      and visit.company_id = p_company_id
    returning * into v_visit;
  end if;

  insert into public.audit_logs (
    company_id, actor_id, action, entity_type, entity_id, after_state
  ) values (
    p_company_id, auth.uid(),
    case when p_action = 'SITE_CHECK_IN'
      then 'RECORD_ATTENDANCE_SITE_CHECK_IN'
      else 'RECORD_ATTENDANCE_SITE_CHECK_OUT' end,
    'attendance_site_visit', v_visit.id,
    jsonb_build_object(
      'employee_id', v_employee.id,
      'attendance_date', v_visit.attendance_date,
      'site_id', v_visit.site_id,
      'qr_token_id', case when p_action = 'SITE_CHECK_IN' then v_visit.qr_token_id else v_visit.check_out_qr_token_id end,
      'verification_method', case when p_action = 'SITE_CHECK_IN' then v_visit.verification_method else v_visit.check_out_verification_method end,
      'closure_reason', v_visit.closure_reason
    )
  );

  return v_visit;
end;
$$;

revoke all on function public.record_attendance_site_visit(
  uuid, text, text, double precision, double precision, text
) from public, anon;
grant execute on function public.record_attendance_site_visit(
  uuid, text, text, double precision, double precision, text
) to authenticated;

do $$
declare
  v_policy record;
begin
  for v_policy in
    select policyname
    from pg_policies
    where schemaname = 'public'
      and tablename = 'attendance_breaks'
  loop
    execute format('drop policy if exists %I on public.attendance_breaks', v_policy.policyname);
  end loop;
end;
$$;

create policy attendance_breaks_scoped_select on public.attendance_breaks
for select to authenticated using (
  public.has_company_access(company_id)
  and (
    exists (
      select 1
      from public.attendance_records record
      join public.employees employee
        on employee.id = record.employee_id
       and employee.company_id = record.company_id
      where record.id = attendance_breaks.attendance_record_id
        and record.company_id = attendance_breaks.company_id
        and employee.user_id = auth.uid()
    )
    or public.has_company_role(
      company_id,
      array['COMPANY_ADMIN', 'MANAGER']::public.company_role[]
    )
  )
);

alter table public.attendance_breaks enable row level security;
alter table public.attendance_breaks force row level security;
revoke all on table public.attendance_breaks from public, anon;
revoke insert, update, delete, truncate, references, trigger
  on table public.attendance_breaks from authenticated;
grant select on table public.attendance_breaks to authenticated;
grant select, insert, update, delete on table public.attendance_breaks to service_role;

notify pgrst, 'reload schema';
