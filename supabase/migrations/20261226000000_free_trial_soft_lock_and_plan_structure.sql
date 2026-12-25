alter type public.subscription_pricing add value if not exists 'CUSTOM';

create or replace function public.is_free_trial_expired(p_company_id uuid)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select exists (
    select 1
    from public.subscriptions s
    join public.subscription_plans p on p.id = s.plan_id
    where s.company_id = p_company_id
      and p.code = 'FREE_TRIAL'
      and s.status = 'TRIAL'
      and coalesce(s.trial_end_at, s.end_at) is not null
      and coalesce(s.trial_end_at, s.end_at) < now()
  );
$$;

revoke all on function public.is_free_trial_expired(uuid) from public, anon;
grant execute on function public.is_free_trial_expired(uuid) to authenticated, service_role;

create or replace function public.free_trial_write_guard()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if public.is_free_trial_expired(new.company_id) then
    raise exception 'Free Trial expired. Upgrade to add employees or attendance QR codes.';
  end if;
  return new;
end;
$$;

drop trigger if exists free_trial_employee_write_guard on public.employees;
create trigger free_trial_employee_write_guard
before insert or update of employment_status on public.employees
for each row
execute function public.free_trial_write_guard();

drop trigger if exists free_trial_qr_write_guard on public.qr_tokens;
create trigger free_trial_qr_write_guard
before insert or update on public.qr_tokens
for each row
execute function public.free_trial_write_guard();

create or replace function public.free_trial_attendance_guard()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if public.is_free_trial_expired(new.company_id) then
    raise exception 'Free Trial expired. Upgrade to continue live attendance.';
  end if;
  return new;
end;
$$;

drop trigger if exists free_trial_attendance_write_guard on public.attendance_records;
create trigger free_trial_attendance_write_guard
before insert or update on public.attendance_records
for each row
execute function public.free_trial_attendance_guard();
