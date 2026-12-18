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

create policy company_branches_member_select on public.company_branches
for select to authenticated using (public.has_company_access(company_id));
create policy departments_member_select on public.departments
for select to authenticated using (public.has_company_access(company_id));
create policy designations_member_select on public.designations
for select to authenticated using (public.has_company_access(company_id));
create policy employees_scoped_select on public.employees
for select to authenticated using (
  public.has_company_access(company_id)
  and (
    user_id = auth.uid()
    or public.has_company_role(company_id, array['COMPANY_ADMIN','MANAGER']::public.company_role[])
  )
);
create policy shifts_member_select on public.shifts
for select to authenticated using (public.has_company_access(company_id));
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
create policy geofences_manager_select on public.geofences
for select to authenticated using (
  public.has_company_role(company_id, array['COMPANY_ADMIN','MANAGER']::public.company_role[])
);
create policy qr_tokens_admin_select on public.qr_tokens
for select to authenticated using (
  public.has_company_role(company_id, array['COMPANY_ADMIN']::public.company_role[])
);
create policy leave_types_member_select on public.leave_types
for select to authenticated using (public.has_company_access(company_id));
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
create policy company_holidays_member_select on public.company_holidays
for select to authenticated using (public.has_company_access(company_id));
create policy salary_structures_admin_select on public.salary_structures
for select to authenticated using (
  public.has_company_role(company_id, array['COMPANY_ADMIN']::public.company_role[])
);
create policy salary_components_admin_select on public.salary_components
for select to authenticated using (
  public.has_company_role(company_id, array['COMPANY_ADMIN']::public.company_role[])
);
create policy payroll_periods_admin_select on public.payroll_periods
for select to authenticated using (
  public.has_company_role(company_id, array['COMPANY_ADMIN']::public.company_role[])
);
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
create policy payroll_adjustments_admin_select on public.payroll_adjustments
for select to authenticated using (
  public.has_company_role(company_id, array['COMPANY_ADMIN']::public.company_role[])
);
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
create policy subscriptions_admin_select on public.subscriptions
for select to authenticated using (
  public.has_company_role(company_id, array['COMPANY_ADMIN']::public.company_role[])
);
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
      and token_hash = encode(digest(trim(p_qr_token), 'sha256'), 'hex')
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
