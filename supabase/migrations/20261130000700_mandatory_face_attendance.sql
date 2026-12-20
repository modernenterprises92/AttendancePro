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
set search_path = public, extensions, pg_temp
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
  v_remote_allowed boolean := false;
  v_inside_geofence boolean := false;
  v_has_active_geofence boolean := false;
begin
  if auth.uid() is null then
    raise exception 'Authentication required';
  end if;
  if p_event_type is null or p_event_type not in ('CHECK_IN', 'CHECK_OUT') then
    raise exception 'Only CHECK_IN and CHECK_OUT can begin a face-verified attempt';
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

  select *
  into v_employee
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
    select *
    into v_qr
    from public.qr_tokens
    where company_id = p_company_id
      and token_hash = encode(digest(btrim(p_qr_token), 'sha256'), 'hex')
    for update;
    if not found then
      raise exception 'Invalid QR attendance token';
    end if;
    if v_qr.status <> 'ACTIVE' or v_qr.revoked_at is not null then
      raise exception 'QR attendance token is revoked or inactive';
    end if;
    if v_qr.expires_at <= v_now or v_qr.valid_from > v_now then
      raise exception 'QR attendance token is not currently valid';
    end if;
    if v_qr.max_uses is not null and v_qr.use_count >= v_qr.max_uses then
      raise exception 'QR attendance token usage limit reached';
    end if;
    if v_qr.attendance_mode <> 'BOTH' and v_qr.attendance_mode <> p_event_type then
      raise exception 'QR attendance token does not allow this event';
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

    if p_latitude is null or p_longitude is null then
      raise exception 'QR attendance requires GPS coordinates inside an active geofence';
    end if;
    if not exists (
      select 1
      from public.geofences fence
      where fence.company_id = p_company_id
        and fence.is_active
        and (
          (v_qr.branch_id is not null and fence.branch_id = v_qr.branch_id)
          or (
            v_qr.branch_id is null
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
      raise exception 'QR attendance requires GPS inside a matching active company/site geofence';
    end if;
  end if;

  select attempt.*
  into v_existing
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

  select coalesce(nullif(settings.timezone, ''), 'UTC'),
         coalesce(settings.remote_attendance_enabled, false)
  into v_timezone, v_remote_allowed
  from public.company_settings settings
  where settings.company_id = p_company_id;
  v_timezone := coalesce(v_timezone, 'UTC');
  v_today := (v_now at time zone v_timezone)::date;

  select *
  into v_record
  from public.attendance_records
  where company_id = p_company_id
    and employee_id = v_employee.id
    and attendance_date = v_today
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

  if v_qr_id is null then
    select exists (
      select 1 from public.geofences fence
      where fence.company_id = p_company_id and fence.is_active
    ) into v_has_active_geofence;
    if p_latitude is not null and p_longitude is not null then
      select exists (
        select 1
        from public.geofences fence
        where fence.company_id = p_company_id
          and fence.is_active
          and 6371000 * 2 * asin(sqrt(
            sin(radians(p_latitude - fence.latitude) / 2)^2 +
            cos(radians(fence.latitude)) * cos(radians(p_latitude)) *
            sin(radians(p_longitude - fence.longitude) / 2)^2
          )) <= fence.radius_meters
      ) into v_inside_geofence;
    end if;
    if v_has_active_geofence and not v_remote_allowed and not v_inside_geofence then
      raise exception 'Attendance requires an active geofence or remote attendance permission';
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
      'qr_token_id', v_qr_id,
      'expires_at', v_now + interval '10 minutes'
    )
  );
  return v_attempt_id;
end;
$$;

drop function public.record_attendance_biometric(uuid, uuid, text, boolean);

create function public.record_attendance_biometric(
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
begin
  if auth.uid() is null or p_consent is distinct from true then
    raise exception 'Authentication and explicit attendance selfie consent are required';
  end if;
  if p_storage_path is null or p_storage_path !~* (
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
    and state = 'STARTED'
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
    p_company_id, v_employee.id, p_attendance_attempt_id, p_storage_path,
    now(), now() + make_interval(days => v_retention_days)
  ) returning id into v_photo_id;

  insert into public.attendance_verifications (
    company_id, employee_id, attendance_attempt_id, photo_id, provider,
    verification_status, confidence, liveness_verified, verified_at, provider_subject_id
  ) values (
    p_company_id, v_employee.id, p_attendance_attempt_id, v_photo_id,
    'CONFIGURED_PROVIDER', 'PENDING', null, false, null,
    v_employee.biometric_subject_id
  ) returning id into v_verification_id;

  update public.attendance_attempts
  set state = 'VERIFYING'
  where id = p_attendance_attempt_id
    and company_id = p_company_id;

  insert into public.audit_logs (
    company_id, actor_id, action, entity_type, entity_id, after_state
  ) values (
    p_company_id, auth.uid(), 'SUBMIT_ATTENDANCE_ATTEMPT_SELFIE',
    'attendance_attempt', p_attendance_attempt_id,
    jsonb_build_object(
      'photo_id', v_photo_id,
      'verification_id', v_verification_id,
      'retention_days', v_retention_days
    )
  );
  return v_verification_id;
end;
$$;

create or replace function public.complete_attendance_attempt_verification(
  p_attempt_id uuid,
  p_verification_id uuid,
  p_status text,
  p_identity_verified boolean,
  p_liveness_verified boolean,
  p_confidence numeric,
  p_minimum_confidence numeric,
  p_subject_id text,
  p_provider_request_id text,
  p_provider_model text,
  p_challenge_id text,
  p_provider_payload jsonb,
  p_failure_reason text default null
)
returns text
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_attempt public.attendance_attempts%rowtype;
  v_verification public.attendance_verifications%rowtype;
  v_employee public.employees%rowtype;
  v_status text := p_status;
begin
  if coalesce(auth.role(), '') <> 'service_role' then
    raise exception 'Trusted verification service required';
  end if;
  if p_status not in ('VERIFIED', 'FAILED', 'UNAVAILABLE') then
    raise exception 'Invalid verification result';
  end if;

  select * into v_attempt
  from public.attendance_attempts
  where id = p_attempt_id
  for update;
  if not found or v_attempt.state not in ('VERIFYING', 'REJECTED') then
    raise exception 'Attendance attempt is not awaiting verification';
  end if;
  select * into v_verification
  from public.attendance_verifications
  where id = p_verification_id
    and attendance_attempt_id = v_attempt.id
    and company_id = v_attempt.company_id
  for update;
  if not found then
    raise exception 'Verification does not belong to this attendance attempt';
  end if;
  select * into v_employee
  from public.employees
  where id = v_attempt.employee_id
    and company_id = v_attempt.company_id;
  if not found then
    raise exception 'Attendance employee no longer exists';
  end if;
  if v_attempt.expires_at <= now() then
    v_status := 'UNAVAILABLE';
  end if;
  if v_status = 'VERIFIED' and (
    v_employee.user_id <> v_attempt.user_id
    or v_employee.employment_status <> 'ACTIVE'
    or v_employee.biometric_enrollment_status <> 'ACTIVE'
    or v_employee.biometric_consent_at is null
    or v_employee.biometric_consent_revoked_at is not null
    or v_employee.biometric_deletion_pending
    or p_identity_verified is distinct from true
    or p_liveness_verified is distinct from true
    or p_subject_id is distinct from v_employee.biometric_subject_id
    or p_confidence is null
    or p_minimum_confidence is null
    or p_minimum_confidence not between 0 and 1
    or p_confidence not between p_minimum_confidence and 1
    or nullif(btrim(coalesce(p_challenge_id, '')), '') is null
    or nullif(btrim(coalesce(p_provider_request_id, '')), '') is null
    or coalesce((p_provider_payload->>'verified')::boolean, false) is distinct from true
  ) then
    v_status := 'FAILED';
  end if;

  update public.attendance_verifications
  set verification_status = v_status,
      identity_verified = coalesce(p_identity_verified, false),
      liveness_verified = coalesce(p_liveness_verified, false),
      confidence = p_confidence,
      minimum_confidence_used = p_minimum_confidence,
      provider_subject_id = p_subject_id,
      provider_request_id = p_provider_request_id,
      provider_model = p_provider_model,
      challenge_id = p_challenge_id,
      provider_payload = coalesce(p_provider_payload, '{}'::jsonb)
        || jsonb_build_object('failure_reason', left(coalesce(p_failure_reason, ''), 500)),
      verified_at = case when v_status = 'VERIFIED' then now() else null end,
      verification_started_at = null
  where id = v_verification.id;

  update public.attendance_attempts
  set state = case when v_status = 'VERIFIED' then 'VERIFIED' else 'REJECTED' end,
      verified_at = case when v_status = 'VERIFIED' then now() else null end
  where id = v_attempt.id;

  insert into public.audit_logs (
    company_id, actor_id, action, entity_type, entity_id, after_state
  ) values (
    v_attempt.company_id, v_attempt.user_id, 'ATTENDANCE_ATTEMPT_FACE_' || v_status,
    'attendance_attempt', v_attempt.id,
    jsonb_build_object(
      'verification_id', v_verification.id,
      'verification_status', v_status,
      'provider_request_id', p_provider_request_id,
      'confidence', p_confidence,
      'minimum_confidence_used', p_minimum_confidence,
      'identity_verified', p_identity_verified,
      'liveness_verified', p_liveness_verified
    )
  );
  return v_status;
end;
$$;

create or replace function public.finalize_attendance_attempt(p_attempt_id uuid)
returns uuid
language plpgsql
security definer
set search_path = public, extensions, pg_temp
as $$
declare
  v_now timestamptz := clock_timestamp();
  v_attempt public.attendance_attempts%rowtype;
  v_employee public.employees%rowtype;
  v_verification public.attendance_verifications%rowtype;
  v_photo public.attendance_photos%rowtype;
  v_qr public.qr_tokens%rowtype;
  v_record public.attendance_records%rowtype;
  v_event_id uuid;
  v_timezone text;
  v_today date;
  v_remote_allowed boolean := false;
  v_has_active_geofence boolean := false;
  v_inside_geofence boolean := false;
  v_checkin_verified boolean := false;
begin
  if auth.uid() is null then
    raise exception 'Authentication required';
  end if;

  select * into v_attempt
  from public.attendance_attempts
  where id = p_attempt_id
  for update;
  if not found or v_attempt.user_id <> auth.uid() then
    raise exception 'Attendance attempt was not found for this user';
  end if;
  if v_attempt.state = 'FINALIZED' then
    select id into v_event_id
    from public.attendance_events
    where attendance_attempt_id = v_attempt.id
      and company_id = v_attempt.company_id;
    if v_event_id is null then
      raise exception 'Finalized attendance attempt has no linked event';
    end if;
    return v_event_id;
  end if;
  if v_attempt.expires_at <= v_now then
    update public.attendance_attempts
    set state = 'EXPIRED'
    where id = v_attempt.id
      and state <> 'FINALIZED';
    insert into public.audit_logs (
      company_id, actor_id, action, entity_type, entity_id, after_state
    ) values (
      v_attempt.company_id, auth.uid(), 'EXPIRE_ATTENDANCE_ATTEMPT',
      'attendance_attempt', v_attempt.id, jsonb_build_object('expired_at', v_now)
    );
    return null;
  end if;
  if v_attempt.state <> 'VERIFIED' or v_attempt.verified_at is null then
    raise exception 'A successful face identity and liveness verification is required';
  end if;
  if not exists (
    select 1
    from public.companies company
    join public.company_members member on member.company_id = company.id
    where company.id = v_attempt.company_id
      and company.status = 'ACTIVE'
      and member.user_id = auth.uid()
      and member.is_active
  ) then
    raise exception 'Active company membership is required';
  end if;

  select * into v_employee
  from public.employees
  where id = v_attempt.employee_id
    and company_id = v_attempt.company_id
    and user_id = auth.uid()
    and employment_status = 'ACTIVE'
  for update;
  if not found then
    raise exception 'Active employee profile is required';
  end if;
  if v_employee.branch_id is not null and not exists (
    select 1 from public.company_branches branch
    where branch.id = v_employee.branch_id
      and branch.company_id = v_attempt.company_id
      and branch.is_active
  ) then
    raise exception 'Employee branch is not active';
  end if;
  if v_employee.biometric_enrollment_status <> 'ACTIVE'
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
    where bucket_id = 'attendance-verifications'
      and name = v_photo.storage_path
  ) then
    raise exception 'The verified attendance photo is missing or expired';
  end if;

  select coalesce(nullif(settings.timezone, ''), 'UTC'),
         coalesce(settings.remote_attendance_enabled, false)
  into v_timezone, v_remote_allowed
  from public.company_settings settings
  where settings.company_id = v_attempt.company_id;
  v_timezone := coalesce(v_timezone, 'UTC');
  v_today := (v_attempt.created_at at time zone v_timezone)::date;

  select * into v_record
  from public.attendance_records
  where company_id = v_attempt.company_id
    and employee_id = v_attempt.employee_id
    and attendance_date = v_today
  for update;

  if v_attempt.event_type = 'CHECK_IN' then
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
      select 1
      from public.attendance_events event
      join public.attendance_verifications verification
        on verification.id = event.verification_id
      where event.company_id = v_attempt.company_id
        and event.employee_id = v_attempt.employee_id
        and event.event_type = 'CHECK_IN'
        and event.occurred_at = v_record.check_in_at
        and event.occurred_at <= v_attempt.created_at
        and verification.verification_status = 'VERIFIED'
        and verification.identity_verified
        and verification.liveness_verified
        and verification.confidence >= verification.minimum_confidence_used
    ) into v_checkin_verified;
  end if;

  if v_attempt.qr_token_id is not null then
    select * into v_qr
    from public.qr_tokens
    where id = v_attempt.qr_token_id
      and company_id = v_attempt.company_id
    for update;
    if not found
       or v_qr.status <> 'ACTIVE'
       or v_qr.revoked_at is not null
       or v_qr.valid_from > v_now
       or v_qr.expires_at <= v_now
       or (v_qr.max_uses is not null and v_qr.use_count >= v_qr.max_uses)
       or (v_qr.attendance_mode <> 'BOTH' and v_qr.attendance_mode <> v_attempt.event_type) then
      raise exception 'QR attendance token is no longer valid';
    end if;
    if v_qr.branch_id is not null and (
      v_employee.branch_id is distinct from v_qr.branch_id
      or not exists (
        select 1 from public.company_branches branch
        where branch.id = v_qr.branch_id
          and branch.company_id = v_attempt.company_id
          and branch.is_active
      )
    ) then
      raise exception 'Employee is not authorized for this active QR site';
    end if;
    if v_attempt.latitude is null or v_attempt.longitude is null
       or not exists (
         select 1
         from public.geofences fence
         where fence.company_id = v_attempt.company_id
           and fence.is_active
           and (
             (v_qr.branch_id is not null and fence.branch_id = v_qr.branch_id)
             or (
               v_qr.branch_id is null
               and (fence.branch_id is null or fence.branch_id = v_employee.branch_id)
             )
           )
           and (
             fence.branch_id is null
             or exists (
               select 1 from public.company_branches branch
               where branch.id = fence.branch_id
                 and branch.company_id = v_attempt.company_id
                 and branch.is_active
             )
           )
           and 6371000 * 2 * asin(sqrt(
             sin(radians(v_attempt.latitude - fence.latitude) / 2)^2 +
             cos(radians(fence.latitude)) * cos(radians(v_attempt.latitude)) *
             sin(radians(v_attempt.longitude - fence.longitude) / 2)^2
           )) <= fence.radius_meters
       ) then
      raise exception 'QR attendance requires GPS inside a matching active company/site geofence';
    end if;
  else
    select exists (
      select 1 from public.geofences fence
      where fence.company_id = v_attempt.company_id and fence.is_active
    ) into v_has_active_geofence;
    if v_attempt.latitude is not null and v_attempt.longitude is not null then
      select exists (
        select 1
        from public.geofences fence
        where fence.company_id = v_attempt.company_id
          and fence.is_active
          and 6371000 * 2 * asin(sqrt(
            sin(radians(v_attempt.latitude - fence.latitude) / 2)^2 +
            cos(radians(fence.latitude)) * cos(radians(v_attempt.latitude)) *
            sin(radians(v_attempt.longitude - fence.longitude) / 2)^2
          )) <= fence.radius_meters
      ) into v_inside_geofence;
    end if;
    if v_has_active_geofence and not v_remote_allowed and not v_inside_geofence then
      raise exception 'Attendance requires an active geofence or remote attendance permission';
    end if;
  end if;

  if v_attempt.qr_token_id is not null then
    update public.qr_tokens
    set use_count = use_count + 1,
        used_at = case
          when max_uses is not null and use_count + 1 >= max_uses then v_now
          else null
        end,
        status = case
          when max_uses is not null and use_count + 1 >= max_uses then 'EXPIRED'
          else status
        end,
        qr_metadata = qr_metadata || jsonb_build_object(
          'last_used_at', v_now,
          'last_used_by', auth.uid()
        )
    where id = v_qr.id;
  end if;

  perform set_config('app.attendance_attempt_id', v_attempt.id::text, true);
  if v_attempt.event_type = 'CHECK_IN' then
    insert into public.attendance_records (
      company_id, employee_id, attendance_date, status, check_in_at,
      check_in_lat, check_in_lng, verified, verification_status,
      idempotency_key, sync_status
    ) values (
      v_attempt.company_id, v_attempt.employee_id, v_today, 'PRESENT',
      v_attempt.created_at, v_attempt.latitude, v_attempt.longitude,
      true, 'VERIFIED', v_attempt.idempotency_key, 'SYNCED'
    )
    on conflict (company_id, employee_id, attendance_date)
    do update set
      check_in_at = v_attempt.created_at,
      check_in_lat = v_attempt.latitude,
      check_in_lng = v_attempt.longitude,
      verified = true,
      verification_status = 'VERIFIED',
      idempotency_key = v_attempt.idempotency_key,
      sync_status = 'SYNCED',
      updated_at = v_now
    returning * into v_record;
  else
    update public.attendance_records
    set check_out_at = v_attempt.created_at,
        check_out_lat = v_attempt.latitude,
        check_out_lng = v_attempt.longitude,
        verified = v_checkin_verified,
        verification_status = case when v_checkin_verified then 'VERIFIED' else 'UNAVAILABLE' end,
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
      'remote_allowed', case when v_attempt.qr_token_id is null then v_remote_allowed else false end,
      'qr_valid', v_attempt.qr_token_id is not null,
      'qr_id', v_attempt.qr_token_id,
      'verification_id', v_verification.id,
      'attempt_id', v_attempt.id
    ),
    'SYNCED', v_attempt.id, v_verification.id
  )
  returning id into v_event_id;

  update public.attendance_photos
  set attendance_record_id = v_record.id
  where id = v_photo.id
    and attendance_attempt_id = v_attempt.id;
  update public.attendance_verifications
  set attendance_record_id = v_record.id
  where id = v_verification.id
    and attendance_attempt_id = v_attempt.id;

  update public.attendance_attempts
  set state = 'FINALIZED',
      finalized_at = v_now
  where id = v_attempt.id;

  insert into public.audit_logs (
    company_id, actor_id, action, entity_type, entity_id, after_state
  ) values (
    v_attempt.company_id, auth.uid(), 'FINALIZE_ATTENDANCE_ATTEMPT',
    'attendance_attempt', v_attempt.id,
    jsonb_build_object(
      'attendance_record_id', v_record.id,
      'attendance_event_id', v_event_id,
      'verification_id', v_verification.id,
      'event_type', v_attempt.event_type,
      'qr_token_id', v_attempt.qr_token_id
    )
  );
  return v_event_id;
