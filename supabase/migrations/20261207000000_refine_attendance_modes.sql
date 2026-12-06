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

  if v_employee.attendance_face_verification_required is distinct from p_required
     or (p_required and v_employee.attendance_mode in ('GPS_ONLY', 'QR_GPS')) then
    update public.employees
    set attendance_face_verification_required = p_required,
        attendance_mode = case
          when p_required and attendance_mode in ('GPS_ONLY', 'QR_GPS') then 'SELFIE_GPS'
          else attendance_mode
        end,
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
        'attendance_face_verification_required', v_employee.attendance_face_verification_required,
        'attendance_mode', v_employee.attendance_mode
      ),
      jsonb_build_object(
        'attendance_face_verification_required', p_required,
        'attendance_mode',
          case when p_required and v_employee.attendance_mode in ('GPS_ONLY', 'QR_GPS')
               then 'SELFIE_GPS'
               else v_employee.attendance_mode end,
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
  if v_employee.attendance_mode = 'QR_GPS' and p_qr_token_id is null then
    raise exception 'QR + GPS attendance requires a valid QR token';
  end if;
  if v_employee.attendance_mode = 'SELFIE_GPS'
     and v_employee.attendance_face_verification_required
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
           cos(radians(p_latitude)) * cos(radians(fence.latitude)) *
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

alter table public.employees
  drop constraint if exists employees_attendance_mode_check;

alter table public.employees
  add constraint employees_attendance_mode_check
  check (attendance_mode in ('SELFIE_GPS', 'GPS_ONLY', 'QR_GPS'));

comment on column public.employees.attendance_mode is
  'Attendance verification mode: SELFIE_GPS requires verified face evidence; GPS_ONLY uses GPS and the assigned attendance location policy; QR_GPS requires a valid QR token plus GPS and geofence policy.';

create or replace function public.validate_employee_attendance_policy()
returns trigger
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_geofence_company_id uuid;
begin
  if new.attendance_mode not in ('SELFIE_GPS', 'GPS_ONLY', 'QR_GPS') then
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
  if new.attendance_mode in ('GPS_ONLY', 'QR_GPS') then
    new.attendance_face_verification_required := false;
  elsif tg_op = 'UPDATE' then
    if old.attendance_mode in ('GPS_ONLY', 'QR_GPS') then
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

notify pgrst, 'reload schema';
