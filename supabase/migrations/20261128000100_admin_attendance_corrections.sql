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
set search_path = public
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
    select 1
    from public.company_members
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
  if p_status not in (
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
  where id = p_employee_id and company_id = p_company_id
  for update;
  if not found then
    raise exception 'Employee does not belong to this company';
  end if;

  select *
  into v_record
  from public.attendance_records
  where company_id = p_company_id
    and employee_id = p_employee_id
    and attendance_date = p_attendance_date
  for update;
  v_exists := found;

  if v_exists then
    v_before_state := jsonb_build_object(
      'status', v_record.status,
      'check_in_at', v_record.check_in_at,
      'check_out_at', v_record.check_out_at,
      'attendance_date', v_record.attendance_date
    );
    update public.attendance_records
    set status = p_status,
        check_in_at = p_check_in_at,
        check_out_at = p_check_out_at,
        check_in_lat = null,
        check_in_lng = null,
        check_out_lat = null,
        check_out_lng = null,
        verified = false,
        verification_status = 'UNAVAILABLE',
        correction_requested = false,
        sync_status = 'SYNCED',
        updated_at = now()
    where id = v_record.id
    returning * into v_record;
  else
    v_idempotency_key := 'admin-correction-' || gen_random_uuid()::text;
    insert into public.attendance_records (
      company_id, employee_id, attendance_date, status,
      check_in_at, check_out_at, verified, verification_status,
      idempotency_key, sync_status, correction_requested
    ) values (
      p_company_id, p_employee_id, p_attendance_date, p_status,
      p_check_in_at, p_check_out_at, false, 'UNAVAILABLE',
      v_idempotency_key, 'SYNCED', false
    )
    returning * into v_record;
  end if;

  insert into public.audit_logs (
    company_id, actor_id, action, entity_type, entity_id,
    before_state, after_state
  ) values (
    p_company_id, auth.uid(), 'ADMIN_CORRECT_ATTENDANCE',
    'attendance_record', v_record.id, v_before_state,
    jsonb_build_object(
      'attendance_date', p_attendance_date,
      'status', p_status,
      'check_in_at', p_check_in_at,
      'check_out_at', p_check_out_at,
      'reason', trim(p_reason)
    )
  );

  return v_record.id;
end;
$$;

revoke all on function public.admin_correct_attendance(
  uuid, uuid, date, public.attendance_status, timestamptz, timestamptz, text
) from public, anon;
grant execute on function public.admin_correct_attendance(
  uuid, uuid, date, public.attendance_status, timestamptz, timestamptz, text
) to authenticated;
