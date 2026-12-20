-- Align live site visits and employee geofence authorization after the
-- multi-geofence migration was introduced.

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
          )
        )
    );
$$;

revoke all on function public.employee_is_authorized_for_site(uuid, uuid, uuid)
  from public, anon, authenticated, service_role;

do $$
declare
  v_definition text;
  v_start integer;
  v_end integer;
begin
  select pg_get_functiondef(p.oid)
  into v_definition
  from pg_proc p
  join pg_namespace n on n.oid = p.pronamespace
  where n.nspname = 'public'
    and p.proname = 'record_attendance_site_visit'
  limit 1;

  if v_definition is null then
    raise exception 'record_attendance_site_visit RPC is unavailable';
  end if;

  v_start := position('  if v_require_geofence then' in v_definition);
  v_end := position('  if v_qr.id is not null then' in substr(v_definition, v_start));
  if v_start = 0 or v_end = 0 then
    raise exception 'Could not safely align record_attendance_site_visit geofence logic';
  end if;
  v_end := v_start + v_end - 1;

  v_definition := substr(v_definition, 1, v_start - 1)
    || '  if v_require_geofence then
    if v_qr.id is not null and v_site_id is not null then
      select fence.id, fence.latitude, fence.longitude
      into v_geofence_id, v_geofence_latitude, v_geofence_longitude
      from public.geofences fence
      where fence.id = public.match_employee_attendance_geofence(
        p_company_id,
        v_employee.id,
        p_latitude,
        p_longitude
      )
        and fence.company_id = p_company_id
        and fence.is_active;

      if v_geofence_id is null
         and (v_qr.location_lat is null or v_qr.location_lng is null
          or 6371000 * 2 * asin(sqrt(
            sin(radians(p_latitude - v_qr.location_lat) / 2)^2 +
            cos(radians(v_qr.location_lat)) * cos(radians(p_latitude)) *
            sin(radians(p_longitude - v_qr.location_lng) / 2)^2
          )) > 100) then
        raise exception ''Live GPS is outside the scanned branch QR location'';
      end if;
    elsif public.match_employee_attendance_geofence(
      p_company_id,
      v_employee.id,
      p_latitude,
      p_longitude
    ) is null then
      raise exception ''Live GPS is outside the authorized branch geofence'';
    else
      v_geofence_id := public.match_employee_attendance_geofence(
        p_company_id,
        v_employee.id,
        p_latitude,
        p_longitude
      );
      select fence.latitude, fence.longitude
      into v_geofence_latitude, v_geofence_longitude
      from public.geofences fence
      where fence.id = v_geofence_id;
    end if;
  end if;
'
    || substr(v_definition, v_end);

  execute v_definition;
end;
$$;

notify pgrst, 'reload schema';
