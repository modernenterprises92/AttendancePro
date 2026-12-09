alter table public.leave_types
  add column if not exists accrual_per_month numeric(7,2) not null default 0,
  add column if not exists supports_half_day boolean not null default true;

alter table public.leave_requests
  add column if not exists is_half_day boolean not null default false,
  add column if not exists requested_days numeric(7,2),
  add column if not exists paid_days numeric(7,2) not null default 0,
  add column if not exists unpaid_days numeric(7,2) not null default 0;

update public.leave_types
set is_paid = false
where upper(code) = 'LWP' and is_paid;

update public.leave_requests
set requested_days = case when is_half_day then 0.5 else end_date - start_date + 1 end
where requested_days is null;

update public.leave_requests lr
set paid_days = case
      when lt.is_paid and lt.code <> 'LWP' then lr.requested_days
      else 0
    end,
    unpaid_days = case
      when lt.is_paid and lt.code <> 'LWP' then 0
      else lr.requested_days
    end
from public.leave_types lt
where lt.id = lr.leave_type_id
  and lr.status = 'APPROVED'
  and lr.paid_days = 0
  and lr.unpaid_days = 0;

alter table public.leave_requests
  alter column requested_days set default 1,
  alter column requested_days set not null;

do $$
begin
  if not exists (
    select 1 from pg_constraint
    where conname = 'leave_types_allowance_nonnegative'
      and conrelid = 'public.leave_types'::regclass
  ) then
    alter table public.leave_types
      add constraint leave_types_allowance_nonnegative
      check (annual_allowance >= 0 and accrual_per_month >= 0);
  end if;
  if not exists (
    select 1 from pg_constraint
    where conname = 'leave_requests_allocation_valid'
      and conrelid = 'public.leave_requests'::regclass
  ) then
    alter table public.leave_requests
      add constraint leave_requests_allocation_valid
      check (
        requested_days > 0
        and requested_days * 2 = trunc(requested_days * 2)
        and paid_days >= 0
        and unpaid_days >= 0
        and paid_days * 2 = trunc(paid_days * 2)
        and unpaid_days * 2 = trunc(unpaid_days * 2)
        and paid_days + unpaid_days <= requested_days
        and (status <> 'APPROVED' or paid_days + unpaid_days = requested_days)
        and (
          (is_half_day and start_date = end_date and requested_days = 0.5)
          or (not is_half_day and requested_days = end_date - start_date + 1)
        )
      );
  end if;
end;
$$;

create index if not exists leave_requests_company_employee_dates_idx
  on public.leave_requests(company_id, employee_id, start_date, end_date);

create or replace function public.seed_company_default_leave_types()
returns trigger
language plpgsql
security definer
set search_path = public, pg_temp
as $$
begin
  insert into public.leave_types (
    company_id, name, code, is_paid, annual_allowance, accrual_per_month,
    supports_half_day, is_active
  ) values
    (new.id, 'Casual Leave', 'CL', true, 0, 0, true, true),
    (new.id, 'Sick Leave', 'SL', true, 0, 0, true, true),
    (new.id, 'Earned Leave', 'EL', true, 0, 0, true, true),
    (new.id, 'Loss of Pay', 'LWP', false, 0, 0, true, true)
  on conflict (company_id, code) do nothing;
  return new;
end;
$$;

revoke all on function public.seed_company_default_leave_types() from public, anon, authenticated;

drop trigger if exists companies_seed_default_leave_types on public.companies;
create trigger companies_seed_default_leave_types
after insert on public.companies
for each row
execute function public.seed_company_default_leave_types();

insert into public.leave_types (
  company_id, name, code, is_paid, annual_allowance, accrual_per_month,
  supports_half_day, is_active
)
select c.id, defaults.name, defaults.code, defaults.is_paid, 0, 0, true, true
from public.companies c
cross join (values
  ('Casual Leave', 'CL', true),
  ('Sick Leave', 'SL', true),
  ('Earned Leave', 'EL', true),
  ('Loss of Pay', 'LWP', false)
) as defaults(name, code, is_paid)
on conflict (company_id, code) do nothing;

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
set search_path = public, pg_temp
as $$
declare
  v_employee_id uuid;
  v_request_id uuid;
  v_days numeric(7,2);
