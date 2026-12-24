alter table public.employees
  add column if not exists assigned_geofence_ids uuid[] not null default '{}'::uuid[];

update public.employees
set assigned_geofence_ids = coalesce(
  nullif(assigned_geofence_ids, '{}'::uuid[]),
  case
    when assigned_geofence_id is null then '{}'::uuid[]
    else array[assigned_geofence_id]
  end
)
where assigned_geofence_ids is null
   or cardinality(assigned_geofence_ids) = 0
      and assigned_geofence_id is not null;

alter table public.employees
  alter column assigned_geofence_ids set default '{}'::uuid[],
  alter column assigned_geofence_ids set not null;

do $$
begin
  if exists (
    select 1
    from public.employees employee
    where cardinality(employee.assigned_geofence_ids) > 0
      and exists (
        select 1
        from unnest(employee.assigned_geofence_ids) as assigned(geofence_id)
        left join public.geofences fence
          on fence.id = assigned.geofence_id
         and fence.company_id = employee.company_id
        where fence.id is null
      )
  ) then
    raise exception 'An existing employee geofence assignment references another company or a missing geofence';
  end if;
end;
$$;

create or replace function public.sync_employee_assigned_geofence_ids()
returns trigger
language plpgsql
security definer
set search_path = public, pg_temp
as $$
begin
  if tg_op = 'INSERT'
     and cardinality(coalesce(new.assigned_geofence_ids, '{}'::uuid[])) = 0
     and new.assigned_geofence_id is not null then
    new.assigned_geofence_ids := array[new.assigned_geofence_id];
  elsif tg_op = 'UPDATE'
     and new.assigned_geofence_ids is not distinct from old.assigned_geofence_ids
     and new.assigned_geofence_id is distinct from old.assigned_geofence_id then
    new.assigned_geofence_ids := case
      when new.assigned_geofence_id is null then '{}'::uuid[]
      else array[new.assigned_geofence_id]
    end;
  else
    select coalesce(array_agg(selected.id order by selected.id), '{}'::uuid[])
    into new.assigned_geofence_ids
    from (
      select distinct geofence_id as id
      from unnest(coalesce(new.assigned_geofence_ids, '{}'::uuid[])) as selected(geofence_id)
      where geofence_id is not null
    ) selected;
    new.assigned_geofence_id := new.assigned_geofence_ids[1];
  end if;

  if exists (
    select 1
    from unnest(new.assigned_geofence_ids) as assigned(geofence_id)
    left join public.geofences fence
      on fence.id = assigned.geofence_id
     and fence.company_id = new.company_id
    where fence.id is null
  ) then
    raise exception 'Every authorized geofence must belong to the employee company';
  end if;

  return new;
end;
$$;

drop trigger if exists employees_sync_assigned_geofence_ids on public.employees;
create trigger employees_sync_assigned_geofence_ids
before insert or update of company_id, assigned_geofence_id, assigned_geofence_ids
on public.employees
for each row execute function public.sync_employee_assigned_geofence_ids();

create or replace function public.employee_is_authorized_for_site(
  p_company_id uuid,
  p_employee_id uuid,
  p_branch_id uuid
)
returns boolean
language sql
stable
security definer
set search_path = public, pg_temp
as $$
  select p_branch_id is not null
    and exists (
      select 1
      from public.company_branches branch
      where branch.id = p_branch_id
        and branch.company_id = p_company_id
        and branch.is_active
    )
    and exists (
      select 1
      from public.employees employee
      where employee.id = p_employee_id
        and employee.company_id = p_company_id
        and (
          (
            employee.branch_id = p_branch_id
            and cardinality(employee.assigned_geofence_ids) = 0
          )
          or exists (
            select 1
            from public.geofences fence
            where fence.company_id = p_company_id
              and fence.is_active
              and (fence.branch_id is null or fence.branch_id = p_branch_id)
              and (
                fence.id = employee.assigned_geofence_id
                or fence.id = any(employee.assigned_geofence_ids)
              )
              and (
                fence.branch_id is null
                or exists (
                  select 1
                  from public.company_branches fence_branch
                  where fence_branch.id = fence.branch_id
                    and fence_branch.company_id = p_company_id
                    and fence_branch.is_active
                )
              )
          )
        )
    );
