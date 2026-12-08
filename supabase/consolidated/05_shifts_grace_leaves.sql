-- Generated consolidated SQL. Original files in supabase/migrations are unchanged.

-- 05 ? Shifts, grace/late rules, holidays, on-duty, and leave workflows

-- Do not run this entire file inside an explicit transaction: existing enum upgrades

-- require a commit boundary before later statements use newly added enum labels.



-- BEGIN SOURCE: 20261126000600_shift_leave_hardening.sql

create or replace function public.submit_leave_request(
  p_company_id uuid,
  p_leave_type_id uuid,
  p_start_date date,
  p_end_date date,
  p_reason text default null
)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  v_employee public.employees%rowtype;
  v_request_id uuid;
  v_days numeric;
  v_available numeric;
  v_year integer;
begin
  if auth.uid() is null then raise exception 'Authentication required'; end if;
  if p_end_date < p_start_date then raise exception 'End date cannot precede start date'; end if;
  if not public.has_company_access(p_company_id) then raise exception 'No access to company'; end if;

  select * into v_employee
  from public.employees
  where company_id = p_company_id and user_id = auth.uid()
  limit 1;
  if not found then raise exception 'No employee profile is linked to this account'; end if;

  if not exists (
    select 1 from public.leave_types
    where id = p_leave_type_id and company_id = p_company_id and is_active
  ) then raise exception 'Invalid leave type'; end if;

  v_days := p_end_date - p_start_date + 1;
  v_year := extract(year from p_start_date)::integer;

  select greatest(coalesce(opening_balance,0) + coalesce(accrued,0) - coalesce(used,0), 0)
  into v_available
  from public.leave_balances
  where company_id = p_company_id
    and employee_id = v_employee.id
    and leave_type_id = p_leave_type_id
    and year = v_year;
  v_available := coalesce(v_available, 0);

  insert into public.leave_requests (
    company_id, employee_id, leave_type_id, start_date, end_date, reason, status
  ) values (
    p_company_id, v_employee.id, p_leave_type_id, p_start_date, p_end_date,
    nullif(trim(p_reason), ''), 'PENDING'
  ) returning id into v_request_id;

  insert into public.audit_logs (
    company_id, actor_id, action, entity_type, entity_id, after_state
  ) values (
    p_company_id, auth.uid(), 'SUBMIT_LEAVE_REQUEST', 'leave_request', v_request_id,
    jsonb_build_object('days', v_days, 'available_balance', v_available, 'status', 'PENDING')
  );
  return v_request_id;
end;
$$;

create or replace function public.decide_leave_request(
  p_leave_request_id uuid,
  p_decision public.leave_status,
  p_notes text default null
)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  v_request public.leave_requests%rowtype;
  v_days numeric;
  v_year integer;
begin
  if auth.uid() is null then raise exception 'Authentication required'; end if;
  if p_decision not in ('APPROVED','REJECTED') then
    raise exception 'Decision must be APPROVED or REJECTED';
  end if;

  select * into v_request
  from public.leave_requests
  where id = p_leave_request_id
  for update;
  if not found then raise exception 'Leave request not found'; end if;
  if v_request.status <> 'PENDING' then raise exception 'Leave request already decided'; end if;
  if not public.has_company_role(
    v_request.company_id,
    array['COMPANY_ADMIN','MANAGER']::public.company_role[]
  ) then
    raise exception 'No permission to decide leave requests';
  end if;

  v_days := v_request.end_date - v_request.start_date + 1;
  v_year := extract(year from v_request.start_date)::integer;

  update public.leave_requests
  set status = p_decision, updated_at = now()
  where id = p_leave_request_id;

  insert into public.leave_approvals (
    company_id, leave_request_id, approver_id, decision, notes
  ) values (
    v_request.company_id, p_leave_request_id, auth.uid(), p_decision,
    nullif(trim(p_notes), '')
  );

  if p_decision = 'APPROVED' then
    insert into public.leave_balances (
      company_id, employee_id, leave_type_id, year, opening_balance, accrued, used
    ) values (
      v_request.company_id, v_request.employee_id, v_request.leave_type_id, v_year, 0, 0, v_days
    )
    on conflict (company_id, employee_id, leave_type_id, year)
    do update set used = public.leave_balances.used + v_days;
  end if;

  insert into public.audit_logs (
    company_id, actor_id, action, entity_type, entity_id, after_state
  ) values (
    v_request.company_id, auth.uid(), 'DECIDE_LEAVE_REQUEST', 'leave_request', p_leave_request_id,
    jsonb_build_object('status', p_decision, 'days', v_days)
  );
  return p_leave_request_id;
