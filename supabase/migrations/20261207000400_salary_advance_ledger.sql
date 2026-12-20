create unique index if not exists payroll_records_id_company_employee_unique_idx
  on public.payroll_records(id, company_id, employee_id);

create table public.salary_advances (
  id uuid primary key default gen_random_uuid(),
  company_id uuid not null references public.companies(id) on delete cascade,
  employee_id uuid not null,
  amount_minor integer not null check (amount_minor > 0),
  paid_on date not null,
  payment_reference text,
  reason text not null check (length(btrim(reason)) between 5 and 500),
  idempotency_key uuid not null,
  recorded_by uuid not null references auth.users(id),
  created_at timestamptz not null default now(),
  constraint salary_advances_employee_company_fkey
    foreign key (employee_id, company_id)
    references public.employees(id, company_id) on delete cascade,
  constraint salary_advances_id_company_employee_key
    unique (id, company_id, employee_id),
  constraint salary_advances_company_idempotency_key
    unique (company_id, idempotency_key),
  constraint salary_advances_payment_reference_length
    check (payment_reference is null or length(payment_reference) <= 120)
);

create index salary_advances_due_idx
  on public.salary_advances(company_id, employee_id, paid_on, created_at);

create table public.salary_advance_applications (
  id uuid primary key default gen_random_uuid(),
  company_id uuid not null references public.companies(id) on delete cascade,
  employee_id uuid not null,
  salary_advance_id uuid not null,
  payroll_record_id uuid not null,
  amount_minor integer not null check (amount_minor > 0),
  created_at timestamptz not null default now(),
  constraint salary_advance_applications_advance_fkey
    foreign key (salary_advance_id, company_id, employee_id)
    references public.salary_advances(id, company_id, employee_id) on delete cascade,
  constraint salary_advance_applications_payroll_record_fkey
    foreign key (payroll_record_id, company_id, employee_id)
    references public.payroll_records(id, company_id, employee_id) on delete cascade,
  constraint salary_advance_applications_advance_record_key
    unique (salary_advance_id, payroll_record_id)
);

create index salary_advance_applications_company_record_idx
  on public.salary_advance_applications(company_id, payroll_record_id);

alter table public.salary_advances enable row level security;
alter table public.salary_advances force row level security;
alter table public.salary_advance_applications enable row level security;
alter table public.salary_advance_applications force row level security;

create policy salary_advances_admin_select on public.salary_advances
for select to authenticated using (
  public.has_company_role(company_id, array['COMPANY_ADMIN']::public.company_role[])
);

create policy salary_advance_applications_admin_select on public.salary_advance_applications
for select to authenticated using (
  public.has_company_role(company_id, array['COMPANY_ADMIN']::public.company_role[])
);

revoke all on table public.salary_advances, public.salary_advance_applications
from anon, public, authenticated;
grant select on table public.salary_advances, public.salary_advance_applications
to authenticated;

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
set search_path = public, pg_temp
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

revoke all on function public.record_salary_advance(uuid, uuid, integer, date, text, text, uuid)
from public, anon;
grant execute on function public.record_salary_advance(uuid, uuid, integer, date, text, text, uuid)
to authenticated;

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
set search_path = public, pg_temp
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
