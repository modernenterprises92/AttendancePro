grant select on table public.company_members, public.company_settings to authenticated, service_role;
grant execute on function public.is_super_admin() to authenticated;
grant execute on function public.has_company_access(uuid) to authenticated;
grant execute on function public.has_company_role(uuid, public.company_role[]) to authenticated;

grant select on table public.attendance_breaks, public.attendance_site_visits to authenticated;
revoke insert, update, delete, truncate, references, trigger
  on table public.attendance_breaks, public.attendance_site_visits from authenticated;
grant select, insert, update, delete on table public.attendance_breaks, public.attendance_site_visits
  to service_role;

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
     and fence.is_active
    where fence.id is null
  ) then
    raise exception 'Every authorized geofence must belong to the employee company and be active';
  end if;

  return new;
end;
$$;

update public.employees employee
set assigned_geofence_ids = (
  select coalesce(array_agg(fence.id order by fence.id), '{}'::uuid[])
  from unnest(coalesce(employee.assigned_geofence_ids, '{}'::uuid[])) as assigned(geofence_id)
  join public.geofences fence
    on fence.id = assigned.geofence_id
   and fence.company_id = employee.company_id
   and fence.is_active
)
where exists (
  select 1
  from unnest(coalesce(employee.assigned_geofence_ids, '{}'::uuid[])) as assigned(geofence_id)
  left join public.geofences fence
    on fence.id = assigned.geofence_id
   and fence.company_id = employee.company_id
   and fence.is_active
  where fence.id is null
)
or employee.assigned_geofence_id is not null
   and not exists (
     select 1
     from public.geofences fence
     where fence.id = employee.assigned_geofence_id
       and fence.company_id = employee.company_id
       and fence.is_active
   );

create or replace function public.prune_inactive_employee_geofence_assignments()
returns trigger
language plpgsql
security definer
set search_path = public, pg_temp
as $$
begin
  update public.employees employee
  set assigned_geofence_ids = array_remove(
        coalesce(employee.assigned_geofence_ids, '{}'::uuid[]),
        new.id
      ),
      assigned_geofence_id = case
        when employee.assigned_geofence_id = new.id then null
        else employee.assigned_geofence_id
      end
  where employee.company_id = new.company_id
    and (
      new.id = any(coalesce(employee.assigned_geofence_ids, '{}'::uuid[]))
      or employee.assigned_geofence_id = new.id
    );
  return new;
end;
$$;

drop trigger if exists geofences_prune_inactive_employee_assignments on public.geofences;
create trigger geofences_prune_inactive_employee_assignments
after update of is_active on public.geofences
for each row
when (old.is_active and not new.is_active)
execute function public.prune_inactive_employee_geofence_assignments();

revoke all on function public.prune_inactive_employee_geofence_assignments()
  from public, anon, authenticated;

create or replace function public.auto_close_site_visit_on_attendance_check_in()
returns trigger
language plpgsql
security definer
set search_path = public, pg_temp
as $$
begin
  if new.check_in_at is null
     or (tg_op = 'UPDATE' and new.check_in_at is not distinct from old.check_in_at) then
    return new;
  end if;

  update public.attendance_site_visits visit
  set attendance_record_id = coalesce(visit.attendance_record_id, new.id),
      check_out_at = new.check_in_at,
      check_out_gps_lat = new.check_in_lat,
      check_out_gps_lng = new.check_in_lng,
      check_out_geofence_id = new.check_in_geofence_id,
      check_out_verification_method = case
        when new.check_in_geofence_id is not null then 'REMOTE_GEOFENCE'
        else 'REMOTE_GPS'
      end,
      check_out_verification_status = 'VERIFIED',
      check_out_verified_at = new.check_in_at,
      duration_minutes = greatest(
        floor(extract(epoch from (new.check_in_at - visit.check_in_at)) / 60)::integer,
        0
      ),
      closure_reason = 'AUTO_CLOSED_ON_NEXT_CHECK_IN',
      updated_at = clock_timestamp()
  where visit.company_id = new.company_id
    and visit.employee_id = new.employee_id
    and visit.check_out_at is null
    and visit.check_in_at <= new.check_in_at;

  return new;
end;
$$;

drop trigger if exists attendance_records_auto_close_site_visit on public.attendance_records;
create trigger attendance_records_auto_close_site_visit
after insert or update of check_in_at on public.attendance_records
for each row execute function public.auto_close_site_visit_on_attendance_check_in();

revoke all on function public.auto_close_site_visit_on_attendance_check_in()
  from public, anon, authenticated;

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
  v_site_gps_lat double precision;
  v_site_gps_lng double precision;
  v_geofence_lat double precision;
  v_geofence_lng double precision;
begin
  if coalesce(auth.role(), '') <> 'service_role' then
    raise exception 'Trusted attendance service required';
  end if;
  if coalesce(p_qr_token, '') !~ '^[a-f0-9]{64}$' then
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

  v_site_gps_lat := v_qr.location_lat;
  v_site_gps_lng := v_qr.location_lng;
  if v_qr.branch_id is not null
     and (v_site_gps_lat is null or v_site_gps_lng is null) then
    select fence.latitude, fence.longitude
    into v_geofence_lat, v_geofence_lng
    from public.geofences fence
    where fence.company_id = v_qr.company_id
      and fence.is_active
      and (fence.branch_id = v_qr.branch_id or fence.branch_id is null)
    order by (fence.branch_id = v_qr.branch_id) desc, fence.radius_meters, fence.id
    limit 1;
    v_site_gps_lat := coalesce(v_site_gps_lat, v_geofence_lat);
    v_site_gps_lng := coalesce(v_site_gps_lng, v_geofence_lng);
  end if;

  return jsonb_build_object(
    'available', true,
    'company_name', v_company_name,
    'site_name', v_site_name,
    'site_gps_lat', v_site_gps_lat,
    'site_gps_lng', v_site_gps_lng,
    'attendance_mode', v_qr.attendance_mode
  );
end;
$$;

revoke all on function public.get_public_attendance_qr_info(text) from public, anon, authenticated;
grant execute on function public.get_public_attendance_qr_info(text) to service_role;

notify pgrst, 'reload schema';