end;
$$;

revoke all on function public.submit_leave_request(uuid, uuid, date, date, text) from public, anon;

grant execute on function public.submit_leave_request(uuid, uuid, date, date, text) to authenticated;

revoke all on function public.decide_leave_request(uuid, public.leave_status, text) from public, anon;

grant execute on function public.decide_leave_request(uuid, public.leave_status, text) to authenticated;

create index IF NOT EXISTS leave_requests_employee_status_idx
on public.leave_requests(company_id, employee_id, status);

-- END SOURCE: 20261126000600_shift_leave_hardening.sql

-- BEGIN SOURCE: 20261129000100_leave_shift_record_management.sql

grant update on table public.shifts, public.company_holidays to authenticated;

grant delete on table public.company_holidays to authenticated;

create or replace function public.update_leave_request(
  p_leave_request_id uuid,
  p_leave_type_id uuid,
  p_start_date date,
  p_end_date date,
  p_reason text
)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  v_request public.leave_requests%rowtype;
  v_after_state jsonb;
begin
  if auth.uid() is null then
    raise exception 'Authentication required';
  end if;
  select * into v_request
  from public.leave_requests
  where id = p_leave_request_id
  for update;
  if not found then
    raise exception 'Leave request not found';
  end if;
  if v_request.status <> 'PENDING' then
    raise exception 'Only pending leave requests can be edited';
  end if;
  if not exists (
    select 1 from public.employees
    where id = v_request.employee_id
      and user_id = auth.uid()
  ) and not public.has_company_role(
    v_request.company_id,
    array['COMPANY_ADMIN','MANAGER']::public.company_role[]
  ) then
    raise exception 'No permission to edit this leave request';
  end if;
  if p_end_date < p_start_date then
    raise exception 'End date cannot precede start date';
  end if;
  if not exists (
    select 1 from public.leave_types
    where id = p_leave_type_id
      and company_id = v_request.company_id
      and is_active
  ) then
    raise exception 'Invalid leave type';
  end if;

  update public.leave_requests
  set leave_type_id = p_leave_type_id,
      start_date = p_start_date,
      end_date = p_end_date,
      reason = nullif(trim(p_reason), ''),
      updated_at = now()
  where id = p_leave_request_id
  returning to_jsonb(leave_requests) into v_after_state;

  insert into public.audit_logs (
    company_id, actor_id, action, entity_type, entity_id, before_state, after_state
  ) values (
    v_request.company_id, auth.uid(), 'UPDATE_LEAVE_REQUEST', 'leave_request',
    p_leave_request_id, to_jsonb(v_request), v_after_state
  );
  return p_leave_request_id;
end;
$$;

create or replace function public.delete_leave_request(p_leave_request_id uuid)
returns boolean
language plpgsql
security definer
set search_path = public
as $$
declare
  v_request public.leave_requests%rowtype;
begin
  if auth.uid() is null then
    raise exception 'Authentication required';
  end if;
  select * into v_request
  from public.leave_requests
  where id = p_leave_request_id
  for update;
  if not found then
    raise exception 'Leave request not found';
  end if;
  if v_request.status <> 'PENDING' then
    raise exception 'Only pending leave requests can be permanently deleted';
  end if;
  if not exists (
    select 1 from public.employees
    where id = v_request.employee_id
      and user_id = auth.uid()
  ) and not public.has_company_role(
    v_request.company_id,
    array['COMPANY_ADMIN','MANAGER']::public.company_role[]
  ) then
    raise exception 'No permission to delete this leave request';
  end if;

  insert into public.audit_logs (
    company_id, actor_id, action, entity_type, entity_id, before_state
  ) values (
    v_request.company_id, auth.uid(), 'DELETE_LEAVE_REQUEST', 'leave_request',
    p_leave_request_id, to_jsonb(v_request)
  );
  delete from public.leave_requests where id = p_leave_request_id;
  return true;
