alter table public.payroll_periods
  add column if not exists unlocked_by uuid references auth.users(id),
  add column if not exists unlocked_at timestamptz,
  add column if not exists unlock_reason text,
  add column if not exists is_archived boolean not null default false,
  add column if not exists archived_by uuid references auth.users(id),
  add column if not exists archived_at timestamptz,
  add column if not exists archive_reason text;

update public.payroll_periods
set status = 'DRAFT'
where status = 'CALCULATED';

alter table public.payroll_periods
  drop constraint if exists payroll_periods_status_check,
  add constraint payroll_periods_status_check
    check (status in ('DRAFT', 'UNLOCKED', 'LOCKED')),
  drop constraint if exists payroll_periods_archive_state_check,
  add constraint payroll_periods_archive_state_check
    check (
      not is_archived
      or (
        status = 'LOCKED'
        and archived_by is not null
        and archived_at is not null
        and archive_reason is not null
        and length(btrim(archive_reason)) between 5 and 500
      )
    ),
  drop constraint if exists payroll_periods_unlock_audit_check,
  add constraint payroll_periods_unlock_audit_check
    check (
      status <> 'UNLOCKED'
      or (
        unlocked_by is not null
        and unlocked_at is not null
        and unlock_reason is not null
        and length(btrim(unlock_reason)) between 5 and 500
      )
    );

create index if not exists payroll_periods_company_archive_idx
  on public.payroll_periods(company_id, is_archived, period_start desc);

create or replace function public.is_payroll_period_finalized(
  p_company_id uuid,
  p_payroll_period_id uuid
)
returns boolean
language sql
stable
security definer
set search_path = public, pg_temp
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

revoke all on function public.is_payroll_period_finalized(uuid, uuid) from public, anon;
grant execute on function public.is_payroll_period_finalized(uuid, uuid) to authenticated;

drop policy if exists payroll_periods_employee_select on public.payroll_periods;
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

drop policy if exists payroll_records_scoped_select on public.payroll_records;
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

revoke insert, update, delete on public.payroll_periods, public.payroll_records
  from public, anon, authenticated;

create or replace function public.calculate_payroll(
  p_company_id uuid,
  p_payroll_period_id uuid
)
returns integer
language plpgsql
security definer
set search_path = public, pg_temp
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

create or replace function public.lock_payroll_period(
  p_company_id uuid,
  p_payroll_period_id uuid
)
returns boolean
language plpgsql
security definer
set search_path = public, pg_temp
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

create or replace function public.unlock_payroll_period(
  p_company_id uuid,
  p_payroll_period_id uuid,
  p_reason text
)
returns boolean
language plpgsql
security definer
set search_path = public, pg_temp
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

create or replace function public.set_payroll_period_archived(
  p_company_id uuid,
  p_payroll_period_id uuid,
  p_archived boolean,
  p_reason text
)
returns boolean
language plpgsql
security definer
set search_path = public, pg_temp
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

create or replace function public.delete_payroll_period_if_empty(
  p_company_id uuid,
  p_payroll_period_id uuid
)
returns boolean
language plpgsql
security definer
set search_path = public, pg_temp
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

revoke all on function public.calculate_payroll(uuid, uuid) from public, anon;
grant execute on function public.calculate_payroll(uuid, uuid) to authenticated;
revoke all on function public.lock_payroll_period(uuid, uuid) from public, anon;
grant execute on function public.lock_payroll_period(uuid, uuid) to authenticated;
revoke all on function public.unlock_payroll_period(uuid, uuid, text) from public, anon;
grant execute on function public.unlock_payroll_period(uuid, uuid, text) to authenticated;
revoke all on function public.set_payroll_period_archived(uuid, uuid, boolean, text) from public, anon;
grant execute on function public.set_payroll_period_archived(uuid, uuid, boolean, text) to authenticated;
revoke all on function public.delete_payroll_period_if_empty(uuid, uuid) from public, anon;
grant execute on function public.delete_payroll_period_if_empty(uuid, uuid) to authenticated;