end;
$$;

create or replace function public.record_attendance_event(
  p_company_id uuid,
  p_event_type text,
  p_idempotency_key text,
  p_latitude double precision default null,
  p_longitude double precision default null,
  p_qr_token text default null,
  p_occurred_at timestamptz default null
)
returns uuid
language plpgsql
security definer
set search_path = public, extensions, pg_temp
as $$
declare
  v_employee public.employees%rowtype;
  v_record public.attendance_records%rowtype;
  v_event public.attendance_events%rowtype;
  v_event_id uuid;
  v_now timestamptz := clock_timestamp();
  v_occurred_at timestamptz := coalesce(p_occurred_at, clock_timestamp());
  v_today date;
  v_timezone text;
begin
  if auth.uid() is null then
    raise exception 'Authentication required';
  end if;
  if p_event_type in ('CHECK_IN', 'CHECK_OUT') then
    raise exception 'CHECK_IN and CHECK_OUT require begin_attendance_attempt, face verification, and finalization';
  end if;
  if p_event_type not in ('BREAK_START', 'BREAK_END') then
    raise exception 'Unsupported attendance event';
  end if;
  if p_idempotency_key is null or char_length(btrim(p_idempotency_key)) < 16 then
    raise exception 'A valid idempotency key is required';
  end if;
  if p_occurred_at is not null
     and (p_occurred_at < v_now - interval '24 hours'
          or p_occurred_at > v_now + interval '5 minutes') then
    raise exception 'Attendance timestamp is outside the accepted window';
  end if;
  if (p_latitude is null) <> (p_longitude is null)
     or p_latitude is not null and (p_latitude < -90 or p_latitude > 90)
     or p_longitude is not null and (p_longitude < -180 or p_longitude > 180) then
    raise exception 'Invalid GPS coordinates';
  end if;
  if not public.has_company_access(p_company_id) then
    raise exception 'No access to company';
  end if;

  select * into v_employee
  from public.employees
  where company_id = p_company_id
    and user_id = auth.uid()
    and employment_status = 'ACTIVE'
  for update;
  if not found then
    raise exception 'No active employee profile is linked to this account';
  end if;
  select * into v_event
  from public.attendance_events
  where company_id = p_company_id
    and idempotency_key = btrim(p_idempotency_key)
  for update;
  if found then
    if v_event.employee_id <> v_employee.id or v_event.event_type <> p_event_type then
      raise exception 'Idempotency key was already used for a different attendance event';
    end if;
    return v_event.id;
  end if;

  select coalesce(nullif(settings.timezone, ''), 'UTC')
  into v_timezone
  from public.company_settings settings
  where settings.company_id = p_company_id;
  v_today := (v_occurred_at at time zone coalesce(v_timezone, 'UTC'))::date;
  select * into v_record
  from public.attendance_records
  where company_id = p_company_id
    and employee_id = v_employee.id
    and attendance_date = v_today
  for update;
  if not found or v_record.check_in_at is null or v_record.check_out_at is not null then
    raise exception '% requires an active check-in session', p_event_type;
  end if;
  if v_occurred_at <= v_record.check_in_at then
    raise exception 'Break event must occur after check-in';
  end if;

  if p_event_type = 'BREAK_START' then
    if exists (
      select 1 from public.attendance_breaks
      where attendance_record_id = v_record.id and ended_at is null
    ) then
      raise exception 'An active break already exists';
    end if;
    insert into public.attendance_events (
      company_id, employee_id, event_type, occurred_at, latitude, longitude,
      idempotency_key, payload, sync_status
    ) values (
      p_company_id, v_employee.id, p_event_type, v_occurred_at, p_latitude, p_longitude,
      btrim(p_idempotency_key), jsonb_build_object('offline_break', p_occurred_at is not null), 'SYNCED'
    ) returning id into v_event_id;
    insert into public.attendance_breaks (company_id, attendance_record_id, started_at)
    values (p_company_id, v_record.id, v_occurred_at);
  else
    if not exists (
      select 1 from public.attendance_breaks
      where attendance_record_id = v_record.id and ended_at is null
    ) then
      raise exception 'BREAK_END requires an active break';
    end if;
    if v_occurred_at <= (
      select max(started_at) from public.attendance_breaks
      where attendance_record_id = v_record.id and ended_at is null
    ) then
      raise exception 'Break end must occur after break start';
    end if;
    insert into public.attendance_events (
      company_id, employee_id, event_type, occurred_at, latitude, longitude,
      idempotency_key, payload, sync_status
    ) values (
      p_company_id, v_employee.id, p_event_type, v_occurred_at, p_latitude, p_longitude,
      btrim(p_idempotency_key), jsonb_build_object('offline_break', p_occurred_at is not null), 'SYNCED'
    ) returning id into v_event_id;
    update public.attendance_breaks
    set ended_at = v_occurred_at
    where attendance_record_id = v_record.id
      and ended_at is null
      and id = (
        select id from public.attendance_breaks
        where attendance_record_id = v_record.id and ended_at is null
        order by started_at desc limit 1
      );
  end if;
  return v_event_id;
