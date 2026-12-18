alter table public.attendance_attempts
  add column if not exists remote_mode boolean not null default false,
  add column if not exists remote_note text;

alter table public.attendance_records
  add column if not exists remote_note text;

comment on column public.attendance_attempts.remote_mode is
  'Marks an authenticated attendance attempt as an explicitly company-enabled remote/field punch.';
comment on column public.attendance_attempts.remote_note is
  'Optional employee-provided context for a remote/field attendance attempt.';
comment on column public.attendance_records.remote_note is
  'Optional context retained with a REMOTE attendance record.';

alter table public.attendance_attempts
  drop constraint if exists attendance_attempts_remote_note_check;
alter table public.attendance_attempts
  add constraint attendance_attempts_remote_note_check
  check (remote_note is null or length(btrim(remote_note)) between 1 and 500);

alter table public.attendance_records
  drop constraint if exists attendance_records_remote_note_check;
alter table public.attendance_records
  add constraint attendance_records_remote_note_check
  check (remote_note is null or length(btrim(remote_note)) between 1 and 500);

create or replace function public.apply_attendance_shift_rules()
returns trigger
language plpgsql
security definer
set search_path = public, pg_temp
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

    if new.source is distinct from 'admin_manual'
       and new.status not in ('ON_LEAVE', 'LEAVE', 'ABSENT', 'REMOTE') then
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
       and new.status not in ('ON_LEAVE', 'LEAVE', 'ABSENT', 'REMOTE')
       and v_threshold > 0
       and v_worked_minutes < v_threshold then
      new.status := 'HALF_DAY';
    end if;
  end if;

  return new;
end;
$$;

revoke all on function public.apply_attendance_shift_rules() from public, anon, authenticated;

create or replace function public.guard_remote_attendance_attempt()
returns trigger
language plpgsql
security definer
set search_path = public, pg_temp
as $$
begin
  if new.remote_mode is distinct from old.remote_mode
     and current_setting('app.remote_attendance_start', true) is distinct from 'on' then
    raise exception 'Remote attendance attempts may only be marked by the remote attendance RPC';
  end if;
  if old.remote_mode
     and new.state = 'FINALIZED'
     and old.state is distinct from 'FINALIZED'
     and current_setting('app.remote_attendance_finalize', true) is distinct from 'on' then
    raise exception 'Remote attendance attempts must use the remote attendance finalizer';
  end if;
  return new;
end;
$$;

drop trigger if exists attendance_attempts_guard_remote_mode on public.attendance_attempts;
create trigger attendance_attempts_guard_remote_mode
before update of remote_mode, state on public.attendance_attempts
for each row execute function public.guard_remote_attendance_attempt();

revoke all on function public.guard_remote_attendance_attempt() from public, anon, authenticated;

create or replace function public.begin_remote_attendance_attempt(
  p_company_id uuid,
  p_event_type text,
  p_idempotency_key text,
  p_latitude double precision,
  p_longitude double precision,
  p_qr_token text,
  p_remote_note text
)
returns uuid
language plpgsql
security definer
set search_path = public, extensions, pg_temp
as $$
declare
  v_settings public.company_settings%rowtype;
  v_attempt_id uuid;
begin
  if auth.uid() is null then
    raise exception 'Authentication required';
  end if;
  if p_remote_note is not null
     and (length(btrim(p_remote_note)) < 1 or length(btrim(p_remote_note)) > 500) then
    raise exception 'Remote attendance note must be at most 500 characters';
  end if;
  if p_idempotency_key is null
     or length(btrim(p_idempotency_key)) < 16
     or length(btrim(p_idempotency_key)) > 200 then
    raise exception 'A valid idempotency key is required';
  end if;
  if p_latitude is null or p_longitude is null
     or p_latitude not between -90 and 90
     or p_longitude not between -180 and 180 then
    raise exception 'A valid current GPS location is required for remote attendance';
  end if;

  select * into v_settings
  from public.company_settings
  where company_id = p_company_id
  for share;
  if not found or v_settings.remote_attendance_enabled is distinct from true then
    raise exception 'Remote attendance is disabled by the company';
  end if;
  if v_settings.gps_attendance_enabled is distinct from true then
    raise exception 'GPS attendance is disabled by the company';
  end if;

  perform pg_advisory_xact_lock(
    hashtextextended(p_company_id::text || ':' || btrim(p_idempotency_key), 0)
  );
  if exists (
    select 1
    from public.attendance_attempts
    where company_id = p_company_id
      and idempotency_key = btrim(p_idempotency_key)
      and remote_mode is distinct from true
  ) then
    raise exception 'This request ID was already used for non-remote attendance';
  end if;

  v_attempt_id := public.begin_attendance_attempt(
    p_company_id,
    p_event_type,
    p_idempotency_key,
    p_latitude,
    p_longitude,
    p_qr_token
  );

  perform set_config('app.remote_attendance_start', 'on', true);
  update public.attendance_attempts
  set remote_mode = true,
      remote_note = nullif(btrim(p_remote_note), '')
  where id = v_attempt_id
    and company_id = p_company_id
    and user_id = auth.uid()
    and event_type = p_event_type
    and idempotency_key = btrim(p_idempotency_key)
    and latitude = p_latitude
    and longitude = p_longitude;
  perform set_config('app.remote_attendance_start', '', true);
  if not found then
    raise exception 'Remote attendance attempt could not be securely associated';
  end if;

  insert into public.audit_logs (
    company_id, actor_id, action, entity_type, entity_id, after_state
  ) values (
    p_company_id, auth.uid(), 'BEGIN_REMOTE_ATTENDANCE_ATTEMPT',
    'attendance_attempt', v_attempt_id,
    jsonb_build_object(
      'event_type', p_event_type,
      'remote_mode', true,
      'remote_note', nullif(btrim(p_remote_note), '')
    )
  );
  return v_attempt_id;
