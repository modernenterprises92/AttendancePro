-- Remove attendance-mode and legacy exemption paths that could bypass face verification.
-- Every check-in/check-out remains subject to a provider-verified selfie and liveness result.

update public.employees
set attendance_face_verification_required = true,
    attendance_mode = case
      when attendance_mode in ('GPS_ONLY', 'QR_GPS') then 'SELFIE_GPS'
      else attendance_mode
    end,
    updated_at = now();

alter table public.employees
alter column attendance_face_verification_required set default true;

create or replace function public.validate_employee_attendance_policy()
returns trigger
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_geofence_company_id uuid;
begin
  if not exists (
    select 1
    from public.companies
    where id = new.company_id
      and status = 'ACTIVE'
  ) then
    raise exception 'Active company is required';
  end if;
  if new.attendance_mode not in ('SELFIE_GPS', 'GPS_ONLY', 'QR_GPS') then
    raise exception 'Unsupported employee attendance mode';
  end if;
  if new.attendance_mode in ('GPS_ONLY', 'QR_GPS') then
    new.attendance_mode := 'SELFIE_GPS';
  end if;
  new.attendance_face_verification_required := true;
  if new.assigned_geofence_id is not null then
    select company_id into v_geofence_company_id
    from public.geofences
    where id = new.assigned_geofence_id;
    if not found or v_geofence_company_id <> new.company_id then
      raise exception 'Assigned geofence must belong to the employee company';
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
begin
  if auth.uid() is null then
    raise exception 'Authentication required';
  end if;
  if p_required is distinct from true then
    raise exception 'Face verification exemptions are not permitted';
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

  update public.employees
  set attendance_face_verification_required = true,
      attendance_mode = 'SELFIE_GPS',
      updated_at = now()
  where id = p_employee_id
    and company_id = p_company_id
    and employment_status = 'ACTIVE';

  if not found then
    raise exception 'Active employee not found in this company';
  end if;

  insert into public.audit_logs (
    company_id, actor_id, action, entity_type, entity_id, before_state, after_state
  ) values (
    p_company_id,
    auth.uid(),
    'ENFORCE_EMPLOYEE_ATTENDANCE_FACE_REQUIREMENT',
    'employee',
    p_employee_id,
    jsonb_build_object('attendance_face_verification_required', true),
    jsonb_build_object(
      'attendance_face_verification_required', true,
      'attendance_mode', 'SELFIE_GPS',
      'reason', btrim(p_reason)
    )
  );

  return true;
end;
$$;

revoke all on function public.set_employee_face_verification_required(uuid, uuid, boolean, text)
  from public, anon;
grant execute on function public.set_employee_face_verification_required(uuid, uuid, boolean, text)
  to authenticated;
