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
