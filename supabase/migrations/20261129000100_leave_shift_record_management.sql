grant update on table public.shifts, public.company_holidays to authenticated;
grant delete on table public.company_holidays to authenticated;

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
set search_path = public
as $$
declare
  v_request public.leave_requests%rowtype;
  v_after_state jsonb;
begin
  if auth.uid() is null then
    raise exception 'Authentication required';
  end if;
  select * into v_request
  from public.leave_requests
  where id = p_leave_request_id
  for update;
  if not found then
    raise exception 'Leave request not found';
  end if;
  if v_request.status <> 'PENDING' then
    raise exception 'Only pending leave requests can be edited';
  end if;
  if not exists (
    select 1 from public.employees
    where id = v_request.employee_id
      and user_id = auth.uid()
  ) and not public.has_company_role(
    v_request.company_id,
    array['COMPANY_ADMIN','MANAGER']::public.company_role[]
  ) then
    raise exception 'No permission to edit this leave request';
  end if;
  if p_end_date < p_start_date then
    raise exception 'End date cannot precede start date';
  end if;
  if not exists (
    select 1 from public.leave_types
    where id = p_leave_type_id
      and company_id = v_request.company_id
      and is_active
  ) then
    raise exception 'Invalid leave type';
  end if;

  update public.leave_requests
  set leave_type_id = p_leave_type_id,
      start_date = p_start_date,
      end_date = p_end_date,
      reason = nullif(trim(p_reason), ''),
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

create or replace function public.delete_leave_request(p_leave_request_id uuid)
returns boolean
language plpgsql
security definer
set search_path = public
as $$
declare
  v_request public.leave_requests%rowtype;
begin
  if auth.uid() is null then
    raise exception 'Authentication required';
  end if;
  select * into v_request
  from public.leave_requests
  where id = p_leave_request_id
  for update;
  if not found then
    raise exception 'Leave request not found';
  end if;
  if v_request.status <> 'PENDING' then
    raise exception 'Only pending leave requests can be permanently deleted';
  end if;
  if not exists (
    select 1 from public.employees
    where id = v_request.employee_id
      and user_id = auth.uid()
  ) and not public.has_company_role(
    v_request.company_id,
    array['COMPANY_ADMIN','MANAGER']::public.company_role[]
  ) then
    raise exception 'No permission to delete this leave request';
  end if;

  insert into public.audit_logs (
    company_id, actor_id, action, entity_type, entity_id, before_state
  ) values (
    v_request.company_id, auth.uid(), 'DELETE_LEAVE_REQUEST', 'leave_request',
    p_leave_request_id, to_jsonb(v_request)
  );
  delete from public.leave_requests where id = p_leave_request_id;
  return true;
end;
$$;

create or replace function public.delete_shift_if_unassigned(
  p_company_id uuid,
  p_shift_id uuid
)
returns boolean
language plpgsql
security definer
set search_path = public
as $$
declare
  v_shift public.shifts%rowtype;
begin
  if auth.uid() is null then
    raise exception 'Authentication required';
  end if;
  if not public.has_company_role(
    p_company_id,
    array['COMPANY_ADMIN']::public.company_role[]
  ) then
    raise exception 'Company admin permission required';
  end if;

  select * into v_shift
  from public.shifts
  where id = p_shift_id and company_id = p_company_id
  for update;
  if not found then
    raise exception 'Shift not found';
  end if;
  if exists (
    select 1 from public.employee_shifts
    where company_id = p_company_id and shift_id = p_shift_id
  ) then
    raise exception 'Shift has employee assignments and cannot be permanently deleted';
  end if;

  insert into public.audit_logs (
    company_id, actor_id, action, entity_type, entity_id, before_state
  ) values (
    p_company_id, auth.uid(), 'DELETE_SHIFT', 'shift', p_shift_id, to_jsonb(v_shift)
  );
  delete from public.shifts
  where id = p_shift_id and company_id = p_company_id;
  return true;
end;
$$;

create or replace function public.delete_leave_type_if_unused(
  p_company_id uuid,
  p_leave_type_id uuid
)
returns boolean
language plpgsql
security definer
set search_path = public
as $$
declare
  v_leave_type public.leave_types%rowtype;
begin
  if auth.uid() is null or not public.has_company_role(
    p_company_id, array['COMPANY_ADMIN']::public.company_role[]
  ) then
    raise exception 'Company admin permission required';
  end if;
  select * into v_leave_type
  from public.leave_types
  where id = p_leave_type_id and company_id = p_company_id
  for update;
  if not found then
    raise exception 'Leave type not found';
  end if;
  if exists (
    select 1 from public.leave_requests where leave_type_id = p_leave_type_id
  ) or exists (
    select 1 from public.leave_balances where leave_type_id = p_leave_type_id
  ) then
    raise exception 'Leave type has request or balance history and cannot be permanently deleted';
  end if;

  insert into public.audit_logs (
    company_id, actor_id, action, entity_type, entity_id, before_state
  ) values (
    p_company_id, auth.uid(), 'DELETE_LEAVE_TYPE', 'leave_type',
    p_leave_type_id, to_jsonb(v_leave_type)
  );
  delete from public.leave_types
  where id = p_leave_type_id and company_id = p_company_id;
  return true;
end;
$$;

revoke all on function public.update_leave_request(uuid, uuid, date, date, text) from public, anon;
grant execute on function public.update_leave_request(uuid, uuid, date, date, text) to authenticated;
revoke all on function public.delete_leave_request(uuid) from public, anon;
grant execute on function public.delete_leave_request(uuid) to authenticated;
revoke all on function public.delete_shift_if_unassigned(uuid, uuid) from public, anon;
grant execute on function public.delete_shift_if_unassigned(uuid, uuid) to authenticated;
revoke all on function public.delete_leave_type_if_unused(uuid, uuid) from public, anon;
grant execute on function public.delete_leave_type_if_unused(uuid, uuid) to authenticated;
