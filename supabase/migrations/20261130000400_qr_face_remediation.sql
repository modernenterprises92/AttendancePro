alter table public.employees
  add column if not exists biometric_consent_at timestamptz,
  add column if not exists biometric_consent_revoked_at timestamptz,
  add column if not exists biometric_enrollment_status text not null default 'NOT_ENROLLED',
  add column if not exists biometric_deletion_pending boolean not null default false;

update public.employees
set biometric_enrollment_status = 'CONSENT_REQUIRED'
where biometric_subject_id is not null
  and biometric_enrollment_status = 'NOT_ENROLLED';

alter table public.employees
  drop constraint if exists employees_biometric_enrollment_status_check;
alter table public.employees
  add constraint employees_biometric_enrollment_status_check
  check (biometric_enrollment_status in ('NOT_ENROLLED','CONSENT_REQUIRED','ACTIVE','REVOKED'));

do $$
begin
  if exists (
    select 1
    from public.employees
    where biometric_subject_id is not null
    group by biometric_subject_id
    having count(*) > 1
  ) then
    raise exception 'Duplicate biometric_subject_id values exist; resolve them before applying QR/face remediation';
  end if;

  if exists (
    select 1
    from public.attendance_verifications
    where provider_request_id is not null
    group by provider_request_id
    having count(*) > 1
  ) then
    raise exception 'Duplicate provider_request_id values exist; resolve them before applying QR/face remediation';
  end if;
end;
$$;

create unique index if not exists employees_biometric_subject_unique_idx
  on public.employees(biometric_subject_id)
  where biometric_subject_id is not null;

create unique index if not exists attendance_verifications_provider_request_unique_idx
  on public.attendance_verifications(provider_request_id)
  where provider_request_id is not null;

alter table public.attendance_verifications
  add column if not exists photo_id uuid references public.attendance_photos(id) on delete cascade,
  add column if not exists verification_started_at timestamptz;

create unique index if not exists attendance_verifications_photo_unique_idx
  on public.attendance_verifications(photo_id)
  where photo_id is not null;

create or replace function public.record_attendance_biometric(
  p_company_id uuid,
  p_attendance_record_id uuid,
  p_storage_path text,
  p_consent boolean
)
returns uuid
language plpgsql
security definer
set search_path = public, pg_temp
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
  if p_consent is distinct from true then
    raise exception 'Explicit biometric consent is required';
  end if;
  if p_storage_path is null or p_storage_path !~* (
    '^' || p_company_id::text || '/' || p_attendance_record_id::text ||
    '/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\.jpg$'
  ) then
    raise exception 'Verification image path is invalid';
  end if;
  if not public.has_company_access(p_company_id) then
    raise exception 'No active access to company';
  end if;

  select *
  into v_record
  from public.attendance_records
  where id = p_attendance_record_id
    and company_id = p_company_id
  for update;
  if not found then
    raise exception 'Attendance record not found';
  end if;

  select *
  into v_employee
  from public.employees
  where id = v_record.employee_id
    and company_id = p_company_id
    and user_id = auth.uid()
    and employment_status = 'ACTIVE'
    and biometric_enrollment_status = 'ACTIVE'
    and biometric_consent_at is not null
    and biometric_consent_revoked_at is null
    and biometric_deletion_pending = false
    and biometric_subject_id is not null
  for update;
  if not found then
    raise exception 'Active employee biometric enrollment and consent are required';
  end if;

  if not exists (
    select 1
    from storage.objects
    where bucket_id = 'attendance-verifications'
      and name = p_storage_path
  ) then
    raise exception 'Verification image was not uploaded to the attendance record';
  end if;

  select least(greatest(coalesce(biometric_retention_days, 30), 1), 365)
  into v_retention_days
  from public.company_settings
  where company_id = p_company_id;
  v_retention_days := coalesce(v_retention_days, 30);

  insert into public.attendance_photos (
    company_id, attendance_record_id, storage_path, consent_at, retained_until
  ) values (
    p_company_id, p_attendance_record_id, p_storage_path, now(),
    now() + make_interval(days => v_retention_days)
  ) returning id into v_photo_id;

  insert into public.attendance_verifications (
    company_id, attendance_record_id, photo_id, provider, verification_status,
    confidence, liveness_verified, verified_at, provider_subject_id
  ) values (
    p_company_id, p_attendance_record_id, v_photo_id, 'CONFIGURED_PROVIDER', 'PENDING',
    null, false, null, v_employee.biometric_subject_id
  ) returning id into v_verification_id;

  update public.attendance_records
  set verified = false,
      verification_status = 'PENDING',
      updated_at = now()
  where id = p_attendance_record_id
    and company_id = p_company_id;

  insert into public.audit_logs (
    company_id, actor_id, action, entity_type, entity_id, after_state
  ) values (
    p_company_id, auth.uid(), 'SUBMIT_BIOMETRIC_CONSENT',
    'attendance_record', p_attendance_record_id,
    jsonb_build_object(
      'photo_id', v_photo_id,
      'verification_id', v_verification_id,
      'verification_status', 'PENDING',
      'retention_days', v_retention_days
    )
  );
  return v_verification_id;
end;
$$;

revoke all on function public.record_attendance_biometric(uuid, uuid, text, boolean) from public, anon;
grant execute on function public.record_attendance_biometric(uuid, uuid, text, boolean) to authenticated;