end;
$$;

create or replace function public.delete_shift_if_unassigned(
  p_company_id uuid,
  p_shift_id uuid
)
returns boolean
language plpgsql
security definer
set search_path = public
as $$
declare
  v_shift public.shifts%rowtype;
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

  select * into v_shift
  from public.shifts
  where id = p_shift_id and company_id = p_company_id
  for update;
  if not found then
    raise exception 'Shift not found';
  end if;
  if exists (
    select 1 from public.employee_shifts
    where company_id = p_company_id and shift_id = p_shift_id
  ) then
    raise exception 'Shift has employee assignments and cannot be permanently deleted';
  end if;

  insert into public.audit_logs (
    company_id, actor_id, action, entity_type, entity_id, before_state
  ) values (
    p_company_id, auth.uid(), 'DELETE_SHIFT', 'shift', p_shift_id, to_jsonb(v_shift)
  );
  delete from public.shifts
  where id = p_shift_id and company_id = p_company_id;
  return true;
end;
$$;

create or replace function public.delete_leave_type_if_unused(
  p_company_id uuid,
  p_leave_type_id uuid
)
returns boolean
language plpgsql
security definer
set search_path = public
as $$
declare
  v_leave_type public.leave_types%rowtype;
begin
  if auth.uid() is null or not public.has_company_role(
    p_company_id, array['COMPANY_ADMIN']::public.company_role[]
  ) then
    raise exception 'Company admin permission required';
  end if;
  select * into v_leave_type
  from public.leave_types
  where id = p_leave_type_id and company_id = p_company_id
  for update;
  if not found then
    raise exception 'Leave type not found';
  end if;
  if exists (
    select 1 from public.leave_requests where leave_type_id = p_leave_type_id
  ) or exists (
    select 1 from public.leave_balances where leave_type_id = p_leave_type_id
  ) then
    raise exception 'Leave type has request or balance history and cannot be permanently deleted';
  end if;

  insert into public.audit_logs (
    company_id, actor_id, action, entity_type, entity_id, before_state
  ) values (
    p_company_id, auth.uid(), 'DELETE_LEAVE_TYPE', 'leave_type',
    p_leave_type_id, to_jsonb(v_leave_type)
  );
  delete from public.leave_types
  where id = p_leave_type_id and company_id = p_company_id;
  return true;
end;
$$;

revoke all on function public.update_leave_request(uuid, uuid, date, date, text) from public, anon;

grant execute on function public.update_leave_request(uuid, uuid, date, date, text) to authenticated;

revoke all on function public.delete_leave_request(uuid) from public, anon;

grant execute on function public.delete_leave_request(uuid) to authenticated;

revoke all on function public.delete_shift_if_unassigned(uuid, uuid) from public, anon;

grant execute on function public.delete_shift_if_unassigned(uuid, uuid) to authenticated;

revoke all on function public.delete_leave_type_if_unused(uuid, uuid) from public, anon;

grant execute on function public.delete_leave_type_if_unused(uuid, uuid) to authenticated;

-- END SOURCE: 20261129000100_leave_shift_record_management.sql

-- BEGIN SOURCE: 20261209000000_attendance_shift_rules_and_on_duty.sql

alter table public.shifts
  add column if not exists weekly_off_days smallint[] not null default array[]::smallint[],
  add column if not exists half_day_minutes integer not null default 240,
  add column if not exists overtime_after_minutes integer not null default 0;

alter table public.shifts
  drop constraint if exists shifts_weekly_off_days_check,
  drop constraint if exists shifts_half_day_minutes_check,
  drop constraint if exists shifts_overtime_after_minutes_check;

alter table public.shifts
  DROP CONSTRAINT IF EXISTS shifts_weekly_off_days_check, ADD CONSTRAINT shifts_weekly_off_days_check
    check (weekly_off_days <@ array[0,1,2,3,4,5,6]::smallint[]),
  DROP CONSTRAINT IF EXISTS shifts_half_day_minutes_check, ADD CONSTRAINT shifts_half_day_minutes_check
    check (half_day_minutes between 0 and 1440),
  DROP CONSTRAINT IF EXISTS shifts_overtime_after_minutes_check, ADD CONSTRAINT shifts_overtime_after_minutes_check
    check (overtime_after_minutes between 0 and 1440);