begin
  if auth.uid() is null then raise exception 'Authentication required'; end if;
  if p_start_date is null or p_end_date is null or p_end_date < p_start_date then
    raise exception 'Valid leave dates are required';
  end if;
  if not public.has_company_access(p_company_id) then
    raise exception 'No access to company';
  end if;

  select e.id into v_employee_id
  from public.employees e
  where e.company_id = p_company_id and e.user_id = auth.uid()
  limit 1
  for update;
  if not found then raise exception 'No employee profile is linked to this account'; end if;
  if exists (
    select 1
    from public.leave_requests lr
    where lr.company_id = p_company_id
      and lr.employee_id = v_employee_id
      and lr.status in ('PENDING', 'APPROVED')
      and lr.start_date <= p_end_date
      and lr.end_date >= p_start_date
  ) then
    raise exception 'An active leave request already covers one or more requested dates';
  end if;
  if not exists (
    select 1 from public.leave_types lt
    where lt.id = p_leave_type_id and lt.company_id = p_company_id and lt.is_active
  ) then
    raise exception 'Invalid leave type';
  end if;
  perform 1
  from public.employees e
  where e.id = v_request.employee_id and e.company_id = v_request.company_id
  for update;
  if exists (
    select 1
    from public.leave_requests lr
    where lr.company_id = v_request.company_id
      and lr.employee_id = v_request.employee_id
      and lr.id <> p_leave_request_id
      and lr.status in ('PENDING', 'APPROVED')
      and lr.start_date <= p_end_date
      and lr.end_date >= p_start_date
  ) then
    raise exception 'An active leave request already covers one or more requested dates';
  end if;

  v_days := p_end_date - p_start_date + 1;
  insert into public.leave_requests (
    company_id, employee_id, leave_type_id, start_date, end_date, reason,
    status, is_half_day, requested_days, paid_days, unpaid_days
  ) values (
    p_company_id, v_employee_id, p_leave_type_id, p_start_date, p_end_date,
    nullif(trim(p_reason), ''), 'PENDING', false, v_days, 0, 0
  ) returning id into v_request_id;

  insert into public.audit_logs (
    company_id, actor_id, action, entity_type, entity_id, after_state
  ) values (
    p_company_id, auth.uid(), 'SUBMIT_LEAVE_REQUEST', 'leave_request', v_request_id,
    jsonb_build_object('days', v_days, 'status', 'PENDING')
  );
  return v_request_id;
end;
$$;

create or replace function public.submit_half_day_leave_request(
  p_company_id uuid,
  p_leave_type_id uuid,
  p_leave_date date,
  p_reason text default null
)
returns uuid
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_request_id uuid;
begin
  if auth.uid() is null then raise exception 'Authentication required'; end if;
  if not public.has_company_access(p_company_id) then
    raise exception 'No access to company';
  end if;
  if p_leave_date is null then raise exception 'Leave date is required'; end if;
  if not exists (
    select 1 from public.leave_types lt
    where lt.id = p_leave_type_id
      and lt.company_id = p_company_id
      and lt.is_active
      and lt.supports_half_day
  ) then
    raise exception 'This leave type does not allow half-day requests';
  end if;

  v_request_id := public.submit_leave_request(
    p_company_id, p_leave_type_id, p_leave_date, p_leave_date, p_reason
  );
  update public.leave_requests
  set is_half_day = true, requested_days = 0.5
  where id = v_request_id and company_id = p_company_id;
  update public.audit_logs
  set after_state = jsonb_set(coalesce(after_state, '{}'::jsonb), '{days}', '0.5'::jsonb, true)
  where company_id = p_company_id
    and entity_id = v_request_id
    and action = 'SUBMIT_LEAVE_REQUEST';
  return v_request_id;
end;
$$;

create or replace function public.update_leave_request(
  p_leave_request_id uuid,
  p_leave_type_id uuid,
  p_start_date date,
  p_end_date date,
  p_reason text
)
returns uuid
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_request public.leave_requests%rowtype;
  v_after_state jsonb;