$$;

create or replace function public.match_employee_attendance_geofence(
  p_company_id uuid,
  p_employee_id uuid,
  p_latitude double precision,
  p_longitude double precision
)
returns uuid
language sql
stable
security definer
set search_path = public, pg_temp
as $$
  select fence.id
  from public.employees employee
  join public.geofences fence
    on fence.company_id = employee.company_id
   and fence.is_active
  where employee.id = p_employee_id
    and employee.company_id = p_company_id
    and p_latitude between -90 and 90
    and p_longitude between -180 and 180
    and (
      (
        cardinality(employee.assigned_geofence_ids) > 0
        and fence.id = any(employee.assigned_geofence_ids)
      )
      or (
        cardinality(employee.assigned_geofence_ids) = 0
        and employee.assigned_geofence_id is not null
        and fence.id = employee.assigned_geofence_id
      )
      or (
        cardinality(employee.assigned_geofence_ids) = 0
        and employee.assigned_geofence_id is null
        and (fence.branch_id is null or fence.branch_id = employee.branch_id)
      )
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
$$;

create or replace function public.set_attendance_attempt_geofence()
returns trigger
language plpgsql
security definer
set search_path = public, pg_temp
as $$
begin
  new.matched_geofence_id := case
    when new.latitude is null or new.longitude is null then null
    else public.match_employee_attendance_geofence(
      new.company_id, new.employee_id, new.latitude, new.longitude
    )
  end;
  return new;
end;
$$;

alter table public.attendance_attempts
  add column if not exists matched_geofence_id uuid references public.geofences(id) on delete set null;

drop trigger if exists attendance_attempts_set_matched_geofence on public.attendance_attempts;
create trigger attendance_attempts_set_matched_geofence
before insert or update of company_id, employee_id, latitude, longitude
on public.attendance_attempts
for each row execute function public.set_attendance_attempt_geofence();

alter table public.attendance_records
  add column if not exists check_in_geofence_id uuid references public.geofences(id) on delete set null,
  add column if not exists check_out_geofence_id uuid references public.geofences(id) on delete set null,
  add column if not exists check_in_site_name text,
  add column if not exists check_out_site_name text;

create or replace function public.set_attendance_record_geofences()
returns trigger
language plpgsql
security definer
set search_path = public, pg_temp
as $$
begin
  if tg_op = 'INSERT' then
    new.check_in_geofence_id := case
      when new.check_in_lat is null or new.check_in_lng is null then null
      else public.match_employee_attendance_geofence(
        new.company_id, new.employee_id, new.check_in_lat, new.check_in_lng
      )
    end;
    select fence.name into new.check_in_site_name
    from public.geofences fence
    where fence.id = new.check_in_geofence_id
      and fence.company_id = new.company_id;
  elsif new.check_in_lat is distinct from old.check_in_lat
     or new.check_in_lng is distinct from old.check_in_lng then
    new.check_in_geofence_id := case
      when new.check_in_lat is null or new.check_in_lng is null then null
      else public.match_employee_attendance_geofence(
        new.company_id, new.employee_id, new.check_in_lat, new.check_in_lng
      )
    end;
    select fence.name into new.check_in_site_name
    from public.geofences fence
    where fence.id = new.check_in_geofence_id
      and fence.company_id = new.company_id;
  else
    new.check_in_geofence_id := old.check_in_geofence_id;
    new.check_in_site_name := old.check_in_site_name;
  end if;

  if tg_op = 'INSERT' then
    new.check_out_geofence_id := case
      when new.check_out_lat is null or new.check_out_lng is null then null
      else public.match_employee_attendance_geofence(
        new.company_id, new.employee_id, new.check_out_lat, new.check_out_lng
      )
    end;
    select fence.name into new.check_out_site_name
    from public.geofences fence
    where fence.id = new.check_out_geofence_id
      and fence.company_id = new.company_id;
  elsif new.check_out_lat is distinct from old.check_out_lat
     or new.check_out_lng is distinct from old.check_out_lng then
    new.check_out_geofence_id := case
      when new.check_out_lat is null or new.check_out_lng is null then null
      else public.match_employee_attendance_geofence(
        new.company_id, new.employee_id, new.check_out_lat, new.check_out_lng
      )
    end;
    select fence.name into new.check_out_site_name
    from public.geofences fence
    where fence.id = new.check_out_geofence_id
      and fence.company_id = new.company_id;
  else
    new.check_out_geofence_id := old.check_out_geofence_id;
    new.check_out_site_name := old.check_out_site_name;
  end if;

  new.site_name := coalesce(
    nullif(new.check_in_site_name, ''),
    nullif(new.site_name, ''),
    nullif(new.check_out_site_name, '')
  );
  return new;
end;
$$;

drop trigger if exists attendance_records_set_matched_geofences on public.attendance_records;
create trigger attendance_records_set_matched_geofences
before insert or update of company_id, employee_id, check_in_lat, check_in_lng, check_out_lat, check_out_lng
on public.attendance_records
for each row execute function public.set_attendance_record_geofences();

create or replace function public.set_attendance_event_geofence_metadata()
returns trigger
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_geofence_id uuid;
  v_site_name text;
begin
  if new.attendance_attempt_id is not null then
    select attempt.matched_geofence_id
    into v_geofence_id
    from public.attendance_attempts attempt
    where attempt.id = new.attendance_attempt_id
      and attempt.company_id = new.company_id
      and attempt.employee_id = new.employee_id;
  end if;

  if v_geofence_id is null and new.latitude is not null and new.longitude is not null then
    v_geofence_id := public.match_employee_attendance_geofence(
      new.company_id, new.employee_id, new.latitude, new.longitude
    );
  end if;

  if v_geofence_id is not null then
    select fence.name
    into v_site_name
    from public.geofences fence
    where fence.id = v_geofence_id
      and fence.company_id = new.company_id;

    new.payload := coalesce(new.payload, '{}'::jsonb) || jsonb_build_object(
      'matched_geofence_id', v_geofence_id,
      'site_name', v_site_name
    );
  end if;
  return new;
end;
$$;

drop trigger if exists attendance_events_set_geofence_metadata on public.attendance_events;
create trigger attendance_events_set_geofence_metadata
before insert or update of company_id, employee_id, latitude, longitude, attendance_attempt_id, payload
on public.attendance_events
for each row execute function public.set_attendance_event_geofence_metadata();

revoke all on function public.employee_is_authorized_for_site(uuid, uuid, uuid)
  from public, anon, authenticated, service_role;
revoke all on function public.match_employee_attendance_geofence(uuid, uuid, double precision, double precision)
  from public, anon, authenticated, service_role;

do $$
declare
  v_function record;
  v_definition text;
  v_updated integer := 0;
  v_site_updated integer := 0;
begin
  for v_function in
    select p.oid, pg_get_functiondef(p.oid) as definition
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    join pg_language l on l.oid = p.prolang
    where n.nspname = 'public'
      and l.lanname = 'plpgsql'
      and p.prosrc like '%v_employee.assigned_geofence_id%'
  loop
    if position('cardinality(v_employee.assigned_geofence_ids)' in v_function.definition) > 0 then
      v_updated := v_updated + 1;
      continue;
    end if;
    v_definition := replace(
      v_function.definition,
      'v_employee.assigned_geofence_id is not null',
      '(v_employee.assigned_geofence_id is not null or cardinality(v_employee.assigned_geofence_ids) > 0)'
    );
    v_definition := replace(
      v_definition,
      'v_employee.assigned_geofence_id is null',
      '(v_employee.assigned_geofence_id is null and cardinality(v_employee.assigned_geofence_ids) = 0)'
    );
    v_definition := replace(
      v_definition,
      'fence.id = v_employee.assigned_geofence_id',
      '(fence.id = v_employee.assigned_geofence_id or fence.id = any(v_employee.assigned_geofence_ids))'
    );
    if v_definition is distinct from v_function.definition then
      execute v_definition;
      v_updated := v_updated + 1;
    end if;
  end loop;

  for v_function in
    select p.oid, pg_get_functiondef(p.oid) as definition
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    join pg_language l on l.oid = p.prolang
    where n.nspname = 'public'
      and l.lanname = 'plpgsql'
      and (
        p.prosrc like '%v_employee.branch_id is distinct from v_qr.branch_id%'
        or p.prosrc like '%v_employee.branch_id <> p_site_id%'
        or p.prosrc like '%v_employee.branch_id <> v_attempt.site_id%'
      )
  loop
    v_definition := replace(
      v_function.definition,
      'v_employee.branch_id is distinct from v_qr.branch_id',
      'not public.employee_is_authorized_for_site(v_employee.company_id, v_employee.id, v_qr.branch_id)'
    );
    v_definition := replace(
      v_definition,
      'v_employee.branch_id <> p_site_id',
      'not public.employee_is_authorized_for_site(v_employee.company_id, v_employee.id, p_site_id)'
    );
    v_definition := replace(
      v_definition,
      'v_employee.branch_id <> v_attempt.site_id',
      'not public.employee_is_authorized_for_site(v_employee.company_id, v_employee.id, v_attempt.site_id)'
    );
    if position('v_employee.branch_id <> p_site_id' in v_function.definition) > 0 then
      v_definition := replace(
        v_definition,
        'v_employee.branch_id is not null',
        '(v_employee.branch_id is not null or cardinality(v_employee.assigned_geofence_ids) > 0)'
      );
    end if;
    if v_definition is distinct from v_function.definition then
      execute v_definition;
      v_site_updated := v_site_updated + 1;
    end if;
  end loop;

  select count(*) into v_site_updated
  from pg_proc p
  join pg_namespace n on n.oid = p.pronamespace
  join pg_language l on l.oid = p.prolang
  where n.nspname = 'public'
    and l.lanname = 'plpgsql'
    and p.prosrc like '%not public.employee_is_authorized_for_site(%';

  if v_updated = 0 or v_site_updated = 0 then
    raise exception 'Could not safely update the expected attendance geofence and site authorization routines';
  end if;
end;
$$;

alter table public.geofences
  drop constraint if exists geofences_coordinates_check;

alter table public.geofences
  add constraint geofences_coordinates_check
  check (
    latitude is not null
    and longitude is not null
    and latitude between -90 and 90
    and longitude between -180 and 180
  );

alter table public.geofences
  drop constraint if exists geofences_radius_check;

alter table public.geofences
  add constraint geofences_radius_check
  check (radius_meters is not null and radius_meters between 1 and 100000);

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
  v_qr public.qr_tokens%rowtype;
  v_on_duty boolean := current_setting('app.on_duty_attendance', true) = 'on';
  v_requires_location boolean;
  v_requires_geofence boolean;
begin
  select * into v_employee
  from public.employees
  where id = p_employee_id
    and company_id = p_company_id
    and employment_status = 'ACTIVE';
  if not found then raise exception 'Active employee is required'; end if;

  select * into v_settings
  from public.company_settings
  where company_id = p_company_id;
  if not found then raise exception 'Company attendance settings were not found'; end if;

  if v_settings.gps_attendance_enabled is distinct from true then
    raise exception 'GPS attendance is disabled by the company';
  end if;

  v_requires_location :=
    v_employee.gps_attendance_required
    or v_on_duty
    or p_qr_token_id is not null
    or v_employee.geofence_required
    or cardinality(coalesce(v_employee.assigned_geofence_ids, '{}'::uuid[])) > 0
    or v_employee.assigned_geofence_id is not null;

  if v_requires_location
     and (p_latitude is null or p_longitude is null) then
    raise exception 'GPS coordinates are required for attendance';
  end if;

  if p_latitude is not null
     and (p_latitude < -90 or p_latitude > 90
       or p_longitude < -180 or p_longitude > 180) then
    raise exception 'Invalid GPS coordinates';
  end if;

  if p_qr_token_id is not null then
    select * into v_qr
    from public.qr_tokens
    where id = p_qr_token_id
      and company_id = p_company_id
      and status = 'ACTIVE'
      and revoked_at is null;
    if not found then raise exception 'QR attendance token is invalid or unavailable'; end if;

    if v_settings.qr_attendance_enabled is distinct from true then
      raise exception 'QR attendance is disabled by the company';
    end if;
    if v_qr.branch_id is not null
       and not public.employee_is_authorized_for_site(p_company_id, p_employee_id, v_qr.branch_id) then
      raise exception 'Employee is not authorized for this active QR site';
    end if;
  end if;

  if v_employee.attendance_mode = 'QR_GPS' and p_qr_token_id is null then
    raise exception 'QR + GPS attendance requires a valid QR token';
  end if;

  if v_employee.attendance_mode = 'SELFIE_GPS'
     and v_employee.attendance_face_verification_required
     and v_settings.face_verification_enabled is distinct from true then
    raise exception 'Face verification is disabled; ask a company admin to enable it or assign GPS Only mode';
  end if;

  if v_on_duty and (
    p_qr_token_id is not null
    or v_employee.attendance_mode <> 'SELFIE_GPS'
    or v_employee.attendance_face_verification_required is distinct from true
  ) then
    raise exception 'On-duty attendance requires GPS and mandatory selfie verification without a QR token';
  end if;

  v_requires_geofence :=
    v_settings.geofencing_enabled
    and not v_on_duty
    and (
      v_employee.geofence_required
      or cardinality(coalesce(v_employee.assigned_geofence_ids, '{}'::uuid[])) > 0
      or v_employee.assigned_geofence_id is not null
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

  if v_requires_geofence
     and not (
       p_qr_token_id is not null
       and v_qr.branch_id is not null
       and v_qr.location_lat is not null
       and v_qr.location_lng is not null
     )
     and public.match_employee_attendance_geofence(
       p_company_id,
       p_employee_id,
       p_latitude,
       p_longitude
     ) is null then
    raise exception 'You are outside the allowed attendance geofence. Move to the approved site and try again.';
  end if;

  if p_qr_token_id is not null
     and v_settings.geofencing_enabled
     and not v_on_duty then
    if v_qr.branch_id is not null
       and v_qr.location_lat is not null
       and v_qr.location_lng is not null then
      if p_latitude is null or p_longitude is null
         or 6371000 * 2 * asin(sqrt(
           sin(radians(p_latitude - v_qr.location_lat) / 2)^2 +
           cos(radians(v_qr.location_lat)) * cos(radians(p_latitude)) *
           sin(radians(p_longitude - v_qr.location_lng) / 2)^2
         )) > coalesce(v_qr.location_radius_meters, 100) then
        raise exception 'QR attendance requires GPS inside the current Site QR radius.';
      end if;
    elsif not exists (
      select 1
      from public.geofences fence
      where fence.company_id = p_company_id
        and fence.is_active
        and (
          v_qr.branch_id is null
          or fence.branch_id is null
          or fence.branch_id = v_qr.branch_id
        )
        and (
          cardinality(coalesce(v_employee.assigned_geofence_ids, '{}'::uuid[])) = 0
          or fence.id = any(v_employee.assigned_geofence_ids)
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
        and 6371000 * 2 * asin(sqrt(
          sin(radians(p_latitude - fence.latitude) / 2)^2 +
          cos(radians(fence.latitude)) * cos(radians(p_latitude)) *
          sin(radians(p_longitude - fence.longitude) / 2)^2
        )) <= fence.radius_meters
    ) then
      raise exception 'QR attendance requires GPS inside an authorized active QR site geofence.';
    end if;
  end if;
end;
$$;

revoke all on function public.enforce_employee_attendance_policy(
  uuid, uuid, text, double precision, double precision, uuid
) from public, anon, authenticated;
