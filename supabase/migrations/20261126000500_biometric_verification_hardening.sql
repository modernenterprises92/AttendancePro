insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values (
  'attendance-verifications',
  'attendance-verifications',
  false,
  5242880,
  array['image/jpeg', 'image/png', 'image/webp']
)
on conflict (id) do update
set public = false,
    file_size_limit = excluded.file_size_limit,
    allowed_mime_types = excluded.allowed_mime_types;

create or replace function public.record_attendance_biometric(
  p_company_id uuid,
  p_attendance_record_id uuid,
  p_storage_path text,
  p_consent boolean
)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  v_record public.attendance_records%rowtype;
  v_employee public.employees%rowtype;
  v_retention_days integer;
  v_photo_id uuid;
  v_verification_id uuid;
begin
  if auth.uid() is null then
    raise exception 'Authentication required';
  end if;
  if not p_consent then
    raise exception 'Explicit biometric consent is required';
  end if;
  if p_storage_path is null or length(trim(p_storage_path)) < 5 then
    raise exception 'A verification image is required';
  end if;
  if not public.has_company_access(p_company_id) then
    raise exception 'No access to company';
  end if;

  select *
  into v_record
  from public.attendance_records
  where id = p_attendance_record_id
    and company_id = p_company_id;
  if not found then
    raise exception 'Attendance record not found';
  end if;

  select *
  into v_employee
  from public.employees
  where id = v_record.employee_id
    and company_id = p_company_id
    and user_id = auth.uid();
  if not found then
    raise exception 'Cannot attach biometric verification to another employee';
  end if;

  select coalesce(biometric_retention_days, 30)
  into v_retention_days
  from public.company_settings
  where company_id = p_company_id;
  v_retention_days := greatest(coalesce(v_retention_days, 30), 1);

  insert into public.attendance_photos (
    company_id,
    attendance_record_id,
    storage_path,
    consent_at,
    retained_until
  )
  values (
    p_company_id,
    p_attendance_record_id,
    trim(p_storage_path),
    now(),
    now() + make_interval(days => v_retention_days)
  )
  returning id into v_photo_id;

  insert into public.attendance_verifications (
    company_id,
    attendance_record_id,
    provider,
    verification_status,
    confidence,
    liveness_verified,
    verified_at
  )
  values (
    p_company_id,
    p_attendance_record_id,
    null,
    'UNAVAILABLE',
    null,
    false,
    null
  )
  returning id into v_verification_id;

  update public.attendance_records
  set verified = false,
      verification_status = 'UNAVAILABLE',
      updated_at = now()
  where id = p_attendance_record_id;

  insert into public.audit_logs (
    company_id, actor_id, action, entity_type, entity_id,
    after_state
  ) values (
    p_company_id, auth.uid(), 'SUBMIT_BIOMETRIC_CONSENT',
    'attendance_record', p_attendance_record_id,
    jsonb_build_object(
      'photo_id', v_photo_id,
      'verification_id', v_verification_id,
      'verification_status', 'UNAVAILABLE',
      'retention_days', v_retention_days
    )
  );

  return v_verification_id;
end;
$$;

revoke all on function public.record_attendance_biometric(uuid, uuid, text, boolean) from public, anon;
grant execute on function public.record_attendance_biometric(uuid, uuid, text, boolean) to authenticated;

create policy attendance_verifications_owner_select on public.attendance_verifications
for select to authenticated using (
  exists (
    select 1
    from public.attendance_records ar
    join public.employees e on e.id = ar.employee_id
    where ar.id = attendance_verifications.attendance_record_id
      and ar.company_id = attendance_verifications.company_id
      and (
        e.user_id = auth.uid()
        or public.has_company_role(ar.company_id, array['COMPANY_ADMIN','MANAGER']::public.company_role[])
      )
  )
);

create policy attendance_photos_owner_select on public.attendance_photos
for select to authenticated using (
  exists (
    select 1
    from public.attendance_records ar
    join public.employees e on e.id = ar.employee_id
    where ar.id = attendance_photos.attendance_record_id
      and ar.company_id = attendance_photos.company_id
      and (
        e.user_id = auth.uid()
        or public.has_company_role(ar.company_id, array['COMPANY_ADMIN','MANAGER']::public.company_role[])
      )
  )
);
