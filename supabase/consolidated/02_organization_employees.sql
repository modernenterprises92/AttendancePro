-- Generated consolidated SQL. Original files in supabase/migrations are unchanged.

-- 02 ? Organization, employees, verified email linking, and attendance controls

-- Do not run this entire file inside an explicit transaction: existing enum upgrades

-- require a commit boundary before later statements use newly added enum labels.



-- BEGIN SOURCE: 20261126000300_employee_organization_hardening.sql

create or replace function public.validate_employee_tenant_relations()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if new.branch_id is not null and not exists (
    select 1 from public.company_branches
    where id = new.branch_id and company_id = new.company_id
  ) then
    raise exception 'Branch must belong to the employee company';
  end if;
  if new.department_id is not null and not exists (
    select 1 from public.departments
    where id = new.department_id and company_id = new.company_id
  ) then
    raise exception 'Department must belong to the employee company';
  end if;
  if new.designation_id is not null and not exists (
    select 1 from public.designations
    where id = new.designation_id and company_id = new.company_id
  ) then
    raise exception 'Designation must belong to the employee company';
  end if;
  if length(trim(new.employee_code)) < 1 then
    raise exception 'Employee code is required';
  end if;
  if length(trim(new.full_name)) < 2 then
    raise exception 'Employee full name is required';
  end if;
  return new;
end;
$$;

drop trigger if exists employees_validate_tenant_relations on public.employees;

DROP TRIGGER IF EXISTS employees_validate_tenant_relations ON public.employees;
create trigger employees_validate_tenant_relations
before insert or update on public.employees
for each row execute function public.validate_employee_tenant_relations();

create or replace function public.validate_department_branch_tenant()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if new.branch_id is not null and not exists (
    select 1 from public.company_branches
    where id = new.branch_id and company_id = new.company_id
  ) then
    raise exception 'Department branch must belong to the department company';
  end if;
  return new;
end;
$$;

drop trigger if exists departments_validate_branch_tenant on public.departments;

DROP TRIGGER IF EXISTS departments_validate_branch_tenant ON public.departments;
create trigger departments_validate_branch_tenant
before insert or update on public.departments
for each row execute function public.validate_department_branch_tenant();

create index IF NOT EXISTS employees_company_name_idx on public.employees(company_id, full_name);

create index IF NOT EXISTS branches_company_name_idx on public.company_branches(company_id, name);

create index IF NOT EXISTS departments_company_name_idx on public.departments(company_id, name);

create index IF NOT EXISTS designations_company_name_idx on public.designations(company_id, name);

-- END SOURCE: 20261126000300_employee_organization_hardening.sql

-- BEGIN SOURCE: 20261128000000_employee_verified_email_link.sql

create or replace function public.link_employee_account()
returns text
language plpgsql
security definer
set search_path = public
as $$
declare
  v_user_id uuid := auth.uid();
  v_email text;
  v_email_confirmed boolean;
  v_match_count integer;
  v_employee_id uuid;
  v_company_id uuid;
  v_employee_user_id uuid;
  v_membership_active boolean;
  v_was_linked boolean := false;
begin
  if v_user_id is null then
    raise exception 'Authentication required';
  end if;

  select lower(btrim(email)), email_confirmed_at is not null
  into v_email, v_email_confirmed
  from auth.users
  where id = v_user_id;

  if v_email is null or not coalesce(v_email_confirmed, false) then
    return 'EMAIL_NOT_VERIFIED';
  end if;

  select count(*)
  into v_match_count
  from public.employees e
  join public.companies c on c.id = e.company_id
  where lower(btrim(e.email)) = v_email
    and e.employment_status = 'ACTIVE'
    and c.status = 'ACTIVE';

  if v_match_count = 0 then
    return 'NO_MATCH';
  end if;
  if v_match_count > 1 then
    raise exception 'Multiple active employee records use this email; ask the company admin to resolve them';
  end if;

  select e.id, e.company_id, e.user_id
  into v_employee_id, v_company_id, v_employee_user_id
  from public.employees e
  join public.companies c on c.id = e.company_id
  where lower(btrim(e.email)) = v_email
    and e.employment_status = 'ACTIVE'
    and c.status = 'ACTIVE'
  for update of e;

  if v_employee_user_id is not null and v_employee_user_id <> v_user_id then
    raise exception 'This employee record is already linked to another account';
  end if;

  if v_employee_user_id is null then
    update public.employees
    set user_id = v_user_id, updated_at = now()
    where id = v_employee_id and user_id is null;

    if not found then
      raise exception 'Employee account was linked concurrently; sign in again';
    end if;
    v_was_linked := true;
  end if;

  insert into public.company_members (company_id, user_id, role)
  values (v_company_id, v_user_id, 'EMPLOYEE')
  on conflict (company_id, user_id) do nothing;

  select is_active
  into v_membership_active
  from public.company_members
  where company_id = v_company_id and user_id = v_user_id;

  if not found or not v_membership_active then
    raise exception 'Company membership is inactive; contact the company admin';
  end if;

  if v_was_linked then
    return 'LINKED';
  end if;
  return 'ALREADY_LINKED';
