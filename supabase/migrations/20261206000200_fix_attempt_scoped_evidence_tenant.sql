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

  if tg_table_name in ('attendance_photos', 'attendance_verifications')
     and v_record_id is null and v_attempt_id is null then
    raise exception 'Attendance evidence must reference an attendance record or attempt';
  end if;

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
    select employee_id
    into v_attempt_employee_id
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

-- The legacy tenant trigger requires an attendance_record_id before an attempt
-- can be finalized. The attempt-aware trigger above validates both evidence paths.
drop trigger if exists attendance_photos_validate_tenant_links on public.attendance_photos;
drop trigger if exists attendance_verifications_validate_tenant_links on public.attendance_verifications;
drop trigger if exists attendance_photos_validate_tenant on public.attendance_photos;
drop trigger if exists attendance_verifications_validate_tenant on public.attendance_verifications;

create trigger attendance_photos_validate_tenant
before insert or update on public.attendance_photos
for each row execute function public.validate_attendance_evidence_tenant();

create trigger attendance_verifications_validate_tenant
before insert or update on public.attendance_verifications
for each row execute function public.validate_attendance_evidence_tenant();
