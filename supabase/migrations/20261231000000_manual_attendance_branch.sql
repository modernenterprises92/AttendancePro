create or replace function public.admin_mark_attendance(
  p_company_id uuid,
  p_employee_id uuid,
  p_attendance_date date,
  p_punch_type text,
  p_status public.attendance_status,
  p_check_in_time time without time zone,
  p_check_out_time time without time zone,
  p_reason text,
  p_site_id uuid
)
returns uuid
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_record_id uuid;
  v_site_name text;
begin
  perform set_config('app.admin_manual_attendance', 'on', true);

  if p_site_id is not null then
    select branch.name
    into v_site_name
    from public.company_branches branch
    where branch.id = p_site_id
      and branch.company_id = p_company_id
      and branch.is_active;
    if not found then
      raise exception 'Selected branch is invalid or inactive';
    end if;
  end if;

  v_record_id := public.admin_mark_attendance(
    p_company_id,
    p_employee_id,
    p_attendance_date,
    p_punch_type,
    p_status,
    p_check_in_time,
    p_check_out_time,
    p_reason
  );

  update public.attendance_records
  set site_id = p_site_id,
      site_name = v_site_name,
      updated_at = now()
  where id = v_record_id
    and company_id = p_company_id;

  return v_record_id;
end;
$$;

revoke all on function public.admin_mark_attendance(
  uuid, uuid, date, text, public.attendance_status,
  time without time zone, time without time zone, text, uuid
) from public, anon;
grant execute on function public.admin_mark_attendance(
  uuid, uuid, date, text, public.attendance_status,
  time without time zone, time without time zone, text, uuid
) to authenticated;

create or replace function public.guard_attendance_site_snapshot()
returns trigger
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_attempt_id uuid;
begin
  if tg_op = 'UPDATE'
     and new.site_id is not distinct from old.site_id
     and new.site_name is not distinct from old.site_name then
    return new;
  end if;
  if new.site_id is null and new.site_name is null then return new; end if;

  if coalesce(nullif(current_setting('app.admin_manual_attendance', true), ''), '') = 'on'
     and coalesce(auth.role(), '') = 'authenticated'
     and exists (
       select 1
       from public.company_members member
       where member.company_id = new.company_id
         and member.user_id = auth.uid()
         and member.role = 'COMPANY_ADMIN'
         and member.is_active
     ) then
    return new;
  end if;

  begin
    v_attempt_id := nullif(current_setting('app.attendance_attempt_id', true), '')::uuid;
  exception when invalid_text_representation then
    v_attempt_id := null;
  end;
  if coalesce(auth.role(), '') <> 'service_role' or v_attempt_id is null
     or not exists (
       select 1
       from public.attendance_attempts attempt
       where attempt.id = v_attempt_id
         and attempt.company_id = new.company_id
         and attempt.employee_id = new.employee_id
         and attempt.user_id is null
         and attempt.source in ('web_qr_pin', 'supervisor_kiosk')
         and attempt.source = new.source
         and attempt.site_id is not distinct from new.site_id
         and attempt.site_name is not distinct from new.site_name
     ) then
    raise exception 'Attendance site snapshots may only be set by the trusted QR attendance finalizer';
  end if;
  return new;
end;
$$;

revoke all on function public.guard_attendance_site_snapshot() from public, anon, authenticated;