begin
  if auth.uid() is null then raise exception 'Authentication required'; end if;
  select * into v_request from public.leave_requests
  where id = p_leave_request_id for update;
  if not found then raise exception 'Leave request not found'; end if;
  if v_request.status <> 'PENDING' then
    raise exception 'Only pending leave requests can be edited';
  end if;
  if not exists (
    select 1 from public.employees e
    where e.id = v_request.employee_id
      and e.company_id = v_request.company_id
      and e.user_id = auth.uid()
  ) and not public.has_company_role(
    v_request.company_id, array['COMPANY_ADMIN','MANAGER']::public.company_role[]
  ) then
    raise exception 'No permission to edit this leave request';
  end if;
  if p_start_date is null or p_end_date is null or p_end_date < p_start_date then
    raise exception 'Valid leave dates are required';
  end if;
  if not exists (
    select 1 from public.leave_types lt
    where lt.id = p_leave_type_id
      and lt.company_id = v_request.company_id
      and lt.is_active
  ) then
    raise exception 'Invalid leave type';
  end if;

  update public.leave_requests
  set leave_type_id = p_leave_type_id,
      start_date = p_start_date,
      end_date = p_end_date,
      reason = nullif(trim(p_reason), ''),
      is_half_day = false,
      requested_days = p_end_date - p_start_date + 1,
      paid_days = 0,
      unpaid_days = 0,
      updated_at = now()
  where id = p_leave_request_id
  returning to_jsonb(leave_requests) into v_after_state;

  insert into public.audit_logs (
    company_id, actor_id, action, entity_type, entity_id, before_state, after_state
  ) values (
    v_request.company_id, auth.uid(), 'UPDATE_LEAVE_REQUEST', 'leave_request',
    p_leave_request_id, to_jsonb(v_request), v_after_state
  );
  return p_leave_request_id;
end;
$$;

create or replace function public.update_half_day_leave_request(
  p_leave_request_id uuid,
  p_leave_type_id uuid,
  p_leave_date date,
  p_reason text
)
returns uuid
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_request public.leave_requests%rowtype;
begin
  if auth.uid() is null then raise exception 'Authentication required'; end if;
  select * into v_request
  from public.leave_requests lr
  where lr.id = p_leave_request_id;
  if not found then raise exception 'Leave request not found'; end if;
  if not exists (
    select 1 from public.employees e
    where e.id = v_request.employee_id
      and e.company_id = v_request.company_id
      and e.user_id = auth.uid()
  ) and not public.has_company_role(
    v_request.company_id, array['COMPANY_ADMIN','MANAGER']::public.company_role[]
  ) then
    raise exception 'No permission to edit this leave request';
  end if;
  if not exists (
    select 1 from public.leave_types lt
    where lt.id = p_leave_type_id
      and lt.company_id = v_request.company_id
      and lt.is_active
      and lt.supports_half_day
  ) then
    raise exception 'This leave type does not allow half-day requests';
  end if;
  perform public.update_leave_request(
    p_leave_request_id, p_leave_type_id, p_leave_date, p_leave_date, p_reason
  );
  update public.leave_requests
  set is_half_day = true, requested_days = 0.5
  where id = p_leave_request_id and company_id = v_request.company_id;
  update public.audit_logs
  set after_state = jsonb_set(coalesce(after_state, '{}'::jsonb), '{requested_days}', '0.5'::jsonb, true)
  where company_id = v_request.company_id
    and entity_id = p_leave_request_id
    and action = 'UPDATE_LEAVE_REQUEST';
  return p_leave_request_id;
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
set search_path = public, pg_temp
as $$
declare
  v_request public.leave_requests%rowtype;
  v_type public.leave_types%rowtype;
  v_balance public.leave_balances%rowtype;
  v_months_elapsed integer;
  v_quota numeric(7,2);
  v_available numeric(7,2);
  v_paid_days numeric(7,2) := 0;
  v_unpaid_days numeric(7,2) := 0;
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
  if v_request.status <> 'PENDING' then
    raise exception 'Leave request already decided';
  end if;
  if not public.has_company_role(
    v_request.company_id,
    array['COMPANY_ADMIN','MANAGER']::public.company_role[]
  ) then
    raise exception 'No permission to decide leave requests';
  end if;

  if p_decision = 'APPROVED' then
    perform 1
    from public.employees e
    where e.id = v_request.employee_id and e.company_id = v_request.company_id
    for update;
    if exists (
      select 1
      from public.leave_requests lr
      where lr.company_id = v_request.company_id
        and lr.employee_id = v_request.employee_id
        and lr.id <> p_leave_request_id
        and lr.status = 'APPROVED'
        and lr.start_date <= v_request.end_date
        and lr.end_date >= v_request.start_date
    ) then
      raise exception 'Another approved leave request already covers one or more requested dates';
    end if;
    select * into v_type
    from public.leave_types
    where id = v_request.leave_type_id
      and company_id = v_request.company_id
      and is_active
    for update;
    if not found then raise exception 'Leave type is no longer active'; end if;

    v_year := extract(year from v_request.start_date)::integer;
    insert into public.leave_balances (
      company_id, employee_id, leave_type_id, year, opening_balance, accrued, used
    ) values (
      v_request.company_id, v_request.employee_id, v_request.leave_type_id,
      v_year, 0, 0, 0
    )
    on conflict (company_id, employee_id, leave_type_id, year) do nothing;

    select * into v_balance
    from public.leave_balances
    where company_id = v_request.company_id
      and employee_id = v_request.employee_id
      and leave_type_id = v_request.leave_type_id
      and year = v_year
    for update;

    if extract(year from current_date)::integer < v_year then
      v_months_elapsed := 0;
    elsif extract(year from current_date)::integer > v_year then
      v_months_elapsed := 12;
    else
      v_months_elapsed := extract(month from current_date)::integer;
    end if;

    if v_type.accrual_per_month > 0 then
      v_quota := least(
        case when v_type.annual_allowance > 0
          then v_type.annual_allowance
          else v_type.accrual_per_month * 12
        end,
        v_type.accrual_per_month * v_months_elapsed
      );
    else
      v_quota := v_type.annual_allowance;
    end if;

    v_available := greatest(
      coalesce(v_balance.opening_balance, 0)
        + coalesce(v_balance.accrued, 0)
        + coalesce(v_quota, 0)
        - coalesce(v_balance.used, 0),
      0
    );
    if v_type.is_paid and v_type.code <> 'LWP' then
      v_paid_days := least(v_request.requested_days, v_available);
    end if;
    v_unpaid_days := v_request.requested_days - v_paid_days;

    update public.leave_balances
    set used = coalesce(used, 0) + v_paid_days
    where id = v_balance.id;
  end if;

  update public.leave_requests
  set status = p_decision,
      paid_days = v_paid_days,
      unpaid_days = v_unpaid_days,
      updated_at = now()
  where id = p_leave_request_id;

  insert into public.leave_approvals (
    company_id, leave_request_id, approver_id, decision, notes
  ) values (
    v_request.company_id, p_leave_request_id, auth.uid(), p_decision,
    nullif(trim(p_notes), '')
  );

  insert into public.audit_logs (
    company_id, actor_id, action, entity_type, entity_id, after_state
  ) values (
    v_request.company_id, auth.uid(), 'DECIDE_LEAVE_REQUEST', 'leave_request',
    p_leave_request_id,
    jsonb_build_object(
      'status', p_decision,
      'requested_days', v_request.requested_days,
      'paid_days', v_paid_days,
      'unpaid_days', v_unpaid_days
    )
  );
  return p_leave_request_id;