end;
$$;

create or replace function public.record_attendance_event(
  p_company_id uuid,
  p_event_type text,
  p_idempotency_key text,
  p_latitude double precision default null,
  p_longitude double precision default null,
  p_qr_token text default null
)
returns uuid
language sql
security definer
set search_path = public, extensions, pg_temp
as $$
  select public.record_attendance_event(
    p_company_id, p_event_type, p_idempotency_key, p_latitude,
    p_longitude, p_qr_token, null
  );
$$;

create or replace function public.admin_correct_attendance(
  p_company_id uuid,
  p_employee_id uuid,
  p_attendance_date date,
  p_status public.attendance_status,
  p_check_in_at timestamptz,
  p_check_out_at timestamptz,
  p_reason text
)
returns uuid
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_record public.attendance_records%rowtype;
  v_before_state jsonb;
  v_idempotency_key text;
  v_exists boolean;
begin
  if auth.uid() is null then
    raise exception 'Authentication required';
  end if;
  if not exists (
    select 1 from public.company_members
    where company_id = p_company_id
      and user_id = auth.uid()
      and role = 'COMPANY_ADMIN'
      and is_active
  ) then
    raise exception 'Company admin permission required';
  end if;
  if p_reason is null or length(trim(p_reason)) < 5 or length(trim(p_reason)) > 500 then
    raise exception 'Correction reason must be between 5 and 500 characters';
  end if;
  if p_status not in ('PRESENT', 'ABSENT', 'HALF_DAY', 'LATE', 'EARLY_DEPARTURE', 'ON_LEAVE') then
    raise exception 'Unsupported attendance status for correction';
  end if;
  if p_check_out_at is not null and p_check_in_at is null then
    raise exception 'Check-in time is required when a check-out time is set';
  end if;
  if p_check_in_at is not null and p_check_out_at is not null
     and p_check_out_at <= p_check_in_at then
    raise exception 'Check-out time must be after check-in time';
  end if;
  if p_status in ('ABSENT', 'ON_LEAVE')
     and (p_check_in_at is not null or p_check_out_at is not null) then
    raise exception 'Absent or on-leave records cannot include check-in/out times';
  end if;
  if p_status in ('PRESENT', 'HALF_DAY', 'LATE', 'EARLY_DEPARTURE')
     and p_check_in_at is null then
    raise exception 'A check-in time is required for this attendance status';
  end if;

  perform 1 from public.employees
  where id = p_employee_id and company_id = p_company_id
  for update;
  if not found then
    raise exception 'Employee does not belong to this company';
  end if;
  select * into v_record
  from public.attendance_records
  where company_id = p_company_id
    and employee_id = p_employee_id
    and attendance_date = p_attendance_date
  for update;
  v_exists := found;

  if v_exists then
    if p_check_in_at is distinct from v_record.check_in_at
       or p_check_out_at is distinct from v_record.check_out_at then
      raise exception 'Administrators cannot create or change check-in/out times; verified attendance evidence is required';
    end if;
    v_before_state := jsonb_build_object(
      'status', v_record.status,
      'check_in_at', v_record.check_in_at,
      'check_out_at', v_record.check_out_at,
      'attendance_date', v_record.attendance_date
    );
    update public.attendance_records
    set status = p_status,
        correction_requested = false,
        sync_status = 'SYNCED',
        updated_at = now()
    where id = v_record.id
    returning * into v_record;
  else
    if p_check_in_at is not null or p_check_out_at is not null then
      raise exception 'Administrators cannot create check-in/out times; verified attendance evidence is required';
    end if;
    v_idempotency_key := 'admin-correction-' || gen_random_uuid()::text;
    insert into public.attendance_records (
      company_id, employee_id, attendance_date, status,
      verified, verification_status, idempotency_key, sync_status, correction_requested
    ) values (
      p_company_id, p_employee_id, p_attendance_date, p_status,
      false, 'UNAVAILABLE', v_idempotency_key, 'SYNCED', false
    ) returning * into v_record;
  end if;

  insert into public.audit_logs (
    company_id, actor_id, action, entity_type, entity_id, before_state, after_state
  ) values (
    p_company_id, auth.uid(), 'ADMIN_CORRECT_ATTENDANCE',
    'attendance_record', v_record.id, v_before_state,
    jsonb_build_object(
      'attendance_date', p_attendance_date,
      'status', p_status,
      'check_in_at', v_record.check_in_at,
      'check_out_at', v_record.check_out_at,
      'reason', trim(p_reason)
    )
  );
  return v_record.id;
