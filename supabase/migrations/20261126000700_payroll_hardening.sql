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