alter table public.attendance_records
  add column if not exists late_minutes integer not null default 0,
  add column if not exists working_minutes integer,
  add column if not exists overtime_minutes integer not null default 0;

alter table public.attendance_records
  drop constraint if exists attendance_records_attendance_minutes_check;

alter table public.attendance_records
  DROP CONSTRAINT IF EXISTS attendance_records_attendance_minutes_check, ADD CONSTRAINT attendance_records_attendance_minutes_check
    check (late_minutes >= 0 and (working_minutes is null or working_minutes >= 0) and overtime_minutes >= 0);

alter table public.employees
  add column if not exists gps_attendance_required boolean not null default true,
  add column if not exists face_enrollment_allowed boolean not null default true;

create or replace function public.apply_attendance_shift_rules()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  v_timezone text;
  v_shift public.shifts%rowtype;
  v_shift_start timestamptz;
  v_shift_end timestamptz;
  v_planned_minutes integer;
  v_break_minutes integer := 0;
  v_worked_minutes integer;
  v_threshold integer;
  v_has_shift boolean := false;
begin
  if new.check_in_at is null then
    new.late_minutes := 0;
    new.working_minutes := null;
    new.overtime_minutes := 0;
    return new;
  end if;

  select coalesce(nullif(settings.timezone, ''), nullif(company.timezone, ''), 'Asia/Kolkata')
  into v_timezone
  from public.companies company
  left join public.company_settings settings on settings.company_id = company.id
  where company.id = new.company_id;
  if not found then
    raise exception 'Attendance company not found';
  end if;

  select shift.*
  into v_shift
  from public.employee_shifts assignment
  join public.shifts shift
    on shift.id = assignment.shift_id
   and shift.company_id = assignment.company_id
   and shift.is_active
  where assignment.company_id = new.company_id
    and assignment.employee_id = new.employee_id
    and assignment.effective_from <= new.attendance_date
    and (assignment.effective_to is null or assignment.effective_to >= new.attendance_date)
  order by assignment.effective_from desc, assignment.created_at desc
  limit 1;
  v_has_shift := found;

  new.late_minutes := 0;
  new.overtime_minutes := 0;
  if v_has_shift and v_shift.start_time is not null and v_shift.end_time is not null then
    v_shift_start := (new.attendance_date + v_shift.start_time) at time zone v_timezone;
    v_shift_end := (
      new.attendance_date + v_shift.end_time
      + case when v_shift.end_time <= v_shift.start_time then interval '1 day' else interval '0 day' end
    ) at time zone v_timezone;
    v_planned_minutes := greatest(
      floor(extract(epoch from (v_shift_end - v_shift_start)) / 60)::integer
        - v_shift.break_minutes,
      0
    );

    if new.check_in_at > v_shift_start then
      new.late_minutes := ceil(extract(epoch from (new.check_in_at - v_shift_start)) / 60)::integer;
    end if;

    if new.source is distinct from 'admin_manual' and new.status not in ('ON_LEAVE', 'LEAVE', 'ABSENT') then
      new.status := case
        when new.late_minutes > v_shift.grace_minutes then 'LATE'::public.attendance_status
        else 'PRESENT'::public.attendance_status
      end;
    end if;
  end if;

  if new.check_out_at is null then
    new.working_minutes := null;
    return new;
  end if;

  select coalesce(sum(
    greatest(
      floor(extract(epoch from (coalesce(attendance_break.ended_at, new.check_out_at)
        - attendance_break.started_at)) / 60)::integer,
      0
    )
  ), 0)::integer
  into v_break_minutes
  from public.attendance_breaks attendance_break
  where attendance_break.company_id = new.company_id
    and attendance_break.attendance_record_id = new.id
    and attendance_break.started_at >= new.check_in_at
    and attendance_break.started_at < new.check_out_at;

  v_worked_minutes := greatest(
    floor(extract(epoch from (new.check_out_at - new.check_in_at)) / 60)::integer
      - v_break_minutes,
    0
  );
  new.working_minutes := v_worked_minutes;

  if v_has_shift and v_shift.start_time is not null and v_shift.end_time is not null then
    if v_shift.overtime_enabled then
      new.overtime_minutes := greatest(
        v_worked_minutes - v_planned_minutes - v_shift.overtime_after_minutes,
        0
      );
    end if;
    v_threshold := case
      when v_shift.half_day_minutes > 0 then v_shift.half_day_minutes
      else ceil(v_planned_minutes::numeric / 2)::integer
    end;
    if new.source is distinct from 'admin_manual'
       and new.status not in ('ON_LEAVE', 'LEAVE', 'ABSENT')
       and v_threshold > 0
       and v_worked_minutes < v_threshold then
      new.status := 'HALF_DAY';
    end if;
  end if;

  return new;
