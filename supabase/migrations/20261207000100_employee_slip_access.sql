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
