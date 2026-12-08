alter table public.attendance_records
  add column if not exists marked_by uuid references auth.users(id),
  add column if not exists source text not null default 'self',
  add column if not exists reason text;

alter table public.attendance_records
  drop constraint if exists attendance_records_source_check;

alter table public.attendance_records
  add constraint attendance_records_source_check
  check (source in ('self', 'admin_manual'));

create or replace function public.admin_mark_attendance(
  p_company_id uuid,
  p_employee_id uuid,
  p_attendance_date date,
  p_punch_type text,
  p_status public.attendance_status,
  p_check_in_time time without time zone,
  p_check_out_time time without time zone,
  p_reason text
)
returns uuid
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_timezone text;
  v_employee public.employees%rowtype;
  v_record public.attendance_records%rowtype;
  v_before_state jsonb;
  v_check_in_at timestamptz;
  v_check_out_at timestamptz;
  v_record_exists boolean;
begin
  if auth.uid() is null then
    raise exception 'Authentication required';
  end if;
  if not exists (
    select 1
    from public.company_members member
    where member.company_id = p_company_id
      and member.user_id = auth.uid()
      and member.role = 'COMPANY_ADMIN'
      and member.is_active
  ) then
    raise exception 'Company admin permission required';
  end if;
  if p_reason is null or length(btrim(p_reason)) < 5 or length(btrim(p_reason)) > 500 then
    raise exception 'Reason must be between 5 and 500 characters';
  end if;
  if p_punch_type is null or p_punch_type not in ('check_in', 'check_out', 'both') then
    raise exception 'Unsupported punch type';
  end if;
  if p_status is null or p_status not in ('PRESENT', 'HALF_DAY', 'REMOTE', 'LEAVE', 'REGULARIZED') then
    raise exception 'Unsupported attendance status';
  end if;
  if p_attendance_date is null then
    raise exception 'Attendance date is required';
  end if;
  if (p_punch_type = 'check_in' and (p_check_in_time is null or p_check_out_time is not null))
     or (p_punch_type = 'check_out' and (p_check_out_time is null or p_check_in_time is not null)) then
    raise exception 'Enter only the time for the selected punch type';
  end if;
  if p_status = 'LEAVE' and (p_punch_type <> 'both' or p_check_in_time is not null or p_check_out_time is not null) then
    raise exception 'Leave status must not include punch times';
  end if;
  if p_status <> 'LEAVE' and p_punch_type = 'both'
     and (p_check_in_time is null or p_check_out_time is null) then
    raise exception 'Both check-in and check-out times are required for both-punch entry';
  end if;
  if p_attendance_date > (now() at time zone coalesce(
    (select company.timezone from public.companies company where company.id = p_company_id),
    'Asia/Kolkata'
  ))::date then
    raise exception 'Future attendance dates are not allowed';
  end if;

  select *
  into v_employee
  from public.employees
  where id = p_employee_id
    and company_id = p_company_id
    and employment_status = 'ACTIVE'
  for update;
  if not found then
    raise exception 'Active employee does not belong to this company';
  end if;

  select coalesce(company.timezone, 'Asia/Kolkata')
  into v_timezone
  from public.companies company
  where company.id = p_company_id;
  if not found then
    raise exception 'Company not found';
  end if;

  select *
  into v_record
  from public.attendance_records
  where company_id = p_company_id
    and employee_id = p_employee_id
    and attendance_date = p_attendance_date
  for update;
  v_record_exists := found;

  v_check_in_at := case
    when p_status = 'LEAVE' then null
    when p_punch_type = 'both' then
      case when p_check_in_time is null then null
        else (p_attendance_date + p_check_in_time) at time zone v_timezone end
    when p_punch_type = 'check_in' then
      (p_attendance_date + p_check_in_time) at time zone v_timezone
    else v_record.check_in_at
  end;
  v_check_out_at := case
    when p_status = 'LEAVE' then null
    when p_punch_type = 'both' then
      case when p_check_out_time is null then null
        else (p_attendance_date + p_check_out_time) at time zone v_timezone end
    when p_punch_type = 'check_out' then
      (p_attendance_date + p_check_out_time) at time zone v_timezone
    else v_record.check_out_at
  end;

  if p_status <> 'LEAVE' and v_check_in_at is null then
    raise exception 'A check-in time is required for this attendance status';
  end if;
  if v_check_out_at is not null and v_check_in_at is null then
    raise exception 'Check-in time is required when a check-out time is set';
  end if;
  if v_check_in_at is not null and v_check_out_at is not null
     and v_check_out_at <= v_check_in_at then
    raise exception 'Check-out time must be after check-in time';
  end if;

  perform set_config('app.admin_manual_attendance', 'on', true);
  if v_record_exists then
    v_before_state := jsonb_build_object(
      'status', v_record.status,
      'check_in_at', v_record.check_in_at,
      'check_out_at', v_record.check_out_at,
      'source', v_record.source,
      'marked_by', v_record.marked_by,
      'reason', v_record.reason
    );
    update public.attendance_records
    set status = p_status,
        check_in_at = v_check_in_at,
        check_out_at = v_check_out_at,
        check_in_lat = null,
        check_in_lng = null,
        check_out_lat = null,
        check_out_lng = null,
        verified = false,
        verification_status = 'UNAVAILABLE',
        source = 'admin_manual',
        marked_by = auth.uid(),
        reason = btrim(p_reason),
        correction_requested = false,
        sync_status = 'SYNCED',
        updated_at = now()
    where id = v_record.id
    returning * into v_record;
  else
    insert into public.attendance_records (
      company_id, employee_id, attendance_date, status,
      check_in_at, check_out_at, verified, verification_status,
      idempotency_key, sync_status, correction_requested,
      source, marked_by, reason
    ) values (
      p_company_id, p_employee_id, p_attendance_date, p_status,
      v_check_in_at, v_check_out_at, false, 'UNAVAILABLE',
      'admin-manual-' || gen_random_uuid()::text, 'SYNCED', false,
      'admin_manual', auth.uid(), btrim(p_reason)
    )
    on conflict (company_id, employee_id, attendance_date) do nothing
    returning * into v_record;
    if not found then
      select *
      into v_record
      from public.attendance_records
      where company_id = p_company_id
        and employee_id = p_employee_id
        and attendance_date = p_attendance_date
      for update;
      if not found then
        raise exception 'Attendance record changed concurrently; retry the request';
      end if;

      v_check_in_at := case
        when p_status = 'LEAVE' then null
        when p_punch_type = 'both' then
          case when p_check_in_time is null then null
            else (p_attendance_date + p_check_in_time) at time zone v_timezone end
        when p_punch_type = 'check_in' then
          (p_attendance_date + p_check_in_time) at time zone v_timezone
        else v_record.check_in_at
      end;
      v_check_out_at := case
        when p_status = 'LEAVE' then null
        when p_punch_type = 'both' then
          case when p_check_out_time is null then null
            else (p_attendance_date + p_check_out_time) at time zone v_timezone end
        when p_punch_type = 'check_out' then
          (p_attendance_date + p_check_out_time) at time zone v_timezone
        else v_record.check_out_at
      end;

      if p_status <> 'LEAVE' and v_check_in_at is null then
        raise exception 'A check-in time is required for this attendance status';
      end if;
      if v_check_out_at is not null and v_check_in_at is null then
        raise exception 'Check-in time is required when a check-out time is set';
      end if;
      if v_check_in_at is not null and v_check_out_at is not null
         and v_check_out_at <= v_check_in_at then
        raise exception 'Check-out time must be after check-in time';
      end if;

      v_before_state := jsonb_build_object(
        'status', v_record.status,
        'check_in_at', v_record.check_in_at,
        'check_out_at', v_record.check_out_at,
        'source', v_record.source,
        'marked_by', v_record.marked_by,
        'reason', v_record.reason
      );
      update public.attendance_records
      set status = p_status,
          check_in_at = v_check_in_at,
          check_out_at = v_check_out_at,
          check_in_lat = null,
          check_in_lng = null,
          check_out_lat = null,
          check_out_lng = null,
          verified = false,
          verification_status = 'UNAVAILABLE',
          source = 'admin_manual',
          marked_by = auth.uid(),
          reason = btrim(p_reason),
          correction_requested = false,
          sync_status = 'SYNCED',
          updated_at = now()
      where id = v_record.id
      returning * into v_record;
    end if;
  end if;

  insert into public.audit_logs (
    company_id, actor_id, action, entity_type, entity_id, before_state, after_state
  ) values (
    p_company_id, auth.uid(), 'ADMIN_MANUAL_ATTENDANCE',
    'attendance_record', v_record.id, v_before_state,
    jsonb_build_object(
      'attendance_date', p_attendance_date,
      'status', p_status,
      'check_in_at', v_record.check_in_at,
      'check_out_at', v_record.check_out_at,
      'source', v_record.source,
      'marked_by', v_record.marked_by,
      'reason', v_record.reason
    )
  );
  return v_record.id;