end;
$$;

revoke all on function public.submit_leave_request(uuid, uuid, date, date, text) from public, anon;
grant execute on function public.submit_leave_request(uuid, uuid, date, date, text) to authenticated;
revoke all on function public.submit_half_day_leave_request(uuid, uuid, date, text) from public, anon;
grant execute on function public.submit_half_day_leave_request(uuid, uuid, date, text) to authenticated;
revoke all on function public.update_leave_request(uuid, uuid, date, date, text) from public, anon;
grant execute on function public.update_leave_request(uuid, uuid, date, date, text) to authenticated;
revoke all on function public.update_half_day_leave_request(uuid, uuid, date, text) from public, anon;
grant execute on function public.update_half_day_leave_request(uuid, uuid, date, text) to authenticated;
revoke all on function public.decide_leave_request(uuid, public.leave_status, text) from public, anon;
grant execute on function public.decide_leave_request(uuid, public.leave_status, text) to authenticated;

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
  v_present_days numeric(7,2);
  v_paid_leave_days numeric(7,2);
  v_unpaid_leave_days numeric(7,2);
  v_unpaid_absence_days numeric(7,2);
  v_paid_days numeric(7,2);
  v_working_days numeric(7,2);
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
    select id, employee_code, full_name, joining_date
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
      select
        coalesce(sum(case when day_info.is_working then 1 else 0 end), 0),
        coalesce(sum(case when day_info.is_working then day_info.attendance_days else 0 end), 0),
        coalesce(sum(
          case when day_info.is_working
            then least(day_info.paid_leave_days, greatest(1 - day_info.attendance_days, 0))
            else 0
          end
        ), 0),
        coalesce(sum(
          case when day_info.is_working
            then least(
              day_info.unpaid_leave_days,
              greatest(1 - day_info.attendance_days - day_info.paid_leave_days, 0)
            )
            else 0
          end
        ), 0),
        coalesce(sum(
          case when day_info.is_working
            then least(1::numeric, day_info.attendance_days + day_info.paid_leave_days)
            else 0
          end
        ), 0)
      into v_working_days, v_present_days, v_paid_leave_days, v_unpaid_leave_days, v_paid_days
      from (
        select
          dates.work_date,
          not coalesce(holiday.is_holiday, false)
            and not (
              extract(dow from dates.work_date)::smallint
                = any(coalesce(shift.weekly_off_days, array[0,6]::smallint[]))
            ) as is_working,
          case
            when attendance.status = 'HALF_DAY' then 0.5::numeric
            when attendance.status in ('PRESENT', 'LATE', 'EARLY_DEPARTURE', 'REMOTE', 'REGULARIZED')
              and coalesce(attendance.sync_status, '') <> 'PENDING_SYNC' then 1::numeric
            when on_duty.approval_status = 'APPROVED'
              and coalesce(attendance.sync_status, '') <> 'PENDING_SYNC' then 1::numeric
            else 0::numeric
          end as attendance_days,
          coalesce(leave_totals.paid_days, 0)::numeric as paid_leave_days,
          (
            coalesce(leave_totals.unpaid_days, 0)
            + case
              when attendance.status = 'ON_LEAVE'
                and coalesce(leave_totals.requested_days, 0) = 0
              then 1
              else 0
            end
          )::numeric as unpaid_leave_days
        from generate_series(
          greatest(v_period.period_start, coalesce(v_employee.joining_date, v_period.period_start))::timestamp,
          v_period.period_end::timestamp,
          interval '1 day'
        ) as dates(work_date)
        left join lateral (
          select sh.weekly_off_days
          from public.employee_shifts es
          join public.shifts sh
            on sh.id = es.shift_id
            and sh.company_id = es.company_id
          where es.company_id = p_company_id
            and es.employee_id = v_employee.id
            and es.effective_from <= dates.work_date::date
            and (es.effective_to is null or es.effective_to >= dates.work_date::date)
          order by es.effective_from desc, es.id desc
          limit 1
        ) shift on true
        left join lateral (
          select true as is_holiday
          from public.company_holidays ch
          where ch.company_id = p_company_id
            and ch.holiday_date = dates.work_date::date
            and not ch.is_optional
          limit 1
        ) holiday on true
        left join public.attendance_records attendance
          on attendance.company_id = p_company_id
          and attendance.employee_id = v_employee.id
          and attendance.attendance_date = dates.work_date::date
        left join public.on_duty_attendance on_duty
          on on_duty.company_id = p_company_id
          and on_duty.attendance_record_id = attendance.id
          and on_duty.approval_status = 'APPROVED'
        left join lateral (
          select
            sum(case
              when lr.is_half_day then lr.paid_days
              else greatest(least(lr.paid_days - (dates.work_date::date - lr.start_date), 1), 0)
            end) as paid_days,
            sum(case
              when lr.is_half_day then lr.unpaid_days
              else least(
                greatest(
                  1 - greatest(least(lr.paid_days - (dates.work_date::date - lr.start_date), 1), 0),
                  0
                ),
                greatest(
                  lr.unpaid_days - greatest(
                    (dates.work_date::date - lr.start_date) - lr.paid_days,
                    0
                  ),
                  0
                )
              )
            end) as unpaid_days,
            sum(lr.requested_days) as requested_days
          from public.leave_requests lr
          where lr.company_id = p_company_id
            and lr.employee_id = v_employee.id
            and lr.status = 'APPROVED'
            and dates.work_date::date between lr.start_date and lr.end_date
        ) leave_totals on true
      ) day_info;

      v_paid_days := least(v_paid_days, v_working_days);
      v_unpaid_leave_days := least(
        v_unpaid_leave_days,
        greatest(v_working_days - v_paid_days, 0)
      );
      v_unpaid_absence_days := greatest(
        v_working_days - v_paid_days - v_unpaid_leave_days,
        0
      );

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

      v_gross := round(
        v_structure.base_amount_minor::numeric * v_paid_days
        / greatest(v_working_days, 1)
      ) + v_allowances;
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
          'paid_leave_days', v_paid_leave_days,
          'unpaid_leave_days', v_unpaid_leave_days,
          'unpaid_absence_days', v_unpaid_absence_days,
          'payable_days', v_paid_days,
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

revoke all on function public.calculate_payroll(uuid, uuid) from public, anon;
grant execute on function public.calculate_payroll(uuid, uuid) to authenticated;
