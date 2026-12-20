create unique index if not exists payroll_periods_id_company_unique_idx
  on public.payroll_periods(id, company_id);

create table if not exists public.payroll_advance_recovery_settings (
  company_id uuid not null,
  payroll_period_id uuid not null,
  employee_id uuid not null,
  monthly_cap_minor integer check (monthly_cap_minor is null or monthly_cap_minor >= 0),
  updated_by uuid not null references auth.users(id),
  updated_at timestamptz not null default now(),
  reason text not null check (length(btrim(reason)) between 5 and 500),
  primary key (company_id, payroll_period_id, employee_id),
  constraint payroll_advance_recovery_settings_period_company_fkey
    foreign key (payroll_period_id, company_id)
    references public.payroll_periods(id, company_id) on delete cascade,
  constraint payroll_advance_recovery_settings_employee_company_fkey
    foreign key (employee_id, company_id)
    references public.employees(id, company_id) on delete cascade
);

alter table public.payroll_advance_recovery_settings enable row level security;
alter table public.payroll_advance_recovery_settings force row level security;

drop policy if exists payroll_advance_recovery_settings_admin_select
  on public.payroll_advance_recovery_settings;
create policy payroll_advance_recovery_settings_admin_select
on public.payroll_advance_recovery_settings
for select to authenticated using (
  public.has_company_role(company_id, array['COMPANY_ADMIN']::public.company_role[])
);

revoke all on public.payroll_advance_recovery_settings from public, anon, authenticated;
grant select on public.payroll_advance_recovery_settings to authenticated;

create index if not exists salary_advance_applications_employee_idx
  on public.salary_advance_applications(company_id, employee_id, payroll_record_id);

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
set search_path = public, pg_temp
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
set search_path = public, pg_temp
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
set search_path = public, pg_temp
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

revoke all on function public.set_payroll_advance_recovery_cap(uuid, uuid, uuid, integer, text)
  from public, anon;
grant execute on function public.set_payroll_advance_recovery_cap(uuid, uuid, uuid, integer, text)
  to authenticated;
revoke all on function public.get_payroll_advance_balances(uuid, uuid)
  from public, anon;
grant execute on function public.get_payroll_advance_balances(uuid, uuid)
  to authenticated;
revoke all on function public.get_salary_advance_ledger(uuid, uuid)
  from public, anon;
grant execute on function public.get_salary_advance_ledger(uuid, uuid)
  to authenticated;
revoke all on function public.calculate_payroll(uuid, uuid) from public, anon;
grant execute on function public.calculate_payroll(uuid, uuid) to authenticated;
