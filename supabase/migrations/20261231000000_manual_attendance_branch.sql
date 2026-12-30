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