end;
$$;

drop trigger if exists attendance_records_apply_shift_rules on public.attendance_records;

DROP TRIGGER IF EXISTS attendance_records_apply_shift_rules ON public.attendance_records;
create trigger attendance_records_apply_shift_rules
before insert or update of company_id, employee_id, attendance_date, check_in_at, check_out_at, status, source
on public.attendance_records
for each row execute function public.apply_attendance_shift_rules();

revoke all on function public.apply_attendance_shift_rules() from public, anon, authenticated;

create or replace function public.assign_employee_shift(
  p_company_id uuid,
  p_employee_id uuid,
  p_shift_id uuid,
  p_effective_from date,
  p_effective_to date default null
)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  v_assignment_id uuid;
begin
  if auth.uid() is null then raise exception 'Authentication required'; end if;
  if not public.has_company_role(p_company_id, array['COMPANY_ADMIN']::public.company_role[]) then
    raise exception 'Company admin permission required';
  end if;
  if p_effective_from is null or (p_effective_to is not null and p_effective_to < p_effective_from) then
    raise exception 'Shift assignment dates are invalid';
  end if;
  perform 1 from public.employees
  where id = p_employee_id and company_id = p_company_id and employment_status = 'ACTIVE'
  for update;
  if not found then
    raise exception 'Active employee does not belong to this company';
  end if;
  if not exists (
    select 1 from public.shifts
    where id = p_shift_id and company_id = p_company_id and is_active
  ) then
    raise exception 'Active shift does not belong to this company';
  end if;
  if exists (
    select 1 from public.employee_shifts assignment
    where assignment.company_id = p_company_id
      and assignment.employee_id = p_employee_id
      and assignment.effective_from >= p_effective_from
      and (p_effective_to is null or assignment.effective_from <= p_effective_to)
  ) then
    raise exception 'A later shift assignment overlaps these dates; close or remove it before assigning this period';
  end if;

  update public.employee_shifts
  set effective_to = p_effective_from - 1
  where company_id = p_company_id
    and employee_id = p_employee_id
    and effective_from < p_effective_from
    and (effective_to is null or effective_to >= p_effective_from);

  insert into public.employee_shifts (
    company_id, employee_id, shift_id, effective_from, effective_to
  ) values (
    p_company_id, p_employee_id, p_shift_id, p_effective_from, p_effective_to
  )
  returning id into v_assignment_id;

  insert into public.audit_logs (
    company_id, actor_id, action, entity_type, entity_id, after_state
  ) values (
    p_company_id, auth.uid(), 'ASSIGN_EMPLOYEE_SHIFT', 'employee_shift', v_assignment_id,
    jsonb_build_object(
      'employee_id', p_employee_id,
      'shift_id', p_shift_id,
      'effective_from', p_effective_from,
      'effective_to', p_effective_to
    )
  );
  return v_assignment_id;
end;
$$;

revoke all on function public.assign_employee_shift(uuid, uuid, uuid, date, date) from public, anon;

grant execute on function public.assign_employee_shift(uuid, uuid, uuid, date, date) to authenticated;

alter table public.attendance_attempts
  add column if not exists on_duty_note text;

alter table public.attendance_attempts
  drop constraint if exists attendance_attempts_on_duty_note_check;

alter table public.attendance_attempts
  DROP CONSTRAINT IF EXISTS attendance_attempts_on_duty_note_check, ADD CONSTRAINT attendance_attempts_on_duty_note_check
  check (on_duty_note is null or length(btrim(on_duty_note)) between 5 and 500);

