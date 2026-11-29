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

alter table public.qr_tokens
  drop constraint if exists qr_tokens_use_limits_check;
alter table public.qr_tokens
  alter column max_uses drop not null;
alter table public.qr_tokens
  add constraint qr_tokens_use_limits_check
  check (use_count >= 0 and (max_uses is null or (max_uses > 0 and use_count <= max_uses)));

create or replace function public.calculate_qr_expiry(
  p_valid_from timestamptz,
  p_valid_days integer,
  p_valid_months integer,
  p_valid_years integer,
  p_timezone text default 'UTC'
)
returns timestamptz
language plpgsql
immutable
set search_path = public
as $$
declare
  v_timezone text := coalesce(nullif(btrim(p_timezone), ''), 'UTC');
  v_local_expiry timestamp;
begin
  if p_valid_from is null then
    raise exception 'Valid-from date is required';
  end if;
  if coalesce(p_valid_days, 0) < 0
     or coalesce(p_valid_months, 0) < 0
     or coalesce(p_valid_years, 0) < 0
     or coalesce(p_valid_days, 0) + coalesce(p_valid_months, 0) + coalesce(p_valid_years, 0) = 0 then
    raise exception 'A positive validity duration is required';
  end if;

  v_local_expiry := public.add_calendar_months(
    p_valid_from,
    coalesce(p_valid_months, 0) + (coalesce(p_valid_years, 0) * 12),
    v_timezone
  ) at time zone v_timezone;
  v_local_expiry := v_local_expiry + make_interval(days => coalesce(p_valid_days, 0));
  return v_local_expiry at time zone v_timezone;
end;
$$;

revoke all on function public.calculate_qr_expiry(timestamptz, integer, integer, integer, text) from public, anon;
grant execute on function public.calculate_qr_expiry(timestamptz, integer, integer, integer, text) to authenticated;

revoke all on public.qr_tokens from public, anon, authenticated;
grant select (
  id, company_id, branch_id, expires_at, used_at, created_at, use_count, max_uses,
  name, valid_from, status, attendance_mode, location_name, location_lat, location_lng,
  revoked_at, revoked_by, validity_days, validity_months, validity_years, qr_metadata
) on public.qr_tokens to authenticated;

create or replace function public.create_enterprise_attendance_qr(
  p_company_id uuid,
  p_name text,
  p_branch_id uuid,
  p_location_name text,
  p_location_lat double precision,
  p_location_lng double precision,
  p_valid_from timestamptz,
  p_valid_days integer default 0,
  p_valid_months integer default 0,
  p_valid_years integer default 0,
  p_max_uses integer default 500,
  p_attendance_mode text default 'BOTH',
  p_prevent_duplicate boolean default true
)
returns table(qr_id uuid, token text, valid_from timestamptz, expires_at timestamptz)
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  v_token text;
  v_hash text;
  v_valid_from timestamptz := coalesce(p_valid_from, now());
  v_timezone text;
  v_expires_at timestamptz;
  v_qr_id uuid;
begin
  if auth.uid() is null then
    raise exception 'Authentication required';
  end if;
  if not public.has_company_role(p_company_id, array['COMPANY_ADMIN']::public.company_role[]) then
    raise exception 'Company admin permission required';
  end if;
  if char_length(btrim(coalesce(p_name, ''))) < 2 then
    raise exception 'QR name is required';
  end if;
  if p_max_uses is not null and (p_max_uses < 1 or p_max_uses > 1000000) then
    raise exception 'Maximum uses must be between 1 and 1000000';
  end if;
  if upper(coalesce(p_attendance_mode, '')) not in ('CHECK_IN','CHECK_OUT','BOTH') then
    raise exception 'Invalid attendance mode';
  end if;
  if (p_location_lat is null) <> (p_location_lng is null)
     or p_location_lat is not null and (p_location_lat < -90 or p_location_lat > 90)
     or p_location_lng is not null and (p_location_lng < -180 or p_location_lng > 180) then
    raise exception 'Invalid attendance location coordinates';
  end if;
  if p_branch_id is not null and not exists (
    select 1
    from public.company_branches
    where id = p_branch_id
      and company_id = p_company_id
      and is_active
  ) then
    raise exception 'Branch does not belong to this active company';
  end if;

  select timezone into v_timezone
  from public.company_settings
  where company_id = p_company_id;
  v_timezone := coalesce(nullif(v_timezone, ''), 'UTC');

  v_expires_at := public.calculate_qr_expiry(
    v_valid_from,
    coalesce(p_valid_days, 0),
    coalesce(p_valid_months, 0),
    coalesce(p_valid_years, 0),
    v_timezone
  );
  if v_expires_at <= v_valid_from then
    raise exception 'QR expiry must be after valid-from time';
  end if;

  if p_prevent_duplicate and p_branch_id is not null then
    perform pg_advisory_xact_lock(
      hashtextextended(p_company_id::text || ':' || p_branch_id::text, 0)
    );
  end if;

  if p_prevent_duplicate and p_branch_id is not null and exists (
    select 1
    from public.qr_tokens
    where company_id = p_company_id
      and branch_id = p_branch_id
      and status = 'ACTIVE'
      and public.qr_tokens.expires_at > now()
      and revoked_at is null
  ) then
    raise exception 'An active QR already exists for this branch';
  end if;

  v_token := encode(gen_random_bytes(32), 'hex');
  v_hash := encode(digest(v_token, 'sha256'), 'hex');

  insert into public.qr_tokens (
    company_id, branch_id, name, token_hash, valid_from, expires_at,
    use_count, max_uses, status, attendance_mode, location_name,
    location_lat, location_lng, validity_days, validity_months,
    validity_years, qr_metadata
  ) values (
    p_company_id, p_branch_id, btrim(p_name), v_hash, v_valid_from, v_expires_at,
    0, p_max_uses, 'ACTIVE', upper(p_attendance_mode),
    nullif(btrim(coalesce(p_location_name, '')), ''),
    p_location_lat, p_location_lng,
    coalesce(p_valid_days, 0), coalesce(p_valid_months, 0), coalesce(p_valid_years, 0),
    jsonb_build_object(
      'created_by', auth.uid(),
      'timezone', v_timezone,
      'prevent_duplicate', coalesce(p_prevent_duplicate, true)
    )
  ) returning id into v_qr_id;

  insert into public.audit_logs (
    company_id, actor_id, action, entity_type, entity_id, after_state
  ) values (
    p_company_id, auth.uid(), 'CREATE_ENTERPRISE_ATTENDANCE_QR',
    'qr_token', v_qr_id,
    jsonb_build_object(
      'name', btrim(p_name),
      'branch_id', p_branch_id,
      'valid_from', v_valid_from,
      'expires_at', v_expires_at,
      'max_uses', p_max_uses,
      'attendance_mode', upper(p_attendance_mode)
    )
  );

  return query
  select v_qr_id, v_token, v_valid_from, v_expires_at;
