-- Generated consolidated SQL. Original files in supabase/migrations are unchanged.

-- 08 ? Final security policies, RLS state, search paths, and grants

-- Do not run this entire file inside an explicit transaction: existing enum upgrades

-- require a commit boundary before later statements use newly added enum labels.



-- BEGIN SOURCE: 20261127000000_phase12_security_remediation.sql

grant select on public.platform_roles to authenticated;

do $$
declare
  tenant_table text;
begin
  foreach tenant_table in array array[
    'company_branches','departments','designations','employees',
    'subscriptions','payments','shifts','employee_shifts',
    'attendance_records','attendance_events','attendance_breaks',
    'attendance_photos','attendance_verifications','geofences','qr_tokens',
    'leave_types','leave_balances','leave_requests','leave_approvals',
    'company_holidays','salary_structures','salary_components',
    'payroll_periods','payroll_records','payroll_adjustments','payslips',
    'salary_payments'
  ]
  loop
    execute format('drop policy if exists %I on public.%I', tenant_table || '_select', tenant_table);
  end loop;
end;
$$;

drop policy if exists attendance_photos_owner_select on public.attendance_photos;

drop policy if exists attendance_verifications_owner_select on public.attendance_verifications;

drop policy if exists subscriptions_select_members on public.subscriptions;

drop policy if exists payments_select_members on public.payments;

DROP POLICY IF EXISTS company_branches_member_select ON public.company_branches;
create policy company_branches_member_select on public.company_branches
for select to authenticated using (public.has_company_access(company_id));

DROP POLICY IF EXISTS departments_member_select ON public.departments;
create policy departments_member_select on public.departments
for select to authenticated using (public.has_company_access(company_id));

DROP POLICY IF EXISTS designations_member_select ON public.designations;
create policy designations_member_select on public.designations
for select to authenticated using (public.has_company_access(company_id));

DROP POLICY IF EXISTS employees_scoped_select ON public.employees;
create policy employees_scoped_select on public.employees
for select to authenticated using (
  public.has_company_access(company_id)
  and (
    user_id = auth.uid()
    or public.has_company_role(company_id, array['COMPANY_ADMIN','MANAGER']::public.company_role[])
  )
);

DROP POLICY IF EXISTS shifts_member_select ON public.shifts;
create policy shifts_member_select on public.shifts
for select to authenticated using (public.has_company_access(company_id));

DROP POLICY IF EXISTS employee_shifts_scoped_select ON public.employee_shifts;
create policy employee_shifts_scoped_select on public.employee_shifts
for select to authenticated using (
  public.has_company_access(company_id)
  and (
    exists (
      select 1 from public.employees e
      where e.id = employee_shifts.employee_id
        and e.company_id = employee_shifts.company_id
        and e.user_id = auth.uid()
    )
    or public.has_company_role(company_id, array['COMPANY_ADMIN','MANAGER']::public.company_role[])
  )
);

DROP POLICY IF EXISTS attendance_records_scoped_select ON public.attendance_records;
create policy attendance_records_scoped_select on public.attendance_records
for select to authenticated using (
  public.has_company_access(company_id)
  and (
    exists (
      select 1 from public.employees e
      where e.id = attendance_records.employee_id
        and e.company_id = attendance_records.company_id
        and e.user_id = auth.uid()
    )
    or public.has_company_role(company_id, array['COMPANY_ADMIN','MANAGER']::public.company_role[])
  )
);

DROP POLICY IF EXISTS attendance_events_scoped_select ON public.attendance_events;
create policy attendance_events_scoped_select on public.attendance_events
for select to authenticated using (
  public.has_company_access(company_id)
  and (
    exists (
      select 1 from public.employees e
      where e.id = attendance_events.employee_id
        and e.company_id = attendance_events.company_id
        and e.user_id = auth.uid()
    )
    or public.has_company_role(company_id, array['COMPANY_ADMIN','MANAGER']::public.company_role[])
  )
);

DROP POLICY IF EXISTS attendance_breaks_scoped_select ON public.attendance_breaks;
create policy attendance_breaks_scoped_select on public.attendance_breaks
for select to authenticated using (
  public.has_company_access(company_id)
  and (
    exists (
      select 1
      from public.attendance_records ar
      join public.employees e on e.id = ar.employee_id
      where ar.id = attendance_breaks.attendance_record_id
        and ar.company_id = attendance_breaks.company_id
        and e.user_id = auth.uid()
    )
    or public.has_company_role(company_id, array['COMPANY_ADMIN','MANAGER']::public.company_role[])
  )
);

DROP POLICY IF EXISTS attendance_photos_scoped_select ON public.attendance_photos;
create policy attendance_photos_scoped_select on public.attendance_photos
for select to authenticated using (
  public.has_company_access(company_id)
  and (
    exists (
      select 1
      from public.attendance_records ar
      join public.employees e on e.id = ar.employee_id
      where ar.id = attendance_photos.attendance_record_id
        and ar.company_id = attendance_photos.company_id
        and e.user_id = auth.uid()
    )
    or public.has_company_role(company_id, array['COMPANY_ADMIN']::public.company_role[])
  )
);

DROP POLICY IF EXISTS attendance_verifications_scoped_select ON public.attendance_verifications;
create policy attendance_verifications_scoped_select on public.attendance_verifications
for select to authenticated using (
  public.has_company_access(company_id)
  and (
    exists (
      select 1
      from public.attendance_records ar
      join public.employees e on e.id = ar.employee_id
      where ar.id = attendance_verifications.attendance_record_id
        and ar.company_id = attendance_verifications.company_id
        and e.user_id = auth.uid()
    )
    or public.has_company_role(company_id, array['COMPANY_ADMIN']::public.company_role[])
  )
);

DROP POLICY IF EXISTS geofences_manager_select ON public.geofences;
create policy geofences_manager_select on public.geofences
for select to authenticated using (
  public.has_company_role(company_id, array['COMPANY_ADMIN','MANAGER']::public.company_role[])
);

DROP POLICY IF EXISTS qr_tokens_admin_select ON public.qr_tokens;
create policy qr_tokens_admin_select on public.qr_tokens
for select to authenticated using (
  public.has_company_role(company_id, array['COMPANY_ADMIN']::public.company_role[])
);

DROP POLICY IF EXISTS leave_types_member_select ON public.leave_types;
create policy leave_types_member_select on public.leave_types
for select to authenticated using (public.has_company_access(company_id));

DROP POLICY IF EXISTS leave_balances_scoped_select ON public.leave_balances;
create policy leave_balances_scoped_select on public.leave_balances
for select to authenticated using (
  public.has_company_access(company_id)
  and (
    exists (
      select 1 from public.employees e
      where e.id = leave_balances.employee_id
        and e.company_id = leave_balances.company_id
        and e.user_id = auth.uid()
    )
    or public.has_company_role(company_id, array['COMPANY_ADMIN','MANAGER']::public.company_role[])
  )
);

DROP POLICY IF EXISTS leave_requests_scoped_select ON public.leave_requests;
create policy leave_requests_scoped_select on public.leave_requests
for select to authenticated using (
  public.has_company_access(company_id)
  and (
    exists (
      select 1 from public.employees e
      where e.id = leave_requests.employee_id
        and e.company_id = leave_requests.company_id
        and e.user_id = auth.uid()
    )
    or public.has_company_role(company_id, array['COMPANY_ADMIN','MANAGER']::public.company_role[])
  )
);

DROP POLICY IF EXISTS leave_approvals_scoped_select ON public.leave_approvals;
create policy leave_approvals_scoped_select on public.leave_approvals
for select to authenticated using (
  public.has_company_access(company_id)
  and (
    exists (
      select 1
      from public.leave_requests lr
      join public.employees e on e.id = lr.employee_id
      where lr.id = leave_approvals.leave_request_id
        and lr.company_id = leave_approvals.company_id
        and e.user_id = auth.uid()
    )
    or public.has_company_role(company_id, array['COMPANY_ADMIN','MANAGER']::public.company_role[])
  )
);

DROP POLICY IF EXISTS company_holidays_member_select ON public.company_holidays;
create policy company_holidays_member_select on public.company_holidays
for select to authenticated using (public.has_company_access(company_id));

DROP POLICY IF EXISTS salary_structures_admin_select ON public.salary_structures;
create policy salary_structures_admin_select on public.salary_structures
for select to authenticated using (
  public.has_company_role(company_id, array['COMPANY_ADMIN']::public.company_role[])
);

DROP POLICY IF EXISTS salary_components_admin_select ON public.salary_components;
create policy salary_components_admin_select on public.salary_components
for select to authenticated using (
  public.has_company_role(company_id, array['COMPANY_ADMIN']::public.company_role[])
);

DROP POLICY IF EXISTS payroll_periods_admin_select ON public.payroll_periods;
create policy payroll_periods_admin_select on public.payroll_periods
for select to authenticated using (
  public.has_company_role(company_id, array['COMPANY_ADMIN']::public.company_role[])
);

DROP POLICY IF EXISTS payroll_records_scoped_select ON public.payroll_records;
create policy payroll_records_scoped_select on public.payroll_records
for select to authenticated using (
  public.has_company_access(company_id)
  and (
    exists (
      select 1 from public.employees e
      where e.id = payroll_records.employee_id
        and e.company_id = payroll_records.company_id
        and e.user_id = auth.uid()
    )
    or public.has_company_role(company_id, array['COMPANY_ADMIN']::public.company_role[])
  )
);

DROP POLICY IF EXISTS payroll_adjustments_admin_select ON public.payroll_adjustments;
create policy payroll_adjustments_admin_select on public.payroll_adjustments
for select to authenticated using (
  public.has_company_role(company_id, array['COMPANY_ADMIN']::public.company_role[])
);

DROP POLICY IF EXISTS payslips_scoped_select ON public.payslips;
create policy payslips_scoped_select on public.payslips
for select to authenticated using (
  public.has_company_access(company_id)
  and (
    exists (
      select 1
      from public.payroll_records pr
      join public.employees e on e.id = pr.employee_id
      where pr.id = payslips.payroll_record_id
        and pr.company_id = payslips.company_id
        and e.user_id = auth.uid()
    )
    or public.has_company_role(company_id, array['COMPANY_ADMIN']::public.company_role[])
  )
);

DROP POLICY IF EXISTS salary_payments_scoped_select ON public.salary_payments;
create policy salary_payments_scoped_select on public.salary_payments
for select to authenticated using (
  public.has_company_access(company_id)
  and (
    exists (
      select 1
      from public.payroll_records pr
      join public.employees e on e.id = pr.employee_id
      where pr.id = salary_payments.payroll_record_id
        and pr.company_id = salary_payments.company_id
        and e.user_id = auth.uid()
    )
    or public.has_company_role(company_id, array['COMPANY_ADMIN']::public.company_role[])
  )
);

DROP POLICY IF EXISTS subscriptions_admin_select ON public.subscriptions;
create policy subscriptions_admin_select on public.subscriptions
for select to authenticated using (
  public.has_company_role(company_id, array['COMPANY_ADMIN']::public.company_role[])
);

DROP POLICY IF EXISTS payments_admin_select ON public.payments;
create policy payments_admin_select on public.payments
for select to authenticated using (
  public.has_company_role(company_id, array['COMPANY_ADMIN']::public.company_role[])
);

do $$
declare
  payroll_table text;
begin
  foreach payroll_table in array array[
    'payroll_periods','payroll_records','payroll_adjustments','payslips','salary_payments'
  ]
  loop
    execute format('drop policy if exists %I on public.%I', payroll_table || '_insert_admin', payroll_table);
    execute format('drop policy if exists %I on public.%I', payroll_table || '_update_admin', payroll_table);
    execute format('drop policy if exists %I on public.%I', payroll_table || '_delete_admin', payroll_table);
    execute format('revoke insert, update, delete on public.%I from authenticated', payroll_table);
  end loop;
end;
$$;

drop policy if exists attendance_verifications_upload_owner on storage.objects;

drop policy if exists attendance_verifications_insert_owner on storage.objects;

DROP POLICY IF EXISTS attendance_verifications_insert_owner ON storage.objects;
create policy attendance_verifications_insert_owner on storage.objects
for insert to authenticated with check (
  bucket_id = 'attendance-verifications'
  and name ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\.jpg$'
  and exists (
    select 1
    from public.attendance_records ar
    join public.employees e on e.id = ar.employee_id
    where ar.id::text = split_part(name, '/', 2)
      and ar.company_id::text = split_part(name, '/', 1)
      and e.company_id = ar.company_id
      and e.user_id = auth.uid()
      and public.has_company_access(ar.company_id)
  )
);

create or replace function public.validate_tenant_foreign_keys()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if tg_table_name = 'employee_shifts' then
    if not exists (select 1 from public.employees where id = new.employee_id and company_id = new.company_id)
       or not exists (select 1 from public.shifts where id = new.shift_id and company_id = new.company_id) then
      raise exception 'Employee and shift must belong to the same company';
    end if;
  elsif tg_table_name = 'attendance_records' or tg_table_name = 'attendance_events' then
    if not exists (select 1 from public.employees where id = new.employee_id and company_id = new.company_id) then
      raise exception 'Employee must belong to the attendance company';
    end if;
  elsif tg_table_name = 'attendance_breaks' or tg_table_name = 'attendance_photos'
        or tg_table_name = 'attendance_verifications' then
    if not exists (
      select 1 from public.attendance_records
      where id = new.attendance_record_id and company_id = new.company_id
    ) then
      raise exception 'Attendance record must belong to the same company';
    end if;
  elsif tg_table_name = 'leave_balances' then
    if not exists (select 1 from public.employees where id = new.employee_id and company_id = new.company_id)
       or not exists (select 1 from public.leave_types where id = new.leave_type_id and company_id = new.company_id) then
      raise exception 'Employee and leave type must belong to the same company';
    end if;
  elsif tg_table_name = 'leave_requests' then
    if not exists (select 1 from public.employees where id = new.employee_id and company_id = new.company_id)
       or not exists (select 1 from public.leave_types where id = new.leave_type_id and company_id = new.company_id) then
      raise exception 'Employee and leave type must belong to the same company';
    end if;
  elsif tg_table_name = 'leave_approvals' then
    if not exists (
      select 1 from public.leave_requests
      where id = new.leave_request_id and company_id = new.company_id
    ) then
      raise exception 'Leave request must belong to the same company';
    end if;
  elsif tg_table_name = 'salary_structures' then
    if not exists (select 1 from public.employees where id = new.employee_id and company_id = new.company_id) then
      raise exception 'Employee must belong to the salary company';
    end if;
  elsif tg_table_name = 'payments' then
    if new.subscription_id is not null and not exists (
      select 1 from public.subscriptions
      where id = new.subscription_id and company_id = new.company_id
    ) then
      raise exception 'Subscription must belong to the payment company';
    end if;
  elsif tg_table_name = 'salary_components' then
    if not exists (
      select 1 from public.salary_structures
      where id = new.salary_structure_id and company_id = new.company_id
    ) then
      raise exception 'Salary structure must belong to the same company';
    end if;
  elsif tg_table_name = 'payroll_records' then
    if not exists (select 1 from public.employees where id = new.employee_id and company_id = new.company_id)
       or not exists (select 1 from public.payroll_periods where id = new.payroll_period_id and company_id = new.company_id) then
      raise exception 'Employee and payroll period must belong to the same company';
    end if;
  elsif tg_table_name = 'payroll_adjustments' then
    if not exists (
      select 1 from public.payroll_records
      where id = new.payroll_record_id and company_id = new.company_id
    ) then
      raise exception 'Payroll record must belong to the same company';
    end if;
  elsif tg_table_name = 'payslips' or tg_table_name = 'salary_payments' then
    if not exists (
      select 1 from public.payroll_records
      where id = new.payroll_record_id and company_id = new.company_id
    ) then
      raise exception 'Payroll record must belong to the same company';
    end if;
  elsif tg_table_name = 'geofences' or tg_table_name = 'qr_tokens' then
    if new.branch_id is not null and not exists (
      select 1 from public.company_branches
      where id = new.branch_id and company_id = new.company_id
    ) then
      raise exception 'Branch must belong to the same company';
    end if;
  end if;
  return new;
end;
$$;

do $$
declare
  linked_table text;
begin
  foreach linked_table in array array[
    'employee_shifts','attendance_records','attendance_events',
    'attendance_breaks','attendance_photos','attendance_verifications',
    'leave_balances','leave_requests','leave_approvals',
    'salary_structures','payments','salary_components','payroll_records',
    'payroll_adjustments','payslips','salary_payments','geofences','qr_tokens'
  ]
  loop
    execute format('drop trigger if exists %I on public.%I', linked_table || '_validate_tenant_links', linked_table);
    execute format(
      'create trigger %I before insert or update on public.%I for each row execute function public.validate_tenant_foreign_keys()',
      linked_table || '_validate_tenant_links', linked_table
    );
  end loop;
end;
$$;

update public.attendance_photos
set retained_until = coalesce(retained_until, created_at + interval '30 days');

update public.attendance_photos
set retained_until = least(retained_until, created_at + interval '365 days');

alter table public.attendance_photos alter column retained_until set not null;

create index if not exists attendance_photos_retention_idx
on public.attendance_photos(retained_until);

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
  if auth.uid() is null then raise exception 'Authentication required'; end if;
  if not p_consent then raise exception 'Explicit biometric consent is required'; end if;
  if p_storage_path is null or p_storage_path !~* (
    '^' || p_company_id::text || '/' || p_attendance_record_id::text ||
    '/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\.jpg$'
  ) then
    raise exception 'Verification image path is invalid';
  end if;
  if not public.has_company_access(p_company_id) then raise exception 'No access to company'; end if;

  select * into v_record
  from public.attendance_records
  where id = p_attendance_record_id and company_id = p_company_id;
  if not found then raise exception 'Attendance record not found'; end if;

  select * into v_employee
  from public.employees
  where id = v_record.employee_id and company_id = p_company_id and user_id = auth.uid();
  if not found then raise exception 'Cannot attach biometric verification to another employee'; end if;

  if not exists (
    select 1 from storage.objects
    where bucket_id = 'attendance-verifications' and name = p_storage_path
  ) then
    raise exception 'Verification image was not uploaded to the attendance record';
  end if;

  select biometric_retention_days into v_retention_days
  from public.company_settings where company_id = p_company_id;
  v_retention_days := least(greatest(coalesce(v_retention_days, 30), 1), 365);

  insert into public.attendance_photos (
    company_id, attendance_record_id, storage_path, consent_at, retained_until
  ) values (
    p_company_id, p_attendance_record_id, p_storage_path, now(),
    now() + make_interval(days => v_retention_days)
  ) returning id into v_photo_id;

  insert into public.attendance_verifications (
    company_id, attendance_record_id, provider, verification_status,
    confidence, liveness_verified, verified_at
  ) values (
    p_company_id, p_attendance_record_id, null, 'UNAVAILABLE', null, false, null
  ) returning id into v_verification_id;

  update public.attendance_records
  set verified = false, verification_status = 'UNAVAILABLE', updated_at = now()
  where id = p_attendance_record_id;

  insert into public.audit_logs (
    company_id, actor_id, action, entity_type, entity_id, after_state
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

create or replace function public.record_attendance_event(
  p_company_id uuid,
  p_event_type text,
  p_idempotency_key text,
  p_latitude double precision default null,
  p_longitude double precision default null,
  p_qr_token text default null
)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  v_employee public.employees%rowtype;
  v_record public.attendance_records%rowtype;
  v_event_id uuid;
  v_today date := (now() at time zone coalesce((
    select timezone from public.company_settings where company_id = p_company_id
  ), 'Asia/Kolkata'))::date;
  v_inside_geofence boolean := false;
  v_has_active_geofence boolean := false;
  v_remote_allowed boolean := false;
  v_qr_valid boolean := false;
  v_qr_token_id uuid;
  v_attendance_status public.attendance_status;
begin
  if auth.uid() is null then raise exception 'Authentication required'; end if;
  if p_event_type not in ('CHECK_IN','CHECK_OUT','BREAK_START','BREAK_END') then
    raise exception 'Unsupported attendance event';
  end if;
  if p_idempotency_key is null or length(trim(p_idempotency_key)) < 16 then
    raise exception 'A valid idempotency key is required';
  end if;
  if not public.has_company_access(p_company_id) then raise exception 'No access to company'; end if;

  select * into v_employee
  from public.employees
  where company_id = p_company_id and user_id = auth.uid()
  limit 1;
  if not found then raise exception 'No employee profile is linked to this account'; end if;

  select remote_attendance_enabled into v_remote_allowed
  from public.company_settings where company_id = p_company_id;

  select exists (
    select 1 from public.geofences
    where company_id = p_company_id and is_active
  ) into v_has_active_geofence;

  if p_latitude is not null and p_longitude is not null then
    select exists (
      select 1 from public.geofences g
      where g.company_id = p_company_id and g.is_active
        and 6371000 * 2 * asin(sqrt(
          sin(radians(p_latitude - g.latitude) / 2)^2 +
          cos(radians(g.latitude)) * cos(radians(p_latitude)) *
          sin(radians(p_longitude - g.longitude) / 2)^2
        )) <= g.radius_meters
    ) into v_inside_geofence;
  end if;

  if p_qr_token is not null and p_event_type in ('CHECK_IN','CHECK_OUT') then
    update public.qr_tokens set used_at = now()
    where company_id = p_company_id
      and token_hash = encode(public.pgcrypto_digest(trim(p_qr_token), 'sha256'), 'hex')
      and expires_at > now()
      and used_at is null
    returning id into v_qr_token_id;
    v_qr_valid := found;
  end if;

  if p_qr_token is not null and p_event_type in ('CHECK_IN','CHECK_OUT') and not v_qr_valid then
    raise exception 'QR attendance token is invalid, expired, or already used';
  end if;

  if p_event_type in ('CHECK_IN','CHECK_OUT')
     and v_has_active_geofence
     and not v_remote_allowed
     and not v_inside_geofence
     and not v_qr_valid then
    raise exception 'Attendance requires an active geofence, a valid QR token, or remote attendance permission';
  end if;

  if p_event_type in ('CHECK_IN','CHECK_OUT') then
    insert into public.attendance_records (
      company_id, employee_id, attendance_date, status,
      check_in_at, check_out_at, check_in_lat, check_in_lng,
      check_out_lat, check_out_lng, verified, verification_status,
      idempotency_key, sync_status
    ) values (
      p_company_id, v_employee.id, v_today, 'PRESENT',
      case when p_event_type = 'CHECK_IN' then now() else null end,
      case when p_event_type = 'CHECK_OUT' then now() else null end,
      case when p_event_type = 'CHECK_IN' then p_latitude else null end,
      case when p_event_type = 'CHECK_IN' then p_longitude else null end,
      case when p_event_type = 'CHECK_OUT' then p_latitude else null end,
      case when p_event_type = 'CHECK_OUT' then p_longitude else null end,
      false, 'UNAVAILABLE', p_idempotency_key, 'SYNCED'
    )
    on conflict (company_id, employee_id, attendance_date)
    do update set
      check_in_at = coalesce(attendance_records.check_in_at,
        case when p_event_type = 'CHECK_IN' then now() else null end),
      check_out_at = coalesce(attendance_records.check_out_at,
        case when p_event_type = 'CHECK_OUT' then now() else null end),
      check_in_lat = coalesce(attendance_records.check_in_lat,
        case when p_event_type = 'CHECK_IN' then p_latitude else null end),
      check_in_lng = coalesce(attendance_records.check_in_lng,
        case when p_event_type = 'CHECK_IN' then p_longitude else null end),
      check_out_lat = coalesce(attendance_records.check_out_lat,
        case when p_event_type = 'CHECK_OUT' then p_latitude else null end),
      check_out_lng = coalesce(attendance_records.check_out_lng,
        case when p_event_type = 'CHECK_OUT' then p_longitude else null end),
      sync_status = 'SYNCED', updated_at = now()
    returning * into v_record;
  else
    select * into v_record from public.attendance_records
    where company_id = p_company_id
      and employee_id = v_employee.id
      and attendance_date = v_today;
  end if;

  insert into public.attendance_events (
    company_id, employee_id, event_type, occurred_at, latitude, longitude,
    idempotency_key, payload, sync_status
  ) values (
    p_company_id, v_employee.id, p_event_type, now(), p_latitude, p_longitude,
    p_idempotency_key,
    jsonb_build_object(
      'inside_geofence', v_inside_geofence,
      'remote_allowed', v_remote_allowed,
      'qr_valid', v_qr_valid
    ),
    'SYNCED'
  )
  on conflict (company_id, idempotency_key) do nothing
  returning id into v_event_id;

  if v_event_id is not null and p_event_type in ('BREAK_START','BREAK_END') and v_record.id is not null then
    perform 1 from public.attendance_records where id = v_record.id for update;
    if p_event_type = 'BREAK_START' then
      insert into public.attendance_breaks (
        company_id, attendance_record_id, started_at
      )
      select p_company_id, v_record.id, now()
      where not exists (
        select 1 from public.attendance_breaks
        where attendance_record_id = v_record.id and ended_at is null
      );
    else
      update public.attendance_breaks
      set ended_at = now()
      where attendance_record_id = v_record.id
        and ended_at is null
        and id = (
          select id from public.attendance_breaks
          where attendance_record_id = v_record.id and ended_at is null
          order by started_at desc limit 1
        );
    end if;
  end if;

  if v_event_id is null then
    select id into v_event_id from public.attendance_events
    where company_id = p_company_id and idempotency_key = p_idempotency_key;
  end if;
  return v_event_id;
end;
$$;

revoke all on function public.record_attendance_event(uuid, text, text, double precision, double precision, text) from public, anon;

grant execute on function public.record_attendance_event(uuid, text, text, double precision, double precision, text) to authenticated;

-- END SOURCE: 20261127000000_phase12_security_remediation.sql

-- BEGIN SOURCE: 20261128000300_authorization_table_grants.sql

revoke all on table public.profiles, public.company_members, public.companies from anon;

revoke insert, update, delete on table public.profiles, public.company_members, public.companies
  from authenticated;

grant select on table public.profiles, public.company_members, public.companies
  to authenticated;

-- END SOURCE: 20261128000300_authorization_table_grants.sql

-- BEGIN SOURCE: 20261128000400_employee_attendance_table_grants.sql

revoke all on table
  public.company_branches,
  public.departments,
  public.designations,
  public.employees,
  public.attendance_records,
  public.attendance_events
from anon;

revoke delete on table
  public.company_branches,
  public.departments,
  public.designations,
  public.employees
from authenticated;

revoke update on table public.employees, public.attendance_records, public.attendance_events
from authenticated;

revoke insert, delete on table public.attendance_records, public.attendance_events
from authenticated;

grant select, insert, update on table
  public.company_branches,
  public.departments,
  public.designations
to authenticated;

grant select, insert on table public.employees to authenticated;

grant select on table public.attendance_records, public.attendance_events
to authenticated;

-- END SOURCE: 20261128000400_employee_attendance_table_grants.sql

-- BEGIN SOURCE: 20261130000000_security_hardening.sql

alter table public.employees
  add column if not exists biometric_subject_id text;

alter table public.attendance_verifications
  add column if not exists provider_request_id text,
  add column if not exists provider_subject_id text,
  add column if not exists provider_model text;

alter table public.attendance_records
  drop constraint if exists attendance_records_check_times_check;

alter table public.attendance_records
  DROP CONSTRAINT IF EXISTS attendance_records_check_times_check, ADD CONSTRAINT attendance_records_check_times_check
  check (
    (check_out_at is null or check_in_at is not null)
    and (check_out_at is null or check_in_at is null or check_out_at > check_in_at)
  );

create unique index if not exists company_applications_pending_unique_idx
  on public.company_applications(applicant_id, lower(btrim(company_name)))
  where status = 'PENDING';

create unique index if not exists employees_active_email_unique_idx
  on public.employees(company_id, lower(btrim(email)))
  where employment_status = 'ACTIVE' and email is not null;

alter table public.leave_balances
  drop constraint if exists leave_balances_non_negative_check;

alter table public.leave_balances
  DROP CONSTRAINT IF EXISTS leave_balances_non_negative_check, ADD CONSTRAINT leave_balances_non_negative_check
  check (used >= 0 and accrued >= 0 and opening_balance >= 0);

create index if not exists company_members_active_user_company_idx
  on public.company_members(user_id, company_id)
  where is_active;

create index if not exists employees_company_active_user_idx
  on public.employees(company_id, user_id)
  where employment_status = 'ACTIVE';

create index if not exists attendance_events_company_employee_occurred_idx
  on public.attendance_events(company_id, employee_id, occurred_at desc);

create index if not exists leave_requests_company_status_dates_idx
  on public.leave_requests(company_id, status, start_date, end_date);

create or replace function public.record_attendance_event(
  p_company_id uuid,
  p_event_type text,
  p_idempotency_key text,
  p_latitude double precision default null,
  p_longitude double precision default null,
  p_qr_token text default null
)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  v_employee public.employees%rowtype;
  v_record public.attendance_records%rowtype;
  v_event_id uuid;
  v_existing_event public.attendance_events%rowtype;
  v_today date := (now() at time zone coalesce((
    select timezone from public.company_settings where company_id = p_company_id
  ), 'Asia/Kolkata'))::date;
  v_inside_geofence boolean := false;
  v_has_active_geofence boolean := false;
  v_remote_allowed boolean := false;
  v_qr_valid boolean := false;
  v_qr_token_id uuid;
begin
  if auth.uid() is null then
    raise exception 'Authentication required';
  end if;
  if p_event_type not in ('CHECK_IN','CHECK_OUT','BREAK_START','BREAK_END') then
    raise exception 'Unsupported attendance event';
  end if;
  if p_idempotency_key is null or char_length(trim(p_idempotency_key)) < 16 then
    raise exception 'A valid idempotency key is required';
  end if;
  if not public.has_company_access(p_company_id) then
    raise exception 'No access to company';
  end if;

  select *
  into v_employee
  from public.employees
  where company_id = p_company_id
    and user_id = auth.uid()
    and employment_status = 'ACTIVE'
  limit 1;
  if not found then
    raise exception 'No active employee profile is linked to this account';
  end if;

  select *
  into v_existing_event
  from public.attendance_events
  where company_id = p_company_id
    and idempotency_key = p_idempotency_key
  for update;
  if found then
    if v_existing_event.employee_id <> v_employee.id then
      raise exception 'Idempotency key belongs to another employee';
    end if;
    return v_existing_event.id;
  end if;

  select remote_attendance_enabled
  into v_remote_allowed
  from public.company_settings
  where company_id = p_company_id;
  v_remote_allowed := coalesce(v_remote_allowed, false);

  select exists (
    select 1
    from public.geofences
    where company_id = p_company_id and is_active
  ) into v_has_active_geofence;

  if p_latitude is not null and p_longitude is not null
     and p_latitude between -90 and 90
     and p_longitude between -180 and 180 then
    select exists (
      select 1
      from public.geofences g
      where g.company_id = p_company_id
        and g.is_active
        and 6371000 * 2 * asin(sqrt(
          sin(radians(p_latitude - g.latitude) / 2)^2 +
          cos(radians(g.latitude)) * cos(radians(p_latitude)) *
          sin(radians(p_longitude - g.longitude) / 2)^2
        )) <= g.radius_meters
    ) into v_inside_geofence;
  else
    v_inside_geofence := false;
  end if;

  if p_qr_token is not null and p_event_type in ('CHECK_IN','CHECK_OUT') then
    update public.qr_tokens
    set used_at = now()
    where company_id = p_company_id
      and token_hash = encode(public.pgcrypto_digest(trim(p_qr_token), 'sha256'), 'hex')
      and expires_at > now()
      and used_at is null
    returning id into v_qr_token_id;
    v_qr_valid := found;
  end if;

  if p_qr_token is not null
     and p_event_type in ('CHECK_IN','CHECK_OUT')
     and not v_qr_valid then
    raise exception 'QR attendance token is invalid, expired, or already used';
  end if;

  if p_event_type in ('CHECK_IN','CHECK_OUT')
     and v_has_active_geofence
     and not v_remote_allowed
     and not v_inside_geofence
     and not v_qr_valid then
    raise exception 'Attendance requires an active geofence, a valid QR token, or remote attendance permission';
  end if;

  select *
  into v_record
  from public.attendance_records
  where company_id = p_company_id
    and employee_id = v_employee.id
    and attendance_date = v_today
  for update;

  if p_event_type = 'CHECK_IN' then
    if found and v_record.check_in_at is not null then
      raise exception 'Employee has already checked in today';
    end if;
    insert into public.attendance_records (
      company_id, employee_id, attendance_date, status,
      check_in_at, check_in_lat, check_in_lng,
      verified, verification_status, idempotency_key, sync_status
    ) values (
      p_company_id, v_employee.id, v_today, 'PRESENT', now(),
      p_latitude, p_longitude, false, 'UNAVAILABLE', p_idempotency_key, 'SYNCED'
    )
    on conflict (company_id, employee_id, attendance_date)
    do update set
      check_in_at = coalesce(attendance_records.check_in_at, now()),
      check_in_lat = coalesce(attendance_records.check_in_lat, p_latitude),
      check_in_lng = coalesce(attendance_records.check_in_lng, p_longitude),
      sync_status = 'SYNCED',
      updated_at = now()
    returning * into v_record;
  elsif p_event_type = 'CHECK_OUT' then
    if not found or v_record.check_in_at is null then
      raise exception 'Check-in is required before check-out';
    end if;
    if v_record.check_out_at is not null then
      raise exception 'Employee has already checked out today';
    end if;
    if exists (
      select 1 from public.attendance_breaks
      where attendance_record_id = v_record.id and ended_at is null
    ) then
      raise exception 'All breaks must be ended before check-out';
    end if;
    update public.attendance_records
    set check_out_at = now(),
        check_out_lat = p_latitude,
        check_out_lng = p_longitude,
        sync_status = 'SYNCED',
        updated_at = now()
    where id = v_record.id
    returning * into v_record;
  elsif p_event_type = 'BREAK_START' then
    if not found or v_record.check_in_at is null or v_record.check_out_at is not null then
      raise exception 'A valid active check-in is required before starting a break';
    end if;
  elsif p_event_type = 'BREAK_END' then
    if not found or v_record.check_in_at is null or v_record.check_out_at is not null then
      raise exception 'A valid active check-in is required before ending a break';
    end if;
  end if;

  insert into public.attendance_events (
    company_id, employee_id, event_type, occurred_at, latitude, longitude,
    idempotency_key, payload, sync_status
  ) values (
    p_company_id, v_employee.id, p_event_type, now(), p_latitude, p_longitude,
    p_idempotency_key,
    jsonb_build_object(
      'inside_geofence', v_inside_geofence,
      'remote_allowed', v_remote_allowed,
      'qr_valid', v_qr_valid
    ),
    'SYNCED'
  )
  returning id into v_event_id;

  if p_event_type = 'BREAK_START' then
    insert into public.attendance_breaks (company_id, attendance_record_id, started_at)
    select p_company_id, v_record.id, now()
    where not exists (
      select 1
      from public.attendance_breaks
      where attendance_record_id = v_record.id and ended_at is null
    );
  elsif p_event_type = 'BREAK_END' then
    update public.attendance_breaks
    set ended_at = now()
    where attendance_record_id = v_record.id
      and ended_at is null
      and id = (
        select id
        from public.attendance_breaks
        where attendance_record_id = v_record.id and ended_at is null
        order by started_at desc
        limit 1
      );
  end if;

  return v_event_id;
end;
$$;

revoke all on function public.record_attendance_event(uuid, text, text, double precision, double precision, text) from public, anon;

grant execute on function public.record_attendance_event(uuid, text, text, double precision, double precision, text) to authenticated;

create or replace function public.set_employee_access_status(
  p_company_id uuid,
  p_employee_id uuid,
  p_is_active boolean
)
returns boolean
language plpgsql
security definer
set search_path = public
as $$
declare
  v_employee public.employees%rowtype;
begin
  if auth.uid() is null then
    raise exception 'Authentication required';
  end if;
  if not public.has_company_role(p_company_id, array['COMPANY_ADMIN']::public.company_role[]) then
    raise exception 'Company admin permission required';
  end if;
  if p_is_active is null then
    raise exception 'Active status is required';
  end if;

  select * into v_employee
  from public.employees
  where id = p_employee_id and company_id = p_company_id
  for update;
  if not found then
    raise exception 'Employee not found';
  end if;

  update public.employees
  set employment_status = case when p_is_active then 'ACTIVE' else 'INACTIVE' end,
      updated_at = now()
  where id = p_employee_id and company_id = p_company_id;

  if v_employee.user_id is not null then
    if p_is_active then
      update public.company_members
      set is_active = true
      where company_id = p_company_id
        and user_id = v_employee.user_id
        and role = 'EMPLOYEE';
      if not found then
        insert into public.company_members (company_id, user_id, role, is_active)
        values (p_company_id, v_employee.user_id, 'EMPLOYEE', true)
        on conflict (company_id, user_id) do update
        set is_active = true
        where company_members.role = 'EMPLOYEE';
      end if;
    else
      update public.company_members
      set is_active = false
      where company_id = p_company_id
        and user_id = v_employee.user_id;
    end if;
  end if;

  insert into public.audit_logs (
    company_id, actor_id, action, entity_type, entity_id, before_state, after_state
  ) values (
    p_company_id, auth.uid(),
    case when p_is_active then 'REACTIVATE_EMPLOYEE_ACCESS' else 'DEACTIVATE_EMPLOYEE_ACCESS' end,
    'employee', p_employee_id,
    jsonb_build_object('employment_status', v_employee.employment_status),
    jsonb_build_object(
      'employment_status', case when p_is_active then 'ACTIVE' else 'INACTIVE' end,
      'all_company_memberships_revoked', not p_is_active
    )
  );
  return true;
end;
$$;

revoke all on function public.set_employee_access_status(uuid, uuid, boolean) from public, anon;

grant execute on function public.set_employee_access_status(uuid, uuid, boolean) to authenticated;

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
  if p_storage_path is null or p_storage_path !~* (
    '^' || p_company_id::text || '/' || p_attendance_record_id::text ||
    '/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\.jpg$'
  ) then
    raise exception 'Verification image path is invalid';
  end if;
  if not public.has_company_access(p_company_id) then
    raise exception 'No access to company';
  end if;

  select * into v_record
  from public.attendance_records
  where id = p_attendance_record_id and company_id = p_company_id;
  if not found then
    raise exception 'Attendance record not found';
  end if;

  select * into v_employee
  from public.employees
  where id = v_record.employee_id
    and company_id = p_company_id
    and user_id = auth.uid()
    and employment_status = 'ACTIVE';
  if not found then
    raise exception 'Cannot attach biometric verification to another or inactive employee';
  end if;
  if v_employee.biometric_subject_id is null or char_length(trim(v_employee.biometric_subject_id)) < 8 then
    raise exception 'Employee biometric enrollment is required';
  end if;

  if not exists (
    select 1
    from storage.objects
    where bucket_id = 'attendance-verifications'
      and name = p_storage_path
  ) then
    raise exception 'Verification image was not uploaded to the attendance record';
  end if;

  select biometric_retention_days
  into v_retention_days
  from public.company_settings
  where company_id = p_company_id;
  v_retention_days := least(greatest(coalesce(v_retention_days, 30), 1), 365);

  insert into public.attendance_photos (
    company_id, attendance_record_id, storage_path, consent_at, retained_until
  ) values (
    p_company_id, p_attendance_record_id, p_storage_path, now(),
    now() + make_interval(days => v_retention_days)
  ) returning id into v_photo_id;

  insert into public.attendance_verifications (
    company_id, attendance_record_id, provider, verification_status,
    confidence, liveness_verified, verified_at,
    provider_subject_id
  ) values (
    p_company_id, p_attendance_record_id, null, 'UNAVAILABLE',
    null, false, null, v_employee.biometric_subject_id
  ) returning id into v_verification_id;

  update public.attendance_records
  set verified = false,
      verification_status = 'UNAVAILABLE',
      updated_at = now()
  where id = p_attendance_record_id;

  insert into public.audit_logs (
    company_id, actor_id, action, entity_type, entity_id, after_state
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

revoke execute on function public.is_super_admin() from public, anon;

revoke execute on function public.has_company_access(uuid) from public, anon;

revoke execute on function public.has_company_role(uuid, public.company_role[]) from public, anon;

grant execute on function public.is_super_admin() to authenticated;

grant execute on function public.has_company_access(uuid) to authenticated;

grant execute on function public.has_company_role(uuid, public.company_role[]) to authenticated;

-- END SOURCE: 20261130000000_security_hardening.sql

-- BEGIN SOURCE: 20261130000100_phase2_security_remediation.sql

-- Backfill existing deactivated employees so no stale membership remains active.
update public.company_members cm
set is_active = false
from public.employees e
where e.company_id = cm.company_id
  and e.user_id = cm.user_id
  and e.employment_status <> 'ACTIVE';

create or replace function public.is_super_admin()
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select coalesce(
    exists (
      select 1
      from public.platform_roles
      where user_id = auth.uid()
        and role = 'SUPER_ADMIN'
    ),
    false
  );
$$;

create or replace function public.has_company_access(target_company_id uuid)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select public.is_super_admin() or exists (
    select 1
    from public.company_members cm
    join public.companies c on c.id = cm.company_id
    where cm.company_id = target_company_id
      and cm.user_id = auth.uid()
      and cm.is_active = true
      and c.status = 'ACTIVE'
  );
$$;

create or replace function public.has_company_role(
  target_company_id uuid,
  required_roles public.company_role[]
)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select public.is_super_admin() or exists (
    select 1
    from public.company_members cm
    join public.companies c on c.id = cm.company_id
    where cm.company_id = target_company_id
      and cm.user_id = auth.uid()
      and cm.is_active = true
      and c.status = 'ACTIVE'
      and cm.role = any(required_roles)
  );
$$;

revoke execute on function public.is_super_admin() from public, anon;

revoke execute on function public.has_company_access(uuid) from public, anon;

revoke execute on function public.has_company_role(uuid, public.company_role[]) from public, anon;

grant execute on function public.is_super_admin() to authenticated;

grant execute on function public.has_company_access(uuid) to authenticated;

grant execute on function public.has_company_role(uuid, public.company_role[]) to authenticated;

drop policy if exists employees_scoped_select on public.employees;

DROP POLICY IF EXISTS employees_scoped_select ON public.employees;
create policy employees_scoped_select on public.employees
for select to authenticated using (
  public.has_company_access(company_id)
  and (
    (user_id = auth.uid() and employment_status = 'ACTIVE')
    or public.has_company_role(company_id, array['COMPANY_ADMIN','MANAGER']::public.company_role[])
  )
);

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
set search_path = public
as $$
declare
  v_employee public.employees%rowtype;
  v_record public.attendance_records%rowtype;
  v_event public.attendance_events%rowtype;
  v_event_id uuid;
  v_occurred_at timestamptz := coalesce(p_occurred_at, now());
  v_server_now timestamptz := now();
  v_today date;
  v_inside_geofence boolean := false;
  v_has_active_geofence boolean := false;
  v_remote_allowed boolean := false;
  v_qr_valid boolean := false;
begin
  if auth.uid() is null then
    raise exception 'Authentication required';
  end if;

  if p_event_type not in ('CHECK_IN','CHECK_OUT','BREAK_START','BREAK_END') then
    raise exception 'Unsupported attendance event';
  end if;
  if p_idempotency_key is null or char_length(btrim(p_idempotency_key)) < 16 then
    raise exception 'A valid idempotency key is required';
  end if;
  if p_occurred_at is not null
     and (p_occurred_at < v_server_now - interval '24 hours'
          or p_occurred_at > v_server_now + interval '5 minutes') then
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

  select *
  into v_event
  from public.attendance_events
  where company_id = p_company_id
    and idempotency_key = btrim(p_idempotency_key)
  for update;
  if found then
    if v_event.employee_id <> v_employee.id then
      raise exception 'Idempotency key belongs to another employee';
    end if;
    return v_event.id;
  end if;

  v_today := (v_occurred_at at time zone coalesce((
    select timezone
    from public.company_settings
    where company_id = p_company_id
  ), 'UTC'))::date;

  select coalesce(remote_attendance_enabled, false)
  into v_remote_allowed
  from public.company_settings
  where company_id = p_company_id;

  select exists (
    select 1
    from public.geofences
    where company_id = p_company_id
      and is_active
  ) into v_has_active_geofence;

  if p_latitude is not null and p_longitude is not null then
    select exists (
      select 1
      from public.geofences g
      where g.company_id = p_company_id
        and g.is_active
        and 6371000 * 2 * asin(sqrt(
          sin(radians(p_latitude - g.latitude) / 2)^2 +
          cos(radians(g.latitude)) * cos(radians(p_latitude)) *
          sin(radians(p_longitude - g.longitude) / 2)^2
        )) <= g.radius_meters
    ) into v_inside_geofence;
  end if;

  if p_qr_token is not null
     and p_event_type in ('CHECK_IN','CHECK_OUT') then
    update public.qr_tokens
    set used_at = v_server_now
    where company_id = p_company_id
      and token_hash = encode(public.pgcrypto_digest(btrim(p_qr_token), 'sha256'), 'hex')
      and expires_at > v_server_now
      and (used_at is null or use_count < max_uses)
    returning id into v_event_id;
    v_qr_valid := found;
  end if;

  if p_qr_token is not null
     and p_event_type in ('CHECK_IN','CHECK_OUT')
     and not v_qr_valid then
    raise exception 'QR attendance token is invalid, expired, or already used';
  end if;

  if p_event_type in ('CHECK_IN','CHECK_OUT')
     and v_has_active_geofence
     and not v_remote_allowed
     and not v_inside_geofence
     and not v_qr_valid then
    raise exception 'Attendance requires an active geofence, a valid QR token, or remote attendance permission';
  end if;

  select *
  into v_record
  from public.attendance_records
  where company_id = p_company_id
    and employee_id = v_employee.id
    and attendance_date = v_today
  for update;

  if p_event_type = 'CHECK_IN' then
    if found and v_record.check_in_at is not null then
      raise exception 'Duplicate check-in: employee has already checked in';
    end if;
    insert into public.attendance_records (
      company_id, employee_id, attendance_date, status,
      check_in_at, check_in_lat, check_in_lng,
      verified, verification_status, idempotency_key, sync_status
    ) values (
      p_company_id, v_employee.id, v_today, 'PRESENT',
      v_occurred_at, p_latitude, p_longitude,
      false, 'UNAVAILABLE', p_idempotency_key, 'SYNCED'
    )
    on conflict (company_id, employee_id, attendance_date)
    do update set
      check_in_at = coalesce(attendance_records.check_in_at, v_occurred_at),
      check_in_lat = coalesce(attendance_records.check_in_lat, p_latitude),
      check_in_lng = coalesce(attendance_records.check_in_lng, p_longitude),
      sync_status = 'SYNCED',
      updated_at = v_server_now
    returning * into v_record;
  elsif p_event_type = 'CHECK_OUT' then
    if not found or v_record.check_in_at is null then
      raise exception 'Check-out requires a preceding check-in';
    end if;
    if v_record.check_out_at is not null then
      raise exception 'Duplicate check-out: employee has already checked out';
    end if;
    if v_occurred_at <= v_record.check_in_at then
      raise exception 'Check-out timestamp must be after check-in';
    end if;
    if exists (
      select 1
      from public.attendance_breaks
      where attendance_record_id = v_record.id
        and ended_at is null
    ) then
      raise exception 'Check-out is not allowed while a break is active';
    end if;
    update public.attendance_records
    set check_out_at = v_occurred_at,
        check_out_lat = p_latitude,
        check_out_lng = p_longitude,
        sync_status = 'SYNCED',
        updated_at = v_server_now
    where id = v_record.id
    returning * into v_record;
  elsif p_event_type = 'BREAK_START' then
    if not found or v_record.check_in_at is null or v_record.check_out_at is not null then
      raise exception 'BREAK_START requires an active check-in session';
    end if;
    if exists (
      select 1
      from public.attendance_breaks
      where attendance_record_id = v_record.id
        and ended_at is null
    ) then
      raise exception 'An active break already exists';
    end if;
  elsif p_event_type = 'BREAK_END' then
    if not found or v_record.check_in_at is null or v_record.check_out_at is not null then
      raise exception 'BREAK_END requires an active check-in session';
    end if;
    if not exists (
      select 1
      from public.attendance_breaks
      where attendance_record_id = v_record.id
        and ended_at is null
    ) then
      raise exception 'BREAK_END requires an active break';
    end if;
  end if;

  insert into public.attendance_events (
    company_id, employee_id, event_type, occurred_at, latitude, longitude,
    idempotency_key, payload, sync_status
  ) values (
    p_company_id, v_employee.id, p_event_type, v_occurred_at,
    p_latitude, p_longitude, btrim(p_idempotency_key),
    jsonb_build_object(
      'original_occurred_at', v_occurred_at,
      'inside_geofence', v_inside_geofence,
      'remote_allowed', v_remote_allowed,
      'qr_valid', v_qr_valid
    ),
    'SYNCED'
  )
  returning id into v_event_id;

  if p_event_type = 'BREAK_START' then
    insert into public.attendance_breaks (
      company_id, attendance_record_id, started_at
    ) values (
      p_company_id, v_record.id, v_occurred_at
    );
  elsif p_event_type = 'BREAK_END' then
    update public.attendance_breaks
    set ended_at = v_occurred_at
    where attendance_record_id = v_record.id
      and ended_at is null
      and id = (
        select id
        from public.attendance_breaks
        where attendance_record_id = v_record.id
          and ended_at is null
        order by started_at desc
        limit 1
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
set search_path = public
as $$
  select public.record_attendance_event(
    p_company_id,
    p_event_type,
    p_idempotency_key,
    p_latitude,
    p_longitude,
    p_qr_token,
    null
  );
$$;

revoke all on function public.record_attendance_event(uuid, text, text, double precision, double precision, text) from public, anon;

revoke all on function public.record_attendance_event(uuid, text, text, double precision, double precision, text, timestamptz) from public, anon;

grant execute on function public.record_attendance_event(uuid, text, text, double precision, double precision, text) to authenticated;

grant execute on function public.record_attendance_event(uuid, text, text, double precision, double precision, text, timestamptz) to authenticated;

drop policy if exists attendance_verifications_insert_owner on storage.objects;

DROP POLICY IF EXISTS attendance_verifications_insert_owner ON storage.objects;
create policy attendance_verifications_insert_owner on storage.objects
for insert to authenticated
with check (
  bucket_id = 'attendance-verifications'
  and name ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\.jpg$'
  and exists (
    select 1
    from public.attendance_records ar
    join public.employees e on e.id = ar.employee_id
    where ar.id::text = split_part(name, '/', 2)
      and ar.company_id::text = split_part(name, '/', 1)
      and e.company_id = ar.company_id
      and e.user_id = auth.uid()
      and e.employment_status = 'ACTIVE'
      and public.has_company_access(ar.company_id)
  )
);

drop policy if exists attendance_verifications_select_owner on storage.objects;

DROP POLICY IF EXISTS attendance_verifications_select_owner ON storage.objects;
create policy attendance_verifications_select_owner on storage.objects
for select to authenticated
using (
  bucket_id = 'attendance-verifications'
  and exists (
    select 1
    from public.attendance_photos ap
    join public.attendance_records ar on ar.id = ap.attendance_record_id
    join public.employees e on e.id = ar.employee_id
    where ap.storage_path = name
      and ap.company_id = ar.company_id
      and (
        (e.user_id = auth.uid() and e.employment_status = 'ACTIVE')
        or public.has_company_role(ar.company_id, array['COMPANY_ADMIN']::public.company_role[])
      )
  )
);

drop policy if exists attendance_verifications_delete_owner on storage.objects;

DROP POLICY IF EXISTS attendance_verifications_delete_owner ON storage.objects;
create policy attendance_verifications_delete_owner on storage.objects
for delete to authenticated
using (
  bucket_id = 'attendance-verifications'
  and exists (
    select 1
    from public.attendance_photos ap
    join public.attendance_records ar on ar.id = ap.attendance_record_id
    join public.employees e on e.id = ar.employee_id
    where ap.storage_path = name
      and ap.company_id = ar.company_id
      and (
        (e.user_id = auth.uid() and e.employment_status = 'ACTIVE')
        or public.has_company_role(ar.company_id, array['COMPANY_ADMIN']::public.company_role[])
      )
  )
);

-- END SOURCE: 20261130000100_phase2_security_remediation.sql

-- BEGIN SOURCE: 20261130000300_attendance_and_leave_grants.sql

-- Grant table-level read access required for QR and Leave & Shifts dashboards.
-- Row access remains restricted by qr_tokens_admin_select RLS policy.
revoke all on table public.qr_tokens from anon;

grant select on table public.qr_tokens to authenticated;

-- The 6-argument legacy attendance RPC remains available for existing clients.
grant execute on function public.record_attendance_event(
  uuid, text, text, double precision, double precision, text
) to authenticated;

revoke execute on function public.record_attendance_event(
  uuid, text, text, double precision, double precision, text
) from anon, public;

-- The 7-argument timestamp-aware overload used by offline replay.
grant execute on function public.record_attendance_event(
  uuid, text, text, double precision, double precision, text, timestamptz
) to authenticated;

revoke execute on function public.record_attendance_event(
  uuid, text, text, double precision, double precision, text, timestamptz
) from anon, public;

-- Existing Leave & Shifts direct reads; RLS continues to enforce row-level access.
revoke all on table
  public.leave_requests,
  public.leave_types,
  public.leave_balances,
  public.leave_approvals,
  public.shifts,
  public.company_holidays,
  public.employee_shifts
from anon;

grant select on table
  public.leave_requests,
  public.leave_types,
  public.leave_balances,
  public.leave_approvals,
  public.shifts,
  public.company_holidays,
  public.employee_shifts
to authenticated;

revoke all on function public.submit_leave_request(uuid, uuid, date, date, text) from public, anon;

grant execute on function public.submit_leave_request(uuid, uuid, date, date, text) to authenticated;

revoke all on function public.decide_leave_request(uuid, public.leave_status, text) from public, anon;

grant execute on function public.decide_leave_request(uuid, public.leave_status, text) to authenticated;

revoke all on function public.update_leave_request(uuid, uuid, date, date, text) from public, anon;

grant execute on function public.update_leave_request(uuid, uuid, date, date, text) to authenticated;

revoke all on function public.delete_leave_request(uuid) from public, anon;

grant execute on function public.delete_leave_request(uuid) to authenticated;

-- END SOURCE: 20261130000300_attendance_and_leave_grants.sql

-- BEGIN SOURCE: 20261130000500_attendance_read_permission_remediation.sql

-- Restore direct authenticated reads while preserving the existing RLS policies.
-- These tables are read by Company Admin team attendance and QR timezone screens.

revoke all on table public.attendance_verifications from anon, public;

revoke all on table public.company_settings from anon, public;

grant select on table public.attendance_verifications to authenticated;

grant select on table public.company_settings to authenticated;

-- END SOURCE: 20261130000500_attendance_read_permission_remediation.sql

-- SOURCE: 20261205000000_edge_function_service_role_grants.sql was intentionally empty (0 bytes).


-- Final-state replay, in original migration order, after every feature table exists.
-- This ensures the final RLS policies, trigger definitions, function bodies, search paths, and grants match the latest migrations.

-- Replayed from 20261126000000_multi_tenant_foundation.sql
-- Crypto wrappers resolve pgcrypto where the extension is installed, while
-- every application function remains pinned to search_path = public.
CREATE OR REPLACE FUNCTION public.pgcrypto_digest(p_value text, p_algorithm text)
RETURNS bytea
LANGUAGE plpgsql
STABLE
STRICT
SET search_path = public
AS $$
DECLARE
  v_extension_schema text;
  v_digest bytea;
BEGIN
  IF p_algorithm <> 'sha256' THEN
    RAISE EXCEPTION 'Unsupported digest algorithm';
  END IF;
  SELECT namespace.nspname
  INTO v_extension_schema
  FROM pg_catalog.pg_extension extension
  JOIN pg_catalog.pg_namespace namespace ON namespace.oid = extension.extnamespace
  WHERE extension.extname = 'pgcrypto';
  IF v_extension_schema IS NULL THEN
    RAISE EXCEPTION 'The pgcrypto extension is required';
  END IF;
  EXECUTE pg_catalog.format('SELECT %I.digest($1, $2)', v_extension_schema)
    INTO v_digest USING p_value, p_algorithm;
  RETURN v_digest;
END;
$$;

CREATE OR REPLACE FUNCTION public.pgcrypto_random_bytes(p_length integer)
RETURNS bytea
LANGUAGE plpgsql
VOLATILE
STRICT
SET search_path = public
AS $$
DECLARE
  v_extension_schema text;
  v_bytes bytea;
BEGIN
  IF p_length < 1 OR p_length > 1024 THEN
    RAISE EXCEPTION 'Random byte length must be between 1 and 1024';
  END IF;
  SELECT namespace.nspname
  INTO v_extension_schema
  FROM pg_catalog.pg_extension extension
  JOIN pg_catalog.pg_namespace namespace ON namespace.oid = extension.extnamespace
  WHERE extension.extname = 'pgcrypto';
  IF v_extension_schema IS NULL THEN
    RAISE EXCEPTION 'The pgcrypto extension is required';
  END IF;
  EXECUTE pg_catalog.format('SELECT %I.gen_random_bytes($1)', v_extension_schema)
    INTO v_bytes USING p_length;
  RETURN v_bytes;
END;
$$;

REVOKE ALL ON FUNCTION public.pgcrypto_digest(text, text) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.pgcrypto_random_bytes(integer) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.pgcrypto_digest(text, text) TO service_role;
GRANT EXECUTE ON FUNCTION public.pgcrypto_random_bytes(integer) TO service_role;


-- Replayed from 20261126000000_multi_tenant_foundation.sql
create or replace function public.is_super_admin()
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select exists (
    select 1
    from public.platform_roles
    where user_id = auth.uid() and role = 'SUPER_ADMIN'
  );
$$;

-- Replayed from 20261126000000_multi_tenant_foundation.sql
create or replace function public.has_company_access(target_company_id uuid)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select public.is_super_admin() or exists (
    select 1
    from public.company_members
    where company_id = target_company_id
      and user_id = auth.uid()
      and is_active = true
  );
$$;

-- Replayed from 20261126000000_multi_tenant_foundation.sql
create or replace function public.has_company_role(target_company_id uuid, required_roles public.company_role[])
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select public.is_super_admin() or exists (
    select 1
    from public.company_members
    where company_id = target_company_id
      and user_id = auth.uid()
      and is_active = true
      and role = any(required_roles)
  );
$$;

-- Replayed from 20261126000000_multi_tenant_foundation.sql
create or replace function public.handle_new_user()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  insert into public.profiles (id, full_name, phone, avatar_url)
  values (
    new.id,
    coalesce(new.raw_user_meta_data ->> 'full_name', ''),
    new.raw_user_meta_data ->> 'phone',
    new.raw_user_meta_data ->> 'avatar_url'
  )
  on conflict (id) do nothing;
  return new;
end;
$$;

-- Replayed from 20261126000000_multi_tenant_foundation.sql
drop trigger if exists on_auth_user_created on auth.users;

-- Replayed from 20261126000000_multi_tenant_foundation.sql
DROP TRIGGER IF EXISTS on_auth_user_created ON auth.users;
create trigger on_auth_user_created
after insert on auth.users
for each row execute function public.handle_new_user();

-- Replayed from 20261126000000_multi_tenant_foundation.sql
create or replace function public.submit_company_application(
  p_company_name text,
  p_legal_name text,
  p_email text,
  p_phone text,
  p_address text,
  p_timezone text default 'Asia/Kolkata'
)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  v_id uuid;
begin
  if auth.uid() is null then
    raise exception 'Authentication required';
  end if;
  if length(trim(p_company_name)) < 2 then
    raise exception 'Company name is required';
  end if;
  if p_email !~* '^[^@\s]+@[^@\s]+\.[^@\s]+$' then
    raise exception 'Valid email is required';
  end if;

  insert into public.company_applications (
    applicant_id, company_name, legal_name, email, phone, address, timezone
  ) values (
    auth.uid(), trim(p_company_name), nullif(trim(p_legal_name), ''),
    lower(trim(p_email)), nullif(trim(p_phone), ''),
    nullif(trim(p_address), ''), coalesce(nullif(trim(p_timezone), ''), 'Asia/Kolkata')
  )
  returning id into v_id;

  insert into public.audit_logs (actor_id, action, entity_type, entity_id, after_state)
  values (auth.uid(), 'SUBMIT_COMPANY_APPLICATION', 'company_application', v_id,
          jsonb_build_object('company_name', p_company_name, 'status', 'PENDING'));
  return v_id;
end;
$$;

-- Replayed from 20261126000000_multi_tenant_foundation.sql
create or replace function public.review_company_application(
  p_application_id uuid,
  p_decision public.application_status,
  p_review_notes text default null
)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  v_application public.company_applications%rowtype;
  v_company_id uuid;
  v_plan_id uuid;
  v_slug_base text;
  v_slug text;
begin
  if not public.is_super_admin() then
    raise exception 'Only a super admin may review company applications';
  end if;
  if p_decision not in ('APPROVED','REJECTED') then
    raise exception 'Decision must be APPROVED or REJECTED';
  end if;

  select * into v_application
  from public.company_applications
  where id = p_application_id
  for update;

  if not found then raise exception 'Application not found'; end if;
  if v_application.status <> 'PENDING' then
    raise exception 'Application has already been reviewed';
  end if;

  if p_decision = 'REJECTED' then
    update public.company_applications
    set status = 'REJECTED', review_notes = p_review_notes,
        reviewed_by = auth.uid(), reviewed_at = now()
    where id = p_application_id;
  else
    v_company_id := gen_random_uuid();
    v_slug_base := regexp_replace(lower(v_application.company_name), '[^a-z0-9]+', '-', 'g');
    v_slug_base := trim(both '-' from v_slug_base);
    v_slug := v_slug_base || '-' || substr(v_company_id::text, 1, 8);

    insert into public.companies (
      id, name, legal_name, slug, email, phone, address, timezone, status
    ) values (
      v_company_id,
      v_application.company_name,
      v_application.legal_name,
      v_slug,
      v_application.email,
      v_application.phone,
      v_application.address,
      v_application.timezone,
      'ACTIVE'
    );

    insert into public.company_members (company_id, user_id, role)
    values (v_company_id, v_application.applicant_id, 'COMPANY_ADMIN');

    insert into public.company_settings (company_id, brand_name, timezone)
    values (v_company_id, v_application.company_name, v_application.timezone);

    select id into v_plan_id
    from public.subscription_plans
    where is_active = true
    order by trial_days desc, created_at
    limit 1;

    if v_plan_id is not null then
      insert into public.subscriptions (
        company_id, plan_id, status, start_at, end_at, trial_end_at
      )
      select v_company_id, v_plan_id, 'TRIAL', now(),
             now() + make_interval(days => trial_days),
             now() + make_interval(days => trial_days)
      from public.subscription_plans where id = v_plan_id;
    end if;

    update public.company_applications
    set status = 'APPROVED', review_notes = p_review_notes,
        reviewed_by = auth.uid(), reviewed_at = now()
    where id = p_application_id;
  end if;

  insert into public.audit_logs (
    company_id, actor_id, action, entity_type, entity_id,
    before_state, after_state
  ) values (
    v_company_id, auth.uid(), 'REVIEW_COMPANY_APPLICATION',
    'company_application', p_application_id,
    jsonb_build_object('status', v_application.status),
    jsonb_build_object('status', p_decision, 'company_id', v_company_id)
  );

  return coalesce(v_company_id, p_application_id);
end;
$$;

-- Replayed from 20261126000000_multi_tenant_foundation.sql
alter table public.profiles enable row level security;

-- Replayed from 20261126000000_multi_tenant_foundation.sql
alter table public.platform_roles enable row level security;

-- Replayed from 20261126000000_multi_tenant_foundation.sql
alter table public.companies enable row level security;

-- Replayed from 20261126000000_multi_tenant_foundation.sql
alter table public.company_applications enable row level security;

-- Replayed from 20261126000000_multi_tenant_foundation.sql
alter table public.company_members enable row level security;

-- Replayed from 20261126000000_multi_tenant_foundation.sql
alter table public.company_branches enable row level security;

-- Replayed from 20261126000000_multi_tenant_foundation.sql
alter table public.departments enable row level security;

-- Replayed from 20261126000000_multi_tenant_foundation.sql
alter table public.designations enable row level security;

-- Replayed from 20261126000000_multi_tenant_foundation.sql
alter table public.employees enable row level security;

-- Replayed from 20261126000000_multi_tenant_foundation.sql
alter table public.subscription_plans enable row level security;

-- Replayed from 20261126000000_multi_tenant_foundation.sql
alter table public.subscriptions enable row level security;

-- Replayed from 20261126000000_multi_tenant_foundation.sql
alter table public.payments enable row level security;

-- Replayed from 20261126000000_multi_tenant_foundation.sql
alter table public.shifts enable row level security;

-- Replayed from 20261126000000_multi_tenant_foundation.sql
alter table public.employee_shifts enable row level security;

-- Replayed from 20261126000000_multi_tenant_foundation.sql
alter table public.attendance_records enable row level security;

-- Replayed from 20261126000000_multi_tenant_foundation.sql
alter table public.attendance_events enable row level security;

-- Replayed from 20261126000000_multi_tenant_foundation.sql
alter table public.attendance_breaks enable row level security;

-- Replayed from 20261126000000_multi_tenant_foundation.sql
alter table public.attendance_photos enable row level security;

-- Replayed from 20261126000000_multi_tenant_foundation.sql
alter table public.attendance_verifications enable row level security;

-- Replayed from 20261126000000_multi_tenant_foundation.sql
alter table public.geofences enable row level security;

-- Replayed from 20261126000000_multi_tenant_foundation.sql
alter table public.qr_tokens enable row level security;

-- Replayed from 20261126000000_multi_tenant_foundation.sql
alter table public.leave_types enable row level security;

-- Replayed from 20261126000000_multi_tenant_foundation.sql
alter table public.leave_balances enable row level security;

-- Replayed from 20261126000000_multi_tenant_foundation.sql
alter table public.leave_requests enable row level security;

-- Replayed from 20261126000000_multi_tenant_foundation.sql
alter table public.leave_approvals enable row level security;

-- Replayed from 20261126000000_multi_tenant_foundation.sql
alter table public.company_holidays enable row level security;

-- Replayed from 20261126000000_multi_tenant_foundation.sql
alter table public.salary_structures enable row level security;

-- Replayed from 20261126000000_multi_tenant_foundation.sql
alter table public.salary_components enable row level security;

-- Replayed from 20261126000000_multi_tenant_foundation.sql
alter table public.payroll_periods enable row level security;

-- Replayed from 20261126000000_multi_tenant_foundation.sql
alter table public.payroll_records enable row level security;

-- Replayed from 20261126000000_multi_tenant_foundation.sql
alter table public.payroll_adjustments enable row level security;

-- Replayed from 20261126000000_multi_tenant_foundation.sql
alter table public.payslips enable row level security;

-- Replayed from 20261126000000_multi_tenant_foundation.sql
alter table public.salary_payments enable row level security;

-- Replayed from 20261126000000_multi_tenant_foundation.sql
alter table public.notifications enable row level security;

-- Replayed from 20261126000000_multi_tenant_foundation.sql
alter table public.audit_logs enable row level security;

-- Replayed from 20261126000000_multi_tenant_foundation.sql
alter table public.user_devices enable row level security;

-- Replayed from 20261126000000_multi_tenant_foundation.sql
alter table public.company_settings enable row level security;

-- Replayed from 20261126000000_multi_tenant_foundation.sql
alter table public.profiles force row level security;

-- Replayed from 20261126000000_multi_tenant_foundation.sql
alter table public.platform_roles force row level security;

-- Replayed from 20261126000000_multi_tenant_foundation.sql
alter table public.companies force row level security;

-- Replayed from 20261126000000_multi_tenant_foundation.sql
alter table public.company_applications force row level security;

-- Replayed from 20261126000000_multi_tenant_foundation.sql
alter table public.company_members force row level security;

-- Replayed from 20261126000000_multi_tenant_foundation.sql
alter table public.company_branches force row level security;

-- Replayed from 20261126000000_multi_tenant_foundation.sql
alter table public.departments force row level security;

-- Replayed from 20261126000000_multi_tenant_foundation.sql
alter table public.designations force row level security;

-- Replayed from 20261126000000_multi_tenant_foundation.sql
alter table public.employees force row level security;

-- Replayed from 20261126000000_multi_tenant_foundation.sql
alter table public.subscription_plans force row level security;

-- Replayed from 20261126000000_multi_tenant_foundation.sql
alter table public.subscriptions force row level security;

-- Replayed from 20261126000000_multi_tenant_foundation.sql
alter table public.payments force row level security;

-- Replayed from 20261126000000_multi_tenant_foundation.sql
alter table public.shifts force row level security;

-- Replayed from 20261126000000_multi_tenant_foundation.sql
alter table public.employee_shifts force row level security;

-- Replayed from 20261126000000_multi_tenant_foundation.sql
alter table public.attendance_records force row level security;

-- Replayed from 20261126000000_multi_tenant_foundation.sql
alter table public.attendance_events force row level security;

-- Replayed from 20261126000000_multi_tenant_foundation.sql
alter table public.attendance_breaks force row level security;

-- Replayed from 20261126000000_multi_tenant_foundation.sql
alter table public.attendance_photos force row level security;

-- Replayed from 20261126000000_multi_tenant_foundation.sql
alter table public.attendance_verifications force row level security;

-- Replayed from 20261126000000_multi_tenant_foundation.sql
alter table public.geofences force row level security;

-- Replayed from 20261126000000_multi_tenant_foundation.sql
alter table public.qr_tokens force row level security;

-- Replayed from 20261126000000_multi_tenant_foundation.sql
alter table public.leave_types force row level security;

-- Replayed from 20261126000000_multi_tenant_foundation.sql
alter table public.leave_balances force row level security;

-- Replayed from 20261126000000_multi_tenant_foundation.sql
alter table public.leave_requests force row level security;

-- Replayed from 20261126000000_multi_tenant_foundation.sql
alter table public.leave_approvals force row level security;

-- Replayed from 20261126000000_multi_tenant_foundation.sql
alter table public.company_holidays force row level security;

-- Replayed from 20261126000000_multi_tenant_foundation.sql
alter table public.salary_structures force row level security;

-- Replayed from 20261126000000_multi_tenant_foundation.sql
alter table public.salary_components force row level security;

-- Replayed from 20261126000000_multi_tenant_foundation.sql
alter table public.payroll_periods force row level security;

-- Replayed from 20261126000000_multi_tenant_foundation.sql
alter table public.payroll_records force row level security;

-- Replayed from 20261126000000_multi_tenant_foundation.sql
alter table public.payroll_adjustments force row level security;

-- Replayed from 20261126000000_multi_tenant_foundation.sql
alter table public.payslips force row level security;

-- Replayed from 20261126000000_multi_tenant_foundation.sql
alter table public.salary_payments force row level security;

-- Replayed from 20261126000000_multi_tenant_foundation.sql
alter table public.notifications force row level security;

-- Replayed from 20261126000000_multi_tenant_foundation.sql
alter table public.audit_logs force row level security;

-- Replayed from 20261126000000_multi_tenant_foundation.sql
alter table public.user_devices force row level security;

-- Replayed from 20261126000000_multi_tenant_foundation.sql
alter table public.company_settings force row level security;

-- Replayed from 20261126000000_multi_tenant_foundation.sql
revoke all on public.platform_roles from anon, authenticated;

-- Replayed from 20261126000000_multi_tenant_foundation.sql
revoke insert, update, delete on public.companies from authenticated;

-- Replayed from 20261126000000_multi_tenant_foundation.sql
DROP POLICY IF EXISTS profiles_select_own ON public.profiles;
create policy profiles_select_own on public.profiles
for select to authenticated using (id = auth.uid() or public.is_super_admin());

-- Replayed from 20261126000000_multi_tenant_foundation.sql
DROP POLICY IF EXISTS profiles_update_own ON public.profiles;
create policy profiles_update_own on public.profiles
for update to authenticated using (id = auth.uid()) with check (id = auth.uid());

-- Replayed from 20261126000000_multi_tenant_foundation.sql
DROP POLICY IF EXISTS platform_roles_select_own ON public.platform_roles;
create policy platform_roles_select_own on public.platform_roles
for select to authenticated using (user_id = auth.uid() or public.is_super_admin());

-- Replayed from 20261126000000_multi_tenant_foundation.sql
DROP POLICY IF EXISTS company_applications_select_owner_or_super_admin ON public.company_applications;
create policy company_applications_select_owner_or_super_admin on public.company_applications
for select to authenticated using (
  applicant_id = auth.uid() or public.is_super_admin()
);

-- Replayed from 20261126000000_multi_tenant_foundation.sql
DROP POLICY IF EXISTS company_applications_insert_owner ON public.company_applications;
create policy company_applications_insert_owner on public.company_applications
for insert to authenticated with check (
  applicant_id = auth.uid()
  and status = 'PENDING'
  and reviewed_by is null
  and reviewed_at is null
);

-- Replayed from 20261126000000_multi_tenant_foundation.sql
DROP POLICY IF EXISTS companies_select_members_or_super_admin ON public.companies;
create policy companies_select_members_or_super_admin on public.companies
for select to authenticated using (public.has_company_access(id));

-- Replayed from 20261126000000_multi_tenant_foundation.sql
DROP POLICY IF EXISTS companies_update_super_admin ON public.companies;
create policy companies_update_super_admin on public.companies
for update to authenticated using (public.is_super_admin())
with check (public.is_super_admin());

-- Replayed from 20261126000000_multi_tenant_foundation.sql
DROP POLICY IF EXISTS company_members_select ON public.company_members;
create policy company_members_select on public.company_members
for select to authenticated using (
  user_id = auth.uid()
  or public.has_company_role(company_id, array['COMPANY_ADMIN']::public.company_role[])
  or public.is_super_admin()
);

-- Replayed from 20261126000000_multi_tenant_foundation.sql
DROP POLICY IF EXISTS company_settings_select ON public.company_settings;
create policy company_settings_select on public.company_settings
for select to authenticated using (public.has_company_access(company_id));

-- Replayed from 20261126000000_multi_tenant_foundation.sql
DROP POLICY IF EXISTS company_settings_update_admin ON public.company_settings;
create policy company_settings_update_admin on public.company_settings
for update to authenticated using (
  public.has_company_role(company_id, array['COMPANY_ADMIN']::public.company_role[])
) with check (
  public.has_company_role(company_id, array['COMPANY_ADMIN']::public.company_role[])
);

-- Replayed from 20261126000000_multi_tenant_foundation.sql
DROP POLICY IF EXISTS subscription_plans_select ON public.subscription_plans;
create policy subscription_plans_select on public.subscription_plans
for select to authenticated using (is_active = true or public.is_super_admin());

-- Replayed from 20261126000000_multi_tenant_foundation.sql
DROP POLICY IF EXISTS notifications_select_own ON public.notifications;
create policy notifications_select_own on public.notifications
for select to authenticated using (
  user_id = auth.uid()
  or public.is_super_admin()
);

-- Replayed from 20261126000000_multi_tenant_foundation.sql
DROP POLICY IF EXISTS notifications_update_own ON public.notifications;
create policy notifications_update_own on public.notifications
for update to authenticated using (user_id = auth.uid())
with check (user_id = auth.uid());

-- Replayed from 20261126000000_multi_tenant_foundation.sql
DROP POLICY IF EXISTS user_devices_select_own ON public.user_devices;
create policy user_devices_select_own on public.user_devices
for select to authenticated using (user_id = auth.uid());

-- Replayed from 20261126000000_multi_tenant_foundation.sql
DROP POLICY IF EXISTS user_devices_insert_own ON public.user_devices;
create policy user_devices_insert_own on public.user_devices
for insert to authenticated with check (user_id = auth.uid());

-- Replayed from 20261126000000_multi_tenant_foundation.sql
DROP POLICY IF EXISTS user_devices_update_own ON public.user_devices;
create policy user_devices_update_own on public.user_devices
for update to authenticated using (user_id = auth.uid())
with check (user_id = auth.uid());

-- Replayed from 20261126000000_multi_tenant_foundation.sql
DROP POLICY IF EXISTS user_devices_delete_own ON public.user_devices;
create policy user_devices_delete_own on public.user_devices
for delete to authenticated using (user_id = auth.uid());

-- Replayed from 20261126000000_multi_tenant_foundation.sql
DROP POLICY IF EXISTS audit_logs_select ON public.audit_logs;
create policy audit_logs_select on public.audit_logs
for select to authenticated using (
  public.is_super_admin()
  or (company_id is not null and public.has_company_role(
    company_id, array['COMPANY_ADMIN']::public.company_role[]
  ))
);

-- Replayed from 20261126000000_multi_tenant_foundation.sql
revoke all on table public.company_applications from anon;

-- Replayed from 20261126000000_multi_tenant_foundation.sql
revoke update, delete on table public.company_applications from authenticated;

-- Replayed from 20261126000100_auth_role_context.sql
create or replace function public.get_my_authorization_context()
returns jsonb
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  v_user_id uuid := auth.uid();
  v_is_super_admin boolean;
  v_memberships jsonb;
begin
  if v_user_id is null then
    return jsonb_build_object(
      'authenticated', false,
      'is_super_admin', false,
      'memberships', '[]'::jsonb
    );
  end if;

  v_is_super_admin := public.is_super_admin();

  select coalesce(jsonb_agg(jsonb_build_object(
    'company_id', cm.company_id,
    'role', cm.role,
    'is_active', cm.is_active,
    'company_name', c.name,
    'company_status', c.status,
    'timezone', c.timezone
  ) order by cm.joined_at), '[]'::jsonb)
  into v_memberships
  from public.company_members cm
  join public.companies c on c.id = cm.company_id
  where cm.user_id = v_user_id
    and cm.is_active = true;

  return jsonb_build_object(
    'authenticated', true,
    'is_super_admin', v_is_super_admin,
    'memberships', v_memberships
  );
end;
$$;

-- Replayed from 20261126000100_auth_role_context.sql
revoke all on function public.get_my_authorization_context() from public, anon;

-- Replayed from 20261126000100_auth_role_context.sql
grant execute on function public.get_my_authorization_context() to authenticated;

-- Replayed from 20261126000100_auth_role_context.sql
create or replace function public.update_my_profile(
  p_full_name text,
  p_phone text default null,
  p_avatar_url text default null
)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  v_user_id uuid := auth.uid();
begin
  if v_user_id is null then
    raise exception 'Authentication required';
  end if;
  if length(trim(p_full_name)) < 2 then
    raise exception 'Full name is required';
  end if;

  update public.profiles
  set full_name = trim(p_full_name),
      phone = nullif(trim(p_phone), ''),
      avatar_url = nullif(trim(p_avatar_url), ''),
      updated_at = now()
  where id = v_user_id;

  return v_user_id;
end;
$$;

-- Replayed from 20261126000100_auth_role_context.sql
revoke all on function public.update_my_profile(text, text, text) from public, anon;

-- Replayed from 20261126000100_auth_role_context.sql
grant execute on function public.update_my_profile(text, text, text) to authenticated;

-- Replayed from 20261126000200_company_application_hardening.sql
create or replace function public.submit_company_application(
  p_company_name text,
  p_legal_name text,
  p_email text,
  p_phone text,
  p_address text,
  p_timezone text default 'Asia/Kolkata'
)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  v_id uuid;
begin
  if auth.uid() is null then
    raise exception 'Authentication required';
  end if;
  if length(trim(p_company_name)) < 2 then
    raise exception 'Company name is required';
  end if;
  if p_email !~* '^[^@\s]+@[^@\s]+\.[^@\s]+$' then
    raise exception 'Valid email is required';
  end if;
  if exists (
    select 1
    from public.company_applications
    where applicant_id = auth.uid() and status = 'PENDING'
  ) then
    raise exception 'You already have a pending company application';
  end if;

  insert into public.company_applications (
    applicant_id, company_name, legal_name, email, phone, address, timezone
  ) values (
    auth.uid(), trim(p_company_name), nullif(trim(p_legal_name), ''),
    lower(trim(p_email)), nullif(trim(p_phone), ''),
    nullif(trim(p_address), ''), coalesce(nullif(trim(p_timezone), ''), 'Asia/Kolkata')
  )
  returning id into v_id;

  insert into public.audit_logs (actor_id, action, entity_type, entity_id, after_state)
  values (
    auth.uid(), 'SUBMIT_COMPANY_APPLICATION', 'company_application', v_id,
    jsonb_build_object('company_name', p_company_name, 'status', 'PENDING')
  );
  return v_id;
end;
$$;

-- Replayed from 20261126000200_company_application_hardening.sql
revoke all on function public.submit_company_application(text, text, text, text, text, text) from public, anon;

-- Replayed from 20261126000200_company_application_hardening.sql
grant execute on function public.submit_company_application(text, text, text, text, text, text) to authenticated;

-- Replayed from 20261126000200_company_application_hardening.sql
revoke all on function public.review_company_application(uuid, public.application_status, text) from public, anon;

-- Replayed from 20261126000200_company_application_hardening.sql
grant execute on function public.review_company_application(uuid, public.application_status, text) to authenticated;

-- Replayed from 20261126000200_company_application_hardening.sql
grant select on table public.company_applications to authenticated;

-- Replayed from 20261126000300_employee_organization_hardening.sql
create or replace function public.validate_employee_tenant_relations()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if new.branch_id is not null and not exists (
    select 1 from public.company_branches
    where id = new.branch_id and company_id = new.company_id
  ) then
    raise exception 'Branch must belong to the employee company';
  end if;
  if new.department_id is not null and not exists (
    select 1 from public.departments
    where id = new.department_id and company_id = new.company_id
  ) then
    raise exception 'Department must belong to the employee company';
  end if;
  if new.designation_id is not null and not exists (
    select 1 from public.designations
    where id = new.designation_id and company_id = new.company_id
  ) then
    raise exception 'Designation must belong to the employee company';
  end if;
  if length(trim(new.employee_code)) < 1 then
    raise exception 'Employee code is required';
  end if;
  if length(trim(new.full_name)) < 2 then
    raise exception 'Employee full name is required';
  end if;
  return new;
end;
$$;

-- Replayed from 20261126000300_employee_organization_hardening.sql
drop trigger if exists employees_validate_tenant_relations on public.employees;

-- Replayed from 20261126000300_employee_organization_hardening.sql
DROP TRIGGER IF EXISTS employees_validate_tenant_relations ON public.employees;
create trigger employees_validate_tenant_relations
before insert or update on public.employees
for each row execute function public.validate_employee_tenant_relations();

-- Replayed from 20261126000300_employee_organization_hardening.sql
create or replace function public.validate_department_branch_tenant()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if new.branch_id is not null and not exists (
    select 1 from public.company_branches
    where id = new.branch_id and company_id = new.company_id
  ) then
    raise exception 'Department branch must belong to the department company';
  end if;
  return new;
end;
$$;

-- Replayed from 20261126000300_employee_organization_hardening.sql
drop trigger if exists departments_validate_branch_tenant on public.departments;

-- Replayed from 20261126000300_employee_organization_hardening.sql
DROP TRIGGER IF EXISTS departments_validate_branch_tenant ON public.departments;
create trigger departments_validate_branch_tenant
before insert or update on public.departments
for each row execute function public.validate_department_branch_tenant();

-- Replayed from 20261126000400_secure_attendance_rpc.sql
create or replace function public.record_attendance_event(
  p_company_id uuid,
  p_event_type text,
  p_idempotency_key text,
  p_latitude double precision default null,
  p_longitude double precision default null,
  p_qr_token text default null
)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  v_employee public.employees%rowtype;
  v_record public.attendance_records%rowtype;
  v_event_id uuid;
  v_today date := (now() at time zone coalesce((
    select timezone from public.company_settings where company_id = p_company_id
  ), 'Asia/Kolkata'))::date;
  v_inside_geofence boolean := false;
  v_remote_allowed boolean := false;
  v_qr_valid boolean := false;
  v_attendance_status public.attendance_status;
begin
  if auth.uid() is null then raise exception 'Authentication required'; end if;
  if p_event_type not in ('CHECK_IN','CHECK_OUT','BREAK_START','BREAK_END') then
    raise exception 'Unsupported attendance event';
  end if;
  if p_idempotency_key is null or length(trim(p_idempotency_key)) < 16 then
    raise exception 'A valid idempotency key is required';
  end if;

  if not public.has_company_access(p_company_id) then
    raise exception 'No access to company';
  end if;

  select *
  into v_employee
  from public.employees
  where company_id = p_company_id
    and user_id = auth.uid()
  limit 1;

  if not found then raise exception 'No employee profile is linked to this account'; end if;

  select remote_attendance_enabled
  into v_remote_allowed
  from public.company_settings
  where company_id = p_company_id;

  if p_latitude is not null and p_longitude is not null then
    select exists (
      select 1
      from public.geofences g
      where g.company_id = p_company_id
        and g.is_active
        and 6371000 * 2 * asin(
          sqrt(
            sin(radians(p_latitude - g.latitude) / 2)^2 +
            cos(radians(g.latitude)) * cos(radians(p_latitude)) *
            sin(radians(p_longitude - g.longitude) / 2)^2
          )
        ) <= g.radius_meters
    ) into v_inside_geofence;
  end if;

  if p_qr_token is not null then
    select exists (
      select 1
      from public.qr_tokens
      where company_id = p_company_id
        and token_hash = encode(public.pgcrypto_digest(trim(p_qr_token), 'sha256'), 'hex')
        and expires_at > now()
        and used_at is null
    ) into v_qr_valid;

    if v_qr_valid then
      update public.qr_tokens
      set used_at = now()
      where company_id = p_company_id
        and token_hash = encode(public.pgcrypto_digest(trim(p_qr_token), 'sha256'), 'hex')
        and used_at is null;
    end if;
  end if;

  if p_event_type = 'CHECK_IN' or p_event_type = 'CHECK_OUT' then
    insert into public.attendance_records (
      company_id, employee_id, attendance_date, status,
      check_in_at, check_out_at,
      check_in_lat, check_in_lng, check_out_lat, check_out_lng,
      verified, verification_status, idempotency_key, sync_status
    )
    values (
      p_company_id, v_employee.id, v_today,
      'PRESENT',
      case when p_event_type = 'CHECK_IN' then now() else null end,
      case when p_event_type = 'CHECK_OUT' then now() else null end,
      case when p_event_type = 'CHECK_IN' then p_latitude else null end,
      case when p_event_type = 'CHECK_IN' then p_longitude else null end,
      case when p_event_type = 'CHECK_OUT' then p_latitude else null end,
      case when p_event_type = 'CHECK_OUT' then p_longitude else null end,
      false, 'UNAVAILABLE', p_idempotency_key, 'SYNCED'
    )
    on conflict (company_id, employee_id, attendance_date)
    do update set
      check_in_at = coalesce(attendance_records.check_in_at,
        case when p_event_type = 'CHECK_IN' then now() else null end),
      check_out_at = coalesce(attendance_records.check_out_at,
        case when p_event_type = 'CHECK_OUT' then now() else null end),
      check_in_lat = coalesce(attendance_records.check_in_lat,
        case when p_event_type = 'CHECK_IN' then p_latitude else null end),
      check_in_lng = coalesce(attendance_records.check_in_lng,
        case when p_event_type = 'CHECK_IN' then p_longitude else null end),
      check_out_lat = coalesce(attendance_records.check_out_lat,
        case when p_event_type = 'CHECK_OUT' then p_latitude else null end),
      check_out_lng = coalesce(attendance_records.check_out_lng,
        case when p_event_type = 'CHECK_OUT' then p_longitude else null end),
      sync_status = 'SYNCED',
      updated_at = now()
    returning * into v_record;
  else
    select *
    into v_record
    from public.attendance_records
    where company_id = p_company_id
      and employee_id = v_employee.id
      and attendance_date = v_today;
  end if;

  insert into public.attendance_events (
    company_id, employee_id, event_type, occurred_at,
    latitude, longitude, idempotency_key,
    payload, sync_status
  )
  values (
    p_company_id, v_employee.id, p_event_type, now(),
    p_latitude, p_longitude, p_idempotency_key,
    jsonb_build_object(
      'inside_geofence', v_inside_geofence,
      'remote_allowed', v_remote_allowed,
      'qr_valid', v_qr_valid
    ),
    'SYNCED'
  )
  on conflict (company_id, idempotency_key) do nothing
  returning id into v_event_id;

  if p_event_type = 'BREAK_START' and v_record.id is not null then
    insert into public.attendance_breaks (
      company_id, attendance_record_id, started_at
    ) values (p_company_id, v_record.id, now());
  elsif p_event_type = 'BREAK_END' and v_record.id is not null then
    update public.attendance_breaks
    set ended_at = now()
    where attendance_record_id = v_record.id
      and ended_at is null
      and id = (
        select id
        from public.attendance_breaks
        where attendance_record_id = v_record.id
          and ended_at is null
        order by started_at desc
        limit 1
      );
  end if;

  if v_event_id is null then
    select id into v_event_id
    from public.attendance_events
    where company_id = p_company_id and idempotency_key = p_idempotency_key;
  end if;
  return v_event_id;
end;
$$;

-- Replayed from 20261126000400_secure_attendance_rpc.sql
revoke all on function public.record_attendance_event(uuid, text, text, double precision, double precision, text) from public, anon;

-- Replayed from 20261126000400_secure_attendance_rpc.sql
grant execute on function public.record_attendance_event(uuid, text, text, double precision, double precision, text) to authenticated;

-- Replayed from 20261126000500_biometric_verification_hardening.sql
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

-- Replayed from 20261126000500_biometric_verification_hardening.sql
revoke all on function public.record_attendance_biometric(uuid, uuid, text, boolean) from public, anon;

-- Replayed from 20261126000500_biometric_verification_hardening.sql
grant execute on function public.record_attendance_biometric(uuid, uuid, text, boolean) to authenticated;

-- Replayed from 20261126000500_biometric_verification_hardening.sql
DROP POLICY IF EXISTS attendance_verifications_owner_select ON public.attendance_verifications;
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

-- Replayed from 20261126000500_biometric_verification_hardening.sql
DROP POLICY IF EXISTS attendance_photos_owner_select ON public.attendance_photos;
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

-- Replayed from 20261126000600_shift_leave_hardening.sql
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

-- Replayed from 20261126000600_shift_leave_hardening.sql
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

-- Replayed from 20261126000600_shift_leave_hardening.sql
revoke all on function public.submit_leave_request(uuid, uuid, date, date, text) from public, anon;

-- Replayed from 20261126000600_shift_leave_hardening.sql
grant execute on function public.submit_leave_request(uuid, uuid, date, date, text) to authenticated;

-- Replayed from 20261126000600_shift_leave_hardening.sql
revoke all on function public.decide_leave_request(uuid, public.leave_status, text) from public, anon;

-- Replayed from 20261126000600_shift_leave_hardening.sql
grant execute on function public.decide_leave_request(uuid, public.leave_status, text) to authenticated;

-- Replayed from 20261126000700_payroll_hardening.sql
create or replace function public.create_payroll_period(
  p_company_id uuid,
  p_period_start date,
  p_period_end date
)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  v_period_id uuid;
begin
  if auth.uid() is null then raise exception 'Authentication required'; end if;
  if not public.has_company_role(p_company_id, array['COMPANY_ADMIN']::public.company_role[]) then
    raise exception 'Company admin permission required';
  end if;
  if p_period_end < p_period_start then
    raise exception 'Period end cannot precede period start';
  end if;
  if exists (
    select 1 from public.payroll_periods
    where company_id = p_company_id
      and period_start = p_period_start
      and period_end = p_period_end
  ) then
    raise exception 'Payroll period already exists';
  end if;

  insert into public.payroll_periods (
    company_id, period_start, period_end, status
  ) values (
    p_company_id, p_period_start, p_period_end, 'DRAFT'
  ) returning id into v_period_id;

  insert into public.audit_logs (
    company_id, actor_id, action, entity_type, entity_id, after_state
  ) values (
    p_company_id, auth.uid(), 'CREATE_PAYROLL_PERIOD', 'payroll_period', v_period_id,
    jsonb_build_object('period_start', p_period_start, 'period_end', p_period_end, 'status', 'DRAFT')
  );
  return v_period_id;
end;
$$;

-- Replayed from 20261126000700_payroll_hardening.sql
create or replace function public.calculate_payroll(
  p_company_id uuid,
  p_payroll_period_id uuid
)
returns integer
language plpgsql
security definer
set search_path = public
as $$
declare
  v_period public.payroll_periods%rowtype;
  v_employee record;
  v_structure public.salary_structures%rowtype;
  v_present_days integer;
  v_working_days integer;
  v_allowances integer;
  v_deductions integer;
  v_gross integer;
  v_net integer;
  v_count integer := 0;
begin
  if auth.uid() is null then raise exception 'Authentication required'; end if;
  if not public.has_company_role(p_company_id, array['COMPANY_ADMIN']::public.company_role[]) then
    raise exception 'Company admin permission required';
  end if;

  select * into v_period
  from public.payroll_periods
  where id = p_payroll_period_id
    and company_id = p_company_id
  for update;
  if not found then raise exception 'Payroll period not found'; end if;
  if v_period.status = 'LOCKED' then raise exception 'Payroll period is locked'; end if;

  delete from public.payroll_records
  where company_id = p_company_id
    and payroll_period_id = p_payroll_period_id;

  for v_employee in
    select id, employee_code, full_name
    from public.employees
    where company_id = p_company_id
      and employment_status = 'ACTIVE'
  loop
    select * into v_structure
    from public.salary_structures
    where company_id = p_company_id
      and employee_id = v_employee.id
      and effective_from <= v_period.period_end
      and (effective_to is null or effective_to >= v_period.period_start)
    order by effective_from desc
    limit 1;

    if found then
      v_working_days := greatest(v_period.period_end - v_period.period_start + 1, 1);
      select count(*)
      into v_present_days
      from public.attendance_records
      where company_id = p_company_id
        and employee_id = v_employee.id
        and attendance_date between v_period.period_start and v_period.period_end
        and status in ('PRESENT','LATE','EARLY_DEPARTURE');

      select coalesce(sum(
        case component_type
          when 'ALLOWANCE' then
            case when percentage is not null
              then round(v_structure.base_amount_minor * percentage / 100)
              else amount_minor
            end
          else 0
        end
      ), 0)
      into v_allowances
      from public.salary_components
      where company_id = p_company_id
        and salary_structure_id = v_structure.id;

      select coalesce(sum(
        case component_type
          when 'DEDUCTION' then
            case when percentage is not null
              then round(v_structure.base_amount_minor * percentage / 100)
              else amount_minor
            end
          else 0
        end
      ), 0)
      into v_deductions
      from public.salary_components
      where company_id = p_company_id
        and salary_structure_id = v_structure.id;

      v_gross := round(v_structure.base_amount_minor * v_present_days::numeric / v_working_days::numeric)
        + v_allowances;
      v_net := greatest(v_gross - v_deductions, 0);

      insert into public.payroll_records (
        company_id, payroll_period_id, employee_id,
        gross_amount_minor, deductions_minor, net_amount_minor,
        overtime_amount_minor, calculation_snapshot
      ) values (
        p_company_id, p_payroll_period_id, v_employee.id,
        v_gross, v_deductions, v_net, 0,
        jsonb_build_object(
          'base_amount_minor', v_structure.base_amount_minor,
          'present_days', v_present_days,
          'calendar_working_days', v_working_days,
          'allowances_minor', v_allowances,
          'deductions_minor', v_deductions,
          'employee_code', v_employee.employee_code,
          'calculated_at', now()
        )
      );
      v_count := v_count + 1;
    end if;
  end loop;

  update public.payroll_periods
  set status = 'CALCULATED', updated_at = now()
  where id = p_payroll_period_id;

  insert into public.audit_logs (
    company_id, actor_id, action, entity_type, entity_id, after_state
  ) values (
    p_company_id, auth.uid(), 'CALCULATE_PAYROLL', 'payroll_period', p_payroll_period_id,
    jsonb_build_object('status', 'CALCULATED', 'record_count', v_count)
  );
  return v_count;
end;
$$;

-- Replayed from 20261126000700_payroll_hardening.sql
create or replace function public.lock_payroll_period(
  p_company_id uuid,
  p_payroll_period_id uuid
)
returns boolean
language plpgsql
security definer
set search_path = public
as $$
begin
  if auth.uid() is null then raise exception 'Authentication required'; end if;
  if not public.has_company_role(p_company_id, array['COMPANY_ADMIN']::public.company_role[]) then
    raise exception 'Company admin permission required';
  end if;
  update public.payroll_periods
  set status = 'LOCKED', locked_at = now(), locked_by = auth.uid(), updated_at = now()
  where id = p_payroll_period_id
    and company_id = p_company_id
    and status in ('CALCULATED','DRAFT');
  if not found then raise exception 'Payroll period cannot be locked'; end if;
  insert into public.audit_logs (
    company_id, actor_id, action, entity_type, entity_id, after_state
  ) values (
    p_company_id, auth.uid(), 'LOCK_PAYROLL_PERIOD', 'payroll_period', p_payroll_period_id,
    jsonb_build_object('status', 'LOCKED')
  );
  return true;
end;
$$;

-- Replayed from 20261126000700_payroll_hardening.sql
revoke all on function public.create_payroll_period(uuid, date, date) from public, anon;

-- Replayed from 20261126000700_payroll_hardening.sql
grant execute on function public.create_payroll_period(uuid, date, date) to authenticated;

-- Replayed from 20261126000700_payroll_hardening.sql
revoke all on function public.calculate_payroll(uuid, uuid) from public, anon;

-- Replayed from 20261126000700_payroll_hardening.sql
grant execute on function public.calculate_payroll(uuid, uuid) to authenticated;

-- Replayed from 20261126000700_payroll_hardening.sql
revoke all on function public.lock_payroll_period(uuid, uuid) from public, anon;

-- Replayed from 20261126000700_payroll_hardening.sql
grant execute on function public.lock_payroll_period(uuid, uuid) to authenticated;

-- Replayed from 20261126000800_subscription_white_label_hardening.sql
create or replace function public.get_company_usage(p_company_id uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  v_employee_count integer;
  v_employee_limit integer;
  v_subscription record;
begin
  if not public.has_company_access(p_company_id) then
    raise exception 'No access to company';
  end if;

  select count(*) into v_employee_count
  from public.employees
  where company_id = p_company_id
    and employment_status = 'ACTIVE';

  select s.status, s.end_at, s.trial_end_at, p.employee_limit, p.name
  into v_subscription
  from public.subscriptions s
  join public.subscription_plans p on p.id = s.plan_id
  where s.company_id = p_company_id
  order by s.created_at desc
  limit 1;

  v_employee_limit := v_subscription.employee_limit;

  return jsonb_build_object(
    'active_employees', v_employee_count,
    'employee_limit', v_employee_limit,
    'employee_limit_reached',
      v_employee_limit is not null and v_employee_count >= v_employee_limit,
    'subscription_status', v_subscription.status,
    'subscription_end_at', v_subscription.end_at,
    'trial_end_at', v_subscription.trial_end_at,
    'plan_name', v_subscription.name
  );
end;
$$;

-- Replayed from 20261126000800_subscription_white_label_hardening.sql
create or replace function public.change_company_subscription(
  p_company_id uuid,
  p_plan_id uuid
)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  v_plan public.subscription_plans%rowtype;
  v_subscription_id uuid;
begin
  if not public.has_company_role(p_company_id, array['COMPANY_ADMIN']::public.company_role[]) then
    raise exception 'Company admin permission required';
  end if;

  select * into v_plan
  from public.subscription_plans
  where id = p_plan_id and is_active;
  if not found then raise exception 'Subscription plan not found'; end if;

  insert into public.subscriptions (
    company_id, plan_id, status, start_at, end_at
  ) values (
    p_company_id, p_plan_id, 'SUSPENDED', now(),
    now() + interval '1 month'
  ) returning id into v_subscription_id;

  insert into public.audit_logs (
    company_id, actor_id, action, entity_type, entity_id, after_state
  ) values (
    p_company_id, auth.uid(), 'CHANGE_SUBSCRIPTION_PLAN', 'subscription', v_subscription_id,
    jsonb_build_object('plan_code', v_plan.code, 'status', 'PENDING_PAYMENT_VERIFICATION')
  );
  return v_subscription_id;
end;
$$;

-- Replayed from 20261126000800_subscription_white_label_hardening.sql
create or replace function public.update_company_branding(
  p_company_id uuid,
  p_brand_name text,
  p_brand_color text,
  p_logo_url text,
  p_login_tagline text
)
returns boolean
language plpgsql
security definer
set search_path = public
as $$
declare
  v_subscription_status public.subscription_status;
begin
  if not public.has_company_role(p_company_id, array['COMPANY_ADMIN']::public.company_role[]) then
    raise exception 'Company admin permission required';
  end if;

  select s.status into v_subscription_status
  from public.subscriptions s
  join public.subscription_plans p on p.id = s.plan_id
  where s.company_id = p_company_id
    and coalesce(p.features->>'white_label', 'false') = 'true'
  order by s.created_at desc
  limit 1;

  if v_subscription_status is null or v_subscription_status not in ('ACTIVE','TRIAL') then
    raise exception 'White-label branding is not available on the current plan';
  end if;
  if p_brand_color !~ '^#[0-9A-Fa-f]{6}$' then
    raise exception 'Brand color must be a six-digit hexadecimal value';
  end if;

  update public.company_settings
  set brand_name = nullif(trim(p_brand_name), ''),
      brand_color = p_brand_color,
      logo_url = nullif(trim(p_logo_url), ''),
      login_tagline = nullif(trim(p_login_tagline), ''),
      white_label_enabled = true,
      updated_at = now()
  where company_id = p_company_id;

  insert into public.audit_logs (
    company_id, actor_id, action, entity_type, entity_id, after_state
  ) values (
    p_company_id, auth.uid(), 'UPDATE_WHITE_LABEL_SETTINGS', 'company_settings', p_company_id,
    jsonb_build_object('brand_name', p_brand_name, 'brand_color', p_brand_color)
  );
  return true;
end;
$$;

-- Replayed from 20261126000800_subscription_white_label_hardening.sql
revoke all on function public.get_company_usage(uuid) from public, anon;

-- Replayed from 20261126000800_subscription_white_label_hardening.sql
grant execute on function public.get_company_usage(uuid) to authenticated;

-- Replayed from 20261126000800_subscription_white_label_hardening.sql
revoke all on function public.change_company_subscription(uuid, uuid) from public, anon;

-- Replayed from 20261126000800_subscription_white_label_hardening.sql
grant execute on function public.change_company_subscription(uuid, uuid) to authenticated;

-- Replayed from 20261126000800_subscription_white_label_hardening.sql
revoke all on function public.update_company_branding(uuid, text, text, text, text) from public, anon;

-- Replayed from 20261126000800_subscription_white_label_hardening.sql
grant execute on function public.update_company_branding(uuid, text, text, text, text) to authenticated;

-- Replayed from 20261126000800_subscription_white_label_hardening.sql
DROP POLICY IF EXISTS subscriptions_select_members ON public.subscriptions;
create policy subscriptions_select_members on public.subscriptions
for select to authenticated using (public.has_company_access(company_id));

-- Replayed from 20261126000800_subscription_white_label_hardening.sql
DROP POLICY IF EXISTS payments_select_members ON public.payments;
create policy payments_select_members on public.payments
for select to authenticated using (public.has_company_access(company_id));

-- Replayed from 20261127000000_phase12_security_remediation.sql
grant select on public.platform_roles to authenticated;

-- Replayed from 20261127000000_phase12_security_remediation.sql
drop policy if exists attendance_photos_owner_select on public.attendance_photos;

-- Replayed from 20261127000000_phase12_security_remediation.sql
drop policy if exists attendance_verifications_owner_select on public.attendance_verifications;

-- Replayed from 20261127000000_phase12_security_remediation.sql
drop policy if exists subscriptions_select_members on public.subscriptions;

-- Replayed from 20261127000000_phase12_security_remediation.sql
drop policy if exists payments_select_members on public.payments;

-- Replayed from 20261127000000_phase12_security_remediation.sql
DROP POLICY IF EXISTS company_branches_member_select ON public.company_branches;
create policy company_branches_member_select on public.company_branches
for select to authenticated using (public.has_company_access(company_id));

-- Replayed from 20261127000000_phase12_security_remediation.sql
DROP POLICY IF EXISTS departments_member_select ON public.departments;
create policy departments_member_select on public.departments
for select to authenticated using (public.has_company_access(company_id));

-- Replayed from 20261127000000_phase12_security_remediation.sql
DROP POLICY IF EXISTS designations_member_select ON public.designations;
create policy designations_member_select on public.designations
for select to authenticated using (public.has_company_access(company_id));

-- Replayed from 20261127000000_phase12_security_remediation.sql
DROP POLICY IF EXISTS employees_scoped_select ON public.employees;
create policy employees_scoped_select on public.employees
for select to authenticated using (
  public.has_company_access(company_id)
  and (
    user_id = auth.uid()
    or public.has_company_role(company_id, array['COMPANY_ADMIN','MANAGER']::public.company_role[])
  )
);

-- Replayed from 20261127000000_phase12_security_remediation.sql
DROP POLICY IF EXISTS shifts_member_select ON public.shifts;
create policy shifts_member_select on public.shifts
for select to authenticated using (public.has_company_access(company_id));

-- Replayed from 20261127000000_phase12_security_remediation.sql
DROP POLICY IF EXISTS employee_shifts_scoped_select ON public.employee_shifts;
create policy employee_shifts_scoped_select on public.employee_shifts
for select to authenticated using (
  public.has_company_access(company_id)
  and (
    exists (
      select 1 from public.employees e
      where e.id = employee_shifts.employee_id
        and e.company_id = employee_shifts.company_id
        and e.user_id = auth.uid()
    )
    or public.has_company_role(company_id, array['COMPANY_ADMIN','MANAGER']::public.company_role[])
  )
);

-- Replayed from 20261127000000_phase12_security_remediation.sql
DROP POLICY IF EXISTS attendance_records_scoped_select ON public.attendance_records;
create policy attendance_records_scoped_select on public.attendance_records
for select to authenticated using (
  public.has_company_access(company_id)
  and (
    exists (
      select 1 from public.employees e
      where e.id = attendance_records.employee_id
        and e.company_id = attendance_records.company_id
        and e.user_id = auth.uid()
    )
    or public.has_company_role(company_id, array['COMPANY_ADMIN','MANAGER']::public.company_role[])
  )
);

-- Replayed from 20261127000000_phase12_security_remediation.sql
DROP POLICY IF EXISTS attendance_events_scoped_select ON public.attendance_events;
create policy attendance_events_scoped_select on public.attendance_events
for select to authenticated using (
  public.has_company_access(company_id)
  and (
    exists (
      select 1 from public.employees e
      where e.id = attendance_events.employee_id
        and e.company_id = attendance_events.company_id
        and e.user_id = auth.uid()
    )
    or public.has_company_role(company_id, array['COMPANY_ADMIN','MANAGER']::public.company_role[])
  )
);

-- Replayed from 20261127000000_phase12_security_remediation.sql
DROP POLICY IF EXISTS attendance_breaks_scoped_select ON public.attendance_breaks;
create policy attendance_breaks_scoped_select on public.attendance_breaks
for select to authenticated using (
  public.has_company_access(company_id)
  and (
    exists (
      select 1
      from public.attendance_records ar
      join public.employees e on e.id = ar.employee_id
      where ar.id = attendance_breaks.attendance_record_id
        and ar.company_id = attendance_breaks.company_id
        and e.user_id = auth.uid()
    )
    or public.has_company_role(company_id, array['COMPANY_ADMIN','MANAGER']::public.company_role[])
  )
);

-- Replayed from 20261127000000_phase12_security_remediation.sql
DROP POLICY IF EXISTS attendance_photos_scoped_select ON public.attendance_photos;
create policy attendance_photos_scoped_select on public.attendance_photos
for select to authenticated using (
  public.has_company_access(company_id)
  and (
    exists (
      select 1
      from public.attendance_records ar
      join public.employees e on e.id = ar.employee_id
      where ar.id = attendance_photos.attendance_record_id
        and ar.company_id = attendance_photos.company_id
        and e.user_id = auth.uid()
    )
    or public.has_company_role(company_id, array['COMPANY_ADMIN']::public.company_role[])
  )
);

-- Replayed from 20261127000000_phase12_security_remediation.sql
DROP POLICY IF EXISTS attendance_verifications_scoped_select ON public.attendance_verifications;
create policy attendance_verifications_scoped_select on public.attendance_verifications
for select to authenticated using (
  public.has_company_access(company_id)
  and (
    exists (
      select 1
      from public.attendance_records ar
      join public.employees e on e.id = ar.employee_id
      where ar.id = attendance_verifications.attendance_record_id
        and ar.company_id = attendance_verifications.company_id
        and e.user_id = auth.uid()
    )
    or public.has_company_role(company_id, array['COMPANY_ADMIN']::public.company_role[])
  )
);

-- Replayed from 20261127000000_phase12_security_remediation.sql
DROP POLICY IF EXISTS geofences_manager_select ON public.geofences;
create policy geofences_manager_select on public.geofences
for select to authenticated using (
  public.has_company_role(company_id, array['COMPANY_ADMIN','MANAGER']::public.company_role[])
);

-- Replayed from 20261127000000_phase12_security_remediation.sql
DROP POLICY IF EXISTS qr_tokens_admin_select ON public.qr_tokens;
create policy qr_tokens_admin_select on public.qr_tokens
for select to authenticated using (
  public.has_company_role(company_id, array['COMPANY_ADMIN']::public.company_role[])
);

-- Replayed from 20261127000000_phase12_security_remediation.sql
DROP POLICY IF EXISTS leave_types_member_select ON public.leave_types;
create policy leave_types_member_select on public.leave_types
for select to authenticated using (public.has_company_access(company_id));

-- Replayed from 20261127000000_phase12_security_remediation.sql
DROP POLICY IF EXISTS leave_balances_scoped_select ON public.leave_balances;
create policy leave_balances_scoped_select on public.leave_balances
for select to authenticated using (
  public.has_company_access(company_id)
  and (
    exists (
      select 1 from public.employees e
      where e.id = leave_balances.employee_id
        and e.company_id = leave_balances.company_id
        and e.user_id = auth.uid()
    )
    or public.has_company_role(company_id, array['COMPANY_ADMIN','MANAGER']::public.company_role[])
  )
);

-- Replayed from 20261127000000_phase12_security_remediation.sql
DROP POLICY IF EXISTS leave_requests_scoped_select ON public.leave_requests;
create policy leave_requests_scoped_select on public.leave_requests
for select to authenticated using (
  public.has_company_access(company_id)
  and (
    exists (
      select 1 from public.employees e
      where e.id = leave_requests.employee_id
        and e.company_id = leave_requests.company_id
        and e.user_id = auth.uid()
    )
    or public.has_company_role(company_id, array['COMPANY_ADMIN','MANAGER']::public.company_role[])
  )
);

-- Replayed from 20261127000000_phase12_security_remediation.sql
DROP POLICY IF EXISTS leave_approvals_scoped_select ON public.leave_approvals;
create policy leave_approvals_scoped_select on public.leave_approvals
for select to authenticated using (
  public.has_company_access(company_id)
  and (
    exists (
      select 1
      from public.leave_requests lr
      join public.employees e on e.id = lr.employee_id
      where lr.id = leave_approvals.leave_request_id
        and lr.company_id = leave_approvals.company_id
        and e.user_id = auth.uid()
    )
    or public.has_company_role(company_id, array['COMPANY_ADMIN','MANAGER']::public.company_role[])
  )
);

-- Replayed from 20261127000000_phase12_security_remediation.sql
DROP POLICY IF EXISTS company_holidays_member_select ON public.company_holidays;
create policy company_holidays_member_select on public.company_holidays
for select to authenticated using (public.has_company_access(company_id));

-- Replayed from 20261127000000_phase12_security_remediation.sql
DROP POLICY IF EXISTS salary_structures_admin_select ON public.salary_structures;
create policy salary_structures_admin_select on public.salary_structures
for select to authenticated using (
  public.has_company_role(company_id, array['COMPANY_ADMIN']::public.company_role[])
);

-- Replayed from 20261127000000_phase12_security_remediation.sql
DROP POLICY IF EXISTS salary_components_admin_select ON public.salary_components;
create policy salary_components_admin_select on public.salary_components
for select to authenticated using (
  public.has_company_role(company_id, array['COMPANY_ADMIN']::public.company_role[])
);

-- Replayed from 20261127000000_phase12_security_remediation.sql
DROP POLICY IF EXISTS payroll_periods_admin_select ON public.payroll_periods;
create policy payroll_periods_admin_select on public.payroll_periods
for select to authenticated using (
  public.has_company_role(company_id, array['COMPANY_ADMIN']::public.company_role[])
);

-- Replayed from 20261127000000_phase12_security_remediation.sql
DROP POLICY IF EXISTS payroll_records_scoped_select ON public.payroll_records;
create policy payroll_records_scoped_select on public.payroll_records
for select to authenticated using (
  public.has_company_access(company_id)
  and (
    exists (
      select 1 from public.employees e
      where e.id = payroll_records.employee_id
        and e.company_id = payroll_records.company_id
        and e.user_id = auth.uid()
    )
    or public.has_company_role(company_id, array['COMPANY_ADMIN']::public.company_role[])
  )
);

-- Replayed from 20261127000000_phase12_security_remediation.sql
DROP POLICY IF EXISTS payroll_adjustments_admin_select ON public.payroll_adjustments;
create policy payroll_adjustments_admin_select on public.payroll_adjustments
for select to authenticated using (
  public.has_company_role(company_id, array['COMPANY_ADMIN']::public.company_role[])
);

-- Replayed from 20261127000000_phase12_security_remediation.sql
DROP POLICY IF EXISTS payslips_scoped_select ON public.payslips;
create policy payslips_scoped_select on public.payslips
for select to authenticated using (
  public.has_company_access(company_id)
  and (
    exists (
      select 1
      from public.payroll_records pr
      join public.employees e on e.id = pr.employee_id
      where pr.id = payslips.payroll_record_id
        and pr.company_id = payslips.company_id
        and e.user_id = auth.uid()
    )
    or public.has_company_role(company_id, array['COMPANY_ADMIN']::public.company_role[])
  )
);

-- Replayed from 20261127000000_phase12_security_remediation.sql
DROP POLICY IF EXISTS salary_payments_scoped_select ON public.salary_payments;
create policy salary_payments_scoped_select on public.salary_payments
for select to authenticated using (
  public.has_company_access(company_id)
  and (
    exists (
      select 1
      from public.payroll_records pr
      join public.employees e on e.id = pr.employee_id
      where pr.id = salary_payments.payroll_record_id
        and pr.company_id = salary_payments.company_id
        and e.user_id = auth.uid()
    )
    or public.has_company_role(company_id, array['COMPANY_ADMIN']::public.company_role[])
  )
);

-- Replayed from 20261127000000_phase12_security_remediation.sql
DROP POLICY IF EXISTS subscriptions_admin_select ON public.subscriptions;
create policy subscriptions_admin_select on public.subscriptions
for select to authenticated using (
  public.has_company_role(company_id, array['COMPANY_ADMIN']::public.company_role[])
);

-- Replayed from 20261127000000_phase12_security_remediation.sql
DROP POLICY IF EXISTS payments_admin_select ON public.payments;
create policy payments_admin_select on public.payments
for select to authenticated using (
  public.has_company_role(company_id, array['COMPANY_ADMIN']::public.company_role[])
);

-- Replayed from 20261127000000_phase12_security_remediation.sql
drop policy if exists attendance_verifications_upload_owner on storage.objects;

-- Replayed from 20261127000000_phase12_security_remediation.sql
drop policy if exists attendance_verifications_insert_owner on storage.objects;

-- Replayed from 20261127000000_phase12_security_remediation.sql
DROP POLICY IF EXISTS attendance_verifications_insert_owner ON storage.objects;
create policy attendance_verifications_insert_owner on storage.objects
for insert to authenticated with check (
  bucket_id = 'attendance-verifications'
  and name ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\.jpg$'
  and exists (
    select 1
    from public.attendance_records ar
    join public.employees e on e.id = ar.employee_id
    where ar.id::text = split_part(name, '/', 2)
      and ar.company_id::text = split_part(name, '/', 1)
      and e.company_id = ar.company_id
      and e.user_id = auth.uid()
      and public.has_company_access(ar.company_id)
  )
);

-- Replayed from 20261127000000_phase12_security_remediation.sql
create or replace function public.validate_tenant_foreign_keys()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if tg_table_name = 'employee_shifts' then
    if not exists (select 1 from public.employees where id = new.employee_id and company_id = new.company_id)
       or not exists (select 1 from public.shifts where id = new.shift_id and company_id = new.company_id) then
      raise exception 'Employee and shift must belong to the same company';
    end if;
  elsif tg_table_name = 'attendance_records' or tg_table_name = 'attendance_events' then
    if not exists (select 1 from public.employees where id = new.employee_id and company_id = new.company_id) then
      raise exception 'Employee must belong to the attendance company';
    end if;
  elsif tg_table_name = 'attendance_breaks' or tg_table_name = 'attendance_photos'
        or tg_table_name = 'attendance_verifications' then
    if not exists (
      select 1 from public.attendance_records
      where id = new.attendance_record_id and company_id = new.company_id
    ) then
      raise exception 'Attendance record must belong to the same company';
    end if;
  elsif tg_table_name = 'leave_balances' then
    if not exists (select 1 from public.employees where id = new.employee_id and company_id = new.company_id)
       or not exists (select 1 from public.leave_types where id = new.leave_type_id and company_id = new.company_id) then
      raise exception 'Employee and leave type must belong to the same company';
    end if;
  elsif tg_table_name = 'leave_requests' then
    if not exists (select 1 from public.employees where id = new.employee_id and company_id = new.company_id)
       or not exists (select 1 from public.leave_types where id = new.leave_type_id and company_id = new.company_id) then
      raise exception 'Employee and leave type must belong to the same company';
    end if;
  elsif tg_table_name = 'leave_approvals' then
    if not exists (
      select 1 from public.leave_requests
      where id = new.leave_request_id and company_id = new.company_id
    ) then
      raise exception 'Leave request must belong to the same company';
    end if;
  elsif tg_table_name = 'salary_structures' then
    if not exists (select 1 from public.employees where id = new.employee_id and company_id = new.company_id) then
      raise exception 'Employee must belong to the salary company';
    end if;
  elsif tg_table_name = 'payments' then
    if new.subscription_id is not null and not exists (
      select 1 from public.subscriptions
      where id = new.subscription_id and company_id = new.company_id
    ) then
      raise exception 'Subscription must belong to the payment company';
    end if;
  elsif tg_table_name = 'salary_components' then
    if not exists (
      select 1 from public.salary_structures
      where id = new.salary_structure_id and company_id = new.company_id
    ) then
      raise exception 'Salary structure must belong to the same company';
    end if;
  elsif tg_table_name = 'payroll_records' then
    if not exists (select 1 from public.employees where id = new.employee_id and company_id = new.company_id)
       or not exists (select 1 from public.payroll_periods where id = new.payroll_period_id and company_id = new.company_id) then
      raise exception 'Employee and payroll period must belong to the same company';
    end if;
  elsif tg_table_name = 'payroll_adjustments' then
    if not exists (
      select 1 from public.payroll_records
      where id = new.payroll_record_id and company_id = new.company_id
    ) then
      raise exception 'Payroll record must belong to the same company';
    end if;
  elsif tg_table_name = 'payslips' or tg_table_name = 'salary_payments' then
    if not exists (
      select 1 from public.payroll_records
      where id = new.payroll_record_id and company_id = new.company_id
    ) then
      raise exception 'Payroll record must belong to the same company';
    end if;
  elsif tg_table_name = 'geofences' or tg_table_name = 'qr_tokens' then
    if new.branch_id is not null and not exists (
      select 1 from public.company_branches
      where id = new.branch_id and company_id = new.company_id
    ) then
      raise exception 'Branch must belong to the same company';
    end if;
  end if;
  return new;
end;
$$;

-- Replayed from 20261127000000_phase12_security_remediation.sql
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
  if auth.uid() is null then raise exception 'Authentication required'; end if;
  if not p_consent then raise exception 'Explicit biometric consent is required'; end if;
  if p_storage_path is null or p_storage_path !~* (
    '^' || p_company_id::text || '/' || p_attendance_record_id::text ||
    '/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\.jpg$'
  ) then
    raise exception 'Verification image path is invalid';
  end if;
  if not public.has_company_access(p_company_id) then raise exception 'No access to company'; end if;

  select * into v_record
  from public.attendance_records
  where id = p_attendance_record_id and company_id = p_company_id;
  if not found then raise exception 'Attendance record not found'; end if;

  select * into v_employee
  from public.employees
  where id = v_record.employee_id and company_id = p_company_id and user_id = auth.uid();
  if not found then raise exception 'Cannot attach biometric verification to another employee'; end if;

  if not exists (
    select 1 from storage.objects
    where bucket_id = 'attendance-verifications' and name = p_storage_path
  ) then
    raise exception 'Verification image was not uploaded to the attendance record';
  end if;

  select biometric_retention_days into v_retention_days
  from public.company_settings where company_id = p_company_id;
  v_retention_days := least(greatest(coalesce(v_retention_days, 30), 1), 365);

  insert into public.attendance_photos (
    company_id, attendance_record_id, storage_path, consent_at, retained_until
  ) values (
    p_company_id, p_attendance_record_id, p_storage_path, now(),
    now() + make_interval(days => v_retention_days)
  ) returning id into v_photo_id;

  insert into public.attendance_verifications (
    company_id, attendance_record_id, provider, verification_status,
    confidence, liveness_verified, verified_at
  ) values (
    p_company_id, p_attendance_record_id, null, 'UNAVAILABLE', null, false, null
  ) returning id into v_verification_id;

  update public.attendance_records
  set verified = false, verification_status = 'UNAVAILABLE', updated_at = now()
  where id = p_attendance_record_id;

  insert into public.audit_logs (
    company_id, actor_id, action, entity_type, entity_id, after_state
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

-- Replayed from 20261127000000_phase12_security_remediation.sql
revoke all on function public.record_attendance_biometric(uuid, uuid, text, boolean) from public, anon;

-- Replayed from 20261127000000_phase12_security_remediation.sql
grant execute on function public.record_attendance_biometric(uuid, uuid, text, boolean) to authenticated;

-- Replayed from 20261127000000_phase12_security_remediation.sql
create or replace function public.record_attendance_event(
  p_company_id uuid,
  p_event_type text,
  p_idempotency_key text,
  p_latitude double precision default null,
  p_longitude double precision default null,
  p_qr_token text default null
)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  v_employee public.employees%rowtype;
  v_record public.attendance_records%rowtype;
  v_event_id uuid;
  v_today date := (now() at time zone coalesce((
    select timezone from public.company_settings where company_id = p_company_id
  ), 'Asia/Kolkata'))::date;
  v_inside_geofence boolean := false;
  v_has_active_geofence boolean := false;
  v_remote_allowed boolean := false;
  v_qr_valid boolean := false;
  v_qr_token_id uuid;
  v_attendance_status public.attendance_status;
begin
  if auth.uid() is null then raise exception 'Authentication required'; end if;
  if p_event_type not in ('CHECK_IN','CHECK_OUT','BREAK_START','BREAK_END') then
    raise exception 'Unsupported attendance event';
  end if;
  if p_idempotency_key is null or length(trim(p_idempotency_key)) < 16 then
    raise exception 'A valid idempotency key is required';
  end if;
  if not public.has_company_access(p_company_id) then raise exception 'No access to company'; end if;

  select * into v_employee
  from public.employees
  where company_id = p_company_id and user_id = auth.uid()
  limit 1;
  if not found then raise exception 'No employee profile is linked to this account'; end if;

  select remote_attendance_enabled into v_remote_allowed
  from public.company_settings where company_id = p_company_id;

  select exists (
    select 1 from public.geofences
    where company_id = p_company_id and is_active
  ) into v_has_active_geofence;

  if p_latitude is not null and p_longitude is not null then
    select exists (
      select 1 from public.geofences g
      where g.company_id = p_company_id and g.is_active
        and 6371000 * 2 * asin(sqrt(
          sin(radians(p_latitude - g.latitude) / 2)^2 +
          cos(radians(g.latitude)) * cos(radians(p_latitude)) *
          sin(radians(p_longitude - g.longitude) / 2)^2
        )) <= g.radius_meters
    ) into v_inside_geofence;
  end if;

  if p_qr_token is not null and p_event_type in ('CHECK_IN','CHECK_OUT') then
    update public.qr_tokens set used_at = now()
    where company_id = p_company_id
      and token_hash = encode(public.pgcrypto_digest(trim(p_qr_token), 'sha256'), 'hex')
      and expires_at > now()
      and used_at is null
    returning id into v_qr_token_id;
    v_qr_valid := found;
  end if;

  if p_qr_token is not null and p_event_type in ('CHECK_IN','CHECK_OUT') and not v_qr_valid then
    raise exception 'QR attendance token is invalid, expired, or already used';
  end if;

  if p_event_type in ('CHECK_IN','CHECK_OUT')
     and v_has_active_geofence
     and not v_remote_allowed
     and not v_inside_geofence
     and not v_qr_valid then
    raise exception 'Attendance requires an active geofence, a valid QR token, or remote attendance permission';
  end if;

  if p_event_type in ('CHECK_IN','CHECK_OUT') then
    insert into public.attendance_records (
      company_id, employee_id, attendance_date, status,
      check_in_at, check_out_at, check_in_lat, check_in_lng,
      check_out_lat, check_out_lng, verified, verification_status,
      idempotency_key, sync_status
    ) values (
      p_company_id, v_employee.id, v_today, 'PRESENT',
      case when p_event_type = 'CHECK_IN' then now() else null end,
      case when p_event_type = 'CHECK_OUT' then now() else null end,
      case when p_event_type = 'CHECK_IN' then p_latitude else null end,
      case when p_event_type = 'CHECK_IN' then p_longitude else null end,
      case when p_event_type = 'CHECK_OUT' then p_latitude else null end,
      case when p_event_type = 'CHECK_OUT' then p_longitude else null end,
      false, 'UNAVAILABLE', p_idempotency_key, 'SYNCED'
    )
    on conflict (company_id, employee_id, attendance_date)
    do update set
      check_in_at = coalesce(attendance_records.check_in_at,
        case when p_event_type = 'CHECK_IN' then now() else null end),
      check_out_at = coalesce(attendance_records.check_out_at,
        case when p_event_type = 'CHECK_OUT' then now() else null end),
      check_in_lat = coalesce(attendance_records.check_in_lat,
        case when p_event_type = 'CHECK_IN' then p_latitude else null end),
      check_in_lng = coalesce(attendance_records.check_in_lng,
        case when p_event_type = 'CHECK_IN' then p_longitude else null end),
      check_out_lat = coalesce(attendance_records.check_out_lat,
        case when p_event_type = 'CHECK_OUT' then p_latitude else null end),
      check_out_lng = coalesce(attendance_records.check_out_lng,
        case when p_event_type = 'CHECK_OUT' then p_longitude else null end),
      sync_status = 'SYNCED', updated_at = now()
    returning * into v_record;
  else
    select * into v_record from public.attendance_records
    where company_id = p_company_id
      and employee_id = v_employee.id
      and attendance_date = v_today;
  end if;

  insert into public.attendance_events (
    company_id, employee_id, event_type, occurred_at, latitude, longitude,
    idempotency_key, payload, sync_status
  ) values (
    p_company_id, v_employee.id, p_event_type, now(), p_latitude, p_longitude,
    p_idempotency_key,
    jsonb_build_object(
      'inside_geofence', v_inside_geofence,
      'remote_allowed', v_remote_allowed,
      'qr_valid', v_qr_valid
    ),
    'SYNCED'
  )
  on conflict (company_id, idempotency_key) do nothing
  returning id into v_event_id;

  if v_event_id is not null and p_event_type in ('BREAK_START','BREAK_END') and v_record.id is not null then
    perform 1 from public.attendance_records where id = v_record.id for update;
    if p_event_type = 'BREAK_START' then
      insert into public.attendance_breaks (
        company_id, attendance_record_id, started_at
      )
      select p_company_id, v_record.id, now()
      where not exists (
        select 1 from public.attendance_breaks
        where attendance_record_id = v_record.id and ended_at is null
      );
    else
      update public.attendance_breaks
      set ended_at = now()
      where attendance_record_id = v_record.id
        and ended_at is null
        and id = (
          select id from public.attendance_breaks
          where attendance_record_id = v_record.id and ended_at is null
          order by started_at desc limit 1
        );
    end if;
  end if;

  if v_event_id is null then
    select id into v_event_id from public.attendance_events
    where company_id = p_company_id and idempotency_key = p_idempotency_key;
  end if;
  return v_event_id;
end;
$$;

-- Replayed from 20261127000000_phase12_security_remediation.sql
revoke all on function public.record_attendance_event(uuid, text, text, double precision, double precision, text) from public, anon;

-- Replayed from 20261127000000_phase12_security_remediation.sql
grant execute on function public.record_attendance_event(uuid, text, text, double precision, double precision, text) to authenticated;

-- Replayed from 20261128000000_employee_verified_email_link.sql
create or replace function public.link_employee_account()
returns text
language plpgsql
security definer
set search_path = public
as $$
declare
  v_user_id uuid := auth.uid();
  v_email text;
  v_email_confirmed boolean;
  v_match_count integer;
  v_employee_id uuid;
  v_company_id uuid;
  v_employee_user_id uuid;
  v_membership_active boolean;
  v_was_linked boolean := false;
begin
  if v_user_id is null then
    raise exception 'Authentication required';
  end if;

  select lower(btrim(email)), email_confirmed_at is not null
  into v_email, v_email_confirmed
  from auth.users
  where id = v_user_id;

  if v_email is null or not coalesce(v_email_confirmed, false) then
    return 'EMAIL_NOT_VERIFIED';
  end if;

  select count(*)
  into v_match_count
  from public.employees e
  join public.companies c on c.id = e.company_id
  where lower(btrim(e.email)) = v_email
    and e.employment_status = 'ACTIVE'
    and c.status = 'ACTIVE';

  if v_match_count = 0 then
    return 'NO_MATCH';
  end if;
  if v_match_count > 1 then
    raise exception 'Multiple active employee records use this email; ask the company admin to resolve them';
  end if;

  select e.id, e.company_id, e.user_id
  into v_employee_id, v_company_id, v_employee_user_id
  from public.employees e
  join public.companies c on c.id = e.company_id
  where lower(btrim(e.email)) = v_email
    and e.employment_status = 'ACTIVE'
    and c.status = 'ACTIVE'
  for update of e;

  if v_employee_user_id is not null and v_employee_user_id <> v_user_id then
    raise exception 'This employee record is already linked to another account';
  end if;

  if v_employee_user_id is null then
    update public.employees
    set user_id = v_user_id, updated_at = now()
    where id = v_employee_id and user_id is null;

    if not found then
      raise exception 'Employee account was linked concurrently; sign in again';
    end if;
    v_was_linked := true;
  end if;

  insert into public.company_members (company_id, user_id, role)
  values (v_company_id, v_user_id, 'EMPLOYEE')
  on conflict (company_id, user_id) do nothing;

  select is_active
  into v_membership_active
  from public.company_members
  where company_id = v_company_id and user_id = v_user_id;

  if not found or not v_membership_active then
    raise exception 'Company membership is inactive; contact the company admin';
  end if;

  if v_was_linked then
    return 'LINKED';
  end if;
  return 'ALREADY_LINKED';
end;
$$;

-- Replayed from 20261128000000_employee_verified_email_link.sql
revoke all on function public.link_employee_account() from public, anon;

-- Replayed from 20261128000000_employee_verified_email_link.sql
grant execute on function public.link_employee_account() to authenticated;

-- Replayed from 20261128000100_admin_attendance_corrections.sql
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

-- Replayed from 20261128000100_admin_attendance_corrections.sql
revoke all on function public.admin_correct_attendance(
  uuid, uuid, date, public.attendance_status, timestamptz, timestamptz, text
) from public, anon;

-- Replayed from 20261128000100_admin_attendance_corrections.sql
grant execute on function public.admin_correct_attendance(
  uuid, uuid, date, public.attendance_status, timestamptz, timestamptz, text
) to authenticated;

-- Replayed from 20261128000300_authorization_table_grants.sql
revoke all on table public.profiles, public.company_members, public.companies from anon;

-- Replayed from 20261128000300_authorization_table_grants.sql
revoke insert, update, delete on table public.profiles, public.company_members, public.companies
  from authenticated;

-- Replayed from 20261128000300_authorization_table_grants.sql
grant select on table public.profiles, public.company_members, public.companies
  to authenticated;

-- Replayed from 20261128000400_employee_attendance_table_grants.sql
revoke all on table
  public.company_branches,
  public.departments,
  public.designations,
  public.employees,
  public.attendance_records,
  public.attendance_events
from anon;

-- Replayed from 20261128000400_employee_attendance_table_grants.sql
revoke delete on table
  public.company_branches,
  public.departments,
  public.designations,
  public.employees
from authenticated;

-- Replayed from 20261128000400_employee_attendance_table_grants.sql
revoke update on table public.employees, public.attendance_records, public.attendance_events
from authenticated;

-- Replayed from 20261128000400_employee_attendance_table_grants.sql
revoke insert, delete on table public.attendance_records, public.attendance_events
from authenticated;

-- Replayed from 20261128000400_employee_attendance_table_grants.sql
grant select, insert, update on table
  public.company_branches,
  public.departments,
  public.designations
to authenticated;

-- Replayed from 20261128000400_employee_attendance_table_grants.sql
grant select, insert on table public.employees to authenticated;

-- Replayed from 20261128000400_employee_attendance_table_grants.sql
grant select on table public.attendance_records, public.attendance_events
to authenticated;

-- Replayed from 20261129000000_organization_record_management.sql
grant update on table public.employees to authenticated;

-- Replayed from 20261129000000_organization_record_management.sql
grant delete on table
  public.company_branches,
  public.departments,
  public.designations
to authenticated;

-- Replayed from 20261129000000_organization_record_management.sql
create or replace function public.delete_employee_if_unreferenced(
  p_company_id uuid,
  p_employee_id uuid
)
returns boolean
language plpgsql
security definer
set search_path = public
as $$
declare
  v_employee public.employees%rowtype;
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

  select * into v_employee
  from public.employees
  where id = p_employee_id and company_id = p_company_id
  for update;
  if not found then
    raise exception 'Employee not found';
  end if;

  if exists (select 1 from public.attendance_records where employee_id = p_employee_id)
    or exists (select 1 from public.attendance_events where employee_id = p_employee_id)
    or exists (select 1 from public.leave_requests where employee_id = p_employee_id)
    or exists (select 1 from public.leave_balances where employee_id = p_employee_id)
    or exists (select 1 from public.employee_shifts where employee_id = p_employee_id)
    or exists (select 1 from public.salary_structures where employee_id = p_employee_id)
    or exists (select 1 from public.payroll_records where employee_id = p_employee_id) then
    raise exception 'Employee has linked history and cannot be permanently deleted. Deactivate the employee instead.';
  end if;

  insert into public.audit_logs (
    company_id, actor_id, action, entity_type, entity_id, before_state
  ) values (
    p_company_id, auth.uid(), 'DELETE_EMPLOYEE', 'employee', p_employee_id,
    to_jsonb(v_employee)
  );

  update public.company_members
  set is_active = false
  where company_id = p_company_id
    and user_id = v_employee.user_id
    and role = 'EMPLOYEE';

  delete from public.employees
  where id = p_employee_id and company_id = p_company_id;

  return true;
end;
$$;

-- Replayed from 20261129000000_organization_record_management.sql
revoke all on function public.delete_employee_if_unreferenced(uuid, uuid) from public, anon;

-- Replayed from 20261129000000_organization_record_management.sql
grant execute on function public.delete_employee_if_unreferenced(uuid, uuid) to authenticated;

-- Replayed from 20261129000100_leave_shift_record_management.sql
grant update on table public.shifts, public.company_holidays to authenticated;

-- Replayed from 20261129000100_leave_shift_record_management.sql
grant delete on table public.company_holidays to authenticated;

-- Replayed from 20261129000100_leave_shift_record_management.sql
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

-- Replayed from 20261129000100_leave_shift_record_management.sql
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

-- Replayed from 20261129000100_leave_shift_record_management.sql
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

-- Replayed from 20261129000100_leave_shift_record_management.sql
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

-- Replayed from 20261129000100_leave_shift_record_management.sql
revoke all on function public.update_leave_request(uuid, uuid, date, date, text) from public, anon;

-- Replayed from 20261129000100_leave_shift_record_management.sql
grant execute on function public.update_leave_request(uuid, uuid, date, date, text) to authenticated;

-- Replayed from 20261129000100_leave_shift_record_management.sql
revoke all on function public.delete_leave_request(uuid) from public, anon;

-- Replayed from 20261129000100_leave_shift_record_management.sql
grant execute on function public.delete_leave_request(uuid) to authenticated;

-- Replayed from 20261129000100_leave_shift_record_management.sql
revoke all on function public.delete_shift_if_unassigned(uuid, uuid) from public, anon;

-- Replayed from 20261129000100_leave_shift_record_management.sql
grant execute on function public.delete_shift_if_unassigned(uuid, uuid) to authenticated;

-- Replayed from 20261129000100_leave_shift_record_management.sql
revoke all on function public.delete_leave_type_if_unused(uuid, uuid) from public, anon;

-- Replayed from 20261129000100_leave_shift_record_management.sql
grant execute on function public.delete_leave_type_if_unused(uuid, uuid) to authenticated;

-- Replayed from 20261129000200_company_application_management.sql
create or replace function public.update_company_application(
  p_application_id uuid,
  p_company_name text,
  p_legal_name text,
  p_email text,
  p_phone text,
  p_address text,
  p_timezone text
)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  v_application public.company_applications%rowtype;
  v_after_state jsonb;
begin
  if auth.uid() is null then
    raise exception 'Authentication required';
  end if;
  select * into v_application
  from public.company_applications
  where id = p_application_id
  for update;
  if not found then
    raise exception 'Company application not found';
  end if;
  if v_application.status <> 'PENDING' then
    raise exception 'Only pending company applications can be edited';
  end if;
  if v_application.applicant_id <> auth.uid() and not public.is_super_admin() then
    raise exception 'No permission to edit this company application';
  end if;
  if length(trim(coalesce(p_company_name, ''))) < 2 then
    raise exception 'Company name is required';
  end if;
  if p_email !~* '^[^@\s]+@[^@\s]+\.[^@\s]+$' then
    raise exception 'Valid company email is required';
  end if;

  update public.company_applications
  set company_name = trim(p_company_name),
      legal_name = nullif(trim(p_legal_name), ''),
      email = lower(trim(p_email)),
      phone = nullif(trim(p_phone), ''),
      address = nullif(trim(p_address), ''),
      timezone = coalesce(nullif(trim(p_timezone), ''), 'Asia/Kolkata')
  where id = p_application_id
  returning to_jsonb(company_applications) into v_after_state;

  insert into public.audit_logs (
    actor_id, action, entity_type, entity_id, before_state, after_state
  ) values (
    auth.uid(), 'UPDATE_COMPANY_APPLICATION', 'company_application',
    p_application_id, to_jsonb(v_application), v_after_state
  );
  return p_application_id;
end;
$$;

-- Replayed from 20261129000200_company_application_management.sql
create or replace function public.delete_company_application(p_application_id uuid)
returns boolean
language plpgsql
security definer
set search_path = public
as $$
declare
  v_application public.company_applications%rowtype;
begin
  if auth.uid() is null then
    raise exception 'Authentication required';
  end if;
  select * into v_application
  from public.company_applications
  where id = p_application_id
  for update;
  if not found then
    raise exception 'Company application not found';
  end if;
  if v_application.status <> 'PENDING' then
    raise exception 'Only pending company applications can be permanently deleted';
  end if;
  if v_application.applicant_id <> auth.uid() and not public.is_super_admin() then
    raise exception 'No permission to delete this company application';
  end if;

  insert into public.audit_logs (
    actor_id, action, entity_type, entity_id, before_state
  ) values (
    auth.uid(), 'DELETE_COMPANY_APPLICATION', 'company_application',
    p_application_id, to_jsonb(v_application)
  );
  delete from public.company_applications where id = p_application_id;
  return true;
end;
$$;

-- Replayed from 20261129000200_company_application_management.sql
revoke all on function public.update_company_application(uuid, text, text, text, text, text, text) from public, anon;

-- Replayed from 20261129000200_company_application_management.sql
grant execute on function public.update_company_application(uuid, text, text, text, text, text, text) to authenticated;

-- Replayed from 20261129000200_company_application_management.sql
revoke all on function public.delete_company_application(uuid) from public, anon;

-- Replayed from 20261129000200_company_application_management.sql
grant execute on function public.delete_company_application(uuid) to authenticated;

-- Replayed from 20261129000300_payroll_record_management.sql
create or replace function public.save_salary_structure(
  p_company_id uuid,
  p_structure_id uuid,
  p_employee_id uuid,
  p_base_amount_minor integer,
  p_effective_from date,
  p_effective_to date
)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  v_structure public.salary_structures%rowtype;
  v_structure_id uuid;
begin
  if auth.uid() is null or not public.has_company_role(
    p_company_id, array['COMPANY_ADMIN']::public.company_role[]
  ) then
    raise exception 'Company admin permission required';
  end if;
  if p_base_amount_minor < 0 then
    raise exception 'Salary amount cannot be negative';
  end if;
  if p_effective_to is not null and p_effective_to < p_effective_from then
    raise exception 'Salary end date cannot precede its start date';
  end if;
  if not exists (
    select 1 from public.employees
    where id = p_employee_id and company_id = p_company_id
  ) then
    raise exception 'Employee does not belong to this company';
  end if;

  if p_structure_id is not null then
    select * into v_structure
    from public.salary_structures
    where id = p_structure_id and company_id = p_company_id
    for update;
    if not found then
      raise exception 'Salary structure not found';
    end if;
    if v_structure.is_locked then
      raise exception 'Locked salary structures cannot be edited';
    end if;
    if p_employee_id <> v_structure.employee_id then
      raise exception 'A salary structure cannot be reassigned to another employee';
    end if;
    if exists (
      select 1
      from public.payroll_records pr
      join public.payroll_periods pp on pp.id = pr.payroll_period_id
      where pr.company_id = p_company_id
        and pr.employee_id = v_structure.employee_id
        and pp.period_start <= coalesce(v_structure.effective_to, 'infinity'::date)
        and pp.period_end >= v_structure.effective_from
    ) then
      raise exception 'Salary structure is referenced by payroll history and cannot be changed';
    end if;

    update public.salary_structures
    set employee_id = p_employee_id,
        base_amount_minor = p_base_amount_minor,
        effective_from = p_effective_from,
        effective_to = p_effective_to
    where id = p_structure_id
    returning id into v_structure_id;
  else
    insert into public.salary_structures (
      company_id, employee_id, base_amount_minor, currency,
      effective_from, effective_to, is_locked
    ) values (
      p_company_id, p_employee_id, p_base_amount_minor, 'INR',
      p_effective_from, p_effective_to, false
    )
    returning id into v_structure_id;
  end if;

  insert into public.audit_logs (
    company_id, actor_id, action, entity_type, entity_id, before_state, after_state
  ) values (
    p_company_id, auth.uid(),
    case when p_structure_id is null then 'CREATE_SALARY_STRUCTURE' else 'UPDATE_SALARY_STRUCTURE' end,
    'salary_structure', v_structure_id,
    case when p_structure_id is null then null else to_jsonb(v_structure) end,
    jsonb_build_object(
      'employee_id', p_employee_id,
      'base_amount_minor', p_base_amount_minor,
      'effective_from', p_effective_from,
      'effective_to', p_effective_to
    )
  );
  return v_structure_id;
end;
$$;

-- Replayed from 20261129000300_payroll_record_management.sql
create or replace function public.delete_salary_structure_if_unused(
  p_company_id uuid,
  p_structure_id uuid
)
returns boolean
language plpgsql
security definer
set search_path = public
as $$
declare
  v_structure public.salary_structures%rowtype;
begin
  if auth.uid() is null or not public.has_company_role(
    p_company_id, array['COMPANY_ADMIN']::public.company_role[]
  ) then
    raise exception 'Company admin permission required';
  end if;
  select * into v_structure
  from public.salary_structures
  where id = p_structure_id and company_id = p_company_id
  for update;
  if not found then
    raise exception 'Salary structure not found';
  end if;
  if v_structure.is_locked or exists (
    select 1
    from public.payroll_records pr
    join public.payroll_periods pp on pp.id = pr.payroll_period_id
    where pr.company_id = p_company_id
      and pr.employee_id = v_structure.employee_id
      and pp.period_start <= coalesce(v_structure.effective_to, 'infinity'::date)
      and pp.period_end >= v_structure.effective_from
  ) then
    raise exception 'Salary structure is locked or referenced by payroll history';
  end if;

  insert into public.audit_logs (
    company_id, actor_id, action, entity_type, entity_id, before_state
  ) values (
    p_company_id, auth.uid(), 'DELETE_SALARY_STRUCTURE',
    'salary_structure', p_structure_id, to_jsonb(v_structure)
  );
  delete from public.salary_structures
  where id = p_structure_id and company_id = p_company_id;
  return true;
end;
$$;

-- Replayed from 20261129000300_payroll_record_management.sql
create or replace function public.correct_payroll_record(
  p_company_id uuid,
  p_payroll_record_id uuid,
  p_gross_amount_minor integer,
  p_deductions_minor integer,
  p_overtime_amount_minor integer,
  p_reason text
)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  v_record public.payroll_records%rowtype;
  v_period public.payroll_periods%rowtype;
  v_after_state jsonb;
  v_net bigint;
begin
  if auth.uid() is null or not public.has_company_role(
    p_company_id, array['COMPANY_ADMIN']::public.company_role[]
  ) then
    raise exception 'Company admin permission required';
  end if;
  if p_gross_amount_minor < 0 or p_deductions_minor < 0 or p_overtime_amount_minor < 0 then
    raise exception 'Payroll amounts cannot be negative';
  end if;
  if p_reason is null or length(trim(p_reason)) < 5 or length(trim(p_reason)) > 500 then
    raise exception 'Correction reason must be between 5 and 500 characters';
  end if;

  select * into v_record
  from public.payroll_records
  where id = p_payroll_record_id and company_id = p_company_id
  for update;
  if not found then
    raise exception 'Payroll record not found';
  end if;
  select * into v_period
  from public.payroll_periods
  where id = v_record.payroll_period_id and company_id = p_company_id
  for update;
  if v_period.status = 'LOCKED' then
    raise exception 'Locked payroll records cannot be edited';
  end if;
  if exists (
    select 1 from public.salary_payments where payroll_record_id = p_payroll_record_id
  ) or exists (
    select 1 from public.payslips
    where payroll_record_id = p_payroll_record_id and issued_at is not null
  ) then
    raise exception 'Payroll record has payment or issued payslip history and cannot be edited';
  end if;

  v_net := greatest(
    p_gross_amount_minor::bigint + p_overtime_amount_minor::bigint - p_deductions_minor::bigint,
    0
  );
  if v_net > 2147483647 then
    raise exception 'Net pay exceeds the supported amount';
  end if;

  update public.payroll_records
  set gross_amount_minor = p_gross_amount_minor,
      deductions_minor = p_deductions_minor,
      overtime_amount_minor = p_overtime_amount_minor,
      net_amount_minor = v_net::integer,
      calculation_snapshot = calculation_snapshot || jsonb_build_object(
        'manual_correction_reason', trim(p_reason),
        'manual_correction_at', now(),
        'manual_correction_by', auth.uid()
      )
  where id = p_payroll_record_id
  returning to_jsonb(payroll_records) into v_after_state;

  insert into public.audit_logs (
    company_id, actor_id, action, entity_type, entity_id, before_state, after_state
  ) values (
    p_company_id, auth.uid(), 'CORRECT_PAYROLL_RECORD', 'payroll_record',
    p_payroll_record_id, to_jsonb(v_record),
    v_after_state || jsonb_build_object('reason', trim(p_reason))
  );
  return p_payroll_record_id;
end;
$$;

-- Replayed from 20261129000300_payroll_record_management.sql
create or replace function public.delete_payroll_period_if_empty(
  p_company_id uuid,
  p_payroll_period_id uuid
)
returns boolean
language plpgsql
security definer
set search_path = public
as $$
declare
  v_period public.payroll_periods%rowtype;
begin
  if auth.uid() is null or not public.has_company_role(
    p_company_id, array['COMPANY_ADMIN']::public.company_role[]
  ) then
    raise exception 'Company admin permission required';
  end if;
  select * into v_period
  from public.payroll_periods
  where id = p_payroll_period_id and company_id = p_company_id
  for update;
  if not found then
    raise exception 'Payroll period not found';
  end if;
  if v_period.status <> 'DRAFT' or exists (
    select 1 from public.payroll_records where payroll_period_id = p_payroll_period_id
  ) then
    raise exception 'Only empty draft payroll periods can be permanently deleted';
  end if;
  insert into public.audit_logs (
    company_id, actor_id, action, entity_type, entity_id, before_state
  ) values (
    p_company_id, auth.uid(), 'DELETE_EMPTY_PAYROLL_PERIOD',
    'payroll_period', p_payroll_period_id, to_jsonb(v_period)
  );
  delete from public.payroll_periods
  where id = p_payroll_period_id and company_id = p_company_id;
  return true;
end;
$$;

-- Replayed from 20261129000300_payroll_record_management.sql
revoke all on function public.save_salary_structure(uuid, uuid, uuid, integer, date, date) from public, anon;

-- Replayed from 20261129000300_payroll_record_management.sql
grant execute on function public.save_salary_structure(uuid, uuid, uuid, integer, date, date) to authenticated;

-- Replayed from 20261129000300_payroll_record_management.sql
revoke all on function public.delete_salary_structure_if_unused(uuid, uuid) from public, anon;

-- Replayed from 20261129000300_payroll_record_management.sql
grant execute on function public.delete_salary_structure_if_unused(uuid, uuid) to authenticated;

-- Replayed from 20261129000300_payroll_record_management.sql
revoke all on function public.correct_payroll_record(uuid, uuid, integer, integer, integer, text) from public, anon;

-- Replayed from 20261129000300_payroll_record_management.sql
grant execute on function public.correct_payroll_record(uuid, uuid, integer, integer, integer, text) to authenticated;

-- Replayed from 20261129000300_payroll_record_management.sql
revoke all on function public.delete_payroll_period_if_empty(uuid, uuid) from public, anon;

-- Replayed from 20261129000300_payroll_record_management.sql
grant execute on function public.delete_payroll_period_if_empty(uuid, uuid) to authenticated;

-- Replayed from 20261129000400_subscription_plan_management.sql
create or replace function public.save_subscription_plan(
  p_plan_id uuid,
  p_name text,
  p_code text,
  p_pricing_model public.subscription_pricing,
  p_monthly_price_minor integer,
  p_currency text,
  p_per_employee_price_minor integer,
  p_employee_limit integer,
  p_trial_days integer,
  p_is_active boolean,
  p_features jsonb
)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  v_before_state jsonb;
  v_existing_plan public.subscription_plans%rowtype;
  v_plan_id uuid;
begin
  if auth.uid() is null or not public.is_super_admin() then
    raise exception 'Super admin permission required';
  end if;
  if length(trim(coalesce(p_name, ''))) < 2
    or p_code !~ '^[A-Z0-9_]{2,40}$' then
    raise exception 'Plan name and uppercase plan code are required';
  end if;
  if p_monthly_price_minor < 0
    or p_per_employee_price_minor < 0
    or p_trial_days < 0
    or (p_employee_limit is not null and p_employee_limit < 1)
    or p_currency !~ '^[A-Z]{3}$'
    or jsonb_typeof(p_features) <> 'object' then
    raise exception 'Plan pricing, currency, trial, limit, or features are invalid';
  end if;

  if p_plan_id is null then
    insert into public.subscription_plans (
      name, code, pricing_model, monthly_price_minor, currency,
      per_employee_price_minor, employee_limit, trial_days, is_active, features
    ) values (
      trim(p_name), p_code, p_pricing_model, p_monthly_price_minor, p_currency,
      p_per_employee_price_minor, p_employee_limit, p_trial_days, p_is_active, p_features
    )
    returning id into v_plan_id;
  else
    select * into v_existing_plan
    from public.subscription_plans
    where id = p_plan_id
    for update;
    if not found then
      raise exception 'Subscription plan not found';
    end if;
    v_before_state := to_jsonb(v_existing_plan);

    if exists (select 1 from public.subscriptions where plan_id = p_plan_id)
      and (
        trim(p_name) is distinct from v_existing_plan.name
        or p_code is distinct from v_existing_plan.code
        or p_pricing_model is distinct from v_existing_plan.pricing_model
        or p_monthly_price_minor is distinct from v_existing_plan.monthly_price_minor
        or p_currency is distinct from v_existing_plan.currency
        or p_per_employee_price_minor is distinct from v_existing_plan.per_employee_price_minor
        or p_employee_limit is distinct from v_existing_plan.employee_limit
        or p_trial_days is distinct from v_existing_plan.trial_days
        or p_features is distinct from v_existing_plan.features
      ) then
      raise exception 'Plan has subscription history; only its active status can be changed';
    end if;

    update public.subscription_plans
    set name = trim(p_name),
        code = p_code,
        pricing_model = p_pricing_model,
        monthly_price_minor = p_monthly_price_minor,
        currency = p_currency,
        per_employee_price_minor = p_per_employee_price_minor,
        employee_limit = p_employee_limit,
        trial_days = p_trial_days,
        is_active = p_is_active,
        features = p_features
    where id = p_plan_id
    returning id into v_plan_id;
  end if;

  insert into public.audit_logs (
    actor_id, action, entity_type, entity_id, before_state, after_state
  ) values (
    auth.uid(),
    case when p_plan_id is null then 'CREATE_SUBSCRIPTION_PLAN' else 'UPDATE_SUBSCRIPTION_PLAN' end,
    'subscription_plan', v_plan_id, v_before_state,
    jsonb_build_object(
      'name', trim(p_name), 'code', p_code, 'pricing_model', p_pricing_model,
      'monthly_price_minor', p_monthly_price_minor, 'currency', p_currency,
      'per_employee_price_minor', p_per_employee_price_minor,
      'employee_limit', p_employee_limit, 'trial_days', p_trial_days,
      'is_active', p_is_active, 'features', p_features
    )
  );
  return v_plan_id;
end;
$$;

-- Replayed from 20261129000400_subscription_plan_management.sql
create or replace function public.delete_subscription_plan_if_unused(p_plan_id uuid)
returns boolean
language plpgsql
security definer
set search_path = public
as $$
declare
  v_plan public.subscription_plans%rowtype;
begin
  if auth.uid() is null or not public.is_super_admin() then
    raise exception 'Super admin permission required';
  end if;
  select * into v_plan
  from public.subscription_plans
  where id = p_plan_id
  for update;
  if not found then
    raise exception 'Subscription plan not found';
  end if;
  if exists (select 1 from public.subscriptions where plan_id = p_plan_id) then
    raise exception 'Plan has subscription history and cannot be permanently deleted; deactivate it instead';
  end if;

  insert into public.audit_logs (
    actor_id, action, entity_type, entity_id, before_state
  ) values (
    auth.uid(), 'DELETE_SUBSCRIPTION_PLAN', 'subscription_plan',
    p_plan_id, to_jsonb(v_plan)
  );
  delete from public.subscription_plans where id = p_plan_id;
  return true;
end;
$$;

-- Replayed from 20261129000400_subscription_plan_management.sql
revoke all on function public.save_subscription_plan(
  uuid, text, text, public.subscription_pricing, integer, text, integer, integer, integer, boolean, jsonb
) from public, anon;

-- Replayed from 20261129000400_subscription_plan_management.sql
grant execute on function public.save_subscription_plan(
  uuid, text, text, public.subscription_pricing, integer, text, integer, integer, integer, boolean, jsonb
) to authenticated;

-- Replayed from 20261129000400_subscription_plan_management.sql
revoke all on function public.delete_subscription_plan_if_unused(uuid) from public, anon;

-- Replayed from 20261129000400_subscription_plan_management.sql
grant execute on function public.delete_subscription_plan_if_unused(uuid) to authenticated;

-- Replayed from 20261129000500_qr_attendance_and_leave_permissions.sql
grant select, insert, update on table public.shifts to authenticated;

-- Replayed from 20261129000500_qr_attendance_and_leave_permissions.sql
grant select, insert, update on table public.leave_types to authenticated;

-- Replayed from 20261129000500_qr_attendance_and_leave_permissions.sql
grant select, insert, update, delete on table public.company_holidays to authenticated;

-- Replayed from 20261129000500_qr_attendance_and_leave_permissions.sql
create or replace function public.count_attendance_qr_token_use()
returns trigger
language plpgsql
set search_path = public
as $$
begin
  -- The attendance RPC claims a token by setting used_at; keep it active until its use limit.
  if old.used_at is null and new.used_at is not null then
    new.use_count := old.use_count + 1;
    if new.use_count < new.max_uses then
      new.used_at := null;
    end if;
  end if;
  return new;
end;
$$;

-- Replayed from 20261129000500_qr_attendance_and_leave_permissions.sql
drop trigger if exists qr_tokens_count_use on public.qr_tokens;

-- Replayed from 20261129000500_qr_attendance_and_leave_permissions.sql
DROP TRIGGER IF EXISTS qr_tokens_count_use ON public.qr_tokens;
create trigger qr_tokens_count_use
before update of used_at on public.qr_tokens
for each row
execute function public.count_attendance_qr_token_use();

-- Replayed from 20261129000500_qr_attendance_and_leave_permissions.sql
drop policy if exists shifts_admin_insert on public.shifts;

-- Replayed from 20261129000500_qr_attendance_and_leave_permissions.sql
DROP POLICY IF EXISTS shifts_admin_insert ON public.shifts;
create policy shifts_admin_insert on public.shifts
for insert to authenticated
with check (public.has_company_role(company_id, array['COMPANY_ADMIN']::public.company_role[]));

-- Replayed from 20261129000500_qr_attendance_and_leave_permissions.sql
drop policy if exists shifts_admin_update on public.shifts;

-- Replayed from 20261129000500_qr_attendance_and_leave_permissions.sql
DROP POLICY IF EXISTS shifts_admin_update ON public.shifts;
create policy shifts_admin_update on public.shifts
for update to authenticated
using (public.has_company_role(company_id, array['COMPANY_ADMIN']::public.company_role[]))
with check (public.has_company_role(company_id, array['COMPANY_ADMIN']::public.company_role[]));

-- Replayed from 20261129000500_qr_attendance_and_leave_permissions.sql
drop policy if exists leave_types_admin_insert on public.leave_types;

-- Replayed from 20261129000500_qr_attendance_and_leave_permissions.sql
DROP POLICY IF EXISTS leave_types_admin_insert ON public.leave_types;
create policy leave_types_admin_insert on public.leave_types
for insert to authenticated
with check (public.has_company_role(company_id, array['COMPANY_ADMIN']::public.company_role[]));

-- Replayed from 20261129000500_qr_attendance_and_leave_permissions.sql
drop policy if exists leave_types_admin_update on public.leave_types;

-- Replayed from 20261129000500_qr_attendance_and_leave_permissions.sql
DROP POLICY IF EXISTS leave_types_admin_update ON public.leave_types;
create policy leave_types_admin_update on public.leave_types
for update to authenticated
using (public.has_company_role(company_id, array['COMPANY_ADMIN']::public.company_role[]))
with check (public.has_company_role(company_id, array['COMPANY_ADMIN']::public.company_role[]));

-- Replayed from 20261129000500_qr_attendance_and_leave_permissions.sql
drop policy if exists company_holidays_admin_insert on public.company_holidays;

-- Replayed from 20261129000500_qr_attendance_and_leave_permissions.sql
DROP POLICY IF EXISTS company_holidays_admin_insert ON public.company_holidays;
create policy company_holidays_admin_insert on public.company_holidays
for insert to authenticated
with check (public.has_company_role(company_id, array['COMPANY_ADMIN']::public.company_role[]));

-- Replayed from 20261129000500_qr_attendance_and_leave_permissions.sql
drop policy if exists company_holidays_admin_update on public.company_holidays;

-- Replayed from 20261129000500_qr_attendance_and_leave_permissions.sql
DROP POLICY IF EXISTS company_holidays_admin_update ON public.company_holidays;
create policy company_holidays_admin_update on public.company_holidays
for update to authenticated
using (public.has_company_role(company_id, array['COMPANY_ADMIN']::public.company_role[]))
with check (public.has_company_role(company_id, array['COMPANY_ADMIN']::public.company_role[]));

-- Replayed from 20261129000500_qr_attendance_and_leave_permissions.sql
drop policy if exists company_holidays_admin_delete on public.company_holidays;

-- Replayed from 20261129000500_qr_attendance_and_leave_permissions.sql
DROP POLICY IF EXISTS company_holidays_admin_delete ON public.company_holidays;
create policy company_holidays_admin_delete on public.company_holidays
for delete to authenticated
using (public.has_company_role(company_id, array['COMPANY_ADMIN']::public.company_role[]));

-- Replayed from 20261129000500_qr_attendance_and_leave_permissions.sql
create or replace function public.create_attendance_qr_token(
  p_company_id uuid,
  p_valid_for_seconds integer default 120,
  p_max_uses integer default 500
)
returns table (token text, expires_at timestamptz)
language plpgsql
security definer
set search_path = public
as $$
declare
  v_token text;
  v_expires_at timestamptz;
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
  if p_valid_for_seconds is null or p_valid_for_seconds not between 30 and 900 then
    raise exception 'QR token validity must be between 30 and 900 seconds';
  end if;
  if p_max_uses is null or p_max_uses not between 1 and 1000 then
    raise exception 'QR token usage limit must be between 1 and 1000';
  end if;

  v_token := encode(public.pgcrypto_random_bytes(32), 'hex');
  v_expires_at := now() + make_interval(secs => p_valid_for_seconds);

  insert into public.qr_tokens (company_id, token_hash, expires_at, max_uses)
  values (
    p_company_id,
    encode(public.pgcrypto_digest(v_token, 'sha256'), 'hex'),
    v_expires_at,
    p_max_uses
  );

  insert into public.audit_logs (
    company_id, actor_id, action, entity_type, after_state
  ) values (
    p_company_id,
    auth.uid(),
    'CREATE_ATTENDANCE_QR_TOKEN',
    'qr_token',
    jsonb_build_object('expires_at', v_expires_at, 'max_uses', p_max_uses)
  );

  return query select v_token, v_expires_at;
end;
$$;

-- Replayed from 20261129000500_qr_attendance_and_leave_permissions.sql
revoke all on function public.create_attendance_qr_token(uuid, integer, integer) from public, anon;

-- Replayed from 20261129000500_qr_attendance_and_leave_permissions.sql
grant execute on function public.create_attendance_qr_token(uuid, integer, integer) to authenticated;

-- Replayed from 20261129000500_qr_attendance_and_leave_permissions.sql
alter function public.record_attendance_event(uuid, text, text, double precision, double precision, text)
  set search_path = public;

-- Replayed from 20261129000600_qr_token_crypto_search_path.sql
alter function public.create_attendance_qr_token(uuid, integer, integer)
  set search_path = public;

-- Replayed from 20261129000600_qr_token_crypto_search_path.sql
alter function public.record_attendance_event(uuid, text, text, double precision, double precision, text)
  set search_path = public;

-- Replayed from 20261129000700_employee_access_deactivation.sql
create or replace function public.set_employee_access_status(
  p_company_id uuid,
  p_employee_id uuid,
  p_is_active boolean
)
returns boolean
language plpgsql
security definer
set search_path = public
as $$
declare
  v_employee public.employees%rowtype;
  v_membership_role public.company_role;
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
  if p_is_active is null then
    raise exception 'Active status is required';
  end if;

  select * into v_employee
  from public.employees
  where id = p_employee_id and company_id = p_company_id
  for update;
  if not found then
    raise exception 'Employee not found';
  end if;
  select role into v_membership_role
  from public.company_members
  where company_id = p_company_id and user_id = v_employee.user_id;

  update public.employees
  set employment_status = case when p_is_active then 'ACTIVE' else 'INACTIVE' end,
      updated_at = now()
  where id = p_employee_id and company_id = p_company_id;

  if v_employee.user_id is not null then
    if p_is_active then
      insert into public.company_members (company_id, user_id, role, is_active)
      values (p_company_id, v_employee.user_id, 'EMPLOYEE', true)
      on conflict (company_id, user_id) do update
      set is_active = true
      where company_members.role = 'EMPLOYEE';
    else
      update public.company_members
      set is_active = false
      where company_id = p_company_id
        and user_id = v_employee.user_id
        and role = 'EMPLOYEE';
    end if;
  end if;

  insert into public.audit_logs (
    company_id, actor_id, action, entity_type, entity_id, before_state, after_state
  ) values (
    p_company_id,
    auth.uid(),
    case when p_is_active then 'REACTIVATE_EMPLOYEE_ACCESS' else 'DEACTIVATE_EMPLOYEE_ACCESS' end,
    'employee',
    p_employee_id,
    jsonb_build_object('employment_status', v_employee.employment_status),
    jsonb_build_object(
      'employment_status', case when p_is_active then 'ACTIVE' else 'INACTIVE' end,
      'company_membership_revoked',
      not p_is_active and coalesce(v_membership_role = 'EMPLOYEE', false)
    )
  );

  return true;
end;
$$;

-- Replayed from 20261129000700_employee_access_deactivation.sql
revoke all on function public.set_employee_access_status(uuid, uuid, boolean) from public, anon;

-- Replayed from 20261129000700_employee_access_deactivation.sql
grant execute on function public.set_employee_access_status(uuid, uuid, boolean) to authenticated;

-- Replayed from 20261129000800_super_admin_company_creation.sql
create or replace function public.create_company_as_super_admin(
  p_company_name text,
  p_admin_email text,
  p_company_email text default null,
  p_legal_name text default null,
  p_phone text default null,
  p_address text default null,
  p_timezone text default 'Asia/Kolkata'
)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  v_company_id uuid := gen_random_uuid();
  v_admin_user_id uuid;
  v_plan_id uuid;
  v_trial_days integer;
  v_timezone text := coalesce(nullif(trim(p_timezone), ''), 'Asia/Kolkata');
  v_slug_base text;
  v_slug text;
begin
  if auth.uid() is null or not public.is_super_admin() then
    raise exception 'Super admin permission required';
  end if;
  if length(trim(coalesce(p_company_name, ''))) < 2 then
    raise exception 'Company name must contain at least 2 characters';
  end if;
  if p_admin_email is null
    or p_admin_email !~* '^[^@\s]+@[^@\s]+\.[^@\s]+$' then
    raise exception 'A valid existing company admin account email is required';
  end if;
  if nullif(trim(p_company_email), '') is not null
    and p_company_email !~* '^[^@\s]+@[^@\s]+\.[^@\s]+$' then
    raise exception 'Company email is invalid';
  end if;
  if not exists (
    select 1 from pg_timezone_names where name = v_timezone
  ) then
    raise exception 'Unknown timezone';
  end if;

  select id into v_admin_user_id
  from auth.users
  where lower(btrim(email)) = lower(btrim(p_admin_email))
    and email_confirmed_at is not null;
  if v_admin_user_id is null then
    raise exception 'No confirmed Supabase Auth user found for the company admin email';
  end if;

  select id, trial_days
  into v_plan_id, v_trial_days
  from public.subscription_plans
  where is_active
  order by (code = 'FREE_TRIAL') desc, trial_days desc, created_at
  limit 1;
  if v_plan_id is null then
    raise exception 'No active subscription plan exists; create or activate a plan first';
  end if;

  v_slug_base := trim(both '-' from regexp_replace(lower(trim(p_company_name)), '[^a-z0-9]+', '-', 'g'));
  if v_slug_base = '' then
    v_slug_base := 'company';
  end if;
  v_slug := v_slug_base || '-' || substr(v_company_id::text, 1, 8);

  insert into public.companies (
    id, name, legal_name, slug, email, phone, address, timezone, status
  ) values (
    v_company_id,
    trim(p_company_name),
    nullif(trim(p_legal_name), ''),
    v_slug,
    nullif(lower(trim(p_company_email)), ''),
    nullif(trim(p_phone), ''),
    nullif(trim(p_address), ''),
    v_timezone,
    'ACTIVE'
  );

  insert into public.company_members (company_id, user_id, role)
  values (v_company_id, v_admin_user_id, 'COMPANY_ADMIN');

  insert into public.company_settings (company_id, brand_name, timezone)
  values (v_company_id, trim(p_company_name), v_timezone);

  insert into public.subscriptions (
    company_id, plan_id, status, start_at, end_at, trial_end_at
  ) values (
    v_company_id,
    v_plan_id,
    'TRIAL',
    now(),
    now() + make_interval(days => v_trial_days),
    now() + make_interval(days => v_trial_days)
  );

  insert into public.audit_logs (
    company_id, actor_id, action, entity_type, entity_id, after_state
  ) values (
    v_company_id,
    auth.uid(),
    'CREATE_COMPANY',
    'company',
    v_company_id,
    jsonb_build_object(
      'name', trim(p_company_name),
      'admin_user_id', v_admin_user_id,
      'plan_id', v_plan_id,
      'trial_days', v_trial_days
    )
  );

  return v_company_id;
end;
$$;

-- Replayed from 20261129000800_super_admin_company_creation.sql
revoke all on function public.create_company_as_super_admin(text, text, text, text, text, text, text) from public, anon;

-- Replayed from 20261129000800_super_admin_company_creation.sql
grant execute on function public.create_company_as_super_admin(text, text, text, text, text, text, text) to authenticated;

-- Replayed from 20261130000000_security_hardening.sql
create or replace function public.record_attendance_event(
  p_company_id uuid,
  p_event_type text,
  p_idempotency_key text,
  p_latitude double precision default null,
  p_longitude double precision default null,
  p_qr_token text default null
)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  v_employee public.employees%rowtype;
  v_record public.attendance_records%rowtype;
  v_event_id uuid;
  v_existing_event public.attendance_events%rowtype;
  v_today date := (now() at time zone coalesce((
    select timezone from public.company_settings where company_id = p_company_id
  ), 'Asia/Kolkata'))::date;
  v_inside_geofence boolean := false;
  v_has_active_geofence boolean := false;
  v_remote_allowed boolean := false;
  v_qr_valid boolean := false;
  v_qr_token_id uuid;
begin
  if auth.uid() is null then
    raise exception 'Authentication required';
  end if;
  if p_event_type not in ('CHECK_IN','CHECK_OUT','BREAK_START','BREAK_END') then
    raise exception 'Unsupported attendance event';
  end if;
  if p_idempotency_key is null or char_length(trim(p_idempotency_key)) < 16 then
    raise exception 'A valid idempotency key is required';
  end if;
  if not public.has_company_access(p_company_id) then
    raise exception 'No access to company';
  end if;

  select *
  into v_employee
  from public.employees
  where company_id = p_company_id
    and user_id = auth.uid()
    and employment_status = 'ACTIVE'
  limit 1;
  if not found then
    raise exception 'No active employee profile is linked to this account';
  end if;

  select *
  into v_existing_event
  from public.attendance_events
  where company_id = p_company_id
    and idempotency_key = p_idempotency_key
  for update;
  if found then
    if v_existing_event.employee_id <> v_employee.id then
      raise exception 'Idempotency key belongs to another employee';
    end if;
    return v_existing_event.id;
  end if;

  select remote_attendance_enabled
  into v_remote_allowed
  from public.company_settings
  where company_id = p_company_id;
  v_remote_allowed := coalesce(v_remote_allowed, false);

  select exists (
    select 1
    from public.geofences
    where company_id = p_company_id and is_active
  ) into v_has_active_geofence;

  if p_latitude is not null and p_longitude is not null
     and p_latitude between -90 and 90
     and p_longitude between -180 and 180 then
    select exists (
      select 1
      from public.geofences g
      where g.company_id = p_company_id
        and g.is_active
        and 6371000 * 2 * asin(sqrt(
          sin(radians(p_latitude - g.latitude) / 2)^2 +
          cos(radians(g.latitude)) * cos(radians(p_latitude)) *
          sin(radians(p_longitude - g.longitude) / 2)^2
        )) <= g.radius_meters
    ) into v_inside_geofence;
  else
    v_inside_geofence := false;
  end if;

  if p_qr_token is not null and p_event_type in ('CHECK_IN','CHECK_OUT') then
    update public.qr_tokens
    set used_at = now()
    where company_id = p_company_id
      and token_hash = encode(public.pgcrypto_digest(trim(p_qr_token), 'sha256'), 'hex')
      and expires_at > now()
      and used_at is null
    returning id into v_qr_token_id;
    v_qr_valid := found;
  end if;

  if p_qr_token is not null
     and p_event_type in ('CHECK_IN','CHECK_OUT')
     and not v_qr_valid then
    raise exception 'QR attendance token is invalid, expired, or already used';
  end if;

  if p_event_type in ('CHECK_IN','CHECK_OUT')
     and v_has_active_geofence
     and not v_remote_allowed
     and not v_inside_geofence
     and not v_qr_valid then
    raise exception 'Attendance requires an active geofence, a valid QR token, or remote attendance permission';
  end if;

  select *
  into v_record
  from public.attendance_records
  where company_id = p_company_id
    and employee_id = v_employee.id
    and attendance_date = v_today
  for update;

  if p_event_type = 'CHECK_IN' then
    if found and v_record.check_in_at is not null then
      raise exception 'Employee has already checked in today';
    end if;
    insert into public.attendance_records (
      company_id, employee_id, attendance_date, status,
      check_in_at, check_in_lat, check_in_lng,
      verified, verification_status, idempotency_key, sync_status
    ) values (
      p_company_id, v_employee.id, v_today, 'PRESENT', now(),
      p_latitude, p_longitude, false, 'UNAVAILABLE', p_idempotency_key, 'SYNCED'
    )
    on conflict (company_id, employee_id, attendance_date)
    do update set
      check_in_at = coalesce(attendance_records.check_in_at, now()),
      check_in_lat = coalesce(attendance_records.check_in_lat, p_latitude),
      check_in_lng = coalesce(attendance_records.check_in_lng, p_longitude),
      sync_status = 'SYNCED',
      updated_at = now()
    returning * into v_record;
  elsif p_event_type = 'CHECK_OUT' then
    if not found or v_record.check_in_at is null then
      raise exception 'Check-in is required before check-out';
    end if;
    if v_record.check_out_at is not null then
      raise exception 'Employee has already checked out today';
    end if;
    if exists (
      select 1 from public.attendance_breaks
      where attendance_record_id = v_record.id and ended_at is null
    ) then
      raise exception 'All breaks must be ended before check-out';
    end if;
    update public.attendance_records
    set check_out_at = now(),
        check_out_lat = p_latitude,
        check_out_lng = p_longitude,
        sync_status = 'SYNCED',
        updated_at = now()
    where id = v_record.id
    returning * into v_record;
  elsif p_event_type = 'BREAK_START' then
    if not found or v_record.check_in_at is null or v_record.check_out_at is not null then
      raise exception 'A valid active check-in is required before starting a break';
    end if;
  elsif p_event_type = 'BREAK_END' then
    if not found or v_record.check_in_at is null or v_record.check_out_at is not null then
      raise exception 'A valid active check-in is required before ending a break';
    end if;
  end if;

  insert into public.attendance_events (
    company_id, employee_id, event_type, occurred_at, latitude, longitude,
    idempotency_key, payload, sync_status
  ) values (
    p_company_id, v_employee.id, p_event_type, now(), p_latitude, p_longitude,
    p_idempotency_key,
    jsonb_build_object(
      'inside_geofence', v_inside_geofence,
      'remote_allowed', v_remote_allowed,
      'qr_valid', v_qr_valid
    ),
    'SYNCED'
  )
  returning id into v_event_id;

  if p_event_type = 'BREAK_START' then
    insert into public.attendance_breaks (company_id, attendance_record_id, started_at)
    select p_company_id, v_record.id, now()
    where not exists (
      select 1
      from public.attendance_breaks
      where attendance_record_id = v_record.id and ended_at is null
    );
  elsif p_event_type = 'BREAK_END' then
    update public.attendance_breaks
    set ended_at = now()
    where attendance_record_id = v_record.id
      and ended_at is null
      and id = (
        select id
        from public.attendance_breaks
        where attendance_record_id = v_record.id and ended_at is null
        order by started_at desc
        limit 1
      );
  end if;

  return v_event_id;
end;
$$;

-- Replayed from 20261130000000_security_hardening.sql
revoke all on function public.record_attendance_event(uuid, text, text, double precision, double precision, text) from public, anon;

-- Replayed from 20261130000000_security_hardening.sql
grant execute on function public.record_attendance_event(uuid, text, text, double precision, double precision, text) to authenticated;

-- Replayed from 20261130000000_security_hardening.sql
create or replace function public.set_employee_access_status(
  p_company_id uuid,
  p_employee_id uuid,
  p_is_active boolean
)
returns boolean
language plpgsql
security definer
set search_path = public
as $$
declare
  v_employee public.employees%rowtype;
begin
  if auth.uid() is null then
    raise exception 'Authentication required';
  end if;
  if not public.has_company_role(p_company_id, array['COMPANY_ADMIN']::public.company_role[]) then
    raise exception 'Company admin permission required';
  end if;
  if p_is_active is null then
    raise exception 'Active status is required';
  end if;

  select * into v_employee
  from public.employees
  where id = p_employee_id and company_id = p_company_id
  for update;
  if not found then
    raise exception 'Employee not found';
  end if;

  update public.employees
  set employment_status = case when p_is_active then 'ACTIVE' else 'INACTIVE' end,
      updated_at = now()
  where id = p_employee_id and company_id = p_company_id;

  if v_employee.user_id is not null then
    if p_is_active then
      update public.company_members
      set is_active = true
      where company_id = p_company_id
        and user_id = v_employee.user_id
        and role = 'EMPLOYEE';
      if not found then
        insert into public.company_members (company_id, user_id, role, is_active)
        values (p_company_id, v_employee.user_id, 'EMPLOYEE', true)
        on conflict (company_id, user_id) do update
        set is_active = true
        where company_members.role = 'EMPLOYEE';
      end if;
    else
      update public.company_members
      set is_active = false
      where company_id = p_company_id
        and user_id = v_employee.user_id;
    end if;
  end if;

  insert into public.audit_logs (
    company_id, actor_id, action, entity_type, entity_id, before_state, after_state
  ) values (
    p_company_id, auth.uid(),
    case when p_is_active then 'REACTIVATE_EMPLOYEE_ACCESS' else 'DEACTIVATE_EMPLOYEE_ACCESS' end,
    'employee', p_employee_id,
    jsonb_build_object('employment_status', v_employee.employment_status),
    jsonb_build_object(
      'employment_status', case when p_is_active then 'ACTIVE' else 'INACTIVE' end,
      'all_company_memberships_revoked', not p_is_active
    )
  );
  return true;
end;
$$;

-- Replayed from 20261130000000_security_hardening.sql
revoke all on function public.set_employee_access_status(uuid, uuid, boolean) from public, anon;

-- Replayed from 20261130000000_security_hardening.sql
grant execute on function public.set_employee_access_status(uuid, uuid, boolean) to authenticated;

-- Replayed from 20261130000000_security_hardening.sql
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
  if p_storage_path is null or p_storage_path !~* (
    '^' || p_company_id::text || '/' || p_attendance_record_id::text ||
    '/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\.jpg$'
  ) then
    raise exception 'Verification image path is invalid';
  end if;
  if not public.has_company_access(p_company_id) then
    raise exception 'No access to company';
  end if;

  select * into v_record
  from public.attendance_records
  where id = p_attendance_record_id and company_id = p_company_id;
  if not found then
    raise exception 'Attendance record not found';
  end if;

  select * into v_employee
  from public.employees
  where id = v_record.employee_id
    and company_id = p_company_id
    and user_id = auth.uid()
    and employment_status = 'ACTIVE';
  if not found then
    raise exception 'Cannot attach biometric verification to another or inactive employee';
  end if;
  if v_employee.biometric_subject_id is null or char_length(trim(v_employee.biometric_subject_id)) < 8 then
    raise exception 'Employee biometric enrollment is required';
  end if;

  if not exists (
    select 1
    from storage.objects
    where bucket_id = 'attendance-verifications'
      and name = p_storage_path
  ) then
    raise exception 'Verification image was not uploaded to the attendance record';
  end if;

  select biometric_retention_days
  into v_retention_days
  from public.company_settings
  where company_id = p_company_id;
  v_retention_days := least(greatest(coalesce(v_retention_days, 30), 1), 365);

  insert into public.attendance_photos (
    company_id, attendance_record_id, storage_path, consent_at, retained_until
  ) values (
    p_company_id, p_attendance_record_id, p_storage_path, now(),
    now() + make_interval(days => v_retention_days)
  ) returning id into v_photo_id;

  insert into public.attendance_verifications (
    company_id, attendance_record_id, provider, verification_status,
    confidence, liveness_verified, verified_at,
    provider_subject_id
  ) values (
    p_company_id, p_attendance_record_id, null, 'UNAVAILABLE',
    null, false, null, v_employee.biometric_subject_id
  ) returning id into v_verification_id;

  update public.attendance_records
  set verified = false,
      verification_status = 'UNAVAILABLE',
      updated_at = now()
  where id = p_attendance_record_id;

  insert into public.audit_logs (
    company_id, actor_id, action, entity_type, entity_id, after_state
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

-- Replayed from 20261130000000_security_hardening.sql
revoke all on function public.record_attendance_biometric(uuid, uuid, text, boolean) from public, anon;

-- Replayed from 20261130000000_security_hardening.sql
grant execute on function public.record_attendance_biometric(uuid, uuid, text, boolean) to authenticated;

-- Replayed from 20261130000000_security_hardening.sql
revoke execute on function public.is_super_admin() from public, anon;

-- Replayed from 20261130000000_security_hardening.sql
revoke execute on function public.has_company_access(uuid) from public, anon;

-- Replayed from 20261130000000_security_hardening.sql
revoke execute on function public.has_company_role(uuid, public.company_role[]) from public, anon;

-- Replayed from 20261130000000_security_hardening.sql
grant execute on function public.is_super_admin() to authenticated;

-- Replayed from 20261130000000_security_hardening.sql
grant execute on function public.has_company_access(uuid) to authenticated;

-- Replayed from 20261130000000_security_hardening.sql
grant execute on function public.has_company_role(uuid, public.company_role[]) to authenticated;

-- Replayed from 20261130000100_phase2_security_remediation.sql
create or replace function public.is_super_admin()
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select coalesce(
    exists (
      select 1
      from public.platform_roles
      where user_id = auth.uid()
        and role = 'SUPER_ADMIN'
    ),
    false
  );
$$;

-- Replayed from 20261130000100_phase2_security_remediation.sql
create or replace function public.has_company_access(target_company_id uuid)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select public.is_super_admin() or exists (
    select 1
    from public.company_members cm
    join public.companies c on c.id = cm.company_id
    where cm.company_id = target_company_id
      and cm.user_id = auth.uid()
      and cm.is_active = true
      and c.status = 'ACTIVE'
  );
$$;

-- Replayed from 20261130000100_phase2_security_remediation.sql
create or replace function public.has_company_role(
  target_company_id uuid,
  required_roles public.company_role[]
)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select public.is_super_admin() or exists (
    select 1
    from public.company_members cm
    join public.companies c on c.id = cm.company_id
    where cm.company_id = target_company_id
      and cm.user_id = auth.uid()
      and cm.is_active = true
      and c.status = 'ACTIVE'
      and cm.role = any(required_roles)
  );
$$;

-- Replayed from 20261130000100_phase2_security_remediation.sql
revoke execute on function public.is_super_admin() from public, anon;

-- Replayed from 20261130000100_phase2_security_remediation.sql
revoke execute on function public.has_company_access(uuid) from public, anon;

-- Replayed from 20261130000100_phase2_security_remediation.sql
revoke execute on function public.has_company_role(uuid, public.company_role[]) from public, anon;

-- Replayed from 20261130000100_phase2_security_remediation.sql
grant execute on function public.is_super_admin() to authenticated;

-- Replayed from 20261130000100_phase2_security_remediation.sql
grant execute on function public.has_company_access(uuid) to authenticated;

-- Replayed from 20261130000100_phase2_security_remediation.sql
grant execute on function public.has_company_role(uuid, public.company_role[]) to authenticated;

-- Replayed from 20261130000100_phase2_security_remediation.sql
drop policy if exists employees_scoped_select on public.employees;

-- Replayed from 20261130000100_phase2_security_remediation.sql
DROP POLICY IF EXISTS employees_scoped_select ON public.employees;
create policy employees_scoped_select on public.employees
for select to authenticated using (
  public.has_company_access(company_id)
  and (
    (user_id = auth.uid() and employment_status = 'ACTIVE')
    or public.has_company_role(company_id, array['COMPANY_ADMIN','MANAGER']::public.company_role[])
  )
);

-- Replayed from 20261130000100_phase2_security_remediation.sql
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
set search_path = public
as $$
declare
  v_employee public.employees%rowtype;
  v_record public.attendance_records%rowtype;
  v_event public.attendance_events%rowtype;
  v_event_id uuid;
  v_occurred_at timestamptz := coalesce(p_occurred_at, now());
  v_server_now timestamptz := now();
  v_today date;
  v_inside_geofence boolean := false;
  v_has_active_geofence boolean := false;
  v_remote_allowed boolean := false;
  v_qr_valid boolean := false;
begin
  if auth.uid() is null then
    raise exception 'Authentication required';
  end if;

  if p_event_type not in ('CHECK_IN','CHECK_OUT','BREAK_START','BREAK_END') then
    raise exception 'Unsupported attendance event';
  end if;
  if p_idempotency_key is null or char_length(btrim(p_idempotency_key)) < 16 then
    raise exception 'A valid idempotency key is required';
  end if;
  if p_occurred_at is not null
     and (p_occurred_at < v_server_now - interval '24 hours'
          or p_occurred_at > v_server_now + interval '5 minutes') then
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

  select *
  into v_event
  from public.attendance_events
  where company_id = p_company_id
    and idempotency_key = btrim(p_idempotency_key)
  for update;
  if found then
    if v_event.employee_id <> v_employee.id then
      raise exception 'Idempotency key belongs to another employee';
    end if;
    return v_event.id;
  end if;

  v_today := (v_occurred_at at time zone coalesce((
    select timezone
    from public.company_settings
    where company_id = p_company_id
  ), 'UTC'))::date;

  select coalesce(remote_attendance_enabled, false)
  into v_remote_allowed
  from public.company_settings
  where company_id = p_company_id;

  select exists (
    select 1
    from public.geofences
    where company_id = p_company_id
      and is_active
  ) into v_has_active_geofence;

  if p_latitude is not null and p_longitude is not null then
    select exists (
      select 1
      from public.geofences g
      where g.company_id = p_company_id
        and g.is_active
        and 6371000 * 2 * asin(sqrt(
          sin(radians(p_latitude - g.latitude) / 2)^2 +
          cos(radians(g.latitude)) * cos(radians(p_latitude)) *
          sin(radians(p_longitude - g.longitude) / 2)^2
        )) <= g.radius_meters
    ) into v_inside_geofence;
  end if;

  if p_qr_token is not null
     and p_event_type in ('CHECK_IN','CHECK_OUT') then
    update public.qr_tokens
    set used_at = v_server_now
    where company_id = p_company_id
      and token_hash = encode(public.pgcrypto_digest(btrim(p_qr_token), 'sha256'), 'hex')
      and expires_at > v_server_now
      and (used_at is null or use_count < max_uses)
    returning id into v_event_id;
    v_qr_valid := found;
  end if;

  if p_qr_token is not null
     and p_event_type in ('CHECK_IN','CHECK_OUT')
     and not v_qr_valid then
    raise exception 'QR attendance token is invalid, expired, or already used';
  end if;

  if p_event_type in ('CHECK_IN','CHECK_OUT')
     and v_has_active_geofence
     and not v_remote_allowed
     and not v_inside_geofence
     and not v_qr_valid then
    raise exception 'Attendance requires an active geofence, a valid QR token, or remote attendance permission';
  end if;

  select *
  into v_record
  from public.attendance_records
  where company_id = p_company_id
    and employee_id = v_employee.id
    and attendance_date = v_today
  for update;

  if p_event_type = 'CHECK_IN' then
    if found and v_record.check_in_at is not null then
      raise exception 'Duplicate check-in: employee has already checked in';
    end if;
    insert into public.attendance_records (
      company_id, employee_id, attendance_date, status,
      check_in_at, check_in_lat, check_in_lng,
      verified, verification_status, idempotency_key, sync_status
    ) values (
      p_company_id, v_employee.id, v_today, 'PRESENT',
      v_occurred_at, p_latitude, p_longitude,
      false, 'UNAVAILABLE', p_idempotency_key, 'SYNCED'
    )
    on conflict (company_id, employee_id, attendance_date)
    do update set
      check_in_at = coalesce(attendance_records.check_in_at, v_occurred_at),
      check_in_lat = coalesce(attendance_records.check_in_lat, p_latitude),
      check_in_lng = coalesce(attendance_records.check_in_lng, p_longitude),
      sync_status = 'SYNCED',
      updated_at = v_server_now
    returning * into v_record;
  elsif p_event_type = 'CHECK_OUT' then
    if not found or v_record.check_in_at is null then
      raise exception 'Check-out requires a preceding check-in';
    end if;
    if v_record.check_out_at is not null then
      raise exception 'Duplicate check-out: employee has already checked out';
    end if;
    if v_occurred_at <= v_record.check_in_at then
      raise exception 'Check-out timestamp must be after check-in';
    end if;
    if exists (
      select 1
      from public.attendance_breaks
      where attendance_record_id = v_record.id
        and ended_at is null
    ) then
      raise exception 'Check-out is not allowed while a break is active';
    end if;
    update public.attendance_records
    set check_out_at = v_occurred_at,
        check_out_lat = p_latitude,
        check_out_lng = p_longitude,
        sync_status = 'SYNCED',
        updated_at = v_server_now
    where id = v_record.id
    returning * into v_record;
  elsif p_event_type = 'BREAK_START' then
    if not found or v_record.check_in_at is null or v_record.check_out_at is not null then
      raise exception 'BREAK_START requires an active check-in session';
    end if;
    if exists (
      select 1
      from public.attendance_breaks
      where attendance_record_id = v_record.id
        and ended_at is null
    ) then
      raise exception 'An active break already exists';
    end if;
  elsif p_event_type = 'BREAK_END' then
    if not found or v_record.check_in_at is null or v_record.check_out_at is not null then
      raise exception 'BREAK_END requires an active check-in session';
    end if;
    if not exists (
      select 1
      from public.attendance_breaks
      where attendance_record_id = v_record.id
        and ended_at is null
    ) then
      raise exception 'BREAK_END requires an active break';
    end if;
  end if;

  insert into public.attendance_events (
    company_id, employee_id, event_type, occurred_at, latitude, longitude,
    idempotency_key, payload, sync_status
  ) values (
    p_company_id, v_employee.id, p_event_type, v_occurred_at,
    p_latitude, p_longitude, btrim(p_idempotency_key),
    jsonb_build_object(
      'original_occurred_at', v_occurred_at,
      'inside_geofence', v_inside_geofence,
      'remote_allowed', v_remote_allowed,
      'qr_valid', v_qr_valid
    ),
    'SYNCED'
  )
  returning id into v_event_id;

  if p_event_type = 'BREAK_START' then
    insert into public.attendance_breaks (
      company_id, attendance_record_id, started_at
    ) values (
      p_company_id, v_record.id, v_occurred_at
    );
  elsif p_event_type = 'BREAK_END' then
    update public.attendance_breaks
    set ended_at = v_occurred_at
    where attendance_record_id = v_record.id
      and ended_at is null
      and id = (
        select id
        from public.attendance_breaks
        where attendance_record_id = v_record.id
          and ended_at is null
        order by started_at desc
        limit 1
      );
  end if;

  return v_event_id;
end;
$$;

-- Replayed from 20261130000100_phase2_security_remediation.sql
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
set search_path = public
as $$
  select public.record_attendance_event(
    p_company_id,
    p_event_type,
    p_idempotency_key,
    p_latitude,
    p_longitude,
    p_qr_token,
    null
  );
$$;

-- Replayed from 20261130000100_phase2_security_remediation.sql
revoke all on function public.record_attendance_event(uuid, text, text, double precision, double precision, text) from public, anon;

-- Replayed from 20261130000100_phase2_security_remediation.sql
revoke all on function public.record_attendance_event(uuid, text, text, double precision, double precision, text, timestamptz) from public, anon;

-- Replayed from 20261130000100_phase2_security_remediation.sql
grant execute on function public.record_attendance_event(uuid, text, text, double precision, double precision, text) to authenticated;

-- Replayed from 20261130000100_phase2_security_remediation.sql
grant execute on function public.record_attendance_event(uuid, text, text, double precision, double precision, text, timestamptz) to authenticated;

-- Replayed from 20261130000100_phase2_security_remediation.sql
drop policy if exists attendance_verifications_insert_owner on storage.objects;

-- Replayed from 20261130000100_phase2_security_remediation.sql
DROP POLICY IF EXISTS attendance_verifications_insert_owner ON storage.objects;
create policy attendance_verifications_insert_owner on storage.objects
for insert to authenticated
with check (
  bucket_id = 'attendance-verifications'
  and name ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\.jpg$'
  and exists (
    select 1
    from public.attendance_records ar
    join public.employees e on e.id = ar.employee_id
    where ar.id::text = split_part(name, '/', 2)
      and ar.company_id::text = split_part(name, '/', 1)
      and e.company_id = ar.company_id
      and e.user_id = auth.uid()
      and e.employment_status = 'ACTIVE'
      and public.has_company_access(ar.company_id)
  )
);

-- Replayed from 20261130000100_phase2_security_remediation.sql
drop policy if exists attendance_verifications_select_owner on storage.objects;

-- Replayed from 20261130000100_phase2_security_remediation.sql
DROP POLICY IF EXISTS attendance_verifications_select_owner ON storage.objects;
create policy attendance_verifications_select_owner on storage.objects
for select to authenticated
using (
  bucket_id = 'attendance-verifications'
  and exists (
    select 1
    from public.attendance_photos ap
    join public.attendance_records ar on ar.id = ap.attendance_record_id
    join public.employees e on e.id = ar.employee_id
    where ap.storage_path = name
      and ap.company_id = ar.company_id
      and (
        (e.user_id = auth.uid() and e.employment_status = 'ACTIVE')
        or public.has_company_role(ar.company_id, array['COMPANY_ADMIN']::public.company_role[])
      )
  )
);

-- Replayed from 20261130000100_phase2_security_remediation.sql
drop policy if exists attendance_verifications_delete_owner on storage.objects;

-- Replayed from 20261130000100_phase2_security_remediation.sql
DROP POLICY IF EXISTS attendance_verifications_delete_owner ON storage.objects;
create policy attendance_verifications_delete_owner on storage.objects
for delete to authenticated
using (
  bucket_id = 'attendance-verifications'
  and exists (
    select 1
    from public.attendance_photos ap
    join public.attendance_records ar on ar.id = ap.attendance_record_id
    join public.employees e on e.id = ar.employee_id
    where ap.storage_path = name
      and ap.company_id = ar.company_id
      and (
        (e.user_id = auth.uid() and e.employment_status = 'ACTIVE')
        or public.has_company_role(ar.company_id, array['COMPANY_ADMIN']::public.company_role[])
      )
  )
);

-- Replayed from 20261130000200_enterprise_qr_attendance.sql
create or replace function public.add_calendar_months(
  p_start timestamptz,
  p_months integer,
  p_timezone text default 'UTC'
)
returns timestamptz
language plpgsql
immutable
set search_path = public
as $$
declare
  v_zone text := coalesce(nullif(btrim(p_timezone), ''), 'UTC');
  v_local timestamp := p_start at time zone v_zone;
  v_month_index integer;
  v_target_year integer;
  v_target_month integer;
  v_target_day integer;
  v_last_day integer;
  v_local_result timestamp;
begin
  if not exists (select 1 from pg_timezone_names where name = v_zone) then
    raise exception 'Unknown timezone';
  end if;
  v_month_index :=
    (extract(year from v_local)::integer * 12)
    + (extract(month from v_local)::integer - 1)
    + p_months;
  v_target_year := floor(v_month_index / 12.0)::integer;
  v_target_month := (v_month_index % 12) + 1;
  v_last_day := extract(
    day from (
      (make_date(v_target_year, v_target_month, 1) + interval '1 month'
       - interval '1 day')::date
    )
  )::integer;
  v_target_day := least(extract(day from v_local)::integer, v_last_day);
  v_local_result := make_timestamp(
    v_target_year,
    v_target_month,
    v_target_day,
    extract(hour from v_local)::integer,
    extract(minute from v_local)::integer,
    extract(second from v_local)::double precision
  );
  return v_local_result at time zone v_zone;
end;
$$;

-- Replayed from 20261130000200_enterprise_qr_attendance.sql
revoke all on function public.add_calendar_months(timestamptz, integer, text) from public, anon;

-- Replayed from 20261130000200_enterprise_qr_attendance.sql
grant execute on function public.add_calendar_months(timestamptz, integer, text) to authenticated;

-- Replayed from 20261130000200_enterprise_qr_attendance.sql
create or replace function public.calculate_qr_expiry(
  p_valid_from timestamptz,
  p_valid_days integer,
  p_valid_months integer,
  p_valid_years integer,
  p_timezone text default 'UTC'
)
returns timestamptz
language plpgsql
immutable
set search_path = public
as $$
declare
  v_expiry timestamptz;
begin
  if p_valid_from is null then
    raise exception 'Valid-from date is required';
  end if;
  if coalesce(p_valid_days, 0) < 0
     or coalesce(p_valid_months, 0) < 0
     or coalesce(p_valid_years, 0) < 0
     or coalesce(p_valid_days, 0) + coalesce(p_valid_months, 0) + coalesce(p_valid_years, 0) = 0 then
    raise exception 'A positive validity duration is required';
  end if;
  v_expiry := public.add_calendar_months(
    p_valid_from,
    coalesce(p_valid_months, 0) + (coalesce(p_valid_years, 0) * 12),
    p_timezone
  );
  v_expiry := v_expiry + make_interval(days => coalesce(p_valid_days, 0));
  return v_expiry;
end;
$$;

-- Replayed from 20261130000200_enterprise_qr_attendance.sql
revoke all on function public.calculate_qr_expiry(timestamptz, integer, integer, integer, text) from public, anon;

-- Replayed from 20261130000200_enterprise_qr_attendance.sql
grant execute on function public.calculate_qr_expiry(timestamptz, integer, integer, integer, text) to authenticated;

-- Replayed from 20261130000200_enterprise_qr_attendance.sql
create or replace function public.create_enterprise_attendance_qr(
  p_company_id uuid,
  p_name text,
  p_branch_id uuid,
  p_location_name text,
  p_location_lat double precision,
  p_location_lng double precision,
  p_valid_from timestamptz,
  p_valid_days integer default 0,
  p_valid_months integer default 0,
  p_valid_years integer default 0,
  p_max_uses integer default 500,
  p_attendance_mode text default 'BOTH',
  p_prevent_duplicate boolean default true
)
returns table(qr_id uuid, token text, valid_from timestamptz, expires_at timestamptz)
language plpgsql
security definer
set search_path = public
as $$
declare
  v_token text;
  v_hash text;
  v_valid_from timestamptz := coalesce(p_valid_from, now());
  v_timezone text;
  v_expires_at timestamptz;
  v_qr_id uuid;
begin
  if auth.uid() is null then
    raise exception 'Authentication required';
  end if;
  if not public.has_company_role(p_company_id, array['COMPANY_ADMIN']::public.company_role[]) then
    raise exception 'Company admin permission required';
  end if;
  if char_length(btrim(coalesce(p_name, ''))) < 2 then
    raise exception 'QR name is required';
  end if;
  if p_max_uses is null or p_max_uses < 1 or p_max_uses > 1000000 then
    raise exception 'Maximum uses must be between 1 and 1000000';
  end if;
  if upper(coalesce(p_attendance_mode, '')) not in ('CHECK_IN','CHECK_OUT','BOTH') then
    raise exception 'Invalid attendance mode';
  end if;
  if (p_location_lat is null) <> (p_location_lng is null)
     or p_location_lat is not null and (p_location_lat < -90 or p_location_lat > 90)
     or p_location_lng is not null and (p_location_lng < -180 or p_location_lng > 180) then
    raise exception 'Invalid attendance location coordinates';
  end if;
  if p_branch_id is not null and not exists (
    select 1
    from public.company_branches
    where id = p_branch_id
      and company_id = p_company_id
      and is_active
  ) then
    raise exception 'Branch does not belong to this active company';
  end if;

  select timezone into v_timezone
  from public.company_settings
  where company_id = p_company_id;
  v_timezone := coalesce(nullif(v_timezone, ''), 'UTC');

  v_expires_at := public.calculate_qr_expiry(
    v_valid_from,
    coalesce(p_valid_days, 0),
    coalesce(p_valid_months, 0),
    coalesce(p_valid_years, 0),
    v_timezone
  );
  if v_expires_at <= v_valid_from then
    raise exception 'QR expiry must be after valid-from time';
  end if;

  if p_prevent_duplicate and p_branch_id is not null then
    perform pg_advisory_xact_lock(
      hashtextextended(p_company_id::text || ':' || p_branch_id::text, 0)
    );
  end if;

  if p_prevent_duplicate and p_branch_id is not null and exists (
    select 1
    from public.qr_tokens
    where company_id = p_company_id
      and branch_id = p_branch_id
      and status = 'ACTIVE'
      and public.qr_tokens.expires_at > now()
      and revoked_at is null
  ) then
    raise exception 'An active QR already exists for this branch';
  end if;

  v_token := encode(public.pgcrypto_random_bytes(32), 'hex');
  v_hash := encode(public.pgcrypto_digest(v_token, 'sha256'), 'hex');

  insert into public.qr_tokens (
    company_id, branch_id, name, token_hash, valid_from, expires_at,
    use_count, max_uses, status, attendance_mode, location_name,
    location_lat, location_lng, validity_days, validity_months,
    validity_years, qr_metadata
  ) values (
    p_company_id, p_branch_id, btrim(p_name), v_hash, v_valid_from, v_expires_at,
    0, p_max_uses, 'ACTIVE', upper(p_attendance_mode),
    nullif(btrim(coalesce(p_location_name, '')), ''),
    p_location_lat, p_location_lng,
    coalesce(p_valid_days, 0), coalesce(p_valid_months, 0), coalesce(p_valid_years, 0),
    jsonb_build_object(
      'created_by', auth.uid(),
      'timezone', v_timezone,
      'prevent_duplicate', coalesce(p_prevent_duplicate, true)
    )
  ) returning id into v_qr_id;

  insert into public.audit_logs (
    company_id, actor_id, action, entity_type, entity_id, after_state
  ) values (
    p_company_id, auth.uid(), 'CREATE_ENTERPRISE_ATTENDANCE_QR',
    'qr_token', v_qr_id,
    jsonb_build_object(
      'name', btrim(p_name),
      'branch_id', p_branch_id,
      'valid_from', v_valid_from,
      'expires_at', v_expires_at,
      'max_uses', p_max_uses,
      'attendance_mode', upper(p_attendance_mode)
    )
  );

  return query
  select v_qr_id, v_token, v_valid_from, v_expires_at;
end;
$$;

-- Replayed from 20261130000200_enterprise_qr_attendance.sql
revoke all on function public.create_enterprise_attendance_qr(
  uuid, text, uuid, text, double precision, double precision,
  timestamptz, integer, integer, integer, integer, text, boolean
) from public, anon;

-- Replayed from 20261130000200_enterprise_qr_attendance.sql
grant execute on function public.create_enterprise_attendance_qr(
  uuid, text, uuid, text, double precision, double precision,
  timestamptz, integer, integer, integer, integer, text, boolean
) to authenticated;

-- Replayed from 20261130000200_enterprise_qr_attendance.sql
create or replace function public.revoke_attendance_qr(p_qr_id uuid)
returns boolean
language plpgsql
security definer
set search_path = public
as $$
declare
  v_qr public.qr_tokens%rowtype;
begin
  if auth.uid() is null then
    raise exception 'Authentication required';
  end if;
  select *
  into v_qr
  from public.qr_tokens
  where id = p_qr_id
  for update;
  if not found then
    raise exception 'QR not found';
  end if;
  if not public.has_company_role(
    v_qr.company_id,
    array['COMPANY_ADMIN']::public.company_role[]
  ) then
    raise exception 'Company admin permission required';
  end if;
  if v_qr.status = 'REVOKED' then
    return true;
  end if;

  update public.qr_tokens
  set status = 'REVOKED',
      revoked_at = now(),
      revoked_by = auth.uid(),
      used_at = null,
      qr_metadata = qr_metadata || jsonb_build_object('revoked_by', auth.uid(), 'revoked_at', now())
  where id = p_qr_id;

  insert into public.audit_logs (
    company_id, actor_id, action, entity_type, entity_id, before_state, after_state
  ) values (
    v_qr.company_id, auth.uid(), 'REVOKE_ATTENDANCE_QR',
    'qr_token', p_qr_id, to_jsonb(v_qr),
    jsonb_build_object('status', 'REVOKED', 'revoked_at', now())
  );
  return true;
end;
$$;

-- Replayed from 20261130000200_enterprise_qr_attendance.sql
revoke all on function public.revoke_attendance_qr(uuid) from public, anon;

-- Replayed from 20261130000200_enterprise_qr_attendance.sql
grant execute on function public.revoke_attendance_qr(uuid) to authenticated;

-- Replayed from 20261130000200_enterprise_qr_attendance.sql
create or replace function public.count_attendance_qr_token_use()
returns trigger
language plpgsql
set search_path = public
as $$
begin
  if old.use_count = new.use_count
     and old.used_at is null
     and new.used_at is not null then
    new.use_count := old.use_count + 1;
    if new.use_count < new.max_uses then
      new.used_at := null;
    elsif new.status = 'ACTIVE' then
      new.status := 'EXPIRED';
    end if;
  end if;
  return new;
end;
$$;

-- Replayed from 20261130000200_enterprise_qr_attendance.sql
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
set search_path = public
as $$
declare
  v_employee public.employees%rowtype;
  v_record public.attendance_records%rowtype;
  v_event public.attendance_events%rowtype;
  v_qr public.qr_tokens%rowtype;
  v_event_id uuid;
  v_occurred_at timestamptz := coalesce(p_occurred_at, now());
  v_server_now timestamptz := now();
  v_today date;
  v_inside_geofence boolean := false;
  v_has_active_geofence boolean := false;
  v_remote_allowed boolean := false;
  v_qr_valid boolean := false;
begin
  if auth.uid() is null then raise exception 'Authentication required'; end if;
  if p_event_type not in ('CHECK_IN','CHECK_OUT','BREAK_START','BREAK_END') then
    raise exception 'Unsupported attendance event';
  end if;
  if p_idempotency_key is null or char_length(btrim(p_idempotency_key)) < 16 then
    raise exception 'A valid idempotency key is required';
  end if;
  if p_occurred_at is not null
     and (p_occurred_at < v_server_now - interval '24 hours'
          or p_occurred_at > v_server_now + interval '5 minutes') then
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

  select *
  into v_employee
  from public.employees
  where company_id = p_company_id
    and user_id = auth.uid()
    and employment_status = 'ACTIVE'
  for update;
  if not found then raise exception 'No active employee profile is linked to this account'; end if;

  select *
  into v_event
  from public.attendance_events
  where company_id = p_company_id
    and idempotency_key = btrim(p_idempotency_key)
  for update;
  if found then
    if v_event.employee_id <> v_employee.id then
      raise exception 'Idempotency key belongs to another employee';
    end if;
    return v_event.id;
  end if;

  v_today := (v_occurred_at at time zone coalesce((
    select timezone from public.company_settings where company_id = p_company_id
  ), 'UTC'))::date;

  select coalesce(remote_attendance_enabled, false)
  into v_remote_allowed
  from public.company_settings
  where company_id = p_company_id;

  if p_qr_token is not null
     and p_event_type in ('CHECK_IN','CHECK_OUT') then
    select *
    into v_qr
    from public.qr_tokens
    where company_id = p_company_id
      and token_hash = encode(public.pgcrypto_digest(btrim(p_qr_token), 'sha256'), 'hex')
    for update;
    if not found then
      raise exception 'Invalid QR attendance token';
    end if;
    if v_qr.status = 'REVOKED' or v_qr.revoked_at is not null then
      raise exception 'QR attendance token is revoked';
    end if;
    if v_qr.status = 'EXPIRED' or v_qr.expires_at <= v_server_now then
      raise exception 'QR attendance token is expired';
    end if;
    if v_qr.valid_from > v_server_now then
      raise exception 'QR attendance token is not active yet';
    end if;
    if v_qr.use_count >= v_qr.max_uses then
      raise exception 'QR attendance token usage limit reached';
    end if;
    if v_qr.attendance_mode <> 'BOTH'
       and v_qr.attendance_mode <> p_event_type then
      raise exception 'QR attendance token does not allow this event';
    end if;
    if v_qr.branch_id is not null
       and v_employee.branch_id is distinct from v_qr.branch_id then
      raise exception 'Employee does not belong to the QR branch';
    end if;

    update public.qr_tokens
    set use_count = use_count + 1,
        used_at = case
          when use_count + 1 >= max_uses then v_server_now
          else null
        end,
        status = case
          when use_count + 1 >= max_uses then 'EXPIRED'
          else status
        end,
        qr_metadata = qr_metadata || jsonb_build_object(
          'last_used_at', v_server_now,
          'last_used_by', auth.uid()
        )
    where id = v_qr.id;
    v_qr_valid := true;
  end if;

  select exists (
    select 1
    from public.geofences
    where company_id = p_company_id and is_active
  ) into v_has_active_geofence;

  if p_latitude is not null and p_longitude is not null then
    select exists (
      select 1
      from public.geofences g
      where g.company_id = p_company_id
        and g.is_active
        and 6371000 * 2 * asin(sqrt(
          sin(radians(p_latitude - g.latitude) / 2)^2 +
          cos(radians(g.latitude)) * cos(radians(p_latitude)) *
          sin(radians(p_longitude - g.longitude) / 2)^2
        )) <= g.radius_meters
    ) into v_inside_geofence;
  end if;

  if p_event_type in ('CHECK_IN','CHECK_OUT')
     and v_has_active_geofence
     and not v_remote_allowed
     and not v_inside_geofence
     and not v_qr_valid then
    raise exception 'Attendance requires an active geofence, a valid QR token, or remote attendance permission';
  end if;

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
    insert into public.attendance_records (
      company_id, employee_id, attendance_date, status, check_in_at,
      check_in_lat, check_in_lng, verified, verification_status,
      idempotency_key, sync_status
    ) values (
      p_company_id, v_employee.id, v_today, 'PRESENT', v_occurred_at,
      p_latitude, p_longitude, false, 'UNAVAILABLE', p_idempotency_key, 'SYNCED'
    )
    on conflict (company_id, employee_id, attendance_date)
    do update set
      check_in_at = coalesce(attendance_records.check_in_at, v_occurred_at),
      check_in_lat = coalesce(attendance_records.check_in_lat, p_latitude),
      check_in_lng = coalesce(attendance_records.check_in_lng, p_longitude),
      sync_status = 'SYNCED',
      updated_at = v_server_now
    returning * into v_record;
  elsif p_event_type = 'CHECK_OUT' then
    if not found or v_record.check_in_at is null then
      raise exception 'Check-out requires a preceding check-in';
    end if;
    if v_record.check_out_at is not null then
      raise exception 'Duplicate check-out';
    end if;
    if v_occurred_at <= v_record.check_in_at then
      raise exception 'Check-out timestamp must be after check-in';
    end if;
    if exists (
      select 1 from public.attendance_breaks
      where attendance_record_id = v_record.id and ended_at is null
    ) then
      raise exception 'Check-out is not allowed while a break is active';
    end if;
    update public.attendance_records
    set check_out_at = v_occurred_at,
        check_out_lat = p_latitude,
        check_out_lng = p_longitude,
        sync_status = 'SYNCED',
        updated_at = v_server_now
    where id = v_record.id
    returning * into v_record;
  elsif p_event_type = 'BREAK_START' then
    if not found or v_record.check_in_at is null or v_record.check_out_at is not null then
      raise exception 'BREAK_START requires an active check-in session';
    end if;
    if exists (
      select 1 from public.attendance_breaks
      where attendance_record_id = v_record.id and ended_at is null
    ) then
      raise exception 'An active break already exists';
    end if;
  elsif p_event_type = 'BREAK_END' then
    if not found or v_record.check_in_at is null or v_record.check_out_at is not null then
      raise exception 'BREAK_END requires an active check-in session';
    end if;
    if not exists (
      select 1 from public.attendance_breaks
      where attendance_record_id = v_record.id and ended_at is null
    ) then
      raise exception 'BREAK_END requires an active break';
    end if;
  end if;

  insert into public.attendance_events (
    company_id, employee_id, event_type, occurred_at, latitude, longitude,
    idempotency_key, payload, sync_status
  ) values (
    p_company_id, v_employee.id, p_event_type, v_occurred_at,
    p_latitude, p_longitude, btrim(p_idempotency_key),
    jsonb_build_object(
      'original_occurred_at', v_occurred_at,
      'inside_geofence', v_inside_geofence,
      'remote_allowed', v_remote_allowed,
      'qr_valid', v_qr_valid,
      'qr_id', v_qr.id
    ),
    'SYNCED'
  )
  returning id into v_event_id;

  if p_event_type = 'BREAK_START' then
    insert into public.attendance_breaks (
      company_id, attendance_record_id, started_at
    ) values (p_company_id, v_record.id, v_occurred_at);
  elsif p_event_type = 'BREAK_END' then
    update public.attendance_breaks
    set ended_at = v_occurred_at
    where attendance_record_id = v_record.id
      and ended_at is null
      and id = (
        select id
        from public.attendance_breaks
        where attendance_record_id = v_record.id and ended_at is null
        order by started_at desc
        limit 1
      );
  end if;

  return v_event_id;
end;
$$;

-- Replayed from 20261130000200_enterprise_qr_attendance.sql
revoke all on function public.record_attendance_event(
  uuid, text, text, double precision, double precision, text, timestamptz
) from public, anon;

-- Replayed from 20261130000200_enterprise_qr_attendance.sql
grant execute on function public.record_attendance_event(
  uuid, text, text, double precision, double precision, text, timestamptz
) to authenticated;

-- Replayed from 20261130000300_attendance_and_leave_grants.sql
-- Grant table-level read access required for QR and Leave & Shifts dashboards.
-- Row access remains restricted by qr_tokens_admin_select RLS policy.
revoke all on table public.qr_tokens from anon;

-- Replayed from 20261130000300_attendance_and_leave_grants.sql
grant select on table public.qr_tokens to authenticated;

-- Replayed from 20261130000300_attendance_and_leave_grants.sql
-- The 6-argument legacy attendance RPC remains available for existing clients.
grant execute on function public.record_attendance_event(
  uuid, text, text, double precision, double precision, text
) to authenticated;

-- Replayed from 20261130000300_attendance_and_leave_grants.sql
revoke execute on function public.record_attendance_event(
  uuid, text, text, double precision, double precision, text
) from anon, public;

-- Replayed from 20261130000300_attendance_and_leave_grants.sql
-- The 7-argument timestamp-aware overload used by offline replay.
grant execute on function public.record_attendance_event(
  uuid, text, text, double precision, double precision, text, timestamptz
) to authenticated;

-- Replayed from 20261130000300_attendance_and_leave_grants.sql
revoke execute on function public.record_attendance_event(
  uuid, text, text, double precision, double precision, text, timestamptz
) from anon, public;

-- Replayed from 20261130000300_attendance_and_leave_grants.sql
-- Existing Leave & Shifts direct reads; RLS continues to enforce row-level access.
revoke all on table
  public.leave_requests,
  public.leave_types,
  public.leave_balances,
  public.leave_approvals,
  public.shifts,
  public.company_holidays,
  public.employee_shifts
from anon;

-- Replayed from 20261130000300_attendance_and_leave_grants.sql
grant select on table
  public.leave_requests,
  public.leave_types,
  public.leave_balances,
  public.leave_approvals,
  public.shifts,
  public.company_holidays,
  public.employee_shifts
to authenticated;

-- Replayed from 20261130000300_attendance_and_leave_grants.sql
revoke all on function public.submit_leave_request(uuid, uuid, date, date, text) from public, anon;

-- Replayed from 20261130000300_attendance_and_leave_grants.sql
grant execute on function public.submit_leave_request(uuid, uuid, date, date, text) to authenticated;

-- Replayed from 20261130000300_attendance_and_leave_grants.sql
revoke all on function public.decide_leave_request(uuid, public.leave_status, text) from public, anon;

-- Replayed from 20261130000300_attendance_and_leave_grants.sql
grant execute on function public.decide_leave_request(uuid, public.leave_status, text) to authenticated;

-- Replayed from 20261130000300_attendance_and_leave_grants.sql
revoke all on function public.update_leave_request(uuid, uuid, date, date, text) from public, anon;

-- Replayed from 20261130000300_attendance_and_leave_grants.sql
grant execute on function public.update_leave_request(uuid, uuid, date, date, text) to authenticated;

-- Replayed from 20261130000300_attendance_and_leave_grants.sql
revoke all on function public.delete_leave_request(uuid) from public, anon;

-- Replayed from 20261130000300_attendance_and_leave_grants.sql
grant execute on function public.delete_leave_request(uuid) to authenticated;

-- Replayed from 20261130000400_qr_face_remediation.sql
create or replace function public.calculate_qr_expiry(
  p_valid_from timestamptz,
  p_valid_days integer,
  p_valid_months integer,
  p_valid_years integer,
  p_timezone text default 'UTC'
)
returns timestamptz
language plpgsql
immutable
set search_path = public
as $$
declare
  v_timezone text := coalesce(nullif(btrim(p_timezone), ''), 'UTC');
  v_local_expiry timestamp;
begin
  if p_valid_from is null then
    raise exception 'Valid-from date is required';
  end if;
  if coalesce(p_valid_days, 0) < 0
     or coalesce(p_valid_months, 0) < 0
     or coalesce(p_valid_years, 0) < 0
     or coalesce(p_valid_days, 0) + coalesce(p_valid_months, 0) + coalesce(p_valid_years, 0) = 0 then
    raise exception 'A positive validity duration is required';
  end if;

  v_local_expiry := public.add_calendar_months(
    p_valid_from,
    coalesce(p_valid_months, 0) + (coalesce(p_valid_years, 0) * 12),
    v_timezone
  ) at time zone v_timezone;
  v_local_expiry := v_local_expiry + make_interval(days => coalesce(p_valid_days, 0));
  return v_local_expiry at time zone v_timezone;
end;
$$;

-- Replayed from 20261130000400_qr_face_remediation.sql
revoke all on function public.calculate_qr_expiry(timestamptz, integer, integer, integer, text) from public, anon;

-- Replayed from 20261130000400_qr_face_remediation.sql
grant execute on function public.calculate_qr_expiry(timestamptz, integer, integer, integer, text) to authenticated;

-- Replayed from 20261130000400_qr_face_remediation.sql
revoke all on public.qr_tokens from public, anon, authenticated;

-- Replayed from 20261130000400_qr_face_remediation.sql
grant select (
  id, company_id, branch_id, expires_at, used_at, created_at, use_count, max_uses,
  name, valid_from, status, attendance_mode, location_name, location_lat, location_lng,
  revoked_at, revoked_by, validity_days, validity_months, validity_years, qr_metadata
) on public.qr_tokens to authenticated;

-- Replayed from 20261130000400_qr_face_remediation.sql
create or replace function public.create_enterprise_attendance_qr(
  p_company_id uuid,
  p_name text,
  p_branch_id uuid,
  p_location_name text,
  p_location_lat double precision,
  p_location_lng double precision,
  p_valid_from timestamptz,
  p_valid_days integer default 0,
  p_valid_months integer default 0,
  p_valid_years integer default 0,
  p_max_uses integer default 500,
  p_attendance_mode text default 'BOTH',
  p_prevent_duplicate boolean default true
)
returns table(qr_id uuid, token text, valid_from timestamptz, expires_at timestamptz)
language plpgsql
security definer
set search_path = public
as $$
declare
  v_token text;
  v_hash text;
  v_valid_from timestamptz := coalesce(p_valid_from, now());
  v_timezone text;
  v_expires_at timestamptz;
  v_qr_id uuid;
begin
  if auth.uid() is null then
    raise exception 'Authentication required';
  end if;
  if not public.has_company_role(p_company_id, array['COMPANY_ADMIN']::public.company_role[]) then
    raise exception 'Company admin permission required';
  end if;
  if char_length(btrim(coalesce(p_name, ''))) < 2 then
    raise exception 'QR name is required';
  end if;
  if p_max_uses is not null and (p_max_uses < 1 or p_max_uses > 1000000) then
    raise exception 'Maximum uses must be between 1 and 1000000';
  end if;
  if upper(coalesce(p_attendance_mode, '')) not in ('CHECK_IN','CHECK_OUT','BOTH') then
    raise exception 'Invalid attendance mode';
  end if;
  if (p_location_lat is null) <> (p_location_lng is null)
     or p_location_lat is not null and (p_location_lat < -90 or p_location_lat > 90)
     or p_location_lng is not null and (p_location_lng < -180 or p_location_lng > 180) then
    raise exception 'Invalid attendance location coordinates';
  end if;
  if p_branch_id is not null and not exists (
    select 1
    from public.company_branches
    where id = p_branch_id
      and company_id = p_company_id
      and is_active
  ) then
    raise exception 'Branch does not belong to this active company';
  end if;

  select timezone into v_timezone
  from public.company_settings
  where company_id = p_company_id;
  v_timezone := coalesce(nullif(v_timezone, ''), 'UTC');

  v_expires_at := public.calculate_qr_expiry(
    v_valid_from,
    coalesce(p_valid_days, 0),
    coalesce(p_valid_months, 0),
    coalesce(p_valid_years, 0),
    v_timezone
  );
  if v_expires_at <= v_valid_from then
    raise exception 'QR expiry must be after valid-from time';
  end if;

  if p_prevent_duplicate and p_branch_id is not null then
    perform pg_advisory_xact_lock(
      hashtextextended(p_company_id::text || ':' || p_branch_id::text, 0)
    );
  end if;

  if p_prevent_duplicate and p_branch_id is not null and exists (
    select 1
    from public.qr_tokens
    where company_id = p_company_id
      and branch_id = p_branch_id
      and status = 'ACTIVE'
      and public.qr_tokens.expires_at > now()
      and revoked_at is null
  ) then
    raise exception 'An active QR already exists for this branch';
  end if;

  v_token := encode(public.pgcrypto_random_bytes(32), 'hex');
  v_hash := encode(public.pgcrypto_digest(v_token, 'sha256'), 'hex');

  insert into public.qr_tokens (
    company_id, branch_id, name, token_hash, valid_from, expires_at,
    use_count, max_uses, status, attendance_mode, location_name,
    location_lat, location_lng, validity_days, validity_months,
    validity_years, qr_metadata
  ) values (
    p_company_id, p_branch_id, btrim(p_name), v_hash, v_valid_from, v_expires_at,
    0, p_max_uses, 'ACTIVE', upper(p_attendance_mode),
    nullif(btrim(coalesce(p_location_name, '')), ''),
    p_location_lat, p_location_lng,
    coalesce(p_valid_days, 0), coalesce(p_valid_months, 0), coalesce(p_valid_years, 0),
    jsonb_build_object(
      'created_by', auth.uid(),
      'timezone', v_timezone,
      'prevent_duplicate', coalesce(p_prevent_duplicate, true)
    )
  ) returning id into v_qr_id;

  insert into public.audit_logs (
    company_id, actor_id, action, entity_type, entity_id, after_state
  ) values (
    p_company_id, auth.uid(), 'CREATE_ENTERPRISE_ATTENDANCE_QR',
    'qr_token', v_qr_id,
    jsonb_build_object(
      'name', btrim(p_name),
      'branch_id', p_branch_id,
      'valid_from', v_valid_from,
      'expires_at', v_expires_at,
      'max_uses', p_max_uses,
      'attendance_mode', upper(p_attendance_mode)
    )
  );

  return query
  select v_qr_id, v_token, v_valid_from, v_expires_at;
end;
$$;

-- Replayed from 20261130000400_qr_face_remediation.sql
revoke all on function public.create_enterprise_attendance_qr(
  uuid, text, uuid, text, double precision, double precision,
  timestamptz, integer, integer, integer, integer, text, boolean
) from public, anon;

-- Replayed from 20261130000400_qr_face_remediation.sql
grant execute on function public.create_enterprise_attendance_qr(
  uuid, text, uuid, text, double precision, double precision,
  timestamptz, integer, integer, integer, integer, text, boolean
) to authenticated;

-- Replayed from 20261130000400_qr_face_remediation.sql
create or replace function public.regenerate_enterprise_attendance_qr(p_qr_id uuid)
returns table(qr_id uuid, token text, valid_from timestamptz, expires_at timestamptz)
language plpgsql
security definer
set search_path = public
as $$
declare
  v_old public.qr_tokens%rowtype;
  v_new record;
begin
  if auth.uid() is null then
    raise exception 'Authentication required';
  end if;

  select *
  into v_old
  from public.qr_tokens
  where id = p_qr_id
  for update;
  if not found then
    raise exception 'QR not found';
  end if;
  if not public.has_company_role(v_old.company_id, array['COMPANY_ADMIN']::public.company_role[]) then
    raise exception 'Company admin permission required';
  end if;

  if v_old.status <> 'REVOKED' then
    update public.qr_tokens
    set status = 'REVOKED',
        revoked_at = now(),
        revoked_by = auth.uid(),
        qr_metadata = qr_metadata || jsonb_build_object('revoked_by', auth.uid(), 'revoked_at', now(), 'replaced_by', true)
    where id = p_qr_id;

    insert into public.audit_logs (
      company_id, actor_id, action, entity_type, entity_id, before_state, after_state
    ) values (
      v_old.company_id, auth.uid(), 'REVOKE_ATTENDANCE_QR_FOR_REGENERATION',
      'qr_token', p_qr_id, to_jsonb(v_old),
      jsonb_build_object('status', 'REVOKED', 'revoked_at', now())
    );
  end if;

  select *
  into v_new
  from public.create_enterprise_attendance_qr(
    v_old.company_id,
    v_old.name,
    v_old.branch_id,
    v_old.location_name,
    v_old.location_lat,
    v_old.location_lng,
    now(),
    v_old.validity_days,
    v_old.validity_months,
    v_old.validity_years,
    v_old.max_uses,
    v_old.attendance_mode,
    true
  );

  return query select v_new.qr_id, v_new.token, v_new.valid_from, v_new.expires_at;
end;
$$;

-- Replayed from 20261130000400_qr_face_remediation.sql
revoke all on function public.regenerate_enterprise_attendance_qr(uuid) from public, anon;

-- Replayed from 20261130000400_qr_face_remediation.sql
grant execute on function public.regenerate_enterprise_attendance_qr(uuid) to authenticated;

-- Replayed from 20261130000400_qr_face_remediation.sql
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
  if p_consent is distinct from true then
    raise exception 'Explicit biometric consent is required';
  end if;
  if p_storage_path is null or p_storage_path !~* (
    '^' || p_company_id::text || '/' || p_attendance_record_id::text ||
    '/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\.jpg$'
  ) then
    raise exception 'Verification image path is invalid';
  end if;
  if not public.has_company_access(p_company_id) then
    raise exception 'No active access to company';
  end if;

  select *
  into v_record
  from public.attendance_records
  where id = p_attendance_record_id
    and company_id = p_company_id
  for update;
  if not found then
    raise exception 'Attendance record not found';
  end if;

  select *
  into v_employee
  from public.employees
  where id = v_record.employee_id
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
    select 1
    from storage.objects
    where bucket_id = 'attendance-verifications'
      and name = p_storage_path
  ) then
    raise exception 'Verification image was not uploaded to the attendance record';
  end if;

  select least(greatest(coalesce(biometric_retention_days, 30), 1), 365)
  into v_retention_days
  from public.company_settings
  where company_id = p_company_id;
  v_retention_days := coalesce(v_retention_days, 30);

  insert into public.attendance_photos (
    company_id, attendance_record_id, storage_path, consent_at, retained_until
  ) values (
    p_company_id, p_attendance_record_id, p_storage_path, now(),
    now() + make_interval(days => v_retention_days)
  ) returning id into v_photo_id;

  insert into public.attendance_verifications (
    company_id, attendance_record_id, photo_id, provider, verification_status,
    confidence, liveness_verified, verified_at, provider_subject_id
  ) values (
    p_company_id, p_attendance_record_id, v_photo_id, 'CONFIGURED_PROVIDER', 'PENDING',
    null, false, null, v_employee.biometric_subject_id
  ) returning id into v_verification_id;

  update public.attendance_records
  set verified = false,
      verification_status = 'PENDING',
      updated_at = now()
  where id = p_attendance_record_id
    and company_id = p_company_id;

  insert into public.audit_logs (
    company_id, actor_id, action, entity_type, entity_id, after_state
  ) values (
    p_company_id, auth.uid(), 'SUBMIT_BIOMETRIC_CONSENT',
    'attendance_record', p_attendance_record_id,
    jsonb_build_object(
      'photo_id', v_photo_id,
      'verification_id', v_verification_id,
      'verification_status', 'PENDING',
      'retention_days', v_retention_days
    )
  );
  return v_verification_id;
end;
$$;

-- Replayed from 20261130000400_qr_face_remediation.sql
revoke all on function public.record_attendance_biometric(uuid, uuid, text, boolean) from public, anon;

-- Replayed from 20261130000400_qr_face_remediation.sql
grant execute on function public.record_attendance_biometric(uuid, uuid, text, boolean) to authenticated;

-- Replayed from 20261130000400_qr_face_remediation.sql
create or replace function public.enforce_qr_geofence()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  v_employee_branch_id uuid;
  v_qr_branch_id uuid;
begin
  if new.payload->>'qr_id' is null then
    return new;
  end if;

  if new.payload->>'qr_id' !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' then
    raise exception 'QR attendance reference is invalid';
  end if;

  if new.event_type not in ('CHECK_IN','CHECK_OUT') then
    return new;
  end if;

  if new.latitude is null or new.longitude is null then
    raise exception 'QR attendance requires GPS coordinates inside an active geofence';
  end if;

  select branch_id
  into v_qr_branch_id
  from public.qr_tokens
  where id = (new.payload->>'qr_id')::uuid
    and company_id = new.company_id;
  if not found then
    raise exception 'Attendance QR does not belong to this company';
  end if;

  select branch_id
  into v_employee_branch_id
  from public.employees
  where id = new.employee_id
    and company_id = new.company_id
    and employment_status = 'ACTIVE';

  if not found or not exists (
    select 1
    from public.geofences g
    where g.company_id = new.company_id
      and g.is_active
      and (
        (v_qr_branch_id is not null and g.branch_id = v_qr_branch_id)
        or (
          v_qr_branch_id is null
          and (g.branch_id is null or g.branch_id = v_employee_branch_id)
        )
      )
      and 6371000 * 2 * asin(sqrt(
        sin(radians(new.latitude - g.latitude) / 2)^2 +
        cos(radians(g.latitude)) * cos(radians(new.latitude)) *
        sin(radians(new.longitude - g.longitude) / 2)^2
      )) <= g.radius_meters
  ) then
    raise exception 'QR attendance requires GPS inside an active geofence for the employee branch';
  end if;

  return new;
end;
$$;

-- Replayed from 20261130000400_qr_face_remediation.sql
drop trigger if exists attendance_events_enforce_qr_geofence on public.attendance_events;

-- Replayed from 20261130000400_qr_face_remediation.sql
DROP TRIGGER IF EXISTS attendance_events_enforce_qr_geofence ON public.attendance_events;
create trigger attendance_events_enforce_qr_geofence
before insert on public.attendance_events
for each row execute function public.enforce_qr_geofence();

-- Replayed from 20261130000400_qr_face_remediation.sql
revoke all on function public.enforce_qr_geofence() from public, anon, authenticated;

-- Replayed from 20261130000400_qr_face_remediation.sql
create or replace function public.validate_geofence_tenant_branch()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if new.branch_id is not null and not exists (
    select 1
    from public.company_branches b
    where b.id = new.branch_id
      and b.company_id = new.company_id
  ) then
    raise exception 'Geofence branch must belong to the same company';
  end if;
  return new;
end;
$$;

-- Replayed from 20261130000400_qr_face_remediation.sql
drop trigger if exists geofences_validate_tenant_branch on public.geofences;

-- Replayed from 20261130000400_qr_face_remediation.sql
DROP TRIGGER IF EXISTS geofences_validate_tenant_branch ON public.geofences;
create trigger geofences_validate_tenant_branch
before insert or update of company_id, branch_id on public.geofences
for each row execute function public.validate_geofence_tenant_branch();

-- Replayed from 20261130000400_qr_face_remediation.sql
revoke all on function public.validate_geofence_tenant_branch() from public, anon, authenticated;

-- Replayed from 20261130000400_qr_face_remediation.sql
grant select, insert, update, delete on public.geofences to authenticated;

-- Replayed from 20261130000400_qr_face_remediation.sql
revoke all on public.geofences from anon;

-- Replayed from 20261130000400_qr_face_remediation.sql
drop policy if exists geofences_admin_insert on public.geofences;

-- Replayed from 20261130000400_qr_face_remediation.sql
DROP POLICY IF EXISTS geofences_admin_insert ON public.geofences;
create policy geofences_admin_insert on public.geofences
for insert to authenticated
with check (public.has_company_role(company_id, array['COMPANY_ADMIN']::public.company_role[]));

-- Replayed from 20261130000400_qr_face_remediation.sql
drop policy if exists geofences_admin_update on public.geofences;

-- Replayed from 20261130000400_qr_face_remediation.sql
DROP POLICY IF EXISTS geofences_admin_update ON public.geofences;
create policy geofences_admin_update on public.geofences
for update to authenticated
using (public.has_company_role(company_id, array['COMPANY_ADMIN']::public.company_role[]))
with check (public.has_company_role(company_id, array['COMPANY_ADMIN']::public.company_role[]));

-- Replayed from 20261130000400_qr_face_remediation.sql
drop policy if exists geofences_admin_delete on public.geofences;

-- Replayed from 20261130000400_qr_face_remediation.sql
DROP POLICY IF EXISTS geofences_admin_delete ON public.geofences;
create policy geofences_admin_delete on public.geofences
for delete to authenticated
using (public.has_company_role(company_id, array['COMPANY_ADMIN']::public.company_role[]));

-- Replayed from 20261130000400_qr_face_remediation.sql
create or replace function public.audit_geofence_change()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  v_company_id uuid;
  v_geofence_id uuid;
  v_action text;
  v_before jsonb;
  v_after jsonb;
begin
  if tg_op = 'DELETE' then
    v_company_id := old.company_id;
    v_geofence_id := old.id;
    v_action := 'DELETE_GEOFENCE';
    v_before := to_jsonb(old);
  elsif tg_op = 'UPDATE' then
    v_company_id := new.company_id;
    v_geofence_id := new.id;
    v_action := 'UPDATE_GEOFENCE';
    v_before := to_jsonb(old);
    v_after := to_jsonb(new);
  else
    v_company_id := new.company_id;
    v_geofence_id := new.id;
    v_action := 'CREATE_GEOFENCE';
    v_after := to_jsonb(new);
  end if;

  insert into public.audit_logs (
    company_id, actor_id, action, entity_type, entity_id, before_state, after_state
  ) values (
    v_company_id, auth.uid(), v_action, 'geofence', v_geofence_id, v_before, v_after
  );

  if tg_op = 'DELETE' then return old; end if;
  return new;
end;
$$;

-- Replayed from 20261130000400_qr_face_remediation.sql
drop trigger if exists geofences_audit_changes on public.geofences;

-- Replayed from 20261130000400_qr_face_remediation.sql
DROP TRIGGER IF EXISTS geofences_audit_changes ON public.geofences;
create trigger geofences_audit_changes
after insert or update or delete on public.geofences
for each row execute function public.audit_geofence_change();

-- Replayed from 20261130000400_qr_face_remediation.sql
revoke all on function public.audit_geofence_change() from public, anon, authenticated;

-- Replayed from 20261130000400_qr_face_remediation.sql
create or replace function public.revoke_biometric_enrollment_on_deactivation()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if old.employment_status = 'ACTIVE' and new.employment_status <> 'ACTIVE' then
    new.biometric_consent_revoked_at := coalesce(new.biometric_consent_revoked_at, now());
    new.biometric_enrollment_status := case
      when new.biometric_subject_id is null then 'NOT_ENROLLED'
      else 'REVOKED'
    end;
    new.biometric_deletion_pending := new.biometric_subject_id is not null;
  end if;
  return new;
end;
$$;

-- Replayed from 20261130000400_qr_face_remediation.sql
drop trigger if exists employees_revoke_biometric_on_deactivation on public.employees;

-- Replayed from 20261130000400_qr_face_remediation.sql
DROP TRIGGER IF EXISTS employees_revoke_biometric_on_deactivation ON public.employees;
create trigger employees_revoke_biometric_on_deactivation
before update of employment_status on public.employees
for each row execute function public.revoke_biometric_enrollment_on_deactivation();

-- Replayed from 20261130000400_qr_face_remediation.sql
revoke all on function public.revoke_biometric_enrollment_on_deactivation() from public, anon, authenticated;

-- Replayed from 20261130000500_attendance_read_permission_remediation.sql
-- Restore direct authenticated reads while preserving the existing RLS policies.
-- These tables are read by Company Admin team attendance and QR timezone screens.

revoke all on table public.attendance_verifications from anon, public;

-- Replayed from 20261130000500_attendance_read_permission_remediation.sql
revoke all on table public.company_settings from anon, public;

-- Replayed from 20261130000500_attendance_read_permission_remediation.sql
grant select on table public.attendance_verifications to authenticated;

-- Replayed from 20261130000500_attendance_read_permission_remediation.sql
grant select on table public.company_settings to authenticated;

-- Replayed from 20261130000600_attendance_attempts.sql
create or replace function public.validate_attendance_evidence_tenant()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  v_new jsonb;
  v_record_employee_id uuid;
  v_attempt_employee_id uuid;
  v_attempt_user_id uuid;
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
    select employee_id, user_id
    into v_attempt_employee_id, v_attempt_user_id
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

-- Replayed from 20261130000600_attendance_attempts.sql
DROP TRIGGER IF EXISTS attendance_photos_validate_tenant ON public.attendance_photos;
create trigger attendance_photos_validate_tenant
before insert or update on public.attendance_photos
for each row execute function public.validate_attendance_evidence_tenant();

-- Replayed from 20261130000600_attendance_attempts.sql
DROP TRIGGER IF EXISTS attendance_verifications_validate_tenant ON public.attendance_verifications;
create trigger attendance_verifications_validate_tenant
before insert or update on public.attendance_verifications
for each row execute function public.validate_attendance_evidence_tenant();

-- Replayed from 20261130000600_attendance_attempts.sql
create or replace function public.enforce_attempt_attendance_event()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  v_attempt public.attendance_attempts%rowtype;
  v_verification public.attendance_verifications%rowtype;
begin
  if new.event_type not in ('CHECK_IN', 'CHECK_OUT') then
    return new;
  end if;
  if new.attendance_attempt_id is null or new.verification_id is null then
    raise exception 'Check-in and check-out require a finalized face-verified attendance attempt';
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
     or v_attempt.state <> 'VERIFIED'
     or v_attempt.expires_at <= now() then
    raise exception 'Attendance attempt is invalid or not face verified';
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
  return new;
end;
$$;

-- Replayed from 20261130000600_attendance_attempts.sql
DROP TRIGGER IF EXISTS attendance_events_require_verified_attempt ON public.attendance_events;
create trigger attendance_events_require_verified_attempt
before insert on public.attendance_events
for each row execute function public.enforce_attempt_attendance_event();

-- Replayed from 20261130000600_attendance_attempts.sql
alter table public.attendance_attempts enable row level security;

-- Replayed from 20261130000600_attendance_attempts.sql
alter table public.attendance_attempts force row level security;

-- Replayed from 20261130000600_attendance_attempts.sql
revoke all on public.attendance_attempts from public, anon, authenticated;

-- Replayed from 20261130000600_attendance_attempts.sql
grant select on public.attendance_attempts to authenticated;

-- Replayed from 20261130000600_attendance_attempts.sql
grant select, insert, update, delete on public.attendance_attempts to service_role;

-- Replayed from 20261130000600_attendance_attempts.sql
DROP POLICY IF EXISTS attendance_attempts_scoped_select ON public.attendance_attempts;
create policy attendance_attempts_scoped_select
on public.attendance_attempts
for select to authenticated
using (
  public.has_company_access(company_id)
  and (
    user_id = auth.uid()
    or public.has_company_role(company_id, array['COMPANY_ADMIN', 'MANAGER']::public.company_role[])
  )
);

-- Replayed from 20261130000600_attendance_attempts.sql
revoke insert, update, delete on public.attendance_photos, public.attendance_verifications
  from public, anon, authenticated;

-- Replayed from 20261130000600_attendance_attempts.sql
grant select, insert, update, delete on public.attendance_photos, public.attendance_verifications
  to service_role;

-- Replayed from 20261130000600_attendance_attempts.sql
drop policy if exists attendance_photos_owner_select on public.attendance_photos;

-- Replayed from 20261130000600_attendance_attempts.sql
drop policy if exists attendance_photos_scoped_select on public.attendance_photos;

-- Replayed from 20261130000600_attendance_attempts.sql
DROP POLICY IF EXISTS attendance_photos_attempt_scoped_select ON public.attendance_photos;
create policy attendance_photos_attempt_scoped_select
on public.attendance_photos
for select to authenticated
using (
  public.has_company_access(company_id)
  and (
    exists (
      select 1 from public.employees employee
      where employee.id = attendance_photos.employee_id
        and employee.company_id = attendance_photos.company_id
        and employee.user_id = auth.uid()
        and employee.employment_status = 'ACTIVE'
    )
    or public.has_company_role(company_id, array['COMPANY_ADMIN', 'MANAGER']::public.company_role[])
  )
);

-- Replayed from 20261130000600_attendance_attempts.sql
drop policy if exists attendance_verifications_owner_select on public.attendance_verifications;

-- Replayed from 20261130000600_attendance_attempts.sql
drop policy if exists attendance_verifications_scoped_select on public.attendance_verifications;

-- Replayed from 20261130000600_attendance_attempts.sql
DROP POLICY IF EXISTS attendance_verifications_attempt_scoped_select ON public.attendance_verifications;
create policy attendance_verifications_attempt_scoped_select
on public.attendance_verifications
for select to authenticated
using (
  public.has_company_access(company_id)
  and (
    exists (
      select 1 from public.employees employee
      where employee.id = attendance_verifications.employee_id
        and employee.company_id = attendance_verifications.company_id
        and employee.user_id = auth.uid()
        and employee.employment_status = 'ACTIVE'
    )
    or public.has_company_role(company_id, array['COMPANY_ADMIN', 'MANAGER']::public.company_role[])
  )
);

-- Replayed from 20261130000600_attendance_attempts.sql
drop policy if exists attendance_verifications_insert_owner on storage.objects;

-- Replayed from 20261130000600_attendance_attempts.sql
DROP POLICY IF EXISTS attendance_verifications_insert_owner ON storage.objects;
create policy attendance_verifications_insert_owner on storage.objects
for insert to authenticated
with check (
  bucket_id = 'attendance-verifications'
  and (
    (
      name ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\.jpg$'
      and exists (
        select 1
        from public.attendance_attempts attempt
        join public.employees employee
          on employee.id = attempt.employee_id
         and employee.company_id = attempt.company_id
        where attempt.id::text = split_part(name, '/', 2)
          and attempt.company_id::text = split_part(name, '/', 1)
          and attempt.user_id = auth.uid()
          and attempt.state in ('STARTED', 'VERIFYING')
          and attempt.expires_at > now()
          and employee.user_id = auth.uid()
          and employee.employment_status = 'ACTIVE'
          and public.has_company_access(attempt.company_id)
      )
    )
    or (
      name ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\.jpg$'
      and exists (
        select 1
        from public.attendance_records record
        join public.employees employee on employee.id = record.employee_id
        where record.id::text = split_part(name, '/', 2)
          and record.company_id::text = split_part(name, '/', 1)
          and employee.user_id = auth.uid()
          and employee.employment_status = 'ACTIVE'
          and public.has_company_access(record.company_id)
      )
    )
  )
);

-- Replayed from 20261130000600_attendance_attempts.sql
drop policy if exists attendance_verifications_select_owner on storage.objects;

-- Replayed from 20261130000600_attendance_attempts.sql
DROP POLICY IF EXISTS attendance_verifications_select_owner ON storage.objects;
create policy attendance_verifications_select_owner on storage.objects
for select to authenticated
using (
  bucket_id = 'attendance-verifications'
  and exists (
    select 1
    from public.attendance_photos photo
    where photo.storage_path = name
      and public.has_company_access(photo.company_id)
      and (
        exists (
          select 1 from public.employees employee
          where employee.id = photo.employee_id
            and employee.company_id = photo.company_id
            and employee.user_id = auth.uid()
            and employee.employment_status = 'ACTIVE'
        )
        or public.has_company_role(photo.company_id, array['COMPANY_ADMIN', 'MANAGER']::public.company_role[])
      )
  )
);

-- Replayed from 20261130000600_attendance_attempts.sql
drop policy if exists attendance_verifications_delete_owner on storage.objects;

-- Replayed from 20261130000600_attendance_attempts.sql
DROP POLICY IF EXISTS attendance_verifications_delete_owner ON storage.objects;
create policy attendance_verifications_delete_owner on storage.objects
for delete to authenticated
using (
  bucket_id = 'attendance-verifications'
  and exists (
    select 1
    from public.attendance_photos photo
    where photo.storage_path = name
      and public.has_company_access(photo.company_id)
      and (
        exists (
          select 1 from public.employees employee
          where employee.id = photo.employee_id
            and employee.company_id = photo.company_id
            and employee.user_id = auth.uid()
            and employee.employment_status = 'ACTIVE'
        )
        or public.has_company_role(photo.company_id, array['COMPANY_ADMIN', 'MANAGER']::public.company_role[])
      )
  )
);

-- Replayed from 20261130000600_attendance_attempts.sql
revoke all on function public.validate_attendance_evidence_tenant() from public, anon, authenticated;

-- Replayed from 20261130000600_attendance_attempts.sql
revoke all on function public.enforce_attempt_attendance_event() from public, anon, authenticated;

-- Replayed from 20261130000700_mandatory_face_attendance.sql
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
set search_path = public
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
      and token_hash = encode(public.pgcrypto_digest(btrim(p_qr_token), 'sha256'), 'hex')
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

-- Replayed from 20261130000700_mandatory_face_attendance.sql
DROP FUNCTION IF EXISTS public.record_attendance_biometric(uuid, uuid, text, boolean);

-- Replayed from 20261130000700_mandatory_face_attendance.sql
CREATE OR REPLACE FUNCTION public.record_attendance_biometric(
  p_company_id uuid,
  p_attendance_attempt_id uuid,
  p_storage_path text,
  p_consent boolean
)
returns uuid
language plpgsql
security definer
set search_path = public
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

-- Replayed from 20261130000700_mandatory_face_attendance.sql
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
set search_path = public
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

-- Replayed from 20261130000700_mandatory_face_attendance.sql
create or replace function public.finalize_attendance_attempt(p_attempt_id uuid)
returns uuid
language plpgsql
security definer
set search_path = public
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

-- Replayed from 20261130000700_mandatory_face_attendance.sql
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
set search_path = public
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

-- Replayed from 20261130000700_mandatory_face_attendance.sql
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
set search_path = public
as $$
  select public.record_attendance_event(
    p_company_id, p_event_type, p_idempotency_key, p_latitude,
    p_longitude, p_qr_token, null
  );
$$;

-- Replayed from 20261130000700_mandatory_face_attendance.sql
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

-- Replayed from 20261130000700_mandatory_face_attendance.sql
create or replace function public.guard_attendance_record_attempt_write()
returns trigger
language plpgsql
security definer
set search_path = public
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

-- Replayed from 20261130000700_mandatory_face_attendance.sql
drop trigger if exists attendance_records_require_verified_attempt on public.attendance_records;

-- Replayed from 20261130000700_mandatory_face_attendance.sql
DROP TRIGGER IF EXISTS attendance_records_require_verified_attempt ON public.attendance_records;
create trigger attendance_records_require_verified_attempt
before insert or update of check_in_at, check_out_at on public.attendance_records
for each row execute function public.guard_attendance_record_attempt_write();

-- Replayed from 20261130000700_mandatory_face_attendance.sql
revoke all on function public.begin_attendance_attempt(uuid, text, text, double precision, double precision, text) from public, anon;

-- Replayed from 20261130000700_mandatory_face_attendance.sql
grant execute on function public.begin_attendance_attempt(uuid, text, text, double precision, double precision, text) to authenticated;

-- Replayed from 20261130000700_mandatory_face_attendance.sql
revoke all on function public.finalize_attendance_attempt(uuid) from public, anon;

-- Replayed from 20261130000700_mandatory_face_attendance.sql
grant execute on function public.finalize_attendance_attempt(uuid) to authenticated;

-- Replayed from 20261130000700_mandatory_face_attendance.sql
revoke all on function public.record_attendance_biometric(uuid, uuid, text, boolean) from public, anon;

-- Replayed from 20261130000700_mandatory_face_attendance.sql
grant execute on function public.record_attendance_biometric(uuid, uuid, text, boolean) to authenticated;

-- Replayed from 20261130000700_mandatory_face_attendance.sql
revoke all on function public.complete_attendance_attempt_verification(
  uuid, uuid, text, boolean, boolean, numeric, numeric, text, text, text, text, jsonb, text
) from public, anon, authenticated;

-- Replayed from 20261130000700_mandatory_face_attendance.sql
grant execute on function public.complete_attendance_attempt_verification(
  uuid, uuid, text, boolean, boolean, numeric, numeric, text, text, text, text, jsonb, text
) to service_role;

-- Replayed from 20261130000700_mandatory_face_attendance.sql
revoke all on function public.guard_attendance_record_attempt_write() from public, anon, authenticated;

-- Replayed from 20261130000700_mandatory_face_attendance.sql
revoke all on function public.record_attendance_event(
  uuid, text, text, double precision, double precision, text
) from public, anon;

-- Replayed from 20261130000700_mandatory_face_attendance.sql
revoke all on function public.record_attendance_event(
  uuid, text, text, double precision, double precision, text, timestamptz
) from public, anon;

-- Replayed from 20261130000700_mandatory_face_attendance.sql
grant execute on function public.record_attendance_event(
  uuid, text, text, double precision, double precision, text
) to authenticated;

-- Replayed from 20261130000700_mandatory_face_attendance.sql
grant execute on function public.record_attendance_event(
  uuid, text, text, double precision, double precision, text, timestamptz
) to authenticated;

-- Replayed from 20261130000700_mandatory_face_attendance.sql
revoke all on function public.admin_correct_attendance(
  uuid, uuid, date, public.attendance_status, timestamptz, timestamptz, text
) from public, anon;

-- Replayed from 20261130000700_mandatory_face_attendance.sql
grant execute on function public.admin_correct_attendance(
  uuid, uuid, date, public.attendance_status, timestamptz, timestamptz, text
) to authenticated;

-- Replayed from 20261130000800_admin_face_verification_exemptions.sql
create or replace function public.set_employee_face_verification_required(
  p_company_id uuid,
  p_employee_id uuid,
  p_required boolean,
  p_reason text
)
returns boolean
language plpgsql
security definer
set search_path = public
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

-- Replayed from 20261130000800_admin_face_verification_exemptions.sql
revoke all on function public.set_employee_face_verification_required(uuid, uuid, boolean, text)
  from public, anon;

-- Replayed from 20261130000800_admin_face_verification_exemptions.sql
grant execute on function public.set_employee_face_verification_required(uuid, uuid, boolean, text)
  to authenticated;

-- Replayed from 20261130000800_admin_face_verification_exemptions.sql
create or replace function public.enforce_attempt_attendance_event()
returns trigger
language plpgsql
security definer
set search_path = public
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

-- Replayed from 20261130000800_admin_face_verification_exemptions.sql
revoke all on function public.enforce_attempt_attendance_event() from public, anon, authenticated;

-- Replayed from 20261130000800_admin_face_verification_exemptions.sql
create or replace function public.enforce_photo_face_requirement()
returns trigger
language plpgsql
security definer
set search_path = public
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

-- Replayed from 20261130000800_admin_face_verification_exemptions.sql
drop trigger if exists attendance_photos_require_face_requirement on public.attendance_photos;

-- Replayed from 20261130000800_admin_face_verification_exemptions.sql
DROP TRIGGER IF EXISTS attendance_photos_require_face_requirement ON public.attendance_photos;
create trigger attendance_photos_require_face_requirement
before insert on public.attendance_photos
for each row execute function public.enforce_photo_face_requirement();

-- Replayed from 20261130000800_admin_face_verification_exemptions.sql
revoke all on function public.enforce_photo_face_requirement() from public, anon, authenticated;

-- Replayed from 20261130000800_admin_face_verification_exemptions.sql
create or replace function public.guard_attendance_record_attempt_write()
returns trigger
language plpgsql
security definer
set search_path = public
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

-- Replayed from 20261130000800_admin_face_verification_exemptions.sql
revoke all on function public.guard_attendance_record_attempt_write() from public, anon, authenticated;

-- Replayed from 20261130000800_admin_face_verification_exemptions.sql
create or replace function public.finalize_attendance_attempt(p_attempt_id uuid)
returns uuid
language plpgsql
security definer
set search_path = public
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

-- Replayed from 20261202000000_admin_feature_controls_and_enrollment.sql
drop function if exists public.update_company_attendance_features(
  uuid, boolean, boolean, boolean, boolean, boolean, boolean
);

-- Replayed from 20261202000000_admin_feature_controls_and_enrollment.sql
create or replace function public.update_company_attendance_features(
  p_company_id uuid,
  p_face_verification_enabled boolean,
  p_face_enrollment_enabled boolean,
  p_gps_attendance_enabled boolean,
  p_geofencing_enabled boolean,
  p_qr_attendance_enabled boolean,
  p_remote_attendance_enabled boolean
)
returns boolean
language plpgsql
security definer
set search_path = public
as $$
declare
  v_before public.company_settings%rowtype;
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
  if not exists (
    select 1 from public.companies
    where id = p_company_id and status = 'ACTIVE'
  ) then
    raise exception 'Active company is required';
  end if;
  if p_face_verification_enabled is null
     or p_face_enrollment_enabled is null
     or p_gps_attendance_enabled is null
     or p_geofencing_enabled is null
     or p_qr_attendance_enabled is null
     or p_remote_attendance_enabled is null then
    raise exception 'All attendance feature settings must be specified';
  end if;

  select * into v_before
  from public.company_settings
  where company_id = p_company_id
  for update;
  if not found then
    raise exception 'Company settings were not found';
  end if;

  update public.company_settings
  set face_verification_enabled = p_face_verification_enabled,
      face_enrollment_enabled = p_face_enrollment_enabled,
      gps_attendance_enabled = p_gps_attendance_enabled,
      geofencing_enabled = p_geofencing_enabled,
      qr_attendance_enabled = p_qr_attendance_enabled,
      remote_attendance_enabled = p_remote_attendance_enabled,
      updated_at = now()
  where company_id = p_company_id;

  insert into public.audit_logs (
    company_id, actor_id, action, entity_type, entity_id, before_state, after_state
  ) values (
    p_company_id, auth.uid(), 'UPDATE_COMPANY_ATTENDANCE_FEATURES',
    'company_settings', p_company_id,
    jsonb_build_object(
      'face_verification_enabled', v_before.face_verification_enabled,
      'face_enrollment_enabled', v_before.face_enrollment_enabled,
      'gps_attendance_enabled', v_before.gps_attendance_enabled,
      'geofencing_enabled', v_before.geofencing_enabled,
      'qr_attendance_enabled', v_before.qr_attendance_enabled,
      'remote_attendance_enabled', v_before.remote_attendance_enabled
    ),
    jsonb_build_object(
      'face_verification_enabled', p_face_verification_enabled,
      'face_enrollment_enabled', p_face_enrollment_enabled,
      'gps_attendance_enabled', p_gps_attendance_enabled,
      'geofencing_enabled', p_geofencing_enabled,
      'qr_attendance_enabled', p_qr_attendance_enabled,
      'remote_attendance_enabled', p_remote_attendance_enabled
    )
  );
  return true;
end;
$$;

-- Replayed from 20261202000000_admin_feature_controls_and_enrollment.sql
revoke all on function public.update_company_attendance_features(
  uuid, boolean, boolean, boolean, boolean, boolean, boolean
) from public, anon;

-- Replayed from 20261202000000_admin_feature_controls_and_enrollment.sql
grant execute on function public.update_company_attendance_features(
  uuid, boolean, boolean, boolean, boolean, boolean, boolean
) to authenticated;

-- Replayed from 20261202000000_admin_feature_controls_and_enrollment.sql
create or replace function public.validate_employee_attendance_policy()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  v_geofence_company_id uuid;
begin
  if new.attendance_mode not in ('SELFIE_GPS', 'GPS_ONLY') then
    raise exception 'Unsupported employee attendance mode';
  end if;
  if new.assigned_geofence_id is not null then
    select company_id into v_geofence_company_id
    from public.geofences
    where id = new.assigned_geofence_id;
    if not found or v_geofence_company_id <> new.company_id then
      raise exception 'Assigned geofence must belong to the employee company';
    end if;
  end if;
  if new.attendance_mode = 'GPS_ONLY' then
    new.attendance_face_verification_required := false;
  elsif tg_op = 'UPDATE' then
    if old.attendance_mode = 'GPS_ONLY' then
      new.attendance_face_verification_required := true;
    end if;
  end if;
  return new;
end;
$$;

-- Replayed from 20261202000000_admin_feature_controls_and_enrollment.sql
drop trigger if exists employees_validate_attendance_policy on public.employees;

-- Replayed from 20261202000000_admin_feature_controls_and_enrollment.sql
DROP TRIGGER IF EXISTS employees_validate_attendance_policy ON public.employees;
create trigger employees_validate_attendance_policy
before insert or update
on public.employees
for each row execute function public.validate_employee_attendance_policy();

-- Replayed from 20261202000000_admin_feature_controls_and_enrollment.sql
revoke all on function public.validate_employee_attendance_policy() from public, anon, authenticated;

-- Replayed from 20261202000000_admin_feature_controls_and_enrollment.sql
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
begin
  select * into v_employee
  from public.employees
  where id = p_employee_id
    and company_id = p_company_id
    and employment_status = 'ACTIVE';
  if not found then
    raise exception 'Active employee is required';
  end if;

  select * into v_settings
  from public.company_settings
  where company_id = p_company_id;
  if not found then
    raise exception 'Company attendance settings were not found';
  end if;
  if v_settings.gps_attendance_enabled is distinct from true then
    raise exception 'GPS attendance is disabled by the company';
  end if;
  if p_latitude is null or p_longitude is null then
    raise exception 'GPS coordinates are required for attendance';
  end if;
  if p_qr_token_id is not null and v_settings.qr_attendance_enabled is distinct from true then
    raise exception 'QR attendance is disabled by the company';
  end if;
  if v_employee.attendance_mode = 'SELFIE_GPS'
     and v_settings.face_verification_enabled is distinct from true then
    raise exception 'Face verification is disabled; ask a company admin to enable it or assign GPS Only mode';
  end if;

  if v_settings.geofencing_enabled
     and (
       v_employee.geofence_required
       or v_employee.assigned_geofence_id is not null
       or (
         not v_settings.remote_attendance_enabled
         and exists (
           select 1 from public.geofences fence
           where fence.company_id = p_company_id and fence.is_active
         )
       )
     )
     and not exists (
       select 1
       from public.geofences fence
       where fence.company_id = p_company_id
         and fence.is_active
         and (
           (v_employee.assigned_geofence_id is not null
             and fence.id = v_employee.assigned_geofence_id)
           or (
             v_employee.assigned_geofence_id is null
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
    raise exception 'Attendance requires GPS inside the assigned or required active geofence';
  end if;
end;
$$;

-- Replayed from 20261202000000_admin_feature_controls_and_enrollment.sql
revoke all on function public.enforce_employee_attendance_policy(
  uuid, uuid, text, double precision, double precision, uuid
) from public, anon, authenticated;

-- Replayed from 20261202000000_admin_feature_controls_and_enrollment.sql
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
set search_path = public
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
begin
  if auth.uid() is null then
    raise exception 'Authentication required';
  end if;
  if p_event_type not in ('CHECK_IN', 'CHECK_OUT') then
    raise exception 'Only CHECK_IN and CHECK_OUT can begin an attendance attempt';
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
  select * into v_employee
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
    select * into v_qr
    from public.qr_tokens
    where company_id = p_company_id
      and token_hash = encode(public.pgcrypto_digest(btrim(p_qr_token), 'sha256'), 'hex')
    for update;
    if not found or v_qr.status <> 'ACTIVE' or v_qr.revoked_at is not null
       or v_qr.expires_at <= v_now or v_qr.valid_from > v_now
       or (v_qr.max_uses is not null and v_qr.use_count >= v_qr.max_uses)
       or (v_qr.attendance_mode <> 'BOTH' and v_qr.attendance_mode <> p_event_type) then
      raise exception 'QR attendance token is invalid or unavailable';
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
  end if;

  perform public.enforce_employee_attendance_policy(
    p_company_id, v_employee.id, p_event_type,
    p_latitude, p_longitude, v_qr_id
  );

  if v_qr_id is not null
     and (select geofencing_enabled from public.company_settings where company_id = p_company_id)
     and not exists (
       select 1 from public.geofences fence
       where fence.company_id = p_company_id
         and fence.is_active
         and (
           (v_qr.branch_id is not null and fence.branch_id = v_qr.branch_id)
           or (v_qr.branch_id is null and (fence.branch_id is null or fence.branch_id = v_employee.branch_id))
         )
         and (fence.branch_id is null or exists (
           select 1 from public.company_branches branch
           where branch.id = fence.branch_id and branch.company_id = p_company_id and branch.is_active
         ))
         and 6371000 * 2 * asin(sqrt(
           sin(radians(p_latitude - fence.latitude) / 2)^2 +
           cos(radians(fence.latitude)) * cos(radians(p_latitude)) *
           sin(radians(p_longitude - fence.longitude) / 2)^2
         )) <= fence.radius_meters
     ) then
    raise exception 'QR attendance requires GPS inside a matching active company/site geofence';
  end if;

  select attempt.* into v_existing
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

  select coalesce(nullif(settings.timezone, ''), 'UTC')
  into v_timezone
  from public.company_settings settings
  where settings.company_id = p_company_id;
  v_today := (v_now at time zone coalesce(v_timezone, 'UTC'))::date;
  select * into v_record
  from public.attendance_records
  where company_id = p_company_id and employee_id = v_employee.id and attendance_date = v_today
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
      'attendance_mode', v_employee.attendance_mode,
      'qr_token_id', v_qr_id,
      'expires_at', v_now + interval '10 minutes'
    )
  );
  return v_attempt_id;
end;
$$;

-- Replayed from 20261202000000_admin_feature_controls_and_enrollment.sql
create or replace function public.finalize_attendance_attempt(p_attempt_id uuid)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  v_now timestamptz := clock_timestamp();
  v_attempt public.attendance_attempts%rowtype;
  v_employee public.employees%rowtype;
  v_verification public.attendance_verifications%rowtype;
  v_photo public.attendance_photos%rowtype;
  v_qr public.qr_tokens%rowtype;
  v_record public.attendance_records%rowtype;
  v_settings public.company_settings%rowtype;
  v_event_id uuid;
  v_timezone text;
  v_today date;
  v_checkin_verified boolean := false;
  v_checkin_exempt boolean := false;
  v_face_verified boolean := false;
begin
  if auth.uid() is null then
    raise exception 'Authentication required';
  end if;
  select * into v_attempt from public.attendance_attempts where id = p_attempt_id for update;
  if not found or v_attempt.user_id <> auth.uid() then
    raise exception 'Attendance attempt was not found for this user';
  end if;
  if v_attempt.state = 'FINALIZED' then
    select id into v_event_id from public.attendance_events
    where attendance_attempt_id = v_attempt.id and company_id = v_attempt.company_id;
    if v_event_id is null then
      raise exception 'Finalized attendance attempt has no linked event';
    end if;
    return v_event_id;
  end if;
  if v_attempt.expires_at <= v_now then
    update public.attendance_attempts set state = 'EXPIRED'
    where id = v_attempt.id and state <> 'FINALIZED';
    insert into public.audit_logs (company_id, actor_id, action, entity_type, entity_id, after_state)
    values (v_attempt.company_id, auth.uid(), 'EXPIRE_ATTENDANCE_ATTEMPT',
      'attendance_attempt', v_attempt.id, jsonb_build_object('expired_at', v_now));
    return null;
  end if;
  if not exists (
    select 1
    from public.companies company
    join public.company_members member on member.company_id = company.id
    where company.id = v_attempt.company_id and company.status = 'ACTIVE'
      and member.user_id = auth.uid() and member.is_active
  ) then
    raise exception 'Active company membership is required';
  end if;

  select * into v_employee
  from public.employees
  where id = v_attempt.employee_id and company_id = v_attempt.company_id
    and user_id = auth.uid() and employment_status = 'ACTIVE'
  for update;
  if not found then
    raise exception 'Active employee profile is required';
  end if;
  if v_employee.branch_id is not null and not exists (
    select 1 from public.company_branches branch
    where branch.id = v_employee.branch_id and branch.company_id = v_attempt.company_id and branch.is_active
  ) then
    raise exception 'Employee branch is not active';
  end if;

  perform public.enforce_employee_attendance_policy(
    v_attempt.company_id, v_employee.id, v_attempt.event_type,
    v_attempt.latitude, v_attempt.longitude, v_attempt.qr_token_id
  );
  select * into v_settings from public.company_settings where company_id = v_attempt.company_id;
  v_face_verified := v_attempt.state = 'VERIFIED' and v_attempt.verified_at is not null;
  if v_employee.attendance_mode = 'SELFIE_GPS'
     and v_employee.attendance_face_verification_required
     and not v_face_verified then
    raise exception 'A successful face identity and liveness verification is required';
  end if;
  if v_employee.attendance_mode = 'GPS_ONLY' and v_face_verified then
    raise exception 'GPS Only attendance cannot submit face verification evidence';
  end if;
  if not v_face_verified
     and v_attempt.state not in ('STARTED', 'VERIFYING', 'REJECTED') then
    raise exception 'This attendance attempt cannot be finalized; start a new attempt';
  end if;

  if v_face_verified then
    if v_settings.face_verification_enabled is distinct from true
       or v_employee.attendance_mode <> 'SELFIE_GPS'
       or v_employee.biometric_enrollment_status <> 'ACTIVE'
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
      where bucket_id = 'attendance-verifications' and name = v_photo.storage_path
    ) then
      raise exception 'The verified attendance photo is missing or expired';
    end if;
  end if;

  select coalesce(nullif(settings.timezone, ''), 'UTC')
  into v_timezone from public.company_settings settings
  where settings.company_id = v_attempt.company_id;
  v_today := (v_attempt.created_at at time zone coalesce(v_timezone, 'UTC'))::date;
  select * into v_record
  from public.attendance_records
  where company_id = v_attempt.company_id
    and employee_id = v_attempt.employee_id and attendance_date = v_today
  for update;
  if v_attempt.event_type = 'CHECK_IN' then
    if found and v_record.check_in_at is not null then
      raise exception 'Duplicate check-in';
    end if;
  else
    if not found or v_record.check_in_at is null then
      raise exception 'Check-out requires a preceding check-in';
    end if;
    if v_record.check_out_at is not null then raise exception 'Duplicate check-out'; end if;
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
      select 1 from public.attendance_events event
      join public.attendance_verifications verification on verification.id = event.verification_id
      where event.company_id = v_attempt.company_id
        and event.employee_id = v_attempt.employee_id
        and event.event_type = 'CHECK_IN'
        and event.occurred_at = v_record.check_in_at
        and event.occurred_at <= v_attempt.created_at
        and verification.verification_status = 'VERIFIED'
        and verification.identity_verified and verification.liveness_verified
        and verification.confidence >= verification.minimum_confidence_used
    ) into v_checkin_verified;
    select exists (
      select 1 from public.attendance_events event
      where event.company_id = v_attempt.company_id
        and event.employee_id = v_attempt.employee_id
        and event.event_type = 'CHECK_IN'
        and event.occurred_at = v_record.check_in_at
        and event.payload->>'face_verification_status' = 'ADMIN_EXEMPT'
    ) into v_checkin_exempt;
  end if;

  if v_attempt.qr_token_id is not null then
    select * into v_qr from public.qr_tokens
    where id = v_attempt.qr_token_id and company_id = v_attempt.company_id
    for update;
    if not found or v_qr.status <> 'ACTIVE' or v_qr.revoked_at is not null
       or v_qr.valid_from > v_now or v_qr.expires_at <= v_now
       or (v_qr.max_uses is not null and v_qr.use_count >= v_qr.max_uses)
       or (v_qr.attendance_mode <> 'BOTH' and v_qr.attendance_mode <> v_attempt.event_type) then
      raise exception 'QR attendance token is no longer valid';
    end if;
    if v_qr.branch_id is not null and (
      v_employee.branch_id is distinct from v_qr.branch_id
      or not exists (
        select 1 from public.company_branches branch
        where branch.id = v_qr.branch_id and branch.company_id = v_attempt.company_id and branch.is_active
      )
    ) then
      raise exception 'Employee is not authorized for this active QR site';
    end if;
    if v_settings.geofencing_enabled and not exists (
      select 1 from public.geofences fence
      where fence.company_id = v_attempt.company_id and fence.is_active
        and (
          (v_qr.branch_id is not null and fence.branch_id = v_qr.branch_id)
          or (v_qr.branch_id is null and (fence.branch_id is null or fence.branch_id = v_employee.branch_id))
        )
        and (fence.branch_id is null or exists (
          select 1 from public.company_branches branch
          where branch.id = fence.branch_id and branch.company_id = v_attempt.company_id and branch.is_active
        ))
        and 6371000 * 2 * asin(sqrt(
          sin(radians(v_attempt.latitude - fence.latitude) / 2)^2 +
          cos(radians(fence.latitude)) * cos(radians(v_attempt.latitude)) *
          sin(radians(v_attempt.longitude - fence.longitude) / 2)^2
        )) <= fence.radius_meters
    ) then
      raise exception 'QR attendance requires GPS inside a matching active company/site geofence';
    end if;
  end if;

  if v_attempt.qr_token_id is not null then
    update public.qr_tokens
    set use_count = use_count + 1,
        used_at = case when max_uses is not null and use_count + 1 >= max_uses then v_now else null end,
        status = case when max_uses is not null and use_count + 1 >= max_uses then 'EXPIRED' else status end,
        qr_metadata = qr_metadata || jsonb_build_object('last_used_at', v_now, 'last_used_by', auth.uid())
    where id = v_qr.id;
  end if;

  perform set_config('app.attendance_attempt_id', v_attempt.id::text, true);
  if v_attempt.event_type = 'CHECK_IN' then
    insert into public.attendance_records (
      company_id, employee_id, attendance_date, status, check_in_at,
      check_in_lat, check_in_lng, verified, verification_status, idempotency_key, sync_status
    ) values (
      v_attempt.company_id, v_attempt.employee_id, v_today, 'PRESENT',
      v_attempt.created_at, v_attempt.latitude, v_attempt.longitude,
      v_face_verified, case when v_face_verified then 'VERIFIED' else 'EXEMPT' end,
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
      'remote_allowed', case when v_attempt.qr_token_id is null then v_settings.remote_attendance_enabled else false end,
      'qr_valid', v_attempt.qr_token_id is not null,
      'qr_id', v_attempt.qr_token_id,
      'verification_id', case when v_face_verified then v_verification.id else null end,
      'attempt_id', v_attempt.id,
      'attendance_mode', v_employee.attendance_mode,
      'face_verification_status', case when v_face_verified then 'VERIFIED' else 'ADMIN_EXEMPT' end
    ),
    'SYNCED', v_attempt.id, case when v_face_verified then v_verification.id else null end
  ) returning id into v_event_id;

  if v_face_verified then
    update public.attendance_photos set attendance_record_id = v_record.id
    where id = v_photo.id and attendance_attempt_id = v_attempt.id;
    update public.attendance_verifications set attendance_record_id = v_record.id
    where id = v_verification.id and attendance_attempt_id = v_attempt.id;
  end if;

  update public.attendance_attempts
  set state = 'FINALIZED', finalized_at = v_now
  where id = v_attempt.id;
  insert into public.audit_logs (
    company_id, actor_id, action, entity_type, entity_id, after_state
  ) values (
    v_attempt.company_id, auth.uid(),
    case when v_face_verified then 'FINALIZE_ATTENDANCE_ATTEMPT' else 'FINALIZE_GPS_ATTENDANCE_ATTEMPT' end,
    'attendance_attempt', v_attempt.id,
    jsonb_build_object(
      'attendance_record_id', v_record.id,
      'attendance_event_id', v_event_id,
      'verification_id', case when v_face_verified then v_verification.id else null end,
      'attendance_mode', v_employee.attendance_mode,
      'face_verification_status', case when v_face_verified then 'VERIFIED' else 'GPS_ONLY' end,
      'event_type', v_attempt.event_type,
      'qr_token_id', v_attempt.qr_token_id
    )
  );
  return v_event_id;
end;
$$;

-- Replayed from 20261202000000_admin_feature_controls_and_enrollment.sql
revoke all on function public.begin_attendance_attempt(
  uuid, text, text, double precision, double precision, text
) from public, anon;

-- Replayed from 20261202000000_admin_feature_controls_and_enrollment.sql
grant execute on function public.begin_attendance_attempt(
  uuid, text, text, double precision, double precision, text
) to authenticated;

-- Replayed from 20261202000000_admin_feature_controls_and_enrollment.sql
revoke all on function public.finalize_attendance_attempt(uuid) from public, anon;

-- Replayed from 20261202000000_admin_feature_controls_and_enrollment.sql
grant execute on function public.finalize_attendance_attempt(uuid) to authenticated;

-- Replayed from 20261206000000_fix_attendance_evidence_trigger.sql
create or replace function public.validate_attendance_evidence_tenant()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  v_new jsonb;
  v_record_employee_id uuid;
  v_attempt_employee_id uuid;
  v_attempt_user_id uuid;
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
    select employee_id, user_id
    into v_attempt_employee_id, v_attempt_user_id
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

-- Replayed from 20261206000000_fix_attendance_evidence_trigger.sql
create or replace function public.record_attendance_biometric(
  p_company_id uuid,
  p_attendance_attempt_id uuid,
  p_storage_path text,
  p_consent boolean
)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  v_attempt public.attendance_attempts%rowtype;
  v_employee public.employees%rowtype;
  v_retention_days integer;
  v_photo_id uuid;
  v_verification_id uuid;
  v_existing_storage_path text;
begin
  if auth.uid() is null or p_consent is distinct from true then
    raise exception 'Authentication and explicit attendance selfie consent are required';
  end if;
  if p_company_id is null or p_attendance_attempt_id is null
     or p_storage_path is null or p_storage_path !~* (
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
    and state in ('STARTED', 'VERIFYING', 'VERIFIED')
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

  select verification.id, photo.storage_path
  into v_verification_id, v_existing_storage_path
  from public.attendance_verifications verification
  left join public.attendance_photos photo on photo.id = verification.photo_id
  where verification.company_id = p_company_id
    and verification.employee_id = v_employee.id
    and verification.attendance_attempt_id = v_attempt.id
  for update of verification;
  if found then
    if v_existing_storage_path is distinct from p_storage_path then
      raise exception 'A different selfie is already registered to this attendance attempt';
    end if;
    if v_attempt.state = 'STARTED' then
      update public.attendance_attempts
      set state = 'VERIFYING'
      where id = v_attempt.id and company_id = p_company_id;
    end if;
    return v_verification_id;
  end if;
  if v_attempt.state <> 'STARTED' then
    raise exception 'Attendance attempt is missing its registered verification evidence';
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
    p_company_id, v_employee.id, v_attempt.id, p_storage_path,
    now(), now() + make_interval(days => v_retention_days)
  ) returning id into v_photo_id;

  insert into public.attendance_verifications (
    company_id, employee_id, attendance_attempt_id, photo_id, provider,
    verification_status, confidence, liveness_verified, verified_at, provider_subject_id
  ) values (
    p_company_id, v_employee.id, v_attempt.id, v_photo_id,
    'CONFIGURED_PROVIDER', 'PENDING', null, false, null,
    v_employee.biometric_subject_id
  ) returning id into v_verification_id;

  update public.attendance_attempts
  set state = 'VERIFYING'
  where id = v_attempt.id and company_id = p_company_id;

  insert into public.audit_logs (
    company_id, actor_id, action, entity_type, entity_id, after_state
  ) values (
    p_company_id, auth.uid(), 'SUBMIT_ATTENDANCE_ATTEMPT_SELFIE',
    'attendance_attempt', v_attempt.id,
    jsonb_build_object(
      'photo_id', v_photo_id,
      'verification_id', v_verification_id,
      'retention_days', v_retention_days
    )
  );
  return v_verification_id;
end;
$$;

-- Replayed from 20261206000000_fix_attendance_evidence_trigger.sql
revoke all on function public.record_attendance_biometric(uuid, uuid, text, boolean) from public, anon;

-- Replayed from 20261206000000_fix_attendance_evidence_trigger.sql
grant execute on function public.record_attendance_biometric(uuid, uuid, text, boolean) to authenticated;

-- Replayed from 20261206000000_fix_attendance_evidence_trigger.sql
grant usage on schema public to service_role;

-- Replayed from 20261206000000_fix_attendance_evidence_trigger.sql
grant select on public.company_members, public.companies, public.company_settings to service_role;

-- Replayed from 20261206000000_fix_attendance_evidence_trigger.sql
grant select, update on public.employees to service_role;

-- Replayed from 20261206000000_fix_attendance_evidence_trigger.sql
grant select, update on public.attendance_attempts to service_role;

-- Replayed from 20261206000000_fix_attendance_evidence_trigger.sql
grant select, delete on public.attendance_photos to service_role;

-- Replayed from 20261206000000_fix_attendance_evidence_trigger.sql
grant select, update on public.attendance_verifications to service_role;

-- Replayed from 20261206000000_fix_attendance_evidence_trigger.sql
grant select on public.attendance_records to service_role;

-- Replayed from 20261206000000_fix_attendance_evidence_trigger.sql
grant insert on public.audit_logs to service_role;

-- Replayed from 20261206000100_subscription_plans_read_grant.sql
grant select on table public.subscription_plans to authenticated;

-- Replayed from 20261206000200_fix_attempt_scoped_evidence_tenant.sql
create or replace function public.validate_attendance_evidence_tenant()
returns trigger
language plpgsql
security definer
set search_path = public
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

-- Replayed from 20261206000200_fix_attempt_scoped_evidence_tenant.sql
-- The legacy tenant trigger requires an attendance_record_id before an attempt
-- can be finalized. The attempt-aware trigger above validates both evidence paths.
drop trigger if exists attendance_photos_validate_tenant_links on public.attendance_photos;

-- Replayed from 20261206000200_fix_attempt_scoped_evidence_tenant.sql
drop trigger if exists attendance_verifications_validate_tenant_links on public.attendance_verifications;

-- Replayed from 20261206000200_fix_attempt_scoped_evidence_tenant.sql
drop trigger if exists attendance_photos_validate_tenant on public.attendance_photos;

-- Replayed from 20261206000200_fix_attempt_scoped_evidence_tenant.sql
drop trigger if exists attendance_verifications_validate_tenant on public.attendance_verifications;

-- Replayed from 20261206000200_fix_attempt_scoped_evidence_tenant.sql
DROP TRIGGER IF EXISTS attendance_photos_validate_tenant ON public.attendance_photos;
create trigger attendance_photos_validate_tenant
before insert or update on public.attendance_photos
for each row execute function public.validate_attendance_evidence_tenant();

-- Replayed from 20261206000200_fix_attempt_scoped_evidence_tenant.sql
DROP TRIGGER IF EXISTS attendance_verifications_validate_tenant ON public.attendance_verifications;
create trigger attendance_verifications_validate_tenant
before insert or update on public.attendance_verifications
for each row execute function public.validate_attendance_evidence_tenant();

-- Replayed from 20261207000000_refine_attendance_modes.sql
create or replace function public.set_employee_face_verification_required(
  p_company_id uuid,
  p_employee_id uuid,
  p_required boolean,
  p_reason text
)
returns boolean
language plpgsql
security definer
set search_path = public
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

  if v_employee.attendance_face_verification_required is distinct from p_required
     or (p_required and v_employee.attendance_mode in ('GPS_ONLY', 'QR_GPS')) then
    update public.employees
    set attendance_face_verification_required = p_required,
        attendance_mode = case
          when p_required and attendance_mode in ('GPS_ONLY', 'QR_GPS') then 'SELFIE_GPS'
          else attendance_mode
        end,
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
        'attendance_face_verification_required', v_employee.attendance_face_verification_required,
        'attendance_mode', v_employee.attendance_mode
      ),
      jsonb_build_object(
        'attendance_face_verification_required', p_required,
        'attendance_mode',
          case when p_required and v_employee.attendance_mode in ('GPS_ONLY', 'QR_GPS')
               then 'SELFIE_GPS'
               else v_employee.attendance_mode end,
        'reason', btrim(p_reason)
      )
    );
  end if;

  return p_required;
end;
$$;

-- Replayed from 20261207000000_refine_attendance_modes.sql
revoke all on function public.set_employee_face_verification_required(uuid, uuid, boolean, text)
  from public, anon;

-- Replayed from 20261207000000_refine_attendance_modes.sql
grant execute on function public.set_employee_face_verification_required(uuid, uuid, boolean, text)
  to authenticated;

-- Replayed from 20261207000000_refine_attendance_modes.sql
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
begin
  select * into v_employee
  from public.employees
  where id = p_employee_id
    and company_id = p_company_id
    and employment_status = 'ACTIVE';
  if not found then
    raise exception 'Active employee is required';
  end if;

  select * into v_settings
  from public.company_settings
  where company_id = p_company_id;
  if not found then
    raise exception 'Company attendance settings were not found';
  end if;
  if v_settings.gps_attendance_enabled is distinct from true then
    raise exception 'GPS attendance is disabled by the company';
  end if;
  if p_latitude is null or p_longitude is null then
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

  if v_settings.geofencing_enabled
     and (
       v_employee.geofence_required
       or v_employee.assigned_geofence_id is not null
       or (
         not v_settings.remote_attendance_enabled
         and exists (
           select 1 from public.geofences fence
           where fence.company_id = p_company_id and fence.is_active
         )
       )
     )
     and not exists (
       select 1
       from public.geofences fence
       where fence.company_id = p_company_id
         and fence.is_active
         and (
           (v_employee.assigned_geofence_id is not null
             and fence.id = v_employee.assigned_geofence_id)
           or (
             v_employee.assigned_geofence_id is null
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
           cos(radians(p_latitude)) * cos(radians(fence.latitude)) *
           sin(radians(p_longitude - fence.longitude) / 2)^2
         )) <= fence.radius_meters
     ) then
    raise exception 'Attendance requires GPS inside the assigned or required active geofence';
  end if;
end;
$$;

-- Replayed from 20261207000000_refine_attendance_modes.sql
revoke all on function public.enforce_employee_attendance_policy(
  uuid, uuid, text, double precision, double precision, uuid
) from public, anon, authenticated;

-- Replayed from 20261207000000_refine_attendance_modes.sql
create or replace function public.validate_employee_attendance_policy()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  v_geofence_company_id uuid;
begin
  if new.attendance_mode not in ('SELFIE_GPS', 'GPS_ONLY', 'QR_GPS') then
    raise exception 'Unsupported employee attendance mode';
  end if;
  if new.assigned_geofence_id is not null then
    select company_id into v_geofence_company_id
    from public.geofences
    where id = new.assigned_geofence_id;
    if not found or v_geofence_company_id <> new.company_id then
      raise exception 'Assigned geofence must belong to the employee company';
    end if;
  end if;
  if new.attendance_mode in ('GPS_ONLY', 'QR_GPS') then
    new.attendance_face_verification_required := false;
  elsif tg_op = 'UPDATE' then
    if old.attendance_mode in ('GPS_ONLY', 'QR_GPS') then
      new.attendance_face_verification_required := true;
    end if;
  end if;
  return new;
end;
$$;

-- Replayed from 20261207000000_refine_attendance_modes.sql
drop trigger if exists employees_validate_attendance_policy on public.employees;

-- Replayed from 20261207000000_refine_attendance_modes.sql
DROP TRIGGER IF EXISTS employees_validate_attendance_policy ON public.employees;
create trigger employees_validate_attendance_policy
before insert or update
on public.employees
for each row execute function public.validate_employee_attendance_policy();

-- Replayed from 20261207000000_refine_attendance_modes.sql
revoke all on function public.validate_employee_attendance_policy() from public, anon, authenticated;

-- Replayed from 20261207000100_employee_slip_access.sql
DROP POLICY IF EXISTS payroll_periods_employee_select ON public.payroll_periods;
create policy payroll_periods_employee_select on public.payroll_periods
for select to authenticated using (
  public.has_company_access(company_id)
  and exists (
    select 1
    from public.payroll_records pr
    join public.employees e
      on e.id = pr.employee_id
     and e.company_id = pr.company_id
    where pr.payroll_period_id = payroll_periods.id
      and pr.company_id = payroll_periods.company_id
      and e.user_id = auth.uid()
  )
);

-- Replayed from 20261207000200_payroll_read_grants.sql
revoke all on table
  public.payroll_periods,
  public.salary_structures,
  public.payroll_records
from anon, public;

-- Replayed from 20261207000200_payroll_read_grants.sql
grant select on table
  public.payroll_periods,
  public.salary_structures,
  public.payroll_records
to authenticated;

-- Replayed from 20261207000300_audited_payroll_unlock.sql
create or replace function public.unlock_payroll_period(
  p_company_id uuid,
  p_payroll_period_id uuid,
  p_reason text
)
returns boolean
language plpgsql
security definer
set search_path = public
as $$
declare
  v_period public.payroll_periods%rowtype;
  v_next_status text;
  v_after_state jsonb;
begin
  if auth.uid() is null or not public.has_company_role(
    p_company_id, array['COMPANY_ADMIN']::public.company_role[]
  ) then
    raise exception 'Company admin permission required';
  end if;
  if p_reason is null or length(btrim(p_reason)) < 5 or length(btrim(p_reason)) > 500 then
    raise exception 'Unlock reason must be between 5 and 500 characters';
  end if;

  select * into v_period
  from public.payroll_periods
  where id = p_payroll_period_id
    and company_id = p_company_id
  for update;
  if not found then
    raise exception 'Payroll period not found';
  end if;
  if v_period.status <> 'LOCKED' then
    raise exception 'Only locked payroll periods can be unlocked';
  end if;
  if exists (
    select 1
    from public.salary_payments
    where company_id = p_company_id
      and payroll_record_id in (
        select id
        from public.payroll_records
        where company_id = p_company_id
          and payroll_period_id = p_payroll_period_id
      )
  ) or exists (
    select 1
    from public.payslips
    where company_id = p_company_id
      and payroll_record_id in (
        select id
        from public.payroll_records
        where company_id = p_company_id
          and payroll_period_id = p_payroll_period_id
      )
      and issued_at is not null
  ) then
    raise exception 'Payroll period has payments or issued payslips and cannot be unlocked';
  end if;

  if exists (
    select 1
    from public.payroll_records
    where company_id = p_company_id
      and payroll_period_id = p_payroll_period_id
  ) then
    v_next_status := 'CALCULATED';
  else
    v_next_status := 'DRAFT';
  end if;

  update public.payroll_periods
  set status = v_next_status,
      locked_at = null,
      locked_by = null,
      updated_at = now()
  where id = p_payroll_period_id
    and company_id = p_company_id
  returning to_jsonb(payroll_periods) into v_after_state;

  insert into public.audit_logs (
    company_id, actor_id, action, entity_type, entity_id, before_state, after_state
  ) values (
    p_company_id,
    auth.uid(),
    'UNLOCK_PAYROLL_PERIOD',
    'payroll_period',
    p_payroll_period_id,
    to_jsonb(v_period),
    v_after_state || jsonb_build_object('reason', btrim(p_reason))
  );
  return true;
end;
$$;

-- Replayed from 20261207000300_audited_payroll_unlock.sql
revoke all on function public.unlock_payroll_period(uuid, uuid, text) from public, anon;

-- Replayed from 20261207000300_audited_payroll_unlock.sql
grant execute on function public.unlock_payroll_period(uuid, uuid, text) to authenticated;

-- Replayed from 20261207000400_salary_advance_ledger.sql
alter table public.salary_advances enable row level security;

-- Replayed from 20261207000400_salary_advance_ledger.sql
alter table public.salary_advances force row level security;

-- Replayed from 20261207000400_salary_advance_ledger.sql
alter table public.salary_advance_applications enable row level security;

-- Replayed from 20261207000400_salary_advance_ledger.sql
alter table public.salary_advance_applications force row level security;

-- Replayed from 20261207000400_salary_advance_ledger.sql
DROP POLICY IF EXISTS salary_advances_admin_select ON public.salary_advances;
create policy salary_advances_admin_select on public.salary_advances
for select to authenticated using (
  public.has_company_role(company_id, array['COMPANY_ADMIN']::public.company_role[])
);

-- Replayed from 20261207000400_salary_advance_ledger.sql
DROP POLICY IF EXISTS salary_advance_applications_admin_select ON public.salary_advance_applications;
create policy salary_advance_applications_admin_select on public.salary_advance_applications
for select to authenticated using (
  public.has_company_role(company_id, array['COMPANY_ADMIN']::public.company_role[])
);

-- Replayed from 20261207000400_salary_advance_ledger.sql
revoke all on table public.salary_advances, public.salary_advance_applications
from anon, public, authenticated;

-- Replayed from 20261207000400_salary_advance_ledger.sql
grant select on table public.salary_advances, public.salary_advance_applications
to authenticated;

-- Replayed from 20261207000400_salary_advance_ledger.sql
create or replace function public.record_salary_advance(
  p_company_id uuid,
  p_employee_id uuid,
  p_amount_minor integer,
  p_paid_on date,
  p_payment_reference text,
  p_reason text,
  p_idempotency_key uuid
)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  v_employee_status text;
  v_advance public.salary_advances%rowtype;
  v_advance_id uuid;
  v_payment_reference text := nullif(btrim(p_payment_reference), '');
  v_reason text := btrim(p_reason);
begin
  if auth.uid() is null or not public.has_company_role(
    p_company_id, array['COMPANY_ADMIN']::public.company_role[]
  ) then
    raise exception 'Company admin permission required';
  end if;
  if p_amount_minor is null or p_amount_minor <= 0 then
    raise exception 'Advance amount must be greater than zero';
  end if;
  if p_paid_on is null then
    raise exception 'Payment date is required';
  end if;
  if v_reason is null or length(v_reason) < 5 or length(v_reason) > 500 then
    raise exception 'Reason must be between 5 and 500 characters';
  end if;
  if v_payment_reference is not null and length(v_payment_reference) > 120 then
    raise exception 'Payment reference cannot exceed 120 characters';
  end if;
  if p_idempotency_key is null then
    raise exception 'An idempotency key is required';
  end if;

  select employment_status into v_employee_status
  from public.employees
  where id = p_employee_id
    and company_id = p_company_id
  for update;
  if not found or v_employee_status <> 'ACTIVE' then
    raise exception 'An active employee in this company is required';
  end if;

  insert into public.salary_advances (
    company_id, employee_id, amount_minor, paid_on,
    payment_reference, reason, idempotency_key, recorded_by
  ) values (
    p_company_id, p_employee_id, p_amount_minor, p_paid_on,
    v_payment_reference, v_reason, p_idempotency_key, auth.uid()
  )
  on conflict (company_id, idempotency_key) do nothing
  returning id into v_advance_id;

  if v_advance_id is null then
    select * into v_advance
    from public.salary_advances
    where company_id = p_company_id
      and idempotency_key = p_idempotency_key
    for update;
    if not found then
      raise exception 'Could not verify the previously recorded salary advance';
    end if;
    if v_advance.employee_id <> p_employee_id
      or v_advance.amount_minor <> p_amount_minor
      or v_advance.paid_on <> p_paid_on
      or v_advance.payment_reference is distinct from v_payment_reference
      or v_advance.reason <> v_reason then
      raise exception 'Idempotency key was already used for a different salary advance';
    end if;
    return v_advance.id;
  end if;

  insert into public.audit_logs (
    company_id, actor_id, action, entity_type, entity_id, after_state
  ) values (
    p_company_id, auth.uid(), 'RECORD_SALARY_ADVANCE', 'salary_advance', v_advance_id,
    jsonb_build_object(
      'employee_id', p_employee_id,
      'amount_minor', p_amount_minor,
      'paid_on', p_paid_on,
      'payment_reference', v_payment_reference,
      'reason', v_reason
    )
  );
  return v_advance_id;
end;
$$;

-- Replayed from 20261207000400_salary_advance_ledger.sql
revoke all on function public.record_salary_advance(uuid, uuid, integer, date, text, text, uuid)
from public, anon;

-- Replayed from 20261207000400_salary_advance_ledger.sql
grant execute on function public.record_salary_advance(uuid, uuid, integer, date, text, text, uuid)
to authenticated;

-- Replayed from 20261207000400_salary_advance_ledger.sql
create or replace function public.calculate_payroll(
  p_company_id uuid,
  p_payroll_period_id uuid
)
returns integer
language plpgsql
security definer
set search_path = public
as $$
declare
  v_period public.payroll_periods%rowtype;
  v_employee record;
  v_structure public.salary_structures%rowtype;
  v_advance record;
  v_present_days integer;
  v_working_days integer;
  v_allowances integer;
  v_deductions integer;
  v_gross integer;
  v_base_net integer;
  v_net integer;
  v_advance_deduction integer;
  v_remaining_advance_deduction integer;
  v_apply_minor integer;
  v_advance_outstanding bigint;
  v_payroll_record_id uuid;
  v_count integer := 0;
begin
  if auth.uid() is null then raise exception 'Authentication required'; end if;
  if not public.has_company_role(p_company_id, array['COMPANY_ADMIN']::public.company_role[]) then
    raise exception 'Company admin permission required';
  end if;

  select * into v_period
  from public.payroll_periods
  where id = p_payroll_period_id
    and company_id = p_company_id
  for update;
  if not found then raise exception 'Payroll period not found'; end if;
  if v_period.status = 'LOCKED' then raise exception 'Payroll period is locked'; end if;
  if exists (
    select 1
    from public.payroll_records pr
    where pr.company_id = p_company_id
      and pr.payroll_period_id = p_payroll_period_id
      and (
        exists (
          select 1 from public.salary_payments sp
          where sp.company_id = p_company_id and sp.payroll_record_id = pr.id
        )
        or exists (
          select 1 from public.payslips ps
          where ps.company_id = p_company_id and ps.payroll_record_id = pr.id
        )
        or exists (
          select 1 from public.payroll_adjustments pa
          where pa.company_id = p_company_id and pa.payroll_record_id = pr.id
        )
      )
  ) then
    raise exception 'Payroll records with payment, payslip, or adjustment history cannot be recalculated';
  end if;

  delete from public.payroll_records
  where company_id = p_company_id
    and payroll_period_id = p_payroll_period_id;

  for v_employee in
    select id, employee_code, full_name
    from public.employees
    where company_id = p_company_id
      and employment_status = 'ACTIVE'
    order by id
    for update
  loop
    select * into v_structure
    from public.salary_structures
    where company_id = p_company_id
      and employee_id = v_employee.id
      and effective_from <= v_period.period_end
      and (effective_to is null or effective_to >= v_period.period_start)
    order by effective_from desc
    limit 1;

    if found then
      v_working_days := greatest(v_period.period_end - v_period.period_start + 1, 1);
      select count(*)
      into v_present_days
      from public.attendance_records
      where company_id = p_company_id
        and employee_id = v_employee.id
        and attendance_date between v_period.period_start and v_period.period_end
        and status in ('PRESENT','LATE','EARLY_DEPARTURE');

      select coalesce(sum(
        case component_type
          when 'ALLOWANCE' then
            case when percentage is not null
              then round(v_structure.base_amount_minor * percentage / 100)
              else amount_minor
            end
          else 0
        end
      ), 0)
      into v_allowances
      from public.salary_components
      where company_id = p_company_id
        and salary_structure_id = v_structure.id;

      select coalesce(sum(
        case component_type
          when 'DEDUCTION' then
            case when percentage is not null
              then round(v_structure.base_amount_minor * percentage / 100)
              else amount_minor
            end
          else 0
        end
      ), 0)
      into v_deductions
      from public.salary_components
      where company_id = p_company_id
        and salary_structure_id = v_structure.id;

      v_gross := round(v_structure.base_amount_minor * v_present_days::numeric / v_working_days::numeric)
        + v_allowances;
      v_base_net := greatest(v_gross::bigint - v_deductions::bigint, 0)::integer;

      select coalesce(sum(sa.amount_minor::bigint - applied.amount_minor), 0)
      into v_advance_outstanding
      from public.salary_advances sa
      left join lateral (
        select coalesce(sum(saa.amount_minor::bigint), 0) as amount_minor
        from public.salary_advance_applications saa
        where saa.company_id = p_company_id
          and saa.employee_id = v_employee.id
          and saa.salary_advance_id = sa.id
      ) applied on true
      where sa.company_id = p_company_id
        and sa.employee_id = v_employee.id
        and sa.paid_on <= v_period.period_end
        and sa.amount_minor::bigint > applied.amount_minor;

      v_advance_deduction := least(v_base_net::bigint, v_advance_outstanding)::integer;
      v_net := v_base_net - v_advance_deduction;

      insert into public.payroll_records (
        company_id, payroll_period_id, employee_id,
        gross_amount_minor, deductions_minor, net_amount_minor,
        overtime_amount_minor, calculation_snapshot
      ) values (
        p_company_id, p_payroll_period_id, v_employee.id,
        v_gross, v_deductions, v_net, 0,
        jsonb_build_object(
          'base_amount_minor', v_structure.base_amount_minor,
          'present_days', v_present_days,
          'calendar_working_days', v_working_days,
          'allowances_minor', v_allowances,
          'deductions_minor', v_deductions,
          'salary_advance_deduction_minor', v_advance_deduction,
          'salary_advance_outstanding_minor', greatest(v_advance_outstanding - v_advance_deduction::bigint, 0),
          'employee_code', v_employee.employee_code,
          'calculated_at', now()
        )
      )
      returning id into v_payroll_record_id;

      v_remaining_advance_deduction := v_advance_deduction;
      for v_advance in
        select sa.id,
          sa.amount_minor::bigint - applied.amount_minor as outstanding_minor
        from public.salary_advances sa
        left join lateral (
          select coalesce(sum(saa.amount_minor::bigint), 0) as amount_minor
          from public.salary_advance_applications saa
          where saa.company_id = p_company_id
            and saa.employee_id = v_employee.id
            and saa.salary_advance_id = sa.id
        ) applied on true
        where sa.company_id = p_company_id
          and sa.employee_id = v_employee.id
          and sa.paid_on <= v_period.period_end
          and sa.amount_minor::bigint > applied.amount_minor
        order by sa.paid_on, sa.created_at, sa.id
      loop
        exit when v_remaining_advance_deduction <= 0;
        v_apply_minor := least(v_advance.outstanding_minor, v_remaining_advance_deduction)::integer;
        insert into public.salary_advance_applications (
          company_id, employee_id, salary_advance_id, payroll_record_id, amount_minor
        ) values (
          p_company_id, v_employee.id, v_advance.id, v_payroll_record_id, v_apply_minor
        );
        v_remaining_advance_deduction := v_remaining_advance_deduction - v_apply_minor;
      end loop;
      if v_remaining_advance_deduction <> 0 then
        raise exception 'Could not allocate the full salary advance deduction';
      end if;

      v_count := v_count + 1;
    end if;
  end loop;

  update public.payroll_periods
  set status = 'CALCULATED', updated_at = now()
  where id = p_payroll_period_id
    and company_id = p_company_id;

  insert into public.audit_logs (
    company_id, actor_id, action, entity_type, entity_id, after_state
  ) values (
    p_company_id, auth.uid(), 'CALCULATE_PAYROLL', 'payroll_period', p_payroll_period_id,
    jsonb_build_object('status', 'CALCULATED', 'record_count', v_count)
  );
  return v_count;
end;
$$;

-- Replayed from 20261207000400_salary_advance_ledger.sql
create or replace function public.correct_payroll_record(
  p_company_id uuid,
  p_payroll_record_id uuid,
  p_gross_amount_minor integer,
  p_deductions_minor integer,
  p_overtime_amount_minor integer,
  p_reason text
)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  v_record public.payroll_records%rowtype;
  v_period public.payroll_periods%rowtype;
  v_advance record;
  v_after_state jsonb;
  v_base_net bigint;
  v_net integer;
  v_existing_advance_deduction bigint;
  v_applied_advance_total bigint;
  v_advance_outstanding bigint;
  v_advance_deduction integer;
  v_remaining_advance_deduction integer;
  v_apply_minor integer;
begin
  if auth.uid() is null or not public.has_company_role(
    p_company_id, array['COMPANY_ADMIN']::public.company_role[]
  ) then
    raise exception 'Company admin permission required';
  end if;
  if p_gross_amount_minor is null or p_deductions_minor is null or p_overtime_amount_minor is null
    or p_gross_amount_minor < 0 or p_deductions_minor < 0 or p_overtime_amount_minor < 0 then
    raise exception 'Payroll amounts cannot be negative';
  end if;
  if p_reason is null or length(trim(p_reason)) < 5 or length(trim(p_reason)) > 500 then
    raise exception 'Correction reason must be between 5 and 500 characters';
  end if;

  select * into v_record
  from public.payroll_records
  where id = p_payroll_record_id and company_id = p_company_id
  for update;
  if not found then
    raise exception 'Payroll record not found';
  end if;
  select * into v_period
  from public.payroll_periods
  where id = v_record.payroll_period_id and company_id = p_company_id
  for update;
  if not found then
    raise exception 'Payroll period not found';
  end if;
  if v_period.status = 'LOCKED' then
    raise exception 'Locked payroll records cannot be edited';
  end if;
  perform 1
  from public.employees
  where id = v_record.employee_id
    and company_id = p_company_id
  for update;
  if not found then
    raise exception 'Payroll employee does not belong to this company';
  end if;
  if exists (
    select 1 from public.salary_payments
    where company_id = p_company_id and payroll_record_id = p_payroll_record_id
  ) or exists (
    select 1 from public.payslips
    where company_id = p_company_id
      and payroll_record_id = p_payroll_record_id
      and issued_at is not null
  ) then
    raise exception 'Payroll record has payment or issued payslip history and cannot be edited';
  end if;

  v_base_net := greatest(
    p_gross_amount_minor::bigint + p_overtime_amount_minor::bigint - p_deductions_minor::bigint,
    0
  );
  if v_base_net > 2147483647 then
    raise exception 'Net pay exceeds the supported amount';
  end if;

  select coalesce(sum(amount_minor::bigint), 0)
  into v_applied_advance_total
  from public.salary_advance_applications
  where company_id = p_company_id
    and payroll_record_id = p_payroll_record_id;
  v_existing_advance_deduction := coalesce(
    (v_record.calculation_snapshot->>'salary_advance_deduction_minor')::bigint, 0
  );
  if v_existing_advance_deduction <> v_applied_advance_total then
    raise exception 'Salary advance allocation does not match the payroll snapshot';
  end if;

  delete from public.salary_advance_applications
  where company_id = p_company_id
    and payroll_record_id = p_payroll_record_id;

  select coalesce(sum(sa.amount_minor::bigint - applied.amount_minor), 0)
  into v_advance_outstanding
  from public.salary_advances sa
  left join lateral (
    select coalesce(sum(saa.amount_minor::bigint), 0) as amount_minor
    from public.salary_advance_applications saa
    where saa.company_id = p_company_id
      and saa.employee_id = v_record.employee_id
      and saa.salary_advance_id = sa.id
  ) applied on true
  where sa.company_id = p_company_id
    and sa.employee_id = v_record.employee_id
    and sa.paid_on <= v_period.period_end
    and sa.amount_minor::bigint > applied.amount_minor;

  v_advance_deduction := least(
    v_base_net,
    v_existing_advance_deduction,
    v_advance_outstanding
  )::integer;
  v_net := (v_base_net - v_advance_deduction)::integer;

  update public.payroll_records
  set gross_amount_minor = p_gross_amount_minor,
      deductions_minor = p_deductions_minor,
      overtime_amount_minor = p_overtime_amount_minor,
      net_amount_minor = v_net,
      calculation_snapshot = calculation_snapshot || jsonb_build_object(
        'salary_advance_deduction_minor', v_advance_deduction,
        'salary_advance_outstanding_minor', greatest(v_advance_outstanding - v_advance_deduction::bigint, 0),
        'manual_correction_reason', trim(p_reason),
        'manual_correction_at', now(),
        'manual_correction_by', auth.uid()
      )
  where id = p_payroll_record_id
    and company_id = p_company_id
  returning to_jsonb(payroll_records) into v_after_state;

  v_remaining_advance_deduction := v_advance_deduction;
  for v_advance in
    select sa.id,
      sa.amount_minor::bigint - applied.amount_minor as outstanding_minor
    from public.salary_advances sa
    left join lateral (
      select coalesce(sum(saa.amount_minor::bigint), 0) as amount_minor
      from public.salary_advance_applications saa
      where saa.company_id = p_company_id
        and saa.employee_id = v_record.employee_id
        and saa.salary_advance_id = sa.id
    ) applied on true
    where sa.company_id = p_company_id
      and sa.employee_id = v_record.employee_id
      and sa.paid_on <= v_period.period_end
      and sa.amount_minor::bigint > applied.amount_minor
    order by sa.paid_on, sa.created_at, sa.id
  loop
    exit when v_remaining_advance_deduction <= 0;
    v_apply_minor := least(v_advance.outstanding_minor, v_remaining_advance_deduction)::integer;
    insert into public.salary_advance_applications (
      company_id, employee_id, salary_advance_id, payroll_record_id, amount_minor
    ) values (
      p_company_id, v_record.employee_id, v_advance.id, p_payroll_record_id, v_apply_minor
    );
    v_remaining_advance_deduction := v_remaining_advance_deduction - v_apply_minor;
  end loop;
  if v_remaining_advance_deduction <> 0 then
    raise exception 'Could not allocate the corrected salary advance deduction';
  end if;

  insert into public.audit_logs (
    company_id, actor_id, action, entity_type, entity_id, before_state, after_state
  ) values (
    p_company_id, auth.uid(), 'CORRECT_PAYROLL_RECORD', 'payroll_record',
    p_payroll_record_id, to_jsonb(v_record),
    v_after_state || jsonb_build_object('reason', trim(p_reason))
  );
  return p_payroll_record_id;
end;
$$;

-- Replayed from 20261208000000_razorpay_subscription_billing.sql
alter table public.subscription_payment_orders enable row level security;

-- Replayed from 20261208000000_razorpay_subscription_billing.sql
alter table public.subscription_payment_orders force row level security;

-- Replayed from 20261208000000_razorpay_subscription_billing.sql
create or replace function public.is_active_company_admin(target_company_id uuid)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select exists (
    select 1
    from public.company_members cm
    join public.companies c on c.id = cm.company_id
    where cm.company_id = target_company_id
      and cm.user_id = auth.uid()
      and cm.role = 'COMPANY_ADMIN'
      and cm.is_active = true
      and c.status = 'ACTIVE'
  );
$$;

-- Replayed from 20261208000000_razorpay_subscription_billing.sql
revoke all on function public.is_active_company_admin(uuid) from public, anon;

-- Replayed from 20261208000000_razorpay_subscription_billing.sql
grant execute on function public.is_active_company_admin(uuid) to authenticated;

-- Replayed from 20261208000000_razorpay_subscription_billing.sql
drop policy if exists subscription_payment_orders_admin_select
  on public.subscription_payment_orders;

-- Replayed from 20261208000000_razorpay_subscription_billing.sql
DROP POLICY IF EXISTS subscription_payment_orders_admin_select ON public.subscription_payment_orders;
create policy subscription_payment_orders_admin_select
  on public.subscription_payment_orders
  for select to authenticated
  using (public.is_active_company_admin(company_id));

-- Replayed from 20261208000000_razorpay_subscription_billing.sql
revoke all on public.subscription_payment_orders from public, anon, authenticated;

-- Replayed from 20261208000000_razorpay_subscription_billing.sql
grant select (
  id,
  company_id,
  plan_code,
  amount_paise,
  currency,
  razorpay_order_id,
  razorpay_payment_id,
  status,
  created_by,
  subscription_id,
  created_at,
  updated_at
) on public.subscription_payment_orders to authenticated;

-- Replayed from 20261208000000_razorpay_subscription_billing.sql
grant all on public.subscription_payment_orders to service_role;

-- Replayed from 20261208000000_razorpay_subscription_billing.sql
create or replace function public.complete_razorpay_subscription_payment(
  p_razorpay_order_id text,
  p_razorpay_payment_id text,
  p_company_id uuid,
  p_plan_code text,
  p_razorpay_signature text default null
)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  v_order public.subscription_payment_orders%rowtype;
  v_plan_id uuid;
  v_current_end timestamptz;
  v_subscription_id uuid;
begin
  if p_razorpay_order_id is null or p_razorpay_payment_id is null
     or p_company_id is null or p_plan_code is null then
    raise exception 'Payment details are incomplete';
  end if;

  select * into v_order
  from public.subscription_payment_orders
  where razorpay_order_id = p_razorpay_order_id
  for update;

  if not found
     or v_order.company_id <> p_company_id
     or v_order.plan_code <> p_plan_code then
    raise exception 'Payment order was not found for this company and plan';
  end if;

  if v_order.status = 'PAID' then
    if v_order.razorpay_payment_id <> p_razorpay_payment_id then
      raise exception 'Payment order is already associated with another payment';
    end if;
    if p_razorpay_signature is not null then
      update public.subscription_payment_orders
      set razorpay_signature = coalesce(razorpay_signature, p_razorpay_signature),
          updated_at = now()
      where id = v_order.id;
    end if;
    return v_order.subscription_id;
  end if;

  if v_order.status <> 'CREATED'
     or (v_order.razorpay_payment_id is not null
         and v_order.razorpay_payment_id <> p_razorpay_payment_id) then
    raise exception 'Payment order is not payable';
  end if;

  perform 1
  from public.companies
  where id = p_company_id and status = 'ACTIVE'
  for update;
  if not found then
    raise exception 'Company is not active';
  end if;

  select id into v_plan_id
  from public.subscription_plans
  where code = p_plan_code;
  if not found then
    raise exception 'Subscription plan was not found';
  end if;

  select max(end_at) into v_current_end
  from public.subscriptions
  where company_id = p_company_id
    and status = 'ACTIVE';

  update public.subscriptions
  set status = 'EXPIRED',
      updated_at = now()
  where company_id = p_company_id
    and status = 'ACTIVE';

  insert into public.subscriptions (
    company_id, plan_id, status, start_at, end_at
  ) values (
    p_company_id,
    v_plan_id,
    'ACTIVE',
    now(),
    greatest(coalesce(v_current_end, now()), now()) + interval '1 month'
  ) returning id into v_subscription_id;

  update public.subscription_payment_orders
  set status = 'PAID',
      razorpay_payment_id = p_razorpay_payment_id,
      razorpay_signature = coalesce(p_razorpay_signature, razorpay_signature),
      subscription_id = v_subscription_id,
      updated_at = now()
  where id = v_order.id;

  return v_subscription_id;
end;
$$;

-- Replayed from 20261208000000_razorpay_subscription_billing.sql
revoke all on function public.complete_razorpay_subscription_payment(
  text, text, uuid, text, text
) from public, anon, authenticated;

-- Replayed from 20261208000000_razorpay_subscription_billing.sql
grant execute on function public.complete_razorpay_subscription_payment(
  text, text, uuid, text, text
) to service_role;

-- Replayed from 20261208000100_subscription_plans_service_role_read.sql
grant select on table public.subscription_plans to service_role;

-- Replayed from 20261208000200_admin_manual_attendance.sql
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
set search_path = public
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

-- Replayed from 20261208000200_admin_manual_attendance.sql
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

-- Replayed from 20261208000200_admin_manual_attendance.sql
create or replace function public.guard_attendance_record_attempt_write()
returns trigger
language plpgsql
security definer
set search_path = public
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

-- Replayed from 20261208000200_admin_manual_attendance.sql
revoke all on function public.admin_mark_attendance(
  uuid, uuid, date, text, public.attendance_status, time without time zone, time without time zone, text
) from public, anon;

-- Replayed from 20261208000200_admin_manual_attendance.sql
grant execute on function public.admin_mark_attendance(
  uuid, uuid, date, text, public.attendance_status, time without time zone, time without time zone, text
) to authenticated;

-- Replayed from 20261208000200_admin_manual_attendance.sql
revoke all on function public.admin_correct_attendance(
  uuid, uuid, date, public.attendance_status, timestamptz, timestamptz, text
) from public, anon;

-- Replayed from 20261208000200_admin_manual_attendance.sql
grant execute on function public.admin_correct_attendance(
  uuid, uuid, date, public.attendance_status, timestamptz, timestamptz, text
) to authenticated;

-- Replayed from 20261208000200_admin_manual_attendance.sql
revoke all on function public.guard_attendance_record_attempt_write() from public, anon, authenticated;

-- Replayed from 20261209000000_attendance_shift_rules_and_on_duty.sql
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

-- Replayed from 20261209000000_attendance_shift_rules_and_on_duty.sql
drop trigger if exists attendance_records_apply_shift_rules on public.attendance_records;

-- Replayed from 20261209000000_attendance_shift_rules_and_on_duty.sql
DROP TRIGGER IF EXISTS attendance_records_apply_shift_rules ON public.attendance_records;
create trigger attendance_records_apply_shift_rules
before insert or update of company_id, employee_id, attendance_date, check_in_at, check_out_at, status, source
on public.attendance_records
for each row execute function public.apply_attendance_shift_rules();

-- Replayed from 20261209000000_attendance_shift_rules_and_on_duty.sql
revoke all on function public.apply_attendance_shift_rules() from public, anon, authenticated;

-- Replayed from 20261209000000_attendance_shift_rules_and_on_duty.sql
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

-- Replayed from 20261209000000_attendance_shift_rules_and_on_duty.sql
revoke all on function public.assign_employee_shift(uuid, uuid, uuid, date, date) from public, anon;

-- Replayed from 20261209000000_attendance_shift_rules_and_on_duty.sql
grant execute on function public.assign_employee_shift(uuid, uuid, uuid, date, date) to authenticated;

-- Replayed from 20261209000000_attendance_shift_rules_and_on_duty.sql
alter table public.on_duty_attendance enable row level security;

-- Replayed from 20261209000000_attendance_shift_rules_and_on_duty.sql
alter table public.on_duty_attendance force row level security;

-- Replayed from 20261209000000_attendance_shift_rules_and_on_duty.sql
drop policy if exists on_duty_attendance_scoped_select on public.on_duty_attendance;

-- Replayed from 20261209000000_attendance_shift_rules_and_on_duty.sql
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

-- Replayed from 20261209000000_attendance_shift_rules_and_on_duty.sql
revoke all on table public.on_duty_attendance from anon, authenticated;

-- Replayed from 20261209000000_attendance_shift_rules_and_on_duty.sql
grant select on table public.on_duty_attendance to authenticated;

-- Replayed from 20261209000000_attendance_shift_rules_and_on_duty.sql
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

-- Replayed from 20261209000000_attendance_shift_rules_and_on_duty.sql
revoke all on function public.enforce_employee_attendance_policy(
  uuid, uuid, text, double precision, double precision, uuid
) from public, anon, authenticated;

-- Replayed from 20261209000000_attendance_shift_rules_and_on_duty.sql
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

-- Replayed from 20261209000000_attendance_shift_rules_and_on_duty.sql
revoke all on function public.begin_on_duty_attendance_attempt(
  uuid, text, text, double precision, double precision, text
) from public, anon;

-- Replayed from 20261209000000_attendance_shift_rules_and_on_duty.sql
grant execute on function public.begin_on_duty_attendance_attempt(
  uuid, text, text, double precision, double precision, text
) to authenticated;

-- Replayed from 20261209000000_attendance_shift_rules_and_on_duty.sql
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

-- Replayed from 20261209000000_attendance_shift_rules_and_on_duty.sql
revoke all on function public.finalize_on_duty_attendance_attempt(uuid) from public, anon;

-- Replayed from 20261209000000_attendance_shift_rules_and_on_duty.sql
grant execute on function public.finalize_on_duty_attendance_attempt(uuid) to authenticated;

-- Replayed from 20261209000000_attendance_shift_rules_and_on_duty.sql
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

-- Replayed from 20261209000000_attendance_shift_rules_and_on_duty.sql
revoke all on function public.review_on_duty_attendance(uuid, uuid, text, text) from public, anon;

-- Replayed from 20261209000000_attendance_shift_rules_and_on_duty.sql
grant execute on function public.review_on_duty_attendance(uuid, uuid, text, text) to authenticated;

-- Replayed from 20261209000000_attendance_shift_rules_and_on_duty.sql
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

-- Replayed from 20261209000000_attendance_shift_rules_and_on_duty.sql
revoke all on function public.set_employee_attendance_controls(uuid, uuid, boolean, boolean, boolean, text)
  from public, anon;

-- Replayed from 20261209000000_attendance_shift_rules_and_on_duty.sql
grant execute on function public.set_employee_attendance_controls(uuid, uuid, boolean, boolean, boolean, text)
  to authenticated;

-- Replayed from 20261209000100_payroll_lifecycle_archive.sql
create or replace function public.is_payroll_period_finalized(
  p_company_id uuid,
  p_payroll_period_id uuid
)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select auth.uid() is not null
    and public.has_company_access(p_company_id)
    and exists (
      select 1
      from public.payroll_periods pp
      where pp.id = p_payroll_period_id
        and pp.company_id = p_company_id
        and pp.status = 'LOCKED'
    );
$$;

-- Replayed from 20261209000100_payroll_lifecycle_archive.sql
revoke all on function public.is_payroll_period_finalized(uuid, uuid) from public, anon;

-- Replayed from 20261209000100_payroll_lifecycle_archive.sql
grant execute on function public.is_payroll_period_finalized(uuid, uuid) to authenticated;

-- Replayed from 20261209000100_payroll_lifecycle_archive.sql
drop policy if exists payroll_periods_employee_select on public.payroll_periods;

-- Replayed from 20261209000100_payroll_lifecycle_archive.sql
DROP POLICY IF EXISTS payroll_periods_employee_select ON public.payroll_periods;
create policy payroll_periods_employee_select on public.payroll_periods
for select to authenticated using (
  public.has_company_access(company_id)
  and status = 'LOCKED'
  and exists (
    select 1
    from public.employees e
    where e.company_id = payroll_periods.company_id
      and e.user_id = auth.uid()
  )
);

-- Replayed from 20261209000100_payroll_lifecycle_archive.sql
drop policy if exists payroll_records_scoped_select on public.payroll_records;

-- Replayed from 20261209000100_payroll_lifecycle_archive.sql
DROP POLICY IF EXISTS payroll_records_scoped_select ON public.payroll_records;
create policy payroll_records_scoped_select on public.payroll_records
for select to authenticated using (
  public.has_company_access(company_id)
  and (
    public.has_company_role(company_id, array['COMPANY_ADMIN']::public.company_role[])
    or (
      exists (
        select 1
        from public.employees e
        where e.id = payroll_records.employee_id
          and e.company_id = payroll_records.company_id
          and e.user_id = auth.uid()
      )
      and public.is_payroll_period_finalized(company_id, payroll_period_id)
    )
  )
);

-- Replayed from 20261209000100_payroll_lifecycle_archive.sql
revoke insert, update, delete on public.payroll_periods, public.payroll_records
  from public, anon, authenticated;

-- Replayed from 20261209000100_payroll_lifecycle_archive.sql
create or replace function public.calculate_payroll(
  p_company_id uuid,
  p_payroll_period_id uuid
)
returns integer
language plpgsql
security definer
set search_path = public
as $$
declare
  v_period public.payroll_periods%rowtype;
  v_employee record;
  v_structure public.salary_structures%rowtype;
  v_advance record;
  v_present_days integer;
  v_working_days integer;
  v_allowances integer;
  v_deductions integer;
  v_gross integer;
  v_base_net integer;
  v_net integer;
  v_advance_deduction integer;
  v_remaining_advance_deduction integer;
  v_apply_minor integer;
  v_advance_outstanding bigint;
  v_payroll_record_id uuid;
  v_next_status text;
  v_previous_records jsonb;
  v_count integer := 0;
begin
  if auth.uid() is null or not public.has_company_role(
    p_company_id, array['COMPANY_ADMIN']::public.company_role[]
  ) then
    raise exception 'Company admin permission required';
  end if;

  select * into v_period
  from public.payroll_periods
  where id = p_payroll_period_id
    and company_id = p_company_id
  for update;
  if not found then raise exception 'Payroll period not found'; end if;
  if v_period.status = 'LOCKED' or v_period.is_archived then
    raise exception 'Locked or archived payroll periods cannot be recalculated';
  end if;

  if exists (
    select 1
    from public.payroll_records pr
    where pr.company_id = p_company_id
      and pr.payroll_period_id = p_payroll_period_id
      and (
        exists (
          select 1 from public.salary_payments sp
          where sp.company_id = p_company_id and sp.payroll_record_id = pr.id
        )
        or exists (
          select 1 from public.payslips ps
          where ps.company_id = p_company_id and ps.payroll_record_id = pr.id
        )
        or exists (
          select 1 from public.payroll_adjustments pa
          where pa.company_id = p_company_id and pa.payroll_record_id = pr.id
        )
      )
  ) then
    raise exception 'Payroll records with payment, payslip, or adjustment history cannot be recalculated';
  end if;

  select coalesce(jsonb_agg(
    jsonb_build_object(
      'payroll_record', to_jsonb(pr),
      'salary_advance_applications', coalesce((
        select jsonb_agg(to_jsonb(saa))
        from public.salary_advance_applications saa
        where saa.company_id = p_company_id
          and saa.payroll_record_id = pr.id
      ), '[]'::jsonb)
    )
  ), '[]'::jsonb)
  into v_previous_records
  from public.payroll_records pr
  where pr.company_id = p_company_id
    and pr.payroll_period_id = p_payroll_period_id;

  v_next_status := case when v_period.status = 'UNLOCKED' then 'UNLOCKED' else 'DRAFT' end;

  delete from public.payroll_records
  where company_id = p_company_id
    and payroll_period_id = p_payroll_period_id;

  for v_employee in
    select id, employee_code, full_name
    from public.employees
    where company_id = p_company_id
      and employment_status = 'ACTIVE'
    order by id
    for update
  loop
    select * into v_structure
    from public.salary_structures
    where company_id = p_company_id
      and employee_id = v_employee.id
      and effective_from <= v_period.period_end
      and (effective_to is null or effective_to >= v_period.period_start)
    order by effective_from desc
    limit 1;

    if found then
      v_working_days := greatest(v_period.period_end - v_period.period_start + 1, 1);
      select count(*)
      into v_present_days
      from public.attendance_records
      where company_id = p_company_id
        and employee_id = v_employee.id
        and attendance_date between v_period.period_start and v_period.period_end
        and status in ('PRESENT', 'LATE', 'EARLY_DEPARTURE');

      select coalesce(sum(
        case component_type
          when 'ALLOWANCE' then
            case when percentage is not null
              then round(v_structure.base_amount_minor * percentage / 100)
              else amount_minor
            end
          else 0
        end
      ), 0)
      into v_allowances
      from public.salary_components
      where company_id = p_company_id
        and salary_structure_id = v_structure.id;

      select coalesce(sum(
        case component_type
          when 'DEDUCTION' then
            case when percentage is not null
              then round(v_structure.base_amount_minor * percentage / 100)
              else amount_minor
            end
          else 0
        end
      ), 0)
      into v_deductions
      from public.salary_components
      where company_id = p_company_id
        and salary_structure_id = v_structure.id;

      v_gross := round(v_structure.base_amount_minor * v_present_days::numeric / v_working_days::numeric)
        + v_allowances;
      v_base_net := greatest(v_gross::bigint - v_deductions::bigint, 0)::integer;

      select coalesce(sum(sa.amount_minor::bigint - applied.amount_minor), 0)
      into v_advance_outstanding
      from public.salary_advances sa
      left join lateral (
        select coalesce(sum(saa.amount_minor::bigint), 0) as amount_minor
        from public.salary_advance_applications saa
        where saa.company_id = p_company_id
          and saa.employee_id = v_employee.id
          and saa.salary_advance_id = sa.id
      ) applied on true
      where sa.company_id = p_company_id
        and sa.employee_id = v_employee.id
        and sa.paid_on <= v_period.period_end
        and sa.amount_minor::bigint > applied.amount_minor;

      v_advance_deduction := least(v_base_net::bigint, v_advance_outstanding)::integer;
      v_net := v_base_net - v_advance_deduction;

      insert into public.payroll_records (
        company_id, payroll_period_id, employee_id,
        gross_amount_minor, deductions_minor, net_amount_minor,
        overtime_amount_minor, calculation_snapshot
      ) values (
        p_company_id, p_payroll_period_id, v_employee.id,
        v_gross, v_deductions, v_net, 0,
        jsonb_build_object(
          'base_amount_minor', v_structure.base_amount_minor,
          'present_days', v_present_days,
          'calendar_working_days', v_working_days,
          'allowances_minor', v_allowances,
          'deductions_minor', v_deductions,
          'salary_advance_deduction_minor', v_advance_deduction,
          'salary_advance_outstanding_minor', greatest(v_advance_outstanding - v_advance_deduction::bigint, 0),
          'employee_code', v_employee.employee_code,
          'calculated_at', now()
        )
      )
      returning id into v_payroll_record_id;

      v_remaining_advance_deduction := v_advance_deduction;
      for v_advance in
        select sa.id,
          sa.amount_minor::bigint - applied.amount_minor as outstanding_minor
        from public.salary_advances sa
        left join lateral (
          select coalesce(sum(saa.amount_minor::bigint), 0) as amount_minor
          from public.salary_advance_applications saa
          where saa.company_id = p_company_id
            and saa.employee_id = v_employee.id
            and saa.salary_advance_id = sa.id
        ) applied on true
        where sa.company_id = p_company_id
          and sa.employee_id = v_employee.id
          and sa.paid_on <= v_period.period_end
          and sa.amount_minor::bigint > applied.amount_minor
        order by sa.paid_on, sa.created_at, sa.id
      loop
        exit when v_remaining_advance_deduction <= 0;
        v_apply_minor := least(v_advance.outstanding_minor, v_remaining_advance_deduction)::integer;
        insert into public.salary_advance_applications (
          company_id, employee_id, salary_advance_id, payroll_record_id, amount_minor
        ) values (
          p_company_id, v_employee.id, v_advance.id, v_payroll_record_id, v_apply_minor
        );
        v_remaining_advance_deduction := v_remaining_advance_deduction - v_apply_minor;
      end loop;
      if v_remaining_advance_deduction <> 0 then
        raise exception 'Could not allocate the full salary advance deduction';
      end if;

      v_count := v_count + 1;
    end if;
  end loop;

  update public.payroll_periods
  set status = v_next_status,
      updated_at = now()
  where id = p_payroll_period_id
    and company_id = p_company_id;

  insert into public.audit_logs (
    company_id, actor_id, action, entity_type, entity_id, before_state, after_state
  ) values (
    p_company_id, auth.uid(), 'CALCULATE_PAYROLL', 'payroll_period', p_payroll_period_id,
    jsonb_build_object(
      'period', to_jsonb(v_period),
      'previous_records_and_advance_allocations', v_previous_records
    ),
    jsonb_build_object('status', v_next_status, 'record_count', v_count)
  );
  return v_count;
end;
$$;

-- Replayed from 20261209000100_payroll_lifecycle_archive.sql
create or replace function public.lock_payroll_period(
  p_company_id uuid,
  p_payroll_period_id uuid
)
returns boolean
language plpgsql
security definer
set search_path = public
as $$
declare
  v_period public.payroll_periods%rowtype;
  v_after_state jsonb;
begin
  if auth.uid() is null or not public.has_company_role(
    p_company_id, array['COMPANY_ADMIN']::public.company_role[]
  ) then
    raise exception 'Company admin permission required';
  end if;

  select * into v_period
  from public.payroll_periods
  where id = p_payroll_period_id
    and company_id = p_company_id
  for update;
  if not found then raise exception 'Payroll period not found'; end if;
  if v_period.status not in ('DRAFT', 'UNLOCKED') or v_period.is_archived then
    raise exception 'Only active draft or unlocked payroll periods can be locked';
  end if;
  if not exists (
    select 1 from public.payroll_records
    where company_id = p_company_id
      and payroll_period_id = p_payroll_period_id
  ) then
    raise exception 'Calculate payroll before locking this period';
  end if;

  update public.payroll_periods
  set status = 'LOCKED',
      locked_at = now(),
      locked_by = auth.uid(),
      updated_at = now()
  where id = p_payroll_period_id
    and company_id = p_company_id
  returning to_jsonb(payroll_periods) into v_after_state;

  insert into public.audit_logs (
    company_id, actor_id, action, entity_type, entity_id, before_state, after_state
  ) values (
    p_company_id, auth.uid(), 'LOCK_PAYROLL_PERIOD', 'payroll_period',
    p_payroll_period_id, to_jsonb(v_period), v_after_state
  );
  return true;
end;
$$;

-- Replayed from 20261209000100_payroll_lifecycle_archive.sql
create or replace function public.unlock_payroll_period(
  p_company_id uuid,
  p_payroll_period_id uuid,
  p_reason text
)
returns boolean
language plpgsql
security definer
set search_path = public
as $$
declare
  v_period public.payroll_periods%rowtype;
  v_after_state jsonb;
  v_reason text := btrim(p_reason);
begin
  if auth.uid() is null or not public.has_company_role(
    p_company_id, array['COMPANY_ADMIN']::public.company_role[]
  ) then
    raise exception 'Company admin permission required';
  end if;
  if v_reason is null or length(v_reason) < 5 or length(v_reason) > 500 then
    raise exception 'Unlock reason must be between 5 and 500 characters';
  end if;

  select * into v_period
  from public.payroll_periods
  where id = p_payroll_period_id
    and company_id = p_company_id
  for update;
  if not found then raise exception 'Payroll period not found'; end if;
  if v_period.status <> 'LOCKED' or v_period.is_archived then
    raise exception 'Only active locked payroll periods can be unlocked';
  end if;
  if exists (
    select 1
    from public.salary_payments sp
    join public.payroll_records pr
      on pr.id = sp.payroll_record_id and pr.company_id = sp.company_id
    where sp.company_id = p_company_id
      and pr.payroll_period_id = p_payroll_period_id
  ) or exists (
    select 1
    from public.payslips ps
    join public.payroll_records pr
      on pr.id = ps.payroll_record_id and pr.company_id = ps.company_id
    where ps.company_id = p_company_id
      and pr.payroll_period_id = p_payroll_period_id
      and ps.issued_at is not null
  ) then
    raise exception 'Payroll period has payments or issued payslips and cannot be unlocked';
  end if;

  update public.payroll_periods
  set status = 'UNLOCKED',
      locked_at = null,
      locked_by = null,
      unlocked_by = auth.uid(),
      unlocked_at = now(),
      unlock_reason = v_reason,
      updated_at = now()
  where id = p_payroll_period_id
    and company_id = p_company_id
  returning to_jsonb(payroll_periods) into v_after_state;

  insert into public.audit_logs (
    company_id, actor_id, action, entity_type, entity_id, before_state, after_state
  ) values (
    p_company_id, auth.uid(), 'UNLOCK_PAYROLL_PERIOD', 'payroll_period',
    p_payroll_period_id, to_jsonb(v_period),
    v_after_state || jsonb_build_object('reason', v_reason)
  );
  return true;
end;
$$;

-- Replayed from 20261209000100_payroll_lifecycle_archive.sql
create or replace function public.set_payroll_period_archived(
  p_company_id uuid,
  p_payroll_period_id uuid,
  p_archived boolean,
  p_reason text
)
returns boolean
language plpgsql
security definer
set search_path = public
as $$
declare
  v_period public.payroll_periods%rowtype;
  v_after_state jsonb;
  v_reason text := btrim(p_reason);
  v_action text;
begin
  if auth.uid() is null or not public.has_company_role(
    p_company_id, array['COMPANY_ADMIN']::public.company_role[]
  ) then
    raise exception 'Company admin permission required';
  end if;
  if p_archived is null then raise exception 'Archive state is required'; end if;
  if v_reason is null or length(v_reason) < 5 or length(v_reason) > 500 then
    raise exception 'Archive reason must be between 5 and 500 characters';
  end if;

  select * into v_period
  from public.payroll_periods
  where id = p_payroll_period_id
    and company_id = p_company_id
  for update;
  if not found then raise exception 'Payroll period not found'; end if;
  if v_period.status <> 'LOCKED' then
    raise exception 'Only locked payroll periods can be archived or restored';
  end if;
  if v_period.is_archived = p_archived then
    raise exception 'Payroll period already has the requested archive state';
  end if;

  if p_archived then
    update public.payroll_periods
    set is_archived = true,
        archived_by = auth.uid(),
        archived_at = now(),
        archive_reason = v_reason,
        updated_at = now()
    where id = p_payroll_period_id
      and company_id = p_company_id
    returning to_jsonb(payroll_periods) into v_after_state;
    v_action := 'ARCHIVE_PAYROLL_PERIOD';
  else
    update public.payroll_periods
    set is_archived = false,
        updated_at = now()
    where id = p_payroll_period_id
      and company_id = p_company_id
    returning to_jsonb(payroll_periods) into v_after_state;
    v_action := 'UNARCHIVE_PAYROLL_PERIOD';
  end if;

  insert into public.audit_logs (
    company_id, actor_id, action, entity_type, entity_id, before_state, after_state
  ) values (
    p_company_id, auth.uid(), v_action, 'payroll_period',
    p_payroll_period_id, to_jsonb(v_period),
    v_after_state || jsonb_build_object('action_reason', v_reason)
  );
  return true;
end;
$$;

-- Replayed from 20261209000100_payroll_lifecycle_archive.sql
create or replace function public.delete_payroll_period_if_empty(
  p_company_id uuid,
  p_payroll_period_id uuid
)
returns boolean
language plpgsql
security definer
set search_path = public
as $$
declare
  v_period public.payroll_periods%rowtype;
  v_records_snapshot jsonb;
begin
  if auth.uid() is null or not public.has_company_role(
    p_company_id, array['COMPANY_ADMIN']::public.company_role[]
  ) then
    raise exception 'Company admin permission required';
  end if;

  select * into v_period
  from public.payroll_periods
  where id = p_payroll_period_id
    and company_id = p_company_id
  for update;
  if not found then raise exception 'Payroll period not found'; end if;
  if v_period.status <> 'DRAFT' or v_period.is_archived then
    raise exception 'Only active draft payroll periods can be deleted';
  end if;
  if exists (
    select 1
    from public.payroll_records pr
    where pr.company_id = p_company_id
      and pr.payroll_period_id = p_payroll_period_id
      and (
        exists (
          select 1 from public.salary_payments sp
          where sp.company_id = p_company_id and sp.payroll_record_id = pr.id
        )
        or exists (
          select 1 from public.payslips ps
          where ps.company_id = p_company_id and ps.payroll_record_id = pr.id
        )
        or exists (
          select 1 from public.payroll_adjustments pa
          where pa.company_id = p_company_id and pa.payroll_record_id = pr.id
        )
      )
  ) then
    raise exception 'Payroll records with payment, payslip, or adjustment history cannot be deleted';
  end if;

  select coalesce(jsonb_agg(
    jsonb_build_object(
      'payroll_record', to_jsonb(pr),
      'salary_advance_applications', coalesce((
        select jsonb_agg(to_jsonb(saa))
        from public.salary_advance_applications saa
        where saa.company_id = p_company_id
          and saa.payroll_record_id = pr.id
      ), '[]'::jsonb)
    )
  ), '[]'::jsonb)
  into v_records_snapshot
  from public.payroll_records pr
  where pr.company_id = p_company_id
    and pr.payroll_period_id = p_payroll_period_id;

  insert into public.audit_logs (
    company_id, actor_id, action, entity_type, entity_id, before_state, after_state
  ) values (
    p_company_id, auth.uid(), 'DELETE_DRAFT_PAYROLL_PERIOD', 'payroll_period',
    p_payroll_period_id,
    jsonb_build_object(
      'period', to_jsonb(v_period),
      'records_and_advance_allocations', v_records_snapshot
    ),
    jsonb_build_object('deleted', true, 'advance_allocations_released', true)
  );

  delete from public.salary_advance_applications saa
  using public.payroll_records pr
  where saa.company_id = p_company_id
    and saa.payroll_record_id = pr.id
    and pr.company_id = p_company_id
    and pr.payroll_period_id = p_payroll_period_id;

  delete from public.payroll_records
  where company_id = p_company_id
    and payroll_period_id = p_payroll_period_id;

  delete from public.payroll_periods
  where id = p_payroll_period_id
    and company_id = p_company_id;

  return true;
end;
$$;

-- Replayed from 20261209000100_payroll_lifecycle_archive.sql
revoke all on function public.calculate_payroll(uuid, uuid) from public, anon;

-- Replayed from 20261209000100_payroll_lifecycle_archive.sql
grant execute on function public.calculate_payroll(uuid, uuid) to authenticated;

-- Replayed from 20261209000100_payroll_lifecycle_archive.sql
revoke all on function public.lock_payroll_period(uuid, uuid) from public, anon;

-- Replayed from 20261209000100_payroll_lifecycle_archive.sql
grant execute on function public.lock_payroll_period(uuid, uuid) to authenticated;

-- Replayed from 20261209000100_payroll_lifecycle_archive.sql
revoke all on function public.unlock_payroll_period(uuid, uuid, text) from public, anon;

-- Replayed from 20261209000100_payroll_lifecycle_archive.sql
grant execute on function public.unlock_payroll_period(uuid, uuid, text) to authenticated;

-- Replayed from 20261209000100_payroll_lifecycle_archive.sql
revoke all on function public.set_payroll_period_archived(uuid, uuid, boolean, text) from public, anon;

-- Replayed from 20261209000100_payroll_lifecycle_archive.sql
grant execute on function public.set_payroll_period_archived(uuid, uuid, boolean, text) to authenticated;

-- Replayed from 20261209000100_payroll_lifecycle_archive.sql
revoke all on function public.delete_payroll_period_if_empty(uuid, uuid) from public, anon;

-- Replayed from 20261209000100_payroll_lifecycle_archive.sql
grant execute on function public.delete_payroll_period_if_empty(uuid, uuid) to authenticated;

-- Replayed from 20261209000200_salary_advance_installments.sql
alter table public.payroll_advance_recovery_settings enable row level security;

-- Replayed from 20261209000200_salary_advance_installments.sql
alter table public.payroll_advance_recovery_settings force row level security;

-- Replayed from 20261209000200_salary_advance_installments.sql
drop policy if exists payroll_advance_recovery_settings_admin_select
  on public.payroll_advance_recovery_settings;

-- Replayed from 20261209000200_salary_advance_installments.sql
DROP POLICY IF EXISTS payroll_advance_recovery_settings_admin_select ON public.payroll_advance_recovery_settings;
create policy payroll_advance_recovery_settings_admin_select
on public.payroll_advance_recovery_settings
for select to authenticated using (
  public.has_company_role(company_id, array['COMPANY_ADMIN']::public.company_role[])
);

-- Replayed from 20261209000200_salary_advance_installments.sql
revoke all on public.payroll_advance_recovery_settings from public, anon, authenticated;

-- Replayed from 20261209000200_salary_advance_installments.sql
grant select on public.payroll_advance_recovery_settings to authenticated;

-- Replayed from 20261209000200_salary_advance_installments.sql
create or replace function public.set_payroll_advance_recovery_cap(
  p_company_id uuid,
  p_payroll_period_id uuid,
  p_employee_id uuid,
  p_monthly_cap_minor integer,
  p_reason text
)
returns boolean
language plpgsql
security definer
set search_path = public
as $$
declare
  v_period public.payroll_periods%rowtype;
  v_existing public.payroll_advance_recovery_settings%rowtype;
  v_payroll_record public.payroll_records%rowtype;
  v_advance record;
  v_after_state jsonb;
  v_before_record jsonb;
  v_after_record jsonb;
  v_previous_applications jsonb := '[]'::jsonb;
  v_new_applications jsonb := '[]'::jsonb;
  v_total_advance_taken bigint;
  v_prior_advance_issued bigint;
  v_prior_advance_recovered bigint;
  v_opening_advance_balance bigint;
  v_period_advance_issued bigint;
  v_employee_status text;
  v_advance_outstanding bigint;
  v_remaining_advance_balance bigint;
  v_base_net bigint;
  v_advance_deduction integer;
  v_remaining_advance_deduction bigint;
  v_apply_minor integer;
  v_reason text := btrim(p_reason);
begin
  if auth.uid() is null or not public.has_company_role(
    p_company_id, array['COMPANY_ADMIN']::public.company_role[]
  ) then
    raise exception 'Company admin permission required';
  end if;
  if v_reason is null or length(v_reason) < 5 or length(v_reason) > 500 then
    raise exception 'Recovery cap reason must be between 5 and 500 characters';
  end if;
  if p_monthly_cap_minor is not null and p_monthly_cap_minor < 0 then
    raise exception 'Monthly recovery cap cannot be negative';
  end if;

  select * into v_period
  from public.payroll_periods
  where id = p_payroll_period_id
    and company_id = p_company_id
  for update;
  if not found then raise exception 'Payroll period not found'; end if;
  if v_period.status not in ('DRAFT', 'UNLOCKED') or v_period.is_archived then
    raise exception 'Recovery caps can only be changed on active Draft or Unlocked payroll';
  end if;
  select employment_status into v_employee_status
  from public.employees
  where id = p_employee_id
    and company_id = p_company_id
  for update;
  if not found or v_employee_status <> 'ACTIVE' then
    raise exception 'An active employee in this company is required';
  end if;

  if exists (
    select 1
    from public.salary_advance_applications saa
    join public.payroll_records later_record
      on later_record.id = saa.payroll_record_id
      and later_record.company_id = saa.company_id
      and later_record.employee_id = saa.employee_id
    join public.payroll_periods later_period
      on later_period.id = later_record.payroll_period_id
      and later_period.company_id = later_record.company_id
    where saa.company_id = p_company_id
      and saa.employee_id = p_employee_id
      and later_period.period_end > v_period.period_end
  ) then
    raise exception 'A later payroll already has an advance recovery; update payrolls in chronological order';
  end if;

  select * into v_payroll_record
  from public.payroll_records
  where company_id = p_company_id
    and payroll_period_id = p_payroll_period_id
    and employee_id = p_employee_id
  for update;
  if found then
    if exists (
      select 1 from public.salary_payments
      where company_id = p_company_id
        and payroll_record_id = v_payroll_record.id
    ) or exists (
      select 1 from public.payslips
      where company_id = p_company_id
        and payroll_record_id = v_payroll_record.id
    ) or exists (
      select 1 from public.payroll_adjustments
      where company_id = p_company_id
        and payroll_record_id = v_payroll_record.id
    ) then
      raise exception 'Recovery cap cannot change after payment, payslip, or adjustment history exists';
    end if;
    v_before_record := to_jsonb(v_payroll_record);
    select coalesce(jsonb_agg(to_jsonb(saa)), '[]'::jsonb)
    into v_previous_applications
    from public.salary_advance_applications saa
    where saa.company_id = p_company_id
      and saa.payroll_record_id = v_payroll_record.id;
  end if;

  select * into v_existing
  from public.payroll_advance_recovery_settings
  where company_id = p_company_id
    and payroll_period_id = p_payroll_period_id
    and employee_id = p_employee_id
  for update;

  if p_monthly_cap_minor is null then
    delete from public.payroll_advance_recovery_settings
    where company_id = p_company_id
      and payroll_period_id = p_payroll_period_id
      and employee_id = p_employee_id;
    v_after_state := jsonb_build_object(
      'employee_id', p_employee_id,
      'monthly_cap_minor', null,
      'reason', v_reason
    );
  else
    insert into public.payroll_advance_recovery_settings (
      company_id, payroll_period_id, employee_id,
      monthly_cap_minor, updated_by, updated_at, reason
    ) values (
      p_company_id, p_payroll_period_id, p_employee_id,
      p_monthly_cap_minor, auth.uid(), now(), v_reason
    )
    on conflict (company_id, payroll_period_id, employee_id)
    do update set
      monthly_cap_minor = excluded.monthly_cap_minor,
      updated_by = excluded.updated_by,
      updated_at = excluded.updated_at,
      reason = excluded.reason;
    v_after_state := jsonb_build_object(
      'employee_id', p_employee_id,
      'monthly_cap_minor', p_monthly_cap_minor,
      'updated_by', auth.uid(),
      'updated_at', now(),
      'reason', v_reason
    );
  end if;

  if v_payroll_record.id is not null then
    v_base_net := greatest(
      v_payroll_record.gross_amount_minor::bigint
        + v_payroll_record.overtime_amount_minor::bigint
        - v_payroll_record.deductions_minor::bigint,
      0
    );

    delete from public.salary_advance_applications
    where company_id = p_company_id
      and payroll_record_id = v_payroll_record.id;

    select coalesce(sum(sa.amount_minor::bigint), 0)
    into v_total_advance_taken
    from public.salary_advances sa
    where sa.company_id = p_company_id
      and sa.employee_id = p_employee_id;

    select coalesce(sum(sa.amount_minor::bigint), 0)
    into v_prior_advance_issued
    from public.salary_advances sa
    where sa.company_id = p_company_id
      and sa.employee_id = p_employee_id
      and sa.paid_on < v_period.period_start;

    select coalesce(sum(saa.amount_minor::bigint), 0)
    into v_prior_advance_recovered
    from public.salary_advance_applications saa
    join public.payroll_records prior_record
      on prior_record.id = saa.payroll_record_id
      and prior_record.company_id = saa.company_id
      and prior_record.employee_id = saa.employee_id
    join public.payroll_periods prior_period
      on prior_period.id = prior_record.payroll_period_id
      and prior_period.company_id = prior_record.company_id
    where saa.company_id = p_company_id
      and saa.employee_id = p_employee_id
      and prior_period.period_end < v_period.period_start;

    v_opening_advance_balance := greatest(
      v_prior_advance_issued - v_prior_advance_recovered,
      0
    );

    select coalesce(sum(sa.amount_minor::bigint), 0)
    into v_period_advance_issued
    from public.salary_advances sa
    where sa.company_id = p_company_id
      and sa.employee_id = p_employee_id
      and sa.paid_on between v_period.period_start and v_period.period_end;

    select coalesce(sum(sa.amount_minor::bigint - applied.amount_minor), 0)
    into v_advance_outstanding
    from public.salary_advances sa
    left join lateral (
      select coalesce(sum(saa.amount_minor::bigint), 0) as amount_minor
      from public.salary_advance_applications saa
      where saa.company_id = p_company_id
        and saa.employee_id = p_employee_id
        and saa.salary_advance_id = sa.id
    ) applied on true
    where sa.company_id = p_company_id
      and sa.employee_id = p_employee_id
      and sa.paid_on <= v_period.period_end
      and sa.amount_minor::bigint > applied.amount_minor;

    v_advance_deduction := least(
      v_base_net,
      v_advance_outstanding,
      coalesce(p_monthly_cap_minor::bigint, v_base_net)
    )::integer;
    v_remaining_advance_balance := greatest(
      v_opening_advance_balance + v_period_advance_issued - v_advance_deduction,
      0
    );

    update public.payroll_records
    set net_amount_minor = (v_base_net - v_advance_deduction)::integer,
        calculation_snapshot = coalesce(calculation_snapshot, '{}'::jsonb) || jsonb_build_object(
          'total_advance_taken_minor', v_total_advance_taken,
          'advance_opening_balance_minor', v_opening_advance_balance,
          'advances_issued_this_period_minor', v_period_advance_issued,
          'salary_advance_deduction_minor', v_advance_deduction,
          'advance_remaining_balance_minor', v_remaining_advance_balance,
          'salary_advance_outstanding_minor', v_remaining_advance_balance,
          'advance_monthly_recovery_cap_minor', p_monthly_cap_minor,
          'calculated_at', now()
        )
    where id = v_payroll_record.id
      and company_id = p_company_id
      and payroll_period_id = p_payroll_period_id
      and employee_id = p_employee_id;

    v_remaining_advance_deduction := v_advance_deduction;
    for v_advance in
      select sa.id,
        sa.amount_minor::bigint - applied.amount_minor as outstanding_minor
      from public.salary_advances sa
      left join lateral (
        select coalesce(sum(saa.amount_minor::bigint), 0) as amount_minor
        from public.salary_advance_applications saa
        where saa.company_id = p_company_id
          and saa.employee_id = p_employee_id
          and saa.salary_advance_id = sa.id
      ) applied on true
      where sa.company_id = p_company_id
        and sa.employee_id = p_employee_id
        and sa.paid_on <= v_period.period_end
        and sa.amount_minor::bigint > applied.amount_minor
      order by sa.paid_on, sa.created_at, sa.id
    loop
      exit when v_remaining_advance_deduction <= 0;
      v_apply_minor := least(v_advance.outstanding_minor, v_remaining_advance_deduction)::integer;
      insert into public.salary_advance_applications (
        company_id, employee_id, salary_advance_id, payroll_record_id, amount_minor
      ) values (
        p_company_id, p_employee_id, v_advance.id, v_payroll_record.id, v_apply_minor
      );
      v_remaining_advance_deduction := v_remaining_advance_deduction - v_apply_minor;
    end loop;
    if v_remaining_advance_deduction <> 0 then
      raise exception 'Could not allocate the full salary advance deduction';
    end if;

    select * into v_payroll_record
    from public.payroll_records
    where id = v_payroll_record.id
      and company_id = p_company_id;
    v_after_record := to_jsonb(v_payroll_record);
    select coalesce(jsonb_agg(to_jsonb(saa)), '[]'::jsonb)
    into v_new_applications
    from public.salary_advance_applications saa
    where saa.company_id = p_company_id
      and saa.payroll_record_id = v_payroll_record.id;
  end if;

  insert into public.audit_logs (
    company_id, actor_id, action, entity_type, entity_id, before_state, after_state
  ) values (
    p_company_id, auth.uid(), 'SET_PAYROLL_ADVANCE_RECOVERY_CAP',
    'payroll_advance_recovery_setting', p_payroll_period_id,
    case when v_existing.employee_id is null then null else to_jsonb(v_existing) end,
    v_after_state || jsonb_build_object(
      'payroll_period_id', p_payroll_period_id,
      'reason', v_reason,
      'payroll_record_before', v_before_record,
      'payroll_record_after', v_after_record,
      'previous_applications', v_previous_applications,
      'new_applications', v_new_applications
    )
  );
  return true;
end;
$$;

-- Replayed from 20261209000200_salary_advance_installments.sql
create or replace function public.get_payroll_advance_balances(
  p_company_id uuid,
  p_payroll_period_id uuid
)
returns table (
  employee_id uuid,
  total_advance_taken_minor bigint,
  opening_balance_minor bigint,
  advances_issued_this_period_minor bigint,
  this_month_deduction_minor bigint,
  remaining_balance_minor bigint,
  monthly_recovery_cap_minor integer
)
language plpgsql
security definer
set search_path = public
as $$
declare
  v_period public.payroll_periods%rowtype;
begin
  if auth.uid() is null or not public.has_company_role(
    p_company_id, array['COMPANY_ADMIN']::public.company_role[]
  ) then
    raise exception 'Company admin permission required';
  end if;

  select * into v_period
  from public.payroll_periods
  where id = p_payroll_period_id
    and company_id = p_company_id;
  if not found then raise exception 'Payroll period not found'; end if;

  return query
  select
    e.id,
    advance_totals.total_taken,
    greatest(advance_totals.opening_issued - application_totals.applied_before_period, 0)::bigint,
    advance_totals.issued_this_period,
    application_totals.applied_this_period,
    greatest(
      greatest(advance_totals.opening_issued - application_totals.applied_before_period, 0)
      + advance_totals.issued_this_period
      - application_totals.applied_this_period,
      0
    )::bigint,
    settings.monthly_cap_minor
  from public.employees e
  cross join lateral (
    select
      coalesce(sum(sa.amount_minor::bigint), 0)::bigint as total_taken,
      coalesce(sum(sa.amount_minor::bigint) filter (
        where sa.paid_on < v_period.period_start
      ), 0)::bigint as opening_issued,
      coalesce(sum(sa.amount_minor::bigint) filter (
        where sa.paid_on between v_period.period_start and v_period.period_end
      ), 0)::bigint as issued_this_period
    from public.salary_advances sa
    where sa.company_id = p_company_id
      and sa.employee_id = e.id
  ) advance_totals
  cross join lateral (
    select
      coalesce(sum(saa.amount_minor::bigint) filter (
        where pp.period_end < v_period.period_start
      ), 0)::bigint as applied_before_period,
      coalesce(sum(saa.amount_minor::bigint) filter (
        where pp.id = p_payroll_period_id
      ), 0)::bigint as applied_this_period
    from public.salary_advance_applications saa
    join public.payroll_records pr
      on pr.id = saa.payroll_record_id
      and pr.company_id = saa.company_id
      and pr.employee_id = saa.employee_id
    join public.payroll_periods pp
      on pp.id = pr.payroll_period_id
      and pp.company_id = pr.company_id
    where saa.company_id = p_company_id
      and saa.employee_id = e.id
  ) application_totals
  left join public.payroll_advance_recovery_settings settings
    on settings.company_id = p_company_id
    and settings.payroll_period_id = p_payroll_period_id
    and settings.employee_id = e.id
  where e.company_id = p_company_id
    and (e.employment_status = 'ACTIVE' or advance_totals.total_taken > 0)
  order by e.full_name, e.id;
end;
$$;

-- Replayed from 20261209000200_salary_advance_installments.sql
create or replace function public.get_salary_advance_ledger(
  p_company_id uuid,
  p_employee_id uuid default null
)
returns table (
  employee_id uuid,
  transaction_id uuid,
  transaction_type text,
  transaction_date date,
  amount_minor bigint,
  balance_after_minor bigint,
  payroll_period_id uuid,
  period_start date,
  period_end date,
  payment_reference text,
  reason text,
  created_at timestamptz
)
language plpgsql
security definer
set search_path = public
as $$
begin
  if auth.uid() is null or not public.has_company_role(
    p_company_id, array['COMPANY_ADMIN']::public.company_role[]
  ) then
    raise exception 'Company admin permission required';
  end if;
  if p_employee_id is not null and not exists (
    select 1 from public.employees
    where id = p_employee_id and company_id = p_company_id
  ) then
    raise exception 'Employee does not belong to this company';
  end if;

  return query
  with events as (
    select
      sa.employee_id,
      sa.id as transaction_id,
      'ADVANCE_ISSUED'::text as transaction_type,
      sa.paid_on as transaction_date,
      sa.amount_minor::bigint as amount_minor,
      null::uuid as payroll_period_id,
      null::date as period_start,
      null::date as period_end,
      sa.payment_reference,
      sa.reason,
      sa.created_at,
      0 as event_order
    from public.salary_advances sa
    where sa.company_id = p_company_id
      and (p_employee_id is null or sa.employee_id = p_employee_id)

    union all

    select
      saa.employee_id,
      saa.id as transaction_id,
      'PAYROLL_RECOVERY'::text as transaction_type,
      pp.period_end as transaction_date,
      -saa.amount_minor::bigint as amount_minor,
      pp.id as payroll_period_id,
      pp.period_start,
      pp.period_end,
      null::text as payment_reference,
      concat('Payroll recovery for ', pp.period_start, ' to ', pp.period_end) as reason,
      saa.created_at,
      1 as event_order
    from public.salary_advance_applications saa
    join public.payroll_records pr
      on pr.id = saa.payroll_record_id
      and pr.company_id = saa.company_id
      and pr.employee_id = saa.employee_id
    join public.payroll_periods pp
      on pp.id = pr.payroll_period_id
      and pp.company_id = pr.company_id
    where saa.company_id = p_company_id
      and (p_employee_id is null or saa.employee_id = p_employee_id)
  )
  select
    ev.employee_id,
    ev.transaction_id,
    ev.transaction_type,
    ev.transaction_date,
    ev.amount_minor,
    sum(ev.amount_minor) over (
      partition by ev.employee_id
      order by ev.transaction_date, ev.event_order, ev.created_at, ev.transaction_id
      rows between unbounded preceding and current row
    )::bigint as balance_after_minor,
    ev.payroll_period_id,
    ev.period_start,
    ev.period_end,
    ev.payment_reference,
    ev.reason,
    ev.created_at
  from events ev
  order by ev.employee_id, ev.transaction_date, ev.event_order, ev.created_at, ev.transaction_id;
end;
$$;

-- Replayed from 20261209000200_salary_advance_installments.sql
create or replace function public.calculate_payroll(
  p_company_id uuid,
  p_payroll_period_id uuid
)
returns integer
language plpgsql
security definer
set search_path = public
as $$
declare
  v_period public.payroll_periods%rowtype;
  v_employee record;
  v_structure public.salary_structures%rowtype;
  v_advance record;
  v_present_days integer;
  v_working_days integer;
  v_allowances integer;
  v_deductions integer;
  v_gross integer;
  v_base_net integer;
  v_net integer;
  v_advance_deduction integer;
  v_remaining_advance_deduction integer;
  v_apply_minor integer;
  v_advance_outstanding bigint;
  v_total_advance_taken bigint;
  v_opening_advance_balance bigint;
  v_prior_advance_issued bigint;
  v_prior_advance_recovered bigint;
  v_period_advance_issued bigint;
  v_remaining_advance_balance bigint;
  v_monthly_recovery_cap integer;
  v_payroll_record_id uuid;
  v_next_status text;
  v_previous_records jsonb;
  v_count integer := 0;
begin
  if auth.uid() is null or not public.has_company_role(
    p_company_id, array['COMPANY_ADMIN']::public.company_role[]
  ) then
    raise exception 'Company admin permission required';
  end if;

  select * into v_period
  from public.payroll_periods
  where id = p_payroll_period_id
    and company_id = p_company_id
  for update;
  if not found then raise exception 'Payroll period not found'; end if;
  if v_period.status = 'LOCKED' or v_period.is_archived then
    raise exception 'Locked or archived payroll periods cannot be recalculated';
  end if;

  if exists (
    select 1
    from public.salary_advance_applications saa
    join public.payroll_records later_record
      on later_record.id = saa.payroll_record_id
      and later_record.company_id = saa.company_id
      and later_record.employee_id = saa.employee_id
    join public.payroll_periods later_period
      on later_period.id = later_record.payroll_period_id
      and later_period.company_id = later_record.company_id
    join public.employees e
      on e.id = saa.employee_id
      and e.company_id = saa.company_id
    where saa.company_id = p_company_id
      and e.employment_status = 'ACTIVE'
      and later_period.period_end > v_period.period_end
      and exists (
        select 1
        from public.salary_structures current_structure
        where current_structure.company_id = p_company_id
          and current_structure.employee_id = e.id
          and current_structure.effective_from <= v_period.period_end
          and (
            current_structure.effective_to is null
            or current_structure.effective_to >= v_period.period_start
          )
      )
  ) then
    raise exception 'A later payroll already has advance recoveries; calculate payrolls in chronological order';
  end if;

  if exists (
    select 1
    from public.payroll_records pr
    where pr.company_id = p_company_id
      and pr.payroll_period_id = p_payroll_period_id
      and (
        exists (
          select 1 from public.salary_payments sp
          where sp.company_id = p_company_id and sp.payroll_record_id = pr.id
        )
        or exists (
          select 1 from public.payslips ps
          where ps.company_id = p_company_id and ps.payroll_record_id = pr.id
        )
        or exists (
          select 1 from public.payroll_adjustments pa
          where pa.company_id = p_company_id and pa.payroll_record_id = pr.id
        )
      )
  ) then
    raise exception 'Payroll records with payment, payslip, or adjustment history cannot be recalculated';
  end if;

  select coalesce(jsonb_agg(
    jsonb_build_object(
      'payroll_record', to_jsonb(pr),
      'salary_advance_applications', coalesce((
        select jsonb_agg(to_jsonb(saa))
        from public.salary_advance_applications saa
        where saa.company_id = p_company_id
          and saa.payroll_record_id = pr.id
      ), '[]'::jsonb)
    )
  ), '[]'::jsonb)
  into v_previous_records
  from public.payroll_records pr
  where pr.company_id = p_company_id
    and pr.payroll_period_id = p_payroll_period_id;

  v_next_status := case when v_period.status = 'UNLOCKED' then 'UNLOCKED' else 'DRAFT' end;

  delete from public.payroll_records
  where company_id = p_company_id
    and payroll_period_id = p_payroll_period_id;

  for v_employee in
    select id, employee_code, full_name
    from public.employees
    where company_id = p_company_id
      and employment_status = 'ACTIVE'
    order by id
    for update
  loop
    select * into v_structure
    from public.salary_structures
    where company_id = p_company_id
      and employee_id = v_employee.id
      and effective_from <= v_period.period_end
      and (effective_to is null or effective_to >= v_period.period_start)
    order by effective_from desc
    limit 1;

    if found then
      v_working_days := greatest(v_period.period_end - v_period.period_start + 1, 1);
      select count(*)
      into v_present_days
      from public.attendance_records
      where company_id = p_company_id
        and employee_id = v_employee.id
        and attendance_date between v_period.period_start and v_period.period_end
        and status in ('PRESENT', 'LATE', 'EARLY_DEPARTURE');

      select coalesce(sum(
        case component_type
          when 'ALLOWANCE' then
            case when percentage is not null
              then round(v_structure.base_amount_minor * percentage / 100)
              else amount_minor
            end
          else 0
        end
      ), 0)
      into v_allowances
      from public.salary_components
      where company_id = p_company_id
        and salary_structure_id = v_structure.id;

      select coalesce(sum(
        case component_type
          when 'DEDUCTION' then
            case when percentage is not null
              then round(v_structure.base_amount_minor * percentage / 100)
              else amount_minor
            end
          else 0
        end
      ), 0)
      into v_deductions
      from public.salary_components
      where company_id = p_company_id
        and salary_structure_id = v_structure.id;

      v_gross := round(v_structure.base_amount_minor * v_present_days::numeric / v_working_days::numeric)
        + v_allowances;
      v_base_net := greatest(v_gross::bigint - v_deductions::bigint, 0)::integer;

      select coalesce(sum(sa.amount_minor::bigint), 0)
      into v_total_advance_taken
      from public.salary_advances sa
      where sa.company_id = p_company_id
        and sa.employee_id = v_employee.id;

      select coalesce(sum(sa.amount_minor::bigint), 0)
      into v_prior_advance_issued
      from public.salary_advances sa
      where sa.company_id = p_company_id
        and sa.employee_id = v_employee.id
        and sa.paid_on < v_period.period_start;

      select coalesce(sum(saa.amount_minor::bigint), 0)
      into v_prior_advance_recovered
      from public.salary_advance_applications saa
      join public.payroll_records pr
        on pr.id = saa.payroll_record_id
        and pr.company_id = saa.company_id
        and pr.employee_id = saa.employee_id
      join public.payroll_periods previous_period
        on previous_period.id = pr.payroll_period_id
        and previous_period.company_id = pr.company_id
      where saa.company_id = p_company_id
        and saa.employee_id = v_employee.id
        and previous_period.period_end < v_period.period_start;

      v_opening_advance_balance := greatest(
        v_prior_advance_issued - v_prior_advance_recovered,
        0
      );

      select coalesce(sum(sa.amount_minor::bigint), 0)
      into v_period_advance_issued
      from public.salary_advances sa
      where sa.company_id = p_company_id
        and sa.employee_id = v_employee.id
        and sa.paid_on between v_period.period_start and v_period.period_end;

      select monthly_cap_minor
      into v_monthly_recovery_cap
      from public.payroll_advance_recovery_settings
      where company_id = p_company_id
        and payroll_period_id = p_payroll_period_id
        and employee_id = v_employee.id;

      select coalesce(sum(sa.amount_minor::bigint - applied.amount_minor), 0)
      into v_advance_outstanding
      from public.salary_advances sa
      left join lateral (
        select coalesce(sum(saa.amount_minor::bigint), 0) as amount_minor
        from public.salary_advance_applications saa
        where saa.company_id = p_company_id
          and saa.employee_id = v_employee.id
          and saa.salary_advance_id = sa.id
      ) applied on true
      where sa.company_id = p_company_id
        and sa.employee_id = v_employee.id
        and sa.paid_on <= v_period.period_end
        and sa.amount_minor::bigint > applied.amount_minor;

      v_advance_deduction := least(
        v_base_net::bigint,
        v_advance_outstanding,
        coalesce(v_monthly_recovery_cap::bigint, v_base_net::bigint)
      )::integer;
      v_net := v_base_net - v_advance_deduction;
      v_remaining_advance_balance := greatest(
        v_opening_advance_balance + v_period_advance_issued - v_advance_deduction,
        0
      );

      insert into public.payroll_records (
        company_id, payroll_period_id, employee_id,
        gross_amount_minor, deductions_minor, net_amount_minor,
        overtime_amount_minor, calculation_snapshot
      ) values (
        p_company_id, p_payroll_period_id, v_employee.id,
        v_gross, v_deductions, v_net, 0,
        jsonb_build_object(
          'base_amount_minor', v_structure.base_amount_minor,
          'present_days', v_present_days,
          'calendar_working_days', v_working_days,
          'allowances_minor', v_allowances,
          'deductions_minor', v_deductions,
          'total_advance_taken_minor', v_total_advance_taken,
          'advance_opening_balance_minor', v_opening_advance_balance,
          'advances_issued_this_period_minor', v_period_advance_issued,
          'salary_advance_deduction_minor', v_advance_deduction,
          'advance_remaining_balance_minor', v_remaining_advance_balance,
          'salary_advance_outstanding_minor', v_remaining_advance_balance,
          'advance_monthly_recovery_cap_minor', v_monthly_recovery_cap,
          'employee_code', v_employee.employee_code,
          'calculated_at', now()
        )
      )
      returning id into v_payroll_record_id;

      v_remaining_advance_deduction := v_advance_deduction;
      for v_advance in
        select sa.id,
          sa.amount_minor::bigint - applied.amount_minor as outstanding_minor
        from public.salary_advances sa
        left join lateral (
          select coalesce(sum(saa.amount_minor::bigint), 0) as amount_minor
          from public.salary_advance_applications saa
          where saa.company_id = p_company_id
            and saa.employee_id = v_employee.id
            and saa.salary_advance_id = sa.id
        ) applied on true
        where sa.company_id = p_company_id
          and sa.employee_id = v_employee.id
          and sa.paid_on <= v_period.period_end
          and sa.amount_minor::bigint > applied.amount_minor
        order by sa.paid_on, sa.created_at, sa.id
      loop
        exit when v_remaining_advance_deduction <= 0;
        v_apply_minor := least(v_advance.outstanding_minor, v_remaining_advance_deduction)::integer;
        insert into public.salary_advance_applications (
          company_id, employee_id, salary_advance_id, payroll_record_id, amount_minor
        ) values (
          p_company_id, v_employee.id, v_advance.id, v_payroll_record_id, v_apply_minor
        );
        v_remaining_advance_deduction := v_remaining_advance_deduction - v_apply_minor;
      end loop;
      if v_remaining_advance_deduction <> 0 then
        raise exception 'Could not allocate the full salary advance deduction';
      end if;

      v_count := v_count + 1;
    end if;
  end loop;

  update public.payroll_periods
  set status = v_next_status,
      updated_at = now()
  where id = p_payroll_period_id
    and company_id = p_company_id;

  insert into public.audit_logs (
    company_id, actor_id, action, entity_type, entity_id, before_state, after_state
  ) values (
    p_company_id, auth.uid(), 'CALCULATE_PAYROLL', 'payroll_period', p_payroll_period_id,
    jsonb_build_object(
      'period', to_jsonb(v_period),
      'previous_records_and_advance_allocations', v_previous_records
    ),
    jsonb_build_object('status', v_next_status, 'record_count', v_count)
  );
  return v_count;
end;
$$;

-- Replayed from 20261209000200_salary_advance_installments.sql
revoke all on function public.set_payroll_advance_recovery_cap(uuid, uuid, uuid, integer, text)
  from public, anon;

-- Replayed from 20261209000200_salary_advance_installments.sql
grant execute on function public.set_payroll_advance_recovery_cap(uuid, uuid, uuid, integer, text)
  to authenticated;

-- Replayed from 20261209000200_salary_advance_installments.sql
revoke all on function public.get_payroll_advance_balances(uuid, uuid)
  from public, anon;

-- Replayed from 20261209000200_salary_advance_installments.sql
grant execute on function public.get_payroll_advance_balances(uuid, uuid)
  to authenticated;

-- Replayed from 20261209000200_salary_advance_installments.sql
revoke all on function public.get_salary_advance_ledger(uuid, uuid)
  from public, anon;

-- Replayed from 20261209000200_salary_advance_installments.sql
grant execute on function public.get_salary_advance_ledger(uuid, uuid)
  to authenticated;

-- Replayed from 20261209000200_salary_advance_installments.sql
revoke all on function public.calculate_payroll(uuid, uuid) from public, anon;

-- Replayed from 20261209000200_salary_advance_installments.sql
grant execute on function public.calculate_payroll(uuid, uuid) to authenticated;

-- Replayed from 20261209000300_attendance_payroll_reports.sql
create or replace function public.get_salary_advance_balances_as_of_dates(
  p_company_id uuid,
  p_employee_ids uuid[],
  p_as_of_dates date[]
)
returns table (
  employee_id uuid,
  as_of_date date,
  advance_taken_minor bigint,
  advance_deducted_minor bigint,
  closing_balance_minor bigint
)
language plpgsql
security definer
set search_path = public
as $$
declare
  v_is_company_admin boolean;
  v_self_employee_id uuid;
begin
  if auth.uid() is null then
    raise exception 'Authentication required';
  end if;

  v_is_company_admin := public.has_company_role(
    p_company_id, array['COMPANY_ADMIN']::public.company_role[]
  );
  if not v_is_company_admin then
    if p_employee_ids is null or cardinality(p_employee_ids) <> 1 then
      raise exception 'Employees may only request their own advance balance';
    end if;
    select e.id
    into v_self_employee_id
    from public.employees e
    where e.company_id = p_company_id
      and e.user_id = auth.uid();
    if not found or p_employee_ids[1] is distinct from v_self_employee_id then
      raise exception 'Employee does not belong to the authenticated user';
    end if;
  end if;

  if p_as_of_dates is null
    or cardinality(p_as_of_dates) = 0
    or cardinality(p_as_of_dates) > 12
    or array_position(p_as_of_dates, null) is not null then
    raise exception 'Between 1 and 12 valid balance dates are required';
  end if;

  if p_employee_ids is not null and exists (
    select 1
    from unnest(p_employee_ids) requested(employee_id)
    where not exists (
      select 1
      from public.employees e
      where e.id = requested.employee_id
        and e.company_id = p_company_id
    )
  ) then
    raise exception 'Every requested employee must belong to this company';
  end if;

  return query
  with report_dates as (
    select distinct date_values.as_of_date
    from unnest(p_as_of_dates) as date_values(as_of_date)
  )
  select
    e.id,
    report_dates.as_of_date,
    coalesce(advance_totals.amount_minor, 0)::bigint,
    coalesce(recovery_totals.amount_minor, 0)::bigint,
    greatest(
      coalesce(advance_totals.amount_minor, 0)
        - coalesce(recovery_totals.amount_minor, 0),
      0
    )::bigint
  from public.employees e
  cross join report_dates
  left join lateral (
    select coalesce(sum(sa.amount_minor::bigint), 0)::bigint as amount_minor
    from public.salary_advances sa
    where sa.company_id = p_company_id
      and sa.employee_id = e.id
      and sa.paid_on <= report_dates.as_of_date
  ) advance_totals on true
  left join lateral (
    select coalesce(sum(saa.amount_minor::bigint), 0)::bigint as amount_minor
    from public.salary_advance_applications saa
    join public.payroll_records pr
      on pr.id = saa.payroll_record_id
      and pr.company_id = saa.company_id
      and pr.employee_id = saa.employee_id
    join public.payroll_periods pp
      on pp.id = pr.payroll_period_id
      and pp.company_id = pr.company_id
    where saa.company_id = p_company_id
      and saa.employee_id = e.id
      and pp.status = 'LOCKED'
      and pp.period_end <= report_dates.as_of_date
  ) recovery_totals on true
  where e.company_id = p_company_id
    and (p_employee_ids is null or e.id = any(p_employee_ids))
  order by e.full_name, report_dates.as_of_date;
end;
$$;

-- Replayed from 20261209000300_attendance_payroll_reports.sql
revoke all on function public.get_salary_advance_balances_as_of_dates(uuid, uuid[], date[])
  from public, anon;

-- Replayed from 20261209000300_attendance_payroll_reports.sql
grant execute on function public.get_salary_advance_balances_as_of_dates(uuid, uuid[], date[])
  to authenticated;