create table if not exists public.on_duty_attendance (
  id uuid primary key default gen_random_uuid(),
  company_id uuid not null references public.companies(id) on delete cascade,
  employee_id uuid not null references public.employees(id) on delete cascade,
  attendance_record_id uuid not null references public.attendance_records(id) on delete cascade,
  check_in_event_id uuid not null references public.attendance_events(id) on delete cascade,
  check_out_event_id uuid references public.attendance_events(id) on delete set null,
  visit_note text not null check (length(btrim(visit_note)) between 5 and 500),
  approval_status text not null default 'PENDING'
    check (approval_status in ('PENDING', 'APPROVED', 'REJECTED')),
  reviewed_by uuid references auth.users(id),
  reviewed_at timestamptz,
  review_note text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (company_id, attendance_record_id),
  unique (company_id, check_in_event_id)
);

alter table public.on_duty_attendance enable row level security;

alter table public.on_duty_attendance force row level security;

drop policy if exists on_duty_attendance_scoped_select on public.on_duty_attendance;

DROP POLICY IF EXISTS on_duty_attendance_scoped_select ON public.on_duty_attendance;
create policy on_duty_attendance_scoped_select on public.on_duty_attendance
for select to authenticated using (
  public.has_company_access(company_id)
  and (
    exists (
      select 1 from public.employees employee
      where employee.id = on_duty_attendance.employee_id
        and employee.company_id = on_duty_attendance.company_id
        and employee.user_id = auth.uid()
    )
    or public.has_company_role(company_id, array['COMPANY_ADMIN', 'MANAGER']::public.company_role[])
  )
);

revoke all on table public.on_duty_attendance from anon, authenticated;

grant select on table public.on_duty_attendance to authenticated;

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
  v_on_duty boolean := current_setting('app.on_duty_attendance', true) = 'on';