create or replace function public.enforce_qr_geofence()
returns trigger
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_employee_branch_id uuid;
begin
  if new.payload->>'qr_id' is null then
    return new;
  end if;

  if new.event_type not in ('CHECK_IN','CHECK_OUT') then
    return new;
  end if;

  if new.latitude is null or new.longitude is null then
    raise exception 'QR attendance requires GPS coordinates inside an active geofence';
  end if;

  select branch_id
  into v_employee_branch_id
  from public.employees
  where id = new.employee_id
    and company_id = new.company_id
    and employment_status = 'ACTIVE';

  if not found or not exists (
    select 1
    from public.geofences g
    where g.company_id = new.company_id
      and g.is_active
      and (g.branch_id is null or g.branch_id = v_employee_branch_id)
      and 6371000 * 2 * asin(sqrt(
        sin(radians(new.latitude - g.latitude) / 2)^2 +
        cos(radians(g.latitude)) * cos(radians(new.latitude)) *
        sin(radians(new.longitude - g.longitude) / 2)^2
      )) <= g.radius_meters
  ) then
    raise exception 'QR attendance requires GPS inside an active geofence for the employee branch';
  end if;

  return new;
end;
$$;

drop trigger if exists attendance_events_enforce_qr_geofence on public.attendance_events;
create trigger attendance_events_enforce_qr_geofence
before insert on public.attendance_events
for each row execute function public.enforce_qr_geofence();

revoke all on function public.enforce_qr_geofence() from public, anon, authenticated;

do $$
begin
  if exists (
    select 1
    from public.geofences
    where latitude not between -90 and 90
       or longitude not between -180 and 180
  ) then
    raise exception 'Invalid geofence coordinates exist; correct them before applying QR/face remediation';
  end if;
end;
$$;

alter table public.geofences
  drop constraint if exists geofences_coordinates_check;
alter table public.geofences
  add constraint geofences_coordinates_check
  check (latitude between -90 and 90 and longitude between -180 and 180);

create or replace function public.validate_geofence_tenant_branch()
returns trigger
language plpgsql
security definer
set search_path = public, pg_temp
as $$
begin
  if new.branch_id is not null and not exists (
    select 1
    from public.company_branches b
    where b.id = new.branch_id
      and b.company_id = new.company_id
  ) then
    raise exception 'Geofence branch must belong to the same company';
  end if;
  return new;
end;
$$;

drop trigger if exists geofences_validate_tenant_branch on public.geofences;
create trigger geofences_validate_tenant_branch
before insert or update of company_id, branch_id on public.geofences
for each row execute function public.validate_geofence_tenant_branch();

revoke all on function public.validate_geofence_tenant_branch() from public, anon, authenticated;

grant select, insert, update, delete on public.geofences to authenticated;
revoke all on public.geofences from anon;

drop policy if exists geofences_admin_insert on public.geofences;
create policy geofences_admin_insert on public.geofences
for insert to authenticated
with check (public.has_company_role(company_id, array['COMPANY_ADMIN']::public.company_role[]));

drop policy if exists geofences_admin_update on public.geofences;
create policy geofences_admin_update on public.geofences
for update to authenticated
using (public.has_company_role(company_id, array['COMPANY_ADMIN']::public.company_role[]))
with check (public.has_company_role(company_id, array['COMPANY_ADMIN']::public.company_role[]));

drop policy if exists geofences_admin_delete on public.geofences;
create policy geofences_admin_delete on public.geofences
for delete to authenticated
using (public.has_company_role(company_id, array['COMPANY_ADMIN']::public.company_role[]));

create or replace function public.audit_geofence_change()
returns trigger
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_company_id uuid;
  v_geofence_id uuid;
  v_action text;
  v_before jsonb;
  v_after jsonb;
begin
  if tg_op = 'DELETE' then
    v_company_id := old.company_id;
    v_geofence_id := old.id;
    v_action := 'DELETE_GEOFENCE';
    v_before := to_jsonb(old);
  elsif tg_op = 'UPDATE' then
    v_company_id := new.company_id;
    v_geofence_id := new.id;
    v_action := 'UPDATE_GEOFENCE';
    v_before := to_jsonb(old);
    v_after := to_jsonb(new);
  else
    v_company_id := new.company_id;
    v_geofence_id := new.id;
    v_action := 'CREATE_GEOFENCE';
    v_after := to_jsonb(new);
  end if;

  insert into public.audit_logs (
    company_id, actor_id, action, entity_type, entity_id, before_state, after_state
  ) values (
    v_company_id, auth.uid(), v_action, 'geofence', v_geofence_id, v_before, v_after
  );

  if tg_op = 'DELETE' then return old; end if;
  return new;
end;
$$;

drop trigger if exists geofences_audit_changes on public.geofences;
create trigger geofences_audit_changes
after insert or update or delete on public.geofences
for each row execute function public.audit_geofence_change();

revoke all on function public.audit_geofence_change() from public, anon, authenticated;

create or replace function public.revoke_biometric_enrollment_on_deactivation()
returns trigger
language plpgsql
security definer
set search_path = public, pg_temp
as $$
begin
  if old.employment_status = 'ACTIVE' and new.employment_status <> 'ACTIVE' then
    new.biometric_consent_revoked_at := coalesce(new.biometric_consent_revoked_at, now());
    new.biometric_enrollment_status := case
      when new.biometric_subject_id is null then 'NOT_ENROLLED'
      else 'REVOKED'
    end;
    new.biometric_deletion_pending := new.biometric_subject_id is not null;
  end if;
  return new;
end;
$$;

drop trigger if exists employees_revoke_biometric_on_deactivation on public.employees;
create trigger employees_revoke_biometric_on_deactivation
before update of employment_status on public.employees
for each row execute function public.revoke_biometric_enrollment_on_deactivation();

revoke all on function public.revoke_biometric_enrollment_on_deactivation() from public, anon, authenticated;

notify pgrst, 'reload schema';
