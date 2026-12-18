create or replace function public.submit_leave_request(
  p_company_id uuid,
  p_leave_type_id uuid,
  p_start_date date,
  p_end_date date,
  p_reason text default null
)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  v_employee public.employees%rowtype;
  v_request_id uuid;
  v_days numeric;
  v_available numeric;
  v_year integer;
begin
  if auth.uid() is null then raise exception 'Authentication required'; end if;
  if p_end_date < p_start_date then raise exception 'End date cannot precede start date'; end if;
  if not public.has_company_access(p_company_id) then raise exception 'No access to company'; end if;

  select * into v_employee
  from public.employees
  where company_id = p_company_id and user_id = auth.uid()
  limit 1;
  if not found then raise exception 'No employee profile is linked to this account'; end if;

  if not exists (
    select 1 from public.leave_types
    where id = p_leave_type_id and company_id = p_company_id and is_active
  ) then raise exception 'Invalid leave type'; end if;

  v_days := p_end_date - p_start_date + 1;
  v_year := extract(year from p_start_date)::integer;

  select greatest(coalesce(opening_balance,0) + coalesce(accrued,0) - coalesce(used,0), 0)
  into v_available
  from public.leave_balances
  where company_id = p_company_id
    and employee_id = v_employee.id
    and leave_type_id = p_leave_type_id
    and year = v_year;
  v_available := coalesce(v_available, 0);

  insert into public.leave_requests (
    company_id, employee_id, leave_type_id, start_date, end_date, reason, status
  ) values (
    p_company_id, v_employee.id, p_leave_type_id, p_start_date, p_end_date,
    nullif(trim(p_reason), ''), 'PENDING'
  ) returning id into v_request_id;

  insert into public.audit_logs (
    company_id, actor_id, action, entity_type, entity_id, after_state
  ) values (
    p_company_id, auth.uid(), 'SUBMIT_LEAVE_REQUEST', 'leave_request', v_request_id,
    jsonb_build_object('days', v_days, 'available_balance', v_available, 'status', 'PENDING')
  );
  return v_request_id;
end;
$$;

create or replace function public.decide_leave_request(
  p_leave_request_id uuid,
  p_decision public.leave_status,
  p_notes text default null
)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  v_request public.leave_requests%rowtype;
  v_days numeric;
  v_year integer;
begin
  if auth.uid() is null then raise exception 'Authentication required'; end if;
  if p_decision not in ('APPROVED','REJECTED') then
    raise exception 'Decision must be APPROVED or REJECTED';
  end if;

  select * into v_request
  from public.leave_requests
  where id = p_leave_request_id
  for update;
  if not found then raise exception 'Leave request not found'; end if;
  if v_request.status <> 'PENDING' then raise exception 'Leave request already decided'; end if;
  if not public.has_company_role(
    v_request.company_id,
    array['COMPANY_ADMIN','MANAGER']::public.company_role[]
  ) then
    raise exception 'No permission to decide leave requests';
  end if;

  v_days := v_request.end_date - v_request.start_date + 1;
  v_year := extract(year from v_request.start_date)::integer;

  update public.leave_requests
  set status = p_decision, updated_at = now()
  where id = p_leave_request_id;

  insert into public.leave_approvals (
    company_id, leave_request_id, approver_id, decision, notes
  ) values (
    v_request.company_id, p_leave_request_id, auth.uid(), p_decision,
    nullif(trim(p_notes), '')
  );

  if p_decision = 'APPROVED' then
    insert into public.leave_balances (
      company_id, employee_id, leave_type_id, year, opening_balance, accrued, used
    ) values (
      v_request.company_id, v_request.employee_id, v_request.leave_type_id, v_year, 0, 0, v_days
    )
    on conflict (company_id, employee_id, leave_type_id, year)
    do update set used = public.leave_balances.used + v_days;
  end if;

  insert into public.audit_logs (
    company_id, actor_id, action, entity_type, entity_id, after_state
  ) values (
    v_request.company_id, auth.uid(), 'DECIDE_LEAVE_REQUEST', 'leave_request', p_leave_request_id,
    jsonb_build_object('status', p_decision, 'days', v_days)
  );
  return p_leave_request_id;
end;
$$;

revoke all on function public.submit_leave_request(uuid, uuid, date, date, text) from public, anon;
grant execute on function public.submit_leave_request(uuid, uuid, date, date, text) to authenticated;

revoke all on function public.decide_leave_request(uuid, public.leave_status, text) from public, anon;
grant execute on function public.decide_leave_request(uuid, public.leave_status, text) to authenticated;

create index leave_requests_employee_status_idx
on public.leave_requests(company_id, employee_id, status);
