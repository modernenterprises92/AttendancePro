-- Generated consolidated SQL. Original files in supabase/migrations are unchanged.

-- 06 ? Payroll lifecycle, salary advance ledger, payslips, and report balance RPC

-- Do not run this entire file inside an explicit transaction: existing enum upgrades

-- require a commit boundary before later statements use newly added enum labels.



-- BEGIN SOURCE: 20261126000700_payroll_hardening.sql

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

revoke all on function public.create_payroll_period(uuid, date, date) from public, anon;

grant execute on function public.create_payroll_period(uuid, date, date) to authenticated;

revoke all on function public.calculate_payroll(uuid, uuid) from public, anon;

grant execute on function public.calculate_payroll(uuid, uuid) to authenticated;

revoke all on function public.lock_payroll_period(uuid, uuid) from public, anon;

grant execute on function public.lock_payroll_period(uuid, uuid) to authenticated;

alter table public.payroll_periods
add column if not exists updated_at timestamptz not null default now();

-- END SOURCE: 20261126000700_payroll_hardening.sql

-- BEGIN SOURCE: 20261129000300_payroll_record_management.sql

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

revoke all on function public.save_salary_structure(uuid, uuid, uuid, integer, date, date) from public, anon;

grant execute on function public.save_salary_structure(uuid, uuid, uuid, integer, date, date) to authenticated;

revoke all on function public.delete_salary_structure_if_unused(uuid, uuid) from public, anon;

grant execute on function public.delete_salary_structure_if_unused(uuid, uuid) to authenticated;

revoke all on function public.correct_payroll_record(uuid, uuid, integer, integer, integer, text) from public, anon;

grant execute on function public.correct_payroll_record(uuid, uuid, integer, integer, integer, text) to authenticated;

revoke all on function public.delete_payroll_period_if_empty(uuid, uuid) from public, anon;

grant execute on function public.delete_payroll_period_if_empty(uuid, uuid) to authenticated;

-- END SOURCE: 20261129000300_payroll_record_management.sql

-- BEGIN SOURCE: 20261207000100_employee_slip_access.sql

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

-- END SOURCE: 20261207000100_employee_slip_access.sql

-- BEGIN SOURCE: 20261207000200_payroll_read_grants.sql

revoke all on table
  public.payroll_periods,
  public.salary_structures,
  public.payroll_records
from anon, public;

grant select on table
  public.payroll_periods,
  public.salary_structures,
  public.payroll_records
to authenticated;

-- END SOURCE: 20261207000200_payroll_read_grants.sql

-- BEGIN SOURCE: 20261207000300_audited_payroll_unlock.sql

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

revoke all on function public.unlock_payroll_period(uuid, uuid, text) from public, anon;

grant execute on function public.unlock_payroll_period(uuid, uuid, text) to authenticated;

-- END SOURCE: 20261207000300_audited_payroll_unlock.sql

-- BEGIN SOURCE: 20261207000400_salary_advance_ledger.sql

create unique index if not exists payroll_records_id_company_employee_unique_idx
  on public.payroll_records(id, company_id, employee_id);

create table IF NOT EXISTS public.salary_advances (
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

create index IF NOT EXISTS salary_advances_due_idx
  on public.salary_advances(company_id, employee_id, paid_on, created_at);

create table IF NOT EXISTS public.salary_advance_applications (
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

create index IF NOT EXISTS salary_advance_applications_company_record_idx
  on public.salary_advance_applications(company_id, payroll_record_id);

alter table public.salary_advances enable row level security;

alter table public.salary_advances force row level security;

alter table public.salary_advance_applications enable row level security;

alter table public.salary_advance_applications force row level security;

DROP POLICY IF EXISTS salary_advances_admin_select ON public.salary_advances;
create policy salary_advances_admin_select on public.salary_advances
for select to authenticated using (
  public.has_company_role(company_id, array['COMPANY_ADMIN']::public.company_role[])
);

DROP POLICY IF EXISTS salary_advance_applications_admin_select ON public.salary_advance_applications;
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

-- END SOURCE: 20261207000400_salary_advance_ledger.sql

-- BEGIN SOURCE: 20261209000100_payroll_lifecycle_archive.sql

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
  DROP CONSTRAINT IF EXISTS payroll_periods_status_check, ADD CONSTRAINT payroll_periods_status_check
    check (status in ('DRAFT', 'UNLOCKED', 'LOCKED')),
  drop constraint if exists payroll_periods_archive_state_check,
  DROP CONSTRAINT IF EXISTS payroll_periods_archive_state_check, ADD CONSTRAINT payroll_periods_archive_state_check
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
  DROP CONSTRAINT IF EXISTS payroll_periods_unlock_audit_check, ADD CONSTRAINT payroll_periods_unlock_audit_check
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

revoke all on function public.is_payroll_period_finalized(uuid, uuid) from public, anon;

grant execute on function public.is_payroll_period_finalized(uuid, uuid) to authenticated;

drop policy if exists payroll_periods_employee_select on public.payroll_periods;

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

drop policy if exists payroll_records_scoped_select on public.payroll_records;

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

revoke insert, update, delete on public.payroll_periods, public.payroll_records
  from public, anon, authenticated;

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

-- END SOURCE: 20261209000100_payroll_lifecycle_archive.sql

-- BEGIN SOURCE: 20261209000200_salary_advance_installments.sql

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

DROP POLICY IF EXISTS payroll_advance_recovery_settings_admin_select ON public.payroll_advance_recovery_settings;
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

-- END SOURCE: 20261209000200_salary_advance_installments.sql

-- BEGIN SOURCE: 20261209000300_attendance_payroll_reports.sql

create index if not exists payroll_periods_company_status_end_report_idx
  on public.payroll_periods(company_id, status, period_end);

create index if not exists payroll_records_company_period_employee_report_idx
  on public.payroll_records(company_id, payroll_period_id, employee_id);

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

revoke all on function public.get_salary_advance_balances_as_of_dates(uuid, uuid[], date[])
  from public, anon;

grant execute on function public.get_salary_advance_balances_as_of_dates(uuid, uuid[], date[])
  to authenticated;

-- END SOURCE: 20261209000300_attendance_payroll_reports.sql
