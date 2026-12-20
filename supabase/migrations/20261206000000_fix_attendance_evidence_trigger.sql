create or replace function public.validate_attendance_evidence_tenant()
returns trigger
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_new jsonb;
  v_record_employee_id uuid;
  v_attempt_employee_id uuid;
  v_attempt_user_id uuid;
  v_photo record;
  v_company_id uuid;
  v_employee_id uuid;
  v_record_id uuid;
  v_attempt_id uuid;
  v_photo_id uuid;
begin
  v_new := to_jsonb(new);
  v_company_id := nullif(v_new->>'company_id', '')::uuid;
  v_employee_id := nullif(v_new->>'employee_id', '')::uuid;
  v_record_id := nullif(v_new->>'attendance_record_id', '')::uuid;
  v_attempt_id := nullif(v_new->>'attendance_attempt_id', '')::uuid;
  v_photo_id := nullif(v_new->>'photo_id', '')::uuid;

  if v_record_id is not null then
    select employee_id into v_record_employee_id
    from public.attendance_records
    where id = v_record_id
      and company_id = v_company_id;
    if not found or v_record_employee_id <> v_employee_id then
      raise exception 'Attendance evidence record does not match its company and employee';
    end if;
  end if;

  if v_attempt_id is not null then
    select employee_id, user_id
    into v_attempt_employee_id, v_attempt_user_id
    from public.attendance_attempts
    where id = v_attempt_id
      and company_id = v_company_id;
    if not found or v_attempt_employee_id <> v_employee_id then
      raise exception 'Attendance evidence attempt does not match its company and employee';
    end if;
  end if;

  if tg_table_name = 'attendance_verifications' and v_photo_id is not null then
    select company_id, employee_id, attendance_record_id, attendance_attempt_id
    into v_photo
    from public.attendance_photos
    where id = v_photo_id;
    if not found
       or v_photo.company_id <> v_company_id
       or v_photo.employee_id <> v_employee_id
       or v_photo.attendance_attempt_id is distinct from v_attempt_id
       or (v_record_id is not null
           and v_photo.attendance_record_id is distinct from v_record_id) then
      raise exception 'Verification photo does not match its attendance evidence';
    end if;
  end if;

  return new;
end;
$$;

create or replace function public.record_attendance_biometric(
  p_company_id uuid,
  p_attendance_attempt_id uuid,
  p_storage_path text,
  p_consent boolean
)
returns uuid
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_attempt public.attendance_attempts%rowtype;
  v_employee public.employees%rowtype;
  v_retention_days integer;
  v_photo_id uuid;
  v_verification_id uuid;
  v_existing_storage_path text;
begin
  if auth.uid() is null or p_consent is distinct from true then
    raise exception 'Authentication and explicit attendance selfie consent are required';
  end if;
  if p_company_id is null or p_attendance_attempt_id is null
     or p_storage_path is null or p_storage_path !~* (
       '^' || p_company_id::text || '/' || p_attendance_attempt_id::text ||
       '/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\.jpg$'
     ) then
    raise exception 'Verification image path is invalid';
  end if;

  select *
  into v_attempt
  from public.attendance_attempts
  where id = p_attendance_attempt_id
    and company_id = p_company_id
    and user_id = auth.uid()
    and state in ('STARTED', 'VERIFYING', 'VERIFIED')
    and expires_at > now()
  for update;
  if not found then
    raise exception 'An active attendance attempt is required';
  end if;
  if not exists (
    select 1
    from public.company_members member
    join public.companies company on company.id = member.company_id
    where member.company_id = p_company_id
      and member.user_id = auth.uid()
      and member.is_active
      and company.status = 'ACTIVE'
  ) then
    raise exception 'Active company membership is required';
  end if;

  select *
  into v_employee
  from public.employees
  where id = v_attempt.employee_id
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

  select verification.id, photo.storage_path
  into v_verification_id, v_existing_storage_path
  from public.attendance_verifications verification
  left join public.attendance_photos photo on photo.id = verification.photo_id
  where verification.company_id = p_company_id
    and verification.employee_id = v_employee.id
    and verification.attendance_attempt_id = v_attempt.id
  for update of verification;
  if found then
    if v_existing_storage_path is distinct from p_storage_path then
      raise exception 'A different selfie is already registered to this attendance attempt';
    end if;
    if v_attempt.state = 'STARTED' then
      update public.attendance_attempts
      set state = 'VERIFYING'
      where id = v_attempt.id and company_id = p_company_id;
    end if;
    return v_verification_id;
  end if;
  if v_attempt.state <> 'STARTED' then
    raise exception 'Attendance attempt is missing its registered verification evidence';
  end if;
  if not exists (
    select 1 from storage.objects
    where bucket_id = 'attendance-verifications'
      and name = p_storage_path
  ) then
    raise exception 'Verification image was not uploaded to this attendance attempt';
  end if;

  select least(greatest(coalesce(settings.biometric_retention_days, 30), 1), 365)
  into v_retention_days
  from public.company_settings settings
  where settings.company_id = p_company_id;
  v_retention_days := coalesce(v_retention_days, 30);

  insert into public.attendance_photos (
    company_id, employee_id, attendance_attempt_id, storage_path,
    consent_at, retained_until
  ) values (
    p_company_id, v_employee.id, v_attempt.id, p_storage_path,
    now(), now() + make_interval(days => v_retention_days)
  ) returning id into v_photo_id;

  insert into public.attendance_verifications (
    company_id, employee_id, attendance_attempt_id, photo_id, provider,
    verification_status, confidence, liveness_verified, verified_at, provider_subject_id
  ) values (
    p_company_id, v_employee.id, v_attempt.id, v_photo_id,
    'CONFIGURED_PROVIDER', 'PENDING', null, false, null,
    v_employee.biometric_subject_id
  ) returning id into v_verification_id;

  update public.attendance_attempts
  set state = 'VERIFYING'
  where id = v_attempt.id and company_id = p_company_id;

  insert into public.audit_logs (
    company_id, actor_id, action, entity_type, entity_id, after_state
  ) values (
    p_company_id, auth.uid(), 'SUBMIT_ATTENDANCE_ATTEMPT_SELFIE',
    'attendance_attempt', v_attempt.id,
    jsonb_build_object(
      'photo_id', v_photo_id,
      'verification_id', v_verification_id,
      'retention_days', v_retention_days
    )
  );
  return v_verification_id;
end;
$$;

revoke all on function public.record_attendance_biometric(uuid, uuid, text, boolean) from public, anon;
grant execute on function public.record_attendance_biometric(uuid, uuid, text, boolean) to authenticated;

grant usage on schema public to service_role;
grant select on public.company_members, public.companies, public.company_settings to service_role;
grant select, update on public.employees to service_role;
grant select, update on public.attendance_attempts to service_role;
grant select, delete on public.attendance_photos to service_role;
grant select, update on public.attendance_verifications to service_role;
grant select on public.attendance_records to service_role;
grant insert on public.audit_logs to service_role;

notify pgrst, 'reload schema';