end;
$$;

revoke all on function public.create_enterprise_attendance_qr(
  uuid, text, uuid, text, double precision, double precision,
  timestamptz, integer, integer, integer, integer, text, boolean
) from public, anon;
grant execute on function public.create_enterprise_attendance_qr(
  uuid, text, uuid, text, double precision, double precision,
  timestamptz, integer, integer, integer, integer, text, boolean
) to authenticated;

create or replace function public.regenerate_enterprise_attendance_qr(p_qr_id uuid)
returns table(qr_id uuid, token text, valid_from timestamptz, expires_at timestamptz)
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  v_old public.qr_tokens%rowtype;
  v_new record;
begin
  if auth.uid() is null then
    raise exception 'Authentication required';
  end if;

  select *
  into v_old
  from public.qr_tokens
  where id = p_qr_id
  for update;
  if not found then
    raise exception 'QR not found';
  end if;
  if not public.has_company_role(v_old.company_id, array['COMPANY_ADMIN']::public.company_role[]) then
    raise exception 'Company admin permission required';
  end if;

  if v_old.status <> 'REVOKED' then
    update public.qr_tokens
    set status = 'REVOKED',
        revoked_at = now(),
        revoked_by = auth.uid(),
        qr_metadata = qr_metadata || jsonb_build_object('revoked_by', auth.uid(), 'revoked_at', now(), 'replaced_by', true)
    where id = p_qr_id;

    insert into public.audit_logs (
      company_id, actor_id, action, entity_type, entity_id, before_state, after_state
    ) values (
      v_old.company_id, auth.uid(), 'REVOKE_ATTENDANCE_QR_FOR_REGENERATION',
      'qr_token', p_qr_id, to_jsonb(v_old),
      jsonb_build_object('status', 'REVOKED', 'revoked_at', now())
    );
  end if;

  select *
  into v_new
  from public.create_enterprise_attendance_qr(
    v_old.company_id,
    v_old.name,
    v_old.branch_id,
    v_old.location_name,
    v_old.location_lat,
    v_old.location_lng,
    now(),
    v_old.validity_days,
    v_old.validity_months,
    v_old.validity_years,
    v_old.max_uses,
    v_old.attendance_mode,
    true
  );

  return query select v_new.qr_id, v_new.token, v_new.valid_from, v_new.expires_at;
end;
$$;

revoke all on function public.regenerate_enterprise_attendance_qr(uuid) from public, anon;
grant execute on function public.regenerate_enterprise_attendance_qr(uuid) to authenticated;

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
  v_qr_branch_id uuid;
begin
  if new.payload->>'qr_id' is null then
    return new;
  end if;

  if new.payload->>'qr_id' !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' then
    raise exception 'QR attendance reference is invalid';
  end if;

  if new.event_type not in ('CHECK_IN','CHECK_OUT') then
    return new;
  end if;

  if new.latitude is null or new.longitude is null then
    raise exception 'QR attendance requires GPS coordinates inside an active geofence';
  end if;

  select branch_id
  into v_qr_branch_id
  from public.qr_tokens
  where id = (new.payload->>'qr_id')::uuid
    and company_id = new.company_id;
  if not found then
    raise exception 'Attendance QR does not belong to this company';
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
      and (
        (v_qr_branch_id is not null and g.branch_id = v_qr_branch_id)
        or (
          v_qr_branch_id is null
          and (g.branch_id is null or g.branch_id = v_employee_branch_id)
        )
      )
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