end;
$$;

revoke all on function public.link_employee_account() from public, anon;

grant execute on function public.link_employee_account() to authenticated;

-- END SOURCE: 20261128000000_employee_verified_email_link.sql

-- BEGIN SOURCE: 20261129000000_organization_record_management.sql

grant update on table public.employees to authenticated;

grant delete on table
  public.company_branches,
  public.departments,
  public.designations
to authenticated;

create or replace function public.delete_employee_if_unreferenced(
  p_company_id uuid,
  p_employee_id uuid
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
  if not public.has_company_role(
    p_company_id,
    array['COMPANY_ADMIN']::public.company_role[]
  ) then
    raise exception 'Company admin permission required';
  end if;

  select * into v_employee
  from public.employees
  where id = p_employee_id and company_id = p_company_id
  for update;
  if not found then
    raise exception 'Employee not found';
  end if;

  if exists (select 1 from public.attendance_records where employee_id = p_employee_id)
    or exists (select 1 from public.attendance_events where employee_id = p_employee_id)
    or exists (select 1 from public.leave_requests where employee_id = p_employee_id)
    or exists (select 1 from public.leave_balances where employee_id = p_employee_id)
    or exists (select 1 from public.employee_shifts where employee_id = p_employee_id)
    or exists (select 1 from public.salary_structures where employee_id = p_employee_id)
    or exists (select 1 from public.payroll_records where employee_id = p_employee_id) then
    raise exception 'Employee has linked history and cannot be permanently deleted. Deactivate the employee instead.';
  end if;

  insert into public.audit_logs (
    company_id, actor_id, action, entity_type, entity_id, before_state
  ) values (
    p_company_id, auth.uid(), 'DELETE_EMPLOYEE', 'employee', p_employee_id,
    to_jsonb(v_employee)
  );

  update public.company_members
  set is_active = false
  where company_id = p_company_id
    and user_id = v_employee.user_id
    and role = 'EMPLOYEE';

  delete from public.employees
  where id = p_employee_id and company_id = p_company_id;

  return true;
end;
$$;

revoke all on function public.delete_employee_if_unreferenced(uuid, uuid) from public, anon;

grant execute on function public.delete_employee_if_unreferenced(uuid, uuid) to authenticated;

-- END SOURCE: 20261129000000_organization_record_management.sql

-- BEGIN SOURCE: 20261129000700_employee_access_deactivation.sql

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
  v_membership_role public.company_role;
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
  select role into v_membership_role
  from public.company_members
  where company_id = p_company_id and user_id = v_employee.user_id;

  update public.employees
  set employment_status = case when p_is_active then 'ACTIVE' else 'INACTIVE' end,
      updated_at = now()
  where id = p_employee_id and company_id = p_company_id;

  if v_employee.user_id is not null then
    if p_is_active then
      insert into public.company_members (company_id, user_id, role, is_active)
      values (p_company_id, v_employee.user_id, 'EMPLOYEE', true)
      on conflict (company_id, user_id) do update
      set is_active = true
      where company_members.role = 'EMPLOYEE';
    else
      update public.company_members
      set is_active = false
      where company_id = p_company_id
        and user_id = v_employee.user_id
        and role = 'EMPLOYEE';
    end if;
  end if;

  insert into public.audit_logs (
    company_id, actor_id, action, entity_type, entity_id, before_state, after_state
  ) values (
    p_company_id,
    auth.uid(),
    case when p_is_active then 'REACTIVATE_EMPLOYEE_ACCESS' else 'DEACTIVATE_EMPLOYEE_ACCESS' end,
    'employee',
    p_employee_id,
    jsonb_build_object('employment_status', v_employee.employment_status),
    jsonb_build_object(
      'employment_status', case when p_is_active then 'ACTIVE' else 'INACTIVE' end,
      'company_membership_revoked',
      not p_is_active and coalesce(v_membership_role = 'EMPLOYEE', false)
    )
  );

  return true;
end;
$$;

revoke all on function public.set_employee_access_status(uuid, uuid, boolean) from public, anon;

grant execute on function public.set_employee_access_status(uuid, uuid, boolean) to authenticated;

-- END SOURCE: 20261129000700_employee_access_deactivation.sql

-- BEGIN SOURCE: 20261202000000_admin_feature_controls_and_enrollment.sql

alter table public.company_settings
  add column if not exists face_verification_enabled boolean not null default true,
  add column if not exists face_enrollment_enabled boolean not null default true,
  add column if not exists gps_attendance_enabled boolean not null default true,
  add column if not exists geofencing_enabled boolean not null default true,
  add column if not exists qr_attendance_enabled boolean not null default true;

alter table public.employees
  add column if not exists attendance_mode text not null default 'SELFIE_GPS',
  add column if not exists geofence_required boolean not null default true,
  add column if not exists assigned_geofence_id uuid
    references public.geofences(id) on delete set null;

alter table public.employees
  drop constraint if exists employees_attendance_mode_check;

alter table public.employees
  DROP CONSTRAINT IF EXISTS employees_attendance_mode_check, ADD CONSTRAINT employees_attendance_mode_check
  check (attendance_mode in ('SELFIE_GPS', 'GPS_ONLY'));

comment on column public.employees.attendance_mode is
  'Attendance verification mode: SELFIE_GPS requires verified face evidence; GPS_ONLY uses GPS and the assigned attendance location policy.';

comment on column public.employees.geofence_required is
  'Whether attendance locations must be inside an allowed active geofence when company geofencing is enabled.';

comment on column public.employees.assigned_geofence_id is
  'Optional active company geofence that the employee must use for attendance.';

drop function if exists public.update_company_attendance_features(
  uuid, boolean, boolean, boolean, boolean, boolean, boolean
);

create or replace function public.update_company_attendance_features(
  p_company_id uuid,
  p_face_verification_enabled boolean,
  p_face_enrollment_enabled boolean,
  p_gps_attendance_enabled boolean,
  p_geofencing_enabled boolean,
  p_qr_attendance_enabled boolean,
  p_remote_attendance_enabled boolean
)
returns boolean
language plpgsql
security definer
set search_path = public
as $$
declare
  v_before public.company_settings%rowtype;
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
  if not exists (
    select 1 from public.companies
    where id = p_company_id and status = 'ACTIVE'
  ) then
    raise exception 'Active company is required';
  end if;
  if p_face_verification_enabled is null
     or p_face_enrollment_enabled is null
     or p_gps_attendance_enabled is null
     or p_geofencing_enabled is null
     or p_qr_attendance_enabled is null
     or p_remote_attendance_enabled is null then
    raise exception 'All attendance feature settings must be specified';
  end if;

  select * into v_before
  from public.company_settings
  where company_id = p_company_id
  for update;
  if not found then
    raise exception 'Company settings were not found';
  end if;

  update public.company_settings
  set face_verification_enabled = p_face_verification_enabled,
      face_enrollment_enabled = p_face_enrollment_enabled,
      gps_attendance_enabled = p_gps_attendance_enabled,
      geofencing_enabled = p_geofencing_enabled,
      qr_attendance_enabled = p_qr_attendance_enabled,
      remote_attendance_enabled = p_remote_attendance_enabled,
      updated_at = now()
  where company_id = p_company_id;

  insert into public.audit_logs (
    company_id, actor_id, action, entity_type, entity_id, before_state, after_state
  ) values (
    p_company_id, auth.uid(), 'UPDATE_COMPANY_ATTENDANCE_FEATURES',
    'company_settings', p_company_id,
    jsonb_build_object(
      'face_verification_enabled', v_before.face_verification_enabled,
      'face_enrollment_enabled', v_before.face_enrollment_enabled,
      'gps_attendance_enabled', v_before.gps_attendance_enabled,
      'geofencing_enabled', v_before.geofencing_enabled,
      'qr_attendance_enabled', v_before.qr_attendance_enabled,
      'remote_attendance_enabled', v_before.remote_attendance_enabled
    ),
    jsonb_build_object(
      'face_verification_enabled', p_face_verification_enabled,
      'face_enrollment_enabled', p_face_enrollment_enabled,
      'gps_attendance_enabled', p_gps_attendance_enabled,
      'geofencing_enabled', p_geofencing_enabled,
      'qr_attendance_enabled', p_qr_attendance_enabled,
      'remote_attendance_enabled', p_remote_attendance_enabled
    )
  );
  return true;
end;
$$;

revoke all on function public.update_company_attendance_features(
  uuid, boolean, boolean, boolean, boolean, boolean, boolean
) from public, anon;

grant execute on function public.update_company_attendance_features(
  uuid, boolean, boolean, boolean, boolean, boolean, boolean
) to authenticated;

create or replace function public.validate_employee_attendance_policy()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  v_geofence_company_id uuid;
begin
  if new.attendance_mode not in ('SELFIE_GPS', 'GPS_ONLY') then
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
  if new.attendance_mode = 'GPS_ONLY' then
    new.attendance_face_verification_required := false;
  elsif tg_op = 'UPDATE' then
    if old.attendance_mode = 'GPS_ONLY' then
      new.attendance_face_verification_required := true;
    end if;
  end if;
  return new;
end;
$$;

drop trigger if exists employees_validate_attendance_policy on public.employees;

DROP TRIGGER IF EXISTS employees_validate_attendance_policy ON public.employees;
create trigger employees_validate_attendance_policy
before insert or update
on public.employees
for each row execute function public.validate_employee_attendance_policy();

revoke all on function public.validate_employee_attendance_policy() from public, anon, authenticated;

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
set search_path = public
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
  if v_employee.attendance_mode = 'SELFIE_GPS'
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
           cos(radians(fence.latitude)) * cos(radians(p_latitude)) *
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

create or replace function public.begin_attendance_attempt(
  p_company_id uuid,
  p_event_type text,
  p_idempotency_key text,
  p_latitude double precision,
  p_longitude double precision,
  p_qr_token text
)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  v_now timestamptz := clock_timestamp();
  v_employee public.employees%rowtype;
  v_qr public.qr_tokens%rowtype;
  v_existing public.attendance_attempts%rowtype;
  v_record public.attendance_records%rowtype;
  v_attempt_id uuid;
  v_qr_id uuid;
  v_timezone text;
  v_today date;
begin
  if auth.uid() is null then
    raise exception 'Authentication required';
  end if;
  if p_event_type not in ('CHECK_IN', 'CHECK_OUT') then
    raise exception 'Only CHECK_IN and CHECK_OUT can begin an attendance attempt';
  end if;
  if p_idempotency_key is null
     or char_length(btrim(p_idempotency_key)) < 16
     or char_length(btrim(p_idempotency_key)) > 200 then
    raise exception 'A valid idempotency key is required';
  end if;
  if (p_latitude is null) <> (p_longitude is null)
     or p_latitude is not null and (p_latitude < -90 or p_latitude > 90)
     or p_longitude is not null and (p_longitude < -180 or p_longitude > 180) then
    raise exception 'Invalid GPS coordinates';
  end if;
  if not exists (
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

  perform pg_advisory_xact_lock(
    hashtextextended(p_company_id::text || ':' || btrim(p_idempotency_key), 0)
  );
  select * into v_employee
  from public.employees
  where company_id = p_company_id
    and user_id = auth.uid()
    and employment_status = 'ACTIVE'
  for update;
  if not found then
    raise exception 'No active employee profile is linked to this account';
  end if;
  if v_employee.branch_id is not null and not exists (
    select 1 from public.company_branches branch
    where branch.id = v_employee.branch_id
      and branch.company_id = p_company_id
      and branch.is_active
  ) then
    raise exception 'Employee branch is not active';
  end if;

  if nullif(btrim(coalesce(p_qr_token, '')), '') is not null then
    select * into v_qr
    from public.qr_tokens
    where company_id = p_company_id
      and token_hash = encode(public.pgcrypto_digest(btrim(p_qr_token), 'sha256'), 'hex')
    for update;
    if not found or v_qr.status <> 'ACTIVE' or v_qr.revoked_at is not null
       or v_qr.expires_at <= v_now or v_qr.valid_from > v_now
       or (v_qr.max_uses is not null and v_qr.use_count >= v_qr.max_uses)
       or (v_qr.attendance_mode <> 'BOTH' and v_qr.attendance_mode <> p_event_type) then
      raise exception 'QR attendance token is invalid or unavailable';
    end if;
    if v_qr.branch_id is not null and (
      v_employee.branch_id is distinct from v_qr.branch_id
      or not exists (
        select 1 from public.company_branches branch
        where branch.id = v_qr.branch_id
          and branch.company_id = p_company_id
          and branch.is_active
      )
    ) then
      raise exception 'Employee does not belong to the active QR branch';
    end if;
    v_qr_id := v_qr.id;
  end if;

  perform public.enforce_employee_attendance_policy(
    p_company_id, v_employee.id, p_event_type,
    p_latitude, p_longitude, v_qr_id
  );

  if v_qr_id is not null
     and (select geofencing_enabled from public.company_settings where company_id = p_company_id)
     and not exists (
       select 1 from public.geofences fence
       where fence.company_id = p_company_id
         and fence.is_active
         and (
           (v_qr.branch_id is not null and fence.branch_id = v_qr.branch_id)
           or (v_qr.branch_id is null and (fence.branch_id is null or fence.branch_id = v_employee.branch_id))
         )
         and (fence.branch_id is null or exists (
           select 1 from public.company_branches branch
           where branch.id = fence.branch_id and branch.company_id = p_company_id and branch.is_active
         ))
         and 6371000 * 2 * asin(sqrt(
           sin(radians(p_latitude - fence.latitude) / 2)^2 +
           cos(radians(fence.latitude)) * cos(radians(p_latitude)) *
           sin(radians(p_longitude - fence.longitude) / 2)^2
         )) <= fence.radius_meters
     ) then
    raise exception 'QR attendance requires GPS inside a matching active company/site geofence';
  end if;

  select attempt.* into v_existing
  from public.attendance_attempts attempt
  where attempt.company_id = p_company_id
    and attempt.idempotency_key = btrim(p_idempotency_key)
  for update;
  if found then
    if v_existing.user_id <> auth.uid()
       or v_existing.employee_id <> v_employee.id
       or v_existing.event_type <> p_event_type
       or v_existing.qr_token_id is distinct from v_qr_id
       or v_existing.latitude is distinct from p_latitude
       or v_existing.longitude is distinct from p_longitude then
      raise exception 'Idempotency key was already used with different attendance data';
    end if;
    if v_existing.expires_at <= v_now or v_existing.state in ('REJECTED', 'EXPIRED') then
      raise exception 'This attendance attempt expired or was rejected; start a new attempt';
    end if;
    return v_existing.id;
  end if;
  if exists (
    select 1 from public.attendance_events event
    where event.company_id = p_company_id
      and event.idempotency_key = btrim(p_idempotency_key)
  ) then
    raise exception 'Idempotency key was already used by an attendance event';
  end if;

  select coalesce(nullif(settings.timezone, ''), 'UTC')
  into v_timezone
  from public.company_settings settings
  where settings.company_id = p_company_id;
  v_today := (v_now at time zone coalesce(v_timezone, 'UTC'))::date;
  select * into v_record
  from public.attendance_records
  where company_id = p_company_id and employee_id = v_employee.id and attendance_date = v_today
  for update;
  if p_event_type = 'CHECK_IN' then
    if found and v_record.check_in_at is not null then
      raise exception 'Duplicate check-in';
    end if;
  else
    if not found or v_record.check_in_at is null then
      raise exception 'Check-out requires a preceding check-in';
    end if;
    if v_record.check_out_at is not null then
      raise exception 'Duplicate check-out';
    end if;
    if exists (
      select 1 from public.attendance_breaks
      where attendance_record_id = v_record.id and ended_at is null
    ) then
      raise exception 'Check-out is not allowed while a break is active';
    end if;
  end if;

  insert into public.attendance_attempts (
    company_id, employee_id, user_id, event_type, idempotency_key,
    qr_token_id, latitude, longitude, created_at, expires_at
  ) values (
    p_company_id, v_employee.id, auth.uid(), p_event_type,
    btrim(p_idempotency_key), v_qr_id, p_latitude, p_longitude,
    v_now, v_now + interval '10 minutes'
  )
  returning id into v_attempt_id;

  insert into public.audit_logs (
    company_id, actor_id, action, entity_type, entity_id, after_state
  ) values (
    p_company_id, auth.uid(), 'BEGIN_ATTENDANCE_ATTEMPT',
    'attendance_attempt', v_attempt_id,
    jsonb_build_object(
      'employee_id', v_employee.id,
      'event_type', p_event_type,
      'attendance_mode', v_employee.attendance_mode,
      'qr_token_id', v_qr_id,
      'expires_at', v_now + interval '10 minutes'
    )
  );
  return v_attempt_id;
end;
$$;

create or replace function public.finalize_attendance_attempt(p_attempt_id uuid)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  v_now timestamptz := clock_timestamp();
  v_attempt public.attendance_attempts%rowtype;
  v_employee public.employees%rowtype;
  v_verification public.attendance_verifications%rowtype;
  v_photo public.attendance_photos%rowtype;
  v_qr public.qr_tokens%rowtype;
  v_record public.attendance_records%rowtype;
  v_settings public.company_settings%rowtype;
  v_event_id uuid;
  v_timezone text;
  v_today date;
  v_checkin_verified boolean := false;
  v_checkin_exempt boolean := false;
  v_face_verified boolean := false;
begin
  if auth.uid() is null then
    raise exception 'Authentication required';
  end if;
  select * into v_attempt from public.attendance_attempts where id = p_attempt_id for update;
  if not found or v_attempt.user_id <> auth.uid() then
    raise exception 'Attendance attempt was not found for this user';
  end if;
  if v_attempt.state = 'FINALIZED' then
    select id into v_event_id from public.attendance_events
    where attendance_attempt_id = v_attempt.id and company_id = v_attempt.company_id;
    if v_event_id is null then
      raise exception 'Finalized attendance attempt has no linked event';
    end if;
    return v_event_id;
  end if;
  if v_attempt.expires_at <= v_now then
    update public.attendance_attempts set state = 'EXPIRED'
    where id = v_attempt.id and state <> 'FINALIZED';
    insert into public.audit_logs (company_id, actor_id, action, entity_type, entity_id, after_state)
    values (v_attempt.company_id, auth.uid(), 'EXPIRE_ATTENDANCE_ATTEMPT',
      'attendance_attempt', v_attempt.id, jsonb_build_object('expired_at', v_now));
    return null;
  end if;
  if not exists (
    select 1
    from public.companies company
    join public.company_members member on member.company_id = company.id
    where company.id = v_attempt.company_id and company.status = 'ACTIVE'
      and member.user_id = auth.uid() and member.is_active
  ) then
    raise exception 'Active company membership is required';
  end if;

  select * into v_employee
  from public.employees
  where id = v_attempt.employee_id and company_id = v_attempt.company_id
    and user_id = auth.uid() and employment_status = 'ACTIVE'
  for update;
  if not found then
    raise exception 'Active employee profile is required';
  end if;
  if v_employee.branch_id is not null and not exists (
    select 1 from public.company_branches branch
    where branch.id = v_employee.branch_id and branch.company_id = v_attempt.company_id and branch.is_active
  ) then
    raise exception 'Employee branch is not active';
  end if;

  perform public.enforce_employee_attendance_policy(
    v_attempt.company_id, v_employee.id, v_attempt.event_type,
    v_attempt.latitude, v_attempt.longitude, v_attempt.qr_token_id
  );
  select * into v_settings from public.company_settings where company_id = v_attempt.company_id;
  v_face_verified := v_attempt.state = 'VERIFIED' and v_attempt.verified_at is not null;
  if v_employee.attendance_mode = 'SELFIE_GPS'
     and v_employee.attendance_face_verification_required
     and not v_face_verified then
    raise exception 'A successful face identity and liveness verification is required';
  end if;
  if v_employee.attendance_mode = 'GPS_ONLY' and v_face_verified then
    raise exception 'GPS Only attendance cannot submit face verification evidence';
  end if;
  if not v_face_verified
     and v_attempt.state not in ('STARTED', 'VERIFYING', 'REJECTED') then
    raise exception 'This attendance attempt cannot be finalized; start a new attempt';
  end if;

  if v_face_verified then
    if v_settings.face_verification_enabled is distinct from true
       or v_employee.attendance_mode <> 'SELFIE_GPS'
       or v_employee.biometric_enrollment_status <> 'ACTIVE'
       or v_employee.biometric_consent_at is null
       or v_employee.biometric_consent_revoked_at is not null
       or v_employee.biometric_deletion_pending
       or v_employee.biometric_subject_id is null then
      raise exception 'Fresh active biometric consent and enrollment are required';
    end if;
    select * into v_verification
    from public.attendance_verifications
    where attendance_attempt_id = v_attempt.id
      and company_id = v_attempt.company_id
      and employee_id = v_attempt.employee_id
      and verification_status = 'VERIFIED'
    for update;
    if not found or v_verification.photo_id is null
       or v_verification.identity_verified is distinct from true
       or v_verification.liveness_verified is distinct from true
       or v_verification.provider_subject_id is distinct from v_employee.biometric_subject_id
       or v_verification.confidence is null
       or v_verification.minimum_confidence_used is null
       or v_verification.minimum_confidence_used not between 0 and 1
       or v_verification.confidence < v_verification.minimum_confidence_used
       or v_verification.challenge_id is null
       or v_verification.provider_request_id is null
       or coalesce((v_verification.provider_payload->>'verified')::boolean, false) is distinct from true
       or coalesce((v_verification.provider_payload->>'identity_verified')::boolean, false) is distinct from true
       or coalesce((v_verification.provider_payload->>'liveness_verified')::boolean, false) is distinct from true
       or v_verification.provider_payload->>'subject_id' is distinct from v_employee.biometric_subject_id
       or v_verification.provider_payload->>'challenge_id' is distinct from v_verification.challenge_id then
      raise exception 'Exact verified photo and provider evidence are required';
    end if;
    select * into v_photo
    from public.attendance_photos
    where id = v_verification.photo_id
      and attendance_attempt_id = v_attempt.id
      and company_id = v_attempt.company_id
      and employee_id = v_attempt.employee_id
      and consent_at is not null
      and retained_until > v_now
    for update;
    if not found or not exists (
      select 1 from storage.objects
      where bucket_id = 'attendance-verifications' and name = v_photo.storage_path
    ) then
      raise exception 'The verified attendance photo is missing or expired';
    end if;
  end if;

  select coalesce(nullif(settings.timezone, ''), 'UTC')
  into v_timezone from public.company_settings settings
  where settings.company_id = v_attempt.company_id;
  v_today := (v_attempt.created_at at time zone coalesce(v_timezone, 'UTC'))::date;
  select * into v_record
  from public.attendance_records
  where company_id = v_attempt.company_id
    and employee_id = v_attempt.employee_id and attendance_date = v_today
  for update;
  if v_attempt.event_type = 'CHECK_IN' then
    if found and v_record.check_in_at is not null then
      raise exception 'Duplicate check-in';
    end if;
  else
    if not found or v_record.check_in_at is null then
      raise exception 'Check-out requires a preceding check-in';
    end if;
    if v_record.check_out_at is not null then raise exception 'Duplicate check-out'; end if;
    if v_attempt.created_at <= v_record.check_in_at then
      raise exception 'Check-out must occur after check-in';
    end if;
    if exists (
      select 1 from public.attendance_breaks
      where attendance_record_id = v_record.id and ended_at is null
    ) then
      raise exception 'Check-out is not allowed while a break is active';
    end if;
    select exists (
      select 1 from public.attendance_events event
      join public.attendance_verifications verification on verification.id = event.verification_id
      where event.company_id = v_attempt.company_id
        and event.employee_id = v_attempt.employee_id
        and event.event_type = 'CHECK_IN'
        and event.occurred_at = v_record.check_in_at
        and event.occurred_at <= v_attempt.created_at
        and verification.verification_status = 'VERIFIED'
        and verification.identity_verified and verification.liveness_verified
        and verification.confidence >= verification.minimum_confidence_used
    ) into v_checkin_verified;
    select exists (
      select 1 from public.attendance_events event
      where event.company_id = v_attempt.company_id
        and event.employee_id = v_attempt.employee_id
        and event.event_type = 'CHECK_IN'
        and event.occurred_at = v_record.check_in_at
        and event.payload->>'face_verification_status' = 'ADMIN_EXEMPT'
    ) into v_checkin_exempt;
  end if;

  if v_attempt.qr_token_id is not null then
    select * into v_qr from public.qr_tokens
    where id = v_attempt.qr_token_id and company_id = v_attempt.company_id
    for update;
    if not found or v_qr.status <> 'ACTIVE' or v_qr.revoked_at is not null
       or v_qr.valid_from > v_now or v_qr.expires_at <= v_now
       or (v_qr.max_uses is not null and v_qr.use_count >= v_qr.max_uses)
       or (v_qr.attendance_mode <> 'BOTH' and v_qr.attendance_mode <> v_attempt.event_type) then
      raise exception 'QR attendance token is no longer valid';
    end if;
    if v_qr.branch_id is not null and (
      v_employee.branch_id is distinct from v_qr.branch_id
      or not exists (
        select 1 from public.company_branches branch
        where branch.id = v_qr.branch_id and branch.company_id = v_attempt.company_id and branch.is_active
      )
    ) then
      raise exception 'Employee is not authorized for this active QR site';
    end if;
    if v_settings.geofencing_enabled and not exists (
      select 1 from public.geofences fence
      where fence.company_id = v_attempt.company_id and fence.is_active
        and (
          (v_qr.branch_id is not null and fence.branch_id = v_qr.branch_id)
          or (v_qr.branch_id is null and (fence.branch_id is null or fence.branch_id = v_employee.branch_id))
        )
        and (fence.branch_id is null or exists (
          select 1 from public.company_branches branch
          where branch.id = fence.branch_id and branch.company_id = v_attempt.company_id and branch.is_active
        ))
        and 6371000 * 2 * asin(sqrt(
          sin(radians(v_attempt.latitude - fence.latitude) / 2)^2 +
          cos(radians(fence.latitude)) * cos(radians(v_attempt.latitude)) *
          sin(radians(v_attempt.longitude - fence.longitude) / 2)^2
        )) <= fence.radius_meters
    ) then
      raise exception 'QR attendance requires GPS inside a matching active company/site geofence';
    end if;
  end if;

  if v_attempt.qr_token_id is not null then
    update public.qr_tokens
    set use_count = use_count + 1,
        used_at = case when max_uses is not null and use_count + 1 >= max_uses then v_now else null end,
        status = case when max_uses is not null and use_count + 1 >= max_uses then 'EXPIRED' else status end,
        qr_metadata = qr_metadata || jsonb_build_object('last_used_at', v_now, 'last_used_by', auth.uid())
    where id = v_qr.id;
  end if;

  perform set_config('app.attendance_attempt_id', v_attempt.id::text, true);
  if v_attempt.event_type = 'CHECK_IN' then
    insert into public.attendance_records (
      company_id, employee_id, attendance_date, status, check_in_at,
      check_in_lat, check_in_lng, verified, verification_status, idempotency_key, sync_status
    ) values (
      v_attempt.company_id, v_attempt.employee_id, v_today, 'PRESENT',
      v_attempt.created_at, v_attempt.latitude, v_attempt.longitude,
      v_face_verified, case when v_face_verified then 'VERIFIED' else 'EXEMPT' end,
      v_attempt.idempotency_key, 'SYNCED'
    )
    on conflict (company_id, employee_id, attendance_date)
    do update set
      check_in_at = v_attempt.created_at,
      check_in_lat = v_attempt.latitude,
      check_in_lng = v_attempt.longitude,
      verified = excluded.verified,
      verification_status = excluded.verification_status,
      idempotency_key = v_attempt.idempotency_key,
      sync_status = 'SYNCED',
      updated_at = v_now
    returning * into v_record;
  else
    update public.attendance_records
    set check_out_at = v_attempt.created_at,
        check_out_lat = v_attempt.latitude,
        check_out_lng = v_attempt.longitude,
        verified = v_checkin_verified and v_face_verified,
        verification_status = case
          when v_checkin_verified and v_face_verified then 'VERIFIED'
          when v_checkin_exempt or not v_face_verified then 'EXEMPT'
          else 'UNAVAILABLE'
        end,
        sync_status = 'SYNCED',
        updated_at = v_now
    where id = v_record.id
    returning * into v_record;
  end if;
  perform set_config('app.attendance_attempt_id', '', true);

  insert into public.attendance_events (
    company_id, employee_id, event_type, occurred_at, latitude, longitude,
    idempotency_key, payload, sync_status, attendance_attempt_id, verification_id
  ) values (
    v_attempt.company_id, v_attempt.employee_id, v_attempt.event_type,
    v_attempt.created_at, v_attempt.latitude, v_attempt.longitude,
    v_attempt.idempotency_key,
    jsonb_build_object(
      'inside_geofence', v_attempt.qr_token_id is not null,
      'remote_allowed', case when v_attempt.qr_token_id is null then v_settings.remote_attendance_enabled else false end,
      'qr_valid', v_attempt.qr_token_id is not null,
      'qr_id', v_attempt.qr_token_id,
      'verification_id', case when v_face_verified then v_verification.id else null end,
      'attempt_id', v_attempt.id,
      'attendance_mode', v_employee.attendance_mode,
      'face_verification_status', case when v_face_verified then 'VERIFIED' else 'ADMIN_EXEMPT' end
    ),
    'SYNCED', v_attempt.id, case when v_face_verified then v_verification.id else null end
  ) returning id into v_event_id;

  if v_face_verified then
    update public.attendance_photos set attendance_record_id = v_record.id
    where id = v_photo.id and attendance_attempt_id = v_attempt.id;
    update public.attendance_verifications set attendance_record_id = v_record.id
    where id = v_verification.id and attendance_attempt_id = v_attempt.id;
  end if;

  update public.attendance_attempts
  set state = 'FINALIZED', finalized_at = v_now
  where id = v_attempt.id;
  insert into public.audit_logs (
    company_id, actor_id, action, entity_type, entity_id, after_state
  ) values (
    v_attempt.company_id, auth.uid(),
    case when v_face_verified then 'FINALIZE_ATTENDANCE_ATTEMPT' else 'FINALIZE_GPS_ATTENDANCE_ATTEMPT' end,
    'attendance_attempt', v_attempt.id,
    jsonb_build_object(
      'attendance_record_id', v_record.id,
      'attendance_event_id', v_event_id,
      'verification_id', case when v_face_verified then v_verification.id else null end,
      'attendance_mode', v_employee.attendance_mode,
      'face_verification_status', case when v_face_verified then 'VERIFIED' else 'GPS_ONLY' end,
      'event_type', v_attempt.event_type,
      'qr_token_id', v_attempt.qr_token_id
    )
  );
  return v_event_id;
end;
$$;

revoke all on function public.begin_attendance_attempt(
  uuid, text, text, double precision, double precision, text
) from public, anon;

grant execute on function public.begin_attendance_attempt(
  uuid, text, text, double precision, double precision, text
) to authenticated;

revoke all on function public.finalize_attendance_attempt(uuid) from public, anon;

grant execute on function public.finalize_attendance_attempt(uuid) to authenticated;

notify pgrst, 'reload schema';

-- END SOURCE: 20261202000000_admin_feature_controls_and_enrollment.sql