end;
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
begin
  if auth.uid() is null then
    raise exception 'Authentication required';
  end if;
  if not exists (
    select 1
    from public.company_members member
    where member.company_id = p_company_id
      and member.user_id = auth.uid()
      and member.role = 'COMPANY_ADMIN'
      and member.is_active
  ) then
    raise exception 'Company admin permission required';
  end if;
  if p_reason is null or length(btrim(p_reason)) < 5 or length(btrim(p_reason)) > 500 then
    raise exception 'Correction reason must be between 5 and 500 characters';
  end if;
  if p_attendance_date is null then
    raise exception 'Attendance date is required';
  end if;
  if p_status is null or p_status not in (
    'PRESENT', 'ABSENT', 'HALF_DAY', 'LATE', 'EARLY_DEPARTURE', 'ON_LEAVE'
  ) then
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

  perform 1
  from public.employees
  where id = p_employee_id
    and company_id = p_company_id
    and employment_status = 'ACTIVE'
  for update;
  if not found then
    raise exception 'Active employee does not belong to this company';
  end if;

  select *
  into v_record
  from public.attendance_records
  where company_id = p_company_id
    and employee_id = p_employee_id
    and attendance_date = p_attendance_date
  for update;

  if found then
    if p_check_in_at is distinct from v_record.check_in_at
       or p_check_out_at is distinct from v_record.check_out_at then
      raise exception 'Status correction cannot change punch times; use manual attendance with an audit reason';
    end if;
    v_before_state := jsonb_build_object(
      'status', v_record.status,
      'check_in_at', v_record.check_in_at,
      'check_out_at', v_record.check_out_at,
      'source', v_record.source,
      'marked_by', v_record.marked_by,
      'reason', v_record.reason
    );
    update public.attendance_records
    set status = p_status,
        source = 'admin_manual',
        marked_by = auth.uid(),
        reason = btrim(p_reason),
        correction_requested = false,
        sync_status = 'SYNCED',
        updated_at = now()
    where id = v_record.id
    returning * into v_record;
  else
    if p_check_in_at is not null or p_check_out_at is not null then
      raise exception 'Status corrections cannot create punch times; use manual attendance with an audit reason';
    end if;
    v_idempotency_key := 'admin-correction-' || gen_random_uuid()::text;
    insert into public.attendance_records (
      company_id, employee_id, attendance_date, status,
      verified, verification_status, idempotency_key, sync_status,
      correction_requested, source, marked_by, reason
    ) values (
      p_company_id, p_employee_id, p_attendance_date, p_status,
      false, 'UNAVAILABLE', v_idempotency_key, 'SYNCED',
      false, 'admin_manual', auth.uid(), btrim(p_reason)
    )
    returning * into v_record;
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
      'source', v_record.source,
      'marked_by', v_record.marked_by,
      'reason', v_record.reason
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

  if current_setting('app.admin_manual_attendance', true) = 'on'
     and new.source = 'admin_manual'
     and new.marked_by = auth.uid()
     and exists (
       select 1
       from public.company_members member
       join public.employees employee on employee.company_id = member.company_id
       where member.company_id = new.company_id
         and member.user_id = auth.uid()
         and member.role = 'COMPANY_ADMIN'
         and member.is_active
         and employee.id = new.employee_id
         and employee.employment_status = 'ACTIVE'
     ) then
    return new;
  end if;

  begin
    v_attempt_id := nullif(current_setting('app.attendance_attempt_id', true), '')::uuid;
  exception when invalid_text_representation then
    v_attempt_id := null;
  end;
  if v_attempt_id is null then
    raise exception 'Check-in/out timestamps may only be written by a verified attendance attempt or authorized admin RPC';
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

revoke all on function public.admin_mark_attendance(
  uuid, uuid, date, text, public.attendance_status, time without time zone, time without time zone, text
) from public, anon;
grant execute on function public.admin_mark_attendance(
  uuid, uuid, date, text, public.attendance_status, time without time zone, time without time zone, text
) to authenticated;
revoke all on function public.admin_correct_attendance(
  uuid, uuid, date, public.attendance_status, timestamptz, timestamptz, text
) from public, anon;
grant execute on function public.admin_correct_attendance(
  uuid, uuid, date, public.attendance_status, timestamptz, timestamptz, text
) to authenticated;
revoke all on function public.guard_attendance_record_attempt_write() from public, anon, authenticated;
