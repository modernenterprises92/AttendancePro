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