end;
$$;

create or replace function public.guard_attendance_record_attempt_write()
returns trigger
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_attempt_id uuid;
  v_attempt public.attendance_attempts%rowtype;
  v_checkin_changed boolean;
  v_checkout_changed boolean;
begin
  if tg_op = 'INSERT' then
    v_checkin_changed := new.check_in_at is not null;
    v_checkout_changed := new.check_out_at is not null;
  else
    v_checkin_changed := new.check_in_at is distinct from old.check_in_at;
    v_checkout_changed := new.check_out_at is distinct from old.check_out_at;
  end if;
  if not v_checkin_changed and not v_checkout_changed then
    return new;
  end if;
  begin
    v_attempt_id := nullif(current_setting('app.attendance_attempt_id', true), '')::uuid;
  exception when invalid_text_representation then
    v_attempt_id := null;
  end;
  if v_attempt_id is null then
    raise exception 'Check-in/out timestamps may only be written by a verified attendance finalizer';
  end if;
  select * into v_attempt
  from public.attendance_attempts
  where id = v_attempt_id
    and company_id = new.company_id
    and employee_id = new.employee_id
    and state = 'VERIFIED';
  if not found then
    raise exception 'Attendance finalizer attempt does not match this record';
  end if;
  if not exists (
    select 1
    from public.attendance_verifications verification
    join public.employees employee
      on employee.id = verification.employee_id
     and employee.company_id = verification.company_id
    where verification.attendance_attempt_id = v_attempt.id
      and verification.company_id = v_attempt.company_id
      and verification.employee_id = v_attempt.employee_id
      and verification.verification_status = 'VERIFIED'
      and verification.identity_verified
      and verification.liveness_verified
      and verification.provider_subject_id = employee.biometric_subject_id
      and verification.confidence >= verification.minimum_confidence_used
  ) then
    raise exception 'Verified identity, liveness, subject, and confidence evidence is required';
  end if;
  if new.check_in_at is not null and v_checkin_changed
     and (
       v_attempt.event_type <> 'CHECK_IN'
       or new.check_in_at is distinct from v_attempt.created_at
       or new.idempotency_key <> v_attempt.idempotency_key
     ) then
    raise exception 'Check-in timestamp does not match its verified attempt';
  end if;
  if new.check_out_at is not null and v_checkout_changed
     and (v_attempt.event_type <> 'CHECK_OUT' or new.check_out_at is distinct from v_attempt.created_at) then
    raise exception 'Check-out timestamp does not match its verified attempt';
  end if;
  return new;
