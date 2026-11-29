alter table public.employees
  add column if not exists attendance_face_verification_required boolean not null default true;

update public.employees
set attendance_face_verification_required = true
where attendance_face_verification_required is null;

alter table public.employees
  alter column attendance_face_verification_required set default true,
  alter column attendance_face_verification_required set not null;

comment on column public.employees.attendance_face_verification_required is
  'Whether attendance check-in/out requires provider-verified face identity and liveness. Only company admins may change this setting.';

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

  if v_employee.attendance_face_verification_required is distinct from p_required then
    update public.employees
    set attendance_face_verification_required = p_required,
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
        'attendance_face_verification_required',
        v_employee.attendance_face_verification_required
      ),
      jsonb_build_object(
        'attendance_face_verification_required', p_required,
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

alter table public.attendance_events
  drop constraint if exists attendance_events_attempt_verification_check;

alter table public.attendance_events
  add constraint attendance_events_attempt_verification_check
  check (verification_id is null or attendance_attempt_id is not null);

create or replace function public.enforce_attempt_attendance_event()
returns trigger
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_attempt public.attendance_attempts%rowtype;
  v_verification public.attendance_verifications%rowtype;
  v_face_required boolean;
begin
  if new.event_type not in ('CHECK_IN', 'CHECK_OUT') then
    return new;
  end if;
  if new.attendance_attempt_id is null then
    raise exception 'Check-in and check-out require a finalized attendance attempt';
  end if;

  select * into v_attempt
  from public.attendance_attempts
  where id = new.attendance_attempt_id
    and company_id = new.company_id
  for update;
  if not found
     or v_attempt.employee_id <> new.employee_id
     or v_attempt.event_type <> new.event_type
     or v_attempt.idempotency_key <> new.idempotency_key
     or new.occurred_at <> v_attempt.created_at
     or new.latitude is distinct from v_attempt.latitude
     or new.longitude is distinct from v_attempt.longitude
     or v_attempt.expires_at <= now() then
    raise exception 'Attendance attempt is invalid or expired';
  end if;

  select employee.attendance_face_verification_required
  into v_face_required
  from public.employees employee
  where employee.id = v_attempt.employee_id
    and employee.company_id = v_attempt.company_id
    and employee.employment_status = 'ACTIVE';
  if not found then
    raise exception 'Active employee is required';
  end if;

  if new.verification_id is null then
    if v_face_required
       or v_attempt.state not in ('STARTED', 'VERIFYING', 'REJECTED')
       or v_attempt.verified_at is not null then
      raise exception 'This employee requires verified face evidence for attendance';
    end if;
  else
    if v_attempt.state <> 'VERIFIED' or v_attempt.verified_at is null then
      raise exception 'Attendance attempt is not face verified';
    end if;
    select * into v_verification
    from public.attendance_verifications
    where id = new.verification_id
      and company_id = new.company_id
      and employee_id = new.employee_id
      and attendance_attempt_id = new.attendance_attempt_id
      and verification_status = 'VERIFIED'
    for update;
    if not found
       or v_verification.photo_id is null
       or v_verification.identity_verified is distinct from true
       or v_verification.liveness_verified is distinct from true
       or v_verification.confidence is null
       or v_verification.minimum_confidence_used is null
       or v_verification.confidence < v_verification.minimum_confidence_used
       or v_verification.provider_subject_id is null
       or v_verification.challenge_id is null then
      raise exception 'Attendance event verification evidence is incomplete';
    end if;
  end if;
  return new;
end;
$$;

revoke all on function public.enforce_attempt_attendance_event() from public, anon, authenticated;

create or replace function public.enforce_photo_face_requirement()
returns trigger
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_face_required boolean;
begin
  select employee.attendance_face_verification_required
  into v_face_required
  from public.employees employee
  join public.attendance_attempts attempt
    on attempt.employee_id = employee.id
   and attempt.company_id = employee.company_id
  where attempt.id = new.attendance_attempt_id
    and attempt.company_id = new.company_id
    and employee.id = new.employee_id
  for update of employee;
  if not found or not v_face_required then
    raise exception 'Attendance selfie verification is disabled for this employee';
  end if;
  return new;
end;
$$;

drop trigger if exists attendance_photos_require_face_requirement on public.attendance_photos;
create trigger attendance_photos_require_face_requirement
before insert on public.attendance_photos
for each row execute function public.enforce_photo_face_requirement();

revoke all on function public.enforce_photo_face_requirement() from public, anon, authenticated;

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
  v_face_required boolean;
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
    raise exception 'Check-in/out timestamps may only be written by an attendance finalizer';
  end if;
  select * into v_attempt
  from public.attendance_attempts
  where id = v_attempt_id
    and company_id = new.company_id
    and employee_id = new.employee_id
    and user_id = auth.uid();
  if not found then
    raise exception 'Attendance finalizer attempt does not match this record';
  end if;
  select employee.attendance_face_verification_required
  into v_face_required
  from public.employees employee
  where employee.id = v_attempt.employee_id
    and employee.company_id = v_attempt.company_id
    and employee.employment_status = 'ACTIVE';
  if not found then
    raise exception 'Active employee is required';
  end if;

  if v_face_required or v_attempt.state = 'VERIFIED' then
    if v_attempt.state <> 'VERIFIED' or v_attempt.verified_at is null then
      raise exception 'Verified face evidence is required for this attendance write';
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
  elsif v_attempt.state not in ('STARTED', 'VERIFYING', 'REJECTED')
     or v_attempt.verified_at is not null then
    raise exception 'An unverified or rejected attempt cannot use a face-verification exemption';
  end if;

  if new.check_in_at is not null and v_checkin_changed
     and (
       v_attempt.event_type <> 'CHECK_IN'
       or new.check_in_at is distinct from v_attempt.created_at
       or new.idempotency_key <> v_attempt.idempotency_key
     ) then
    raise exception 'Check-in timestamp does not match its attendance attempt';
  end if;
  if new.check_out_at is not null and v_checkout_changed
     and (v_attempt.event_type <> 'CHECK_OUT' or new.check_out_at is distinct from v_attempt.created_at) then
    raise exception 'Check-out timestamp does not match its attendance attempt';
  end if;
  return new;
end;
$$;

revoke all on function public.guard_attendance_record_attempt_write() from public, anon, authenticated;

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
  v_checkin_exempt boolean := false;
  v_face_verified boolean := false;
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

  v_face_verified := v_attempt.state = 'VERIFIED' and v_attempt.verified_at is not null;
  if v_employee.attendance_face_verification_required and not v_face_verified then
    raise exception 'A successful face identity and liveness verification is required';
  end if;
  if not v_employee.attendance_face_verification_required
     and v_attempt.state not in ('STARTED', 'VERIFYING', 'REJECTED', 'VERIFIED') then
    raise exception 'This attendance attempt cannot be finalized; start a new attempt';
  end if;

  if v_face_verified then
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
  elsif v_attempt.state not in ('STARTED', 'VERIFYING', 'REJECTED')
     or v_attempt.verified_at is not null then
    raise exception 'An unverified or rejected attempt cannot use an admin face-verification exemption';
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
    select exists (
      select 1
      from public.attendance_events event
      where event.company_id = v_attempt.company_id
        and event.employee_id = v_attempt.employee_id
        and event.event_type = 'CHECK_IN'
        and event.occurred_at = v_record.check_in_at
        and event.payload->>'face_verification_status' = 'ADMIN_EXEMPT'
    ) into v_checkin_exempt;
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
      v_face_verified,
      case when v_face_verified then 'VERIFIED' else 'EXEMPT' end,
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
      'remote_allowed', case when v_attempt.qr_token_id is null then v_remote_allowed else false end,
      'qr_valid', v_attempt.qr_token_id is not null,
      'qr_id', v_attempt.qr_token_id,
      'verification_id', case when v_face_verified then v_verification.id else null end,
      'attempt_id', v_attempt.id,
      'face_verification_status', case when v_face_verified then 'VERIFIED' else 'ADMIN_EXEMPT' end
    ),
    'SYNCED', v_attempt.id,
    case when v_face_verified then v_verification.id else null end
  )
  returning id into v_event_id;

  if v_face_verified then
    update public.attendance_photos
    set attendance_record_id = v_record.id
    where id = v_photo.id
      and attendance_attempt_id = v_attempt.id;
    update public.attendance_verifications
    set attendance_record_id = v_record.id
    where id = v_verification.id
      and attendance_attempt_id = v_attempt.id;
  end if;

  update public.attendance_attempts
  set state = 'FINALIZED',
      finalized_at = v_now
  where id = v_attempt.id;

  insert into public.audit_logs (
    company_id, actor_id, action, entity_type, entity_id, after_state
  ) values (
    v_attempt.company_id, auth.uid(),
    case when v_face_verified then 'FINALIZE_ATTENDANCE_ATTEMPT' else 'FINALIZE_ADMIN_EXEMPT_ATTENDANCE_ATTEMPT' end,
    'attendance_attempt', v_attempt.id,
    jsonb_build_object(
      'attendance_record_id', v_record.id,
      'attendance_event_id', v_event_id,
      'verification_id', case when v_face_verified then v_verification.id else null end,
      'face_verification_status', case when v_face_verified then 'VERIFIED' else 'ADMIN_EXEMPT' end,
      'event_type', v_attempt.event_type,
      'qr_token_id', v_attempt.qr_token_id
    )
  );
  return v_event_id;
end;
$$;

notify pgrst, 'reload schema';