end;
$$;

revoke all on function public.begin_remote_attendance_attempt(
  uuid, text, text, double precision, double precision, text, text
) from public, anon;
grant execute on function public.begin_remote_attendance_attempt(
  uuid, text, text, double precision, double precision, text, text
) to authenticated;

create or replace function public.finalize_remote_attendance_attempt(p_attempt_id uuid)
returns uuid
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_attempt public.attendance_attempts%rowtype;
  v_settings public.company_settings%rowtype;
  v_event_id uuid;
  v_record_id uuid;
  v_timezone text;
begin
  if auth.uid() is null then
    raise exception 'Authentication required';
  end if;

  select * into v_attempt
  from public.attendance_attempts
  where id = p_attempt_id
    and user_id = auth.uid()
  for update;
  if not found or v_attempt.remote_mode is distinct from true then
    raise exception 'Remote attendance attempt was not found';
  end if;
  if v_attempt.latitude is null or v_attempt.longitude is null then
    raise exception 'Remote attendance requires GPS coordinates';
  end if;

  select * into v_settings
  from public.company_settings
  where company_id = v_attempt.company_id
  for share;
  if not found or v_settings.remote_attendance_enabled is distinct from true then
    raise exception 'Remote attendance was disabled before punch finalization';
  end if;
  if not exists (
    select 1 from public.companies
    where id = v_attempt.company_id and status = 'ACTIVE'
  ) then
    raise exception 'Company is not active';
  end if;

  perform set_config('app.remote_attendance_finalize', 'on', true);
  v_event_id := public.finalize_attendance_attempt(p_attempt_id);
  perform set_config('app.remote_attendance_finalize', '', true);
  if v_event_id is null then
    return null;
  end if;

  v_timezone := coalesce(nullif(v_settings.timezone, ''), 'Asia/Kolkata');
  select id into v_record_id
  from public.attendance_records
  where company_id = v_attempt.company_id
    and employee_id = v_attempt.employee_id
    and attendance_date = (v_attempt.created_at at time zone v_timezone)::date
  for update;
  if v_record_id is null then
    raise exception 'Finalized remote attendance attempt has no attendance record';
  end if;

  perform set_config('app.attendance_attempt_id', v_attempt.id::text, true);
  update public.attendance_records
  set status = 'REMOTE',
      remote_note = coalesce(v_attempt.remote_note, remote_note),
      updated_at = clock_timestamp()
  where id = v_record_id
    and company_id = v_attempt.company_id
    and employee_id = v_attempt.employee_id;
  perform set_config('app.attendance_attempt_id', '', true);

  update public.attendance_events
  set payload = payload || jsonb_build_object(
    'remote_mode', true,
    'remote_note', v_attempt.remote_note
  )
  where id = v_event_id
    and company_id = v_attempt.company_id
    and attendance_attempt_id = v_attempt.id;

  insert into public.audit_logs (
    company_id, actor_id, action, entity_type, entity_id, after_state
  ) values (
    v_attempt.company_id, auth.uid(), 'FINALIZE_REMOTE_ATTENDANCE_ATTEMPT',
    'attendance_attempt', v_attempt.id,
    jsonb_build_object(
      'attendance_record_id', v_record_id,
      'attendance_event_id', v_event_id,
      'employee_id', v_attempt.employee_id,
      'event_type', v_attempt.event_type,
      'status', 'REMOTE',
      'remote_note', v_attempt.remote_note
    )
  );
  return v_event_id;
end;
$$;

revoke all on function public.finalize_remote_attendance_attempt(uuid) from public, anon;
grant execute on function public.finalize_remote_attendance_attempt(uuid) to authenticated;

notify pgrst, 'reload schema';