end;
$$;

drop trigger if exists attendance_records_require_verified_attempt on public.attendance_records;
create trigger attendance_records_require_verified_attempt
before insert or update of check_in_at, check_out_at on public.attendance_records
for each row execute function public.guard_attendance_record_attempt_write();

revoke all on function public.begin_attendance_attempt(uuid, text, text, double precision, double precision, text) from public, anon;
grant execute on function public.begin_attendance_attempt(uuid, text, text, double precision, double precision, text) to authenticated;

revoke all on function public.finalize_attendance_attempt(uuid) from public, anon;
grant execute on function public.finalize_attendance_attempt(uuid) to authenticated;

revoke all on function public.record_attendance_biometric(uuid, uuid, text, boolean) from public, anon;
grant execute on function public.record_attendance_biometric(uuid, uuid, text, boolean) to authenticated;

revoke all on function public.complete_attendance_attempt_verification(
  uuid, uuid, text, boolean, boolean, numeric, numeric, text, text, text, text, jsonb, text
) from public, anon, authenticated;
grant execute on function public.complete_attendance_attempt_verification(
  uuid, uuid, text, boolean, boolean, numeric, numeric, text, text, text, text, jsonb, text
) to service_role;

revoke all on function public.guard_attendance_record_attempt_write() from public, anon, authenticated;
revoke all on function public.record_attendance_event(
  uuid, text, text, double precision, double precision, text
) from public, anon;
revoke all on function public.record_attendance_event(
  uuid, text, text, double precision, double precision, text, timestamptz
) from public, anon;
grant execute on function public.record_attendance_event(
  uuid, text, text, double precision, double precision, text
) to authenticated;
grant execute on function public.record_attendance_event(
  uuid, text, text, double precision, double precision, text, timestamptz
) to authenticated;
revoke all on function public.admin_correct_attendance(
  uuid, uuid, date, public.attendance_status, timestamptz, timestamptz, text
) from public, anon;
grant execute on function public.admin_correct_attendance(
  uuid, uuid, date, public.attendance_status, timestamptz, timestamptz, text
) to authenticated;
