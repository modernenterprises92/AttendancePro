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
set search_path = public, pg_temp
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