begin
  select * into v_employee
  from public.employees
  where id = p_employee_id
    and company_id = p_company_id
    and employment_status = 'ACTIVE';
  if not found then raise exception 'Active employee is required'; end if;

  select * into v_settings
  from public.company_settings
  where company_id = p_company_id;
  if not found then raise exception 'Company attendance settings were not found'; end if;
  if v_settings.gps_attendance_enabled is distinct from true then
    raise exception 'GPS attendance is disabled by the company';
  end if;
  if (v_employee.gps_attendance_required or v_on_duty or p_qr_token_id is not null
      or v_employee.geofence_required or v_employee.assigned_geofence_id is not null)
     and (p_latitude is null or p_longitude is null) then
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

  if v_on_duty and (
    p_qr_token_id is not null
    or v_employee.attendance_mode <> 'SELFIE_GPS'
    or v_employee.attendance_face_verification_required is distinct from true
  ) then
    raise exception 'On-duty attendance requires GPS and mandatory selfie verification without a QR token';
  end if;

  if not v_on_duty
     and v_settings.geofencing_enabled
     and (v_employee.geofence_required or v_employee.assigned_geofence_id is not null)
     and not exists (
       select 1
       from public.geofences fence
       where fence.company_id = p_company_id
         and fence.is_active
         and (
           (v_employee.assigned_geofence_id is not null and fence.id = v_employee.assigned_geofence_id)
           or (v_employee.assigned_geofence_id is null
             and (fence.branch_id is null or fence.branch_id = v_employee.branch_id))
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

create or replace function public.begin_on_duty_attendance_attempt(
  p_company_id uuid,
  p_event_type text,
  p_idempotency_key text,
  p_latitude double precision,
  p_longitude double precision,
  p_visit_note text
)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  v_employee public.employees%rowtype;
  v_attempt_id uuid;
begin
  if auth.uid() is null then raise exception 'Authentication required'; end if;
  if p_visit_note is null or length(btrim(p_visit_note)) < 5 or length(btrim(p_visit_note)) > 500 then
    raise exception 'Visit purpose/client note must be between 5 and 500 characters';
  end if;
  if p_latitude is null or p_longitude is null
     or p_latitude not between -90 and 90 or p_longitude not between -180 and 180 then
    raise exception 'A valid live GPS location is required for on-duty attendance';
  end if;
  select * into v_employee
  from public.employees
  where company_id = p_company_id and user_id = auth.uid() and employment_status = 'ACTIVE';
  if not found
     or v_employee.attendance_mode <> 'SELFIE_GPS'
     or v_employee.attendance_face_verification_required is distinct from true then
    raise exception 'On-duty attendance is available only with mandatory Selfie + GPS verification';
  end if;

  perform set_config('app.on_duty_attendance', 'on', true);
  v_attempt_id := public.begin_attendance_attempt(
    p_company_id, p_event_type, p_idempotency_key, p_latitude, p_longitude, null
  );
  perform set_config('app.on_duty_attendance', '', true);
  update public.attendance_attempts
  set on_duty_note = btrim(p_visit_note)
  where id = v_attempt_id
    and company_id = p_company_id
    and employee_id = v_employee.id
    and user_id = auth.uid();
  if not found then raise exception 'Unable to associate the on-duty note with this attendance attempt'; end if;
  return v_attempt_id;
end;
$$;

revoke all on function public.begin_on_duty_attendance_attempt(
  uuid, text, text, double precision, double precision, text
) from public, anon;

grant execute on function public.begin_on_duty_attendance_attempt(
  uuid, text, text, double precision, double precision, text
) to authenticated;

create or replace function public.finalize_on_duty_attendance_attempt(p_attempt_id uuid)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  v_attempt public.attendance_attempts%rowtype;
  v_event_id uuid;
  v_record_id uuid;
begin
  if auth.uid() is null then raise exception 'Authentication required'; end if;
  select * into v_attempt
  from public.attendance_attempts
  where id = p_attempt_id and user_id = auth.uid()
  for update;
  if not found or v_attempt.on_duty_note is null then
    raise exception 'On-duty attendance attempt with a valid visit note was not found';
  end if;

  perform set_config('app.on_duty_attendance', 'on', true);
  v_event_id := public.finalize_attendance_attempt(p_attempt_id);
  perform set_config('app.on_duty_attendance', '', true);
  if v_event_id is null then return null; end if;

  select id into v_record_id
  from public.attendance_records
  where company_id = v_attempt.company_id
    and employee_id = v_attempt.employee_id
    and attendance_date = (
      v_attempt.created_at at time zone coalesce((
        select nullif(settings.timezone, '') from public.company_settings settings
        where settings.company_id = v_attempt.company_id
      ), 'Asia/Kolkata')
    )::date;
  if v_record_id is null then raise exception 'Finalized on-duty attempt has no attendance record'; end if;

  update public.attendance_events
  set payload = payload || jsonb_build_object(
    'field_mode', true,
    'visit_note', v_attempt.on_duty_note
  )
  where id = v_event_id and company_id = v_attempt.company_id;

  if v_attempt.event_type = 'CHECK_IN' then
    insert into public.on_duty_attendance (
      company_id, employee_id, attendance_record_id, check_in_event_id, visit_note
    ) values (
      v_attempt.company_id, v_attempt.employee_id, v_record_id, v_event_id, v_attempt.on_duty_note
    )
    on conflict (company_id, attendance_record_id) do update
    set check_in_event_id = excluded.check_in_event_id,
        visit_note = excluded.visit_note,
        updated_at = now()
    where public.on_duty_attendance.approval_status = 'PENDING';
  else
    update public.on_duty_attendance
    set check_out_event_id = v_event_id,
        updated_at = now()
    where company_id = v_attempt.company_id
      and attendance_record_id = v_record_id
      and employee_id = v_attempt.employee_id;
    if not found then raise exception 'On-duty check-in request was not found for this attendance day'; end if;
  end if;
  return v_event_id;
end;
$$;

revoke all on function public.finalize_on_duty_attendance_attempt(uuid) from public, anon;

grant execute on function public.finalize_on_duty_attendance_attempt(uuid) to authenticated;

create or replace function public.review_on_duty_attendance(
  p_company_id uuid,
  p_on_duty_attendance_id uuid,
  p_decision text,
  p_review_note text default null
)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  v_request public.on_duty_attendance%rowtype;
begin
  if auth.uid() is null then raise exception 'Authentication required'; end if;
  if p_decision is null or p_decision not in ('APPROVED', 'REJECTED') then
    raise exception 'Decision must be APPROVED or REJECTED';
  end if;
  if p_review_note is not null and length(btrim(p_review_note)) > 500 then
    raise exception 'Review note cannot exceed 500 characters';
  end if;
  if not public.has_company_role(
    p_company_id, array['COMPANY_ADMIN', 'MANAGER']::public.company_role[]
  ) then
    raise exception 'Company admin or manager permission required';
  end if;
  select * into v_request
  from public.on_duty_attendance
  where id = p_on_duty_attendance_id and company_id = p_company_id
  for update;
  if not found then raise exception 'On-duty attendance request not found'; end if;
  if v_request.approval_status <> 'PENDING' then raise exception 'On-duty request has already been reviewed'; end if;

  update public.on_duty_attendance
  set approval_status = p_decision,
      reviewed_by = auth.uid(),
      reviewed_at = now(),
      review_note = nullif(btrim(p_review_note), ''),
      updated_at = now()
  where id = v_request.id and company_id = p_company_id;

  insert into public.audit_logs (
    company_id, actor_id, action, entity_type, entity_id, before_state, after_state
  ) values (
    p_company_id, auth.uid(), 'REVIEW_ON_DUTY_ATTENDANCE', 'on_duty_attendance', v_request.id,
    jsonb_build_object('approval_status', v_request.approval_status),
    jsonb_build_object('approval_status', p_decision, 'review_note', nullif(btrim(p_review_note), ''))
  );
  return v_request.id;
end;
$$;

revoke all on function public.review_on_duty_attendance(uuid, uuid, text, text) from public, anon;

grant execute on function public.review_on_duty_attendance(uuid, uuid, text, text) to authenticated;

create or replace function public.set_employee_attendance_controls(
  p_company_id uuid,
  p_employee_id uuid,
  p_gps_required boolean,
  p_geofence_required boolean,
  p_face_enrollment_allowed boolean,
  p_reason text
)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  v_employee public.employees%rowtype;
begin
  if auth.uid() is null then raise exception 'Authentication required'; end if;
  if not public.has_company_role(p_company_id, array['COMPANY_ADMIN']::public.company_role[]) then
    raise exception 'Company admin permission required';
  end if;
  if p_gps_required is null or p_geofence_required is null or p_face_enrollment_allowed is null then
    raise exception 'All attendance controls must be specified';
  end if;
  if p_reason is null or length(btrim(p_reason)) < 5 or length(btrim(p_reason)) > 500 then
    raise exception 'A reason between 5 and 500 characters is required';
  end if;
  select * into v_employee
  from public.employees
  where id = p_employee_id and company_id = p_company_id and employment_status = 'ACTIVE'
  for update;
  if not found then raise exception 'Active employee does not belong to this company'; end if;
  if not p_gps_required and (
    p_geofence_required or v_employee.assigned_geofence_id is not null
  ) then
    raise exception 'GPS cannot be disabled while a geofence is required or assigned';
  end if;

  update public.employees
  set gps_attendance_required = p_gps_required,
      geofence_required = p_geofence_required,
      face_enrollment_allowed = p_face_enrollment_allowed,
      updated_at = now()
  where id = p_employee_id and company_id = p_company_id;

  insert into public.audit_logs (
    company_id, actor_id, action, entity_type, entity_id, before_state, after_state
  ) values (
    p_company_id, auth.uid(), 'CHANGE_EMPLOYEE_ATTENDANCE_CONTROLS', 'employee', p_employee_id,
    jsonb_build_object(
      'gps_attendance_required', v_employee.gps_attendance_required,
      'geofence_required', v_employee.geofence_required,
      'face_enrollment_allowed', v_employee.face_enrollment_allowed
    ),
    jsonb_build_object(
      'gps_attendance_required', p_gps_required,
      'geofence_required', p_geofence_required,
      'face_enrollment_allowed', p_face_enrollment_allowed,
      'reason', btrim(p_reason)
    )
  );
end;
$$;

revoke all on function public.set_employee_attendance_controls(uuid, uuid, boolean, boolean, boolean, text)
  from public, anon;

grant execute on function public.set_employee_attendance_controls(uuid, uuid, boolean, boolean, boolean, text)
  to authenticated;

notify pgrst, 'reload schema';

-- END SOURCE: 20261209000000_attendance_shift_rules_and_on_duty.sql
