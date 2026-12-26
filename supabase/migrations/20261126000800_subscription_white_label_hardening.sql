do $$
declare
  missing_dependencies text[] := array[]::text[];
begin
  if to_regclass('public.subscription_plans') is null then
    missing_dependencies := array_append(missing_dependencies, 'table public.subscription_plans');
  end if;
  if to_regclass('public.subscriptions') is null then
    missing_dependencies := array_append(missing_dependencies, 'table public.subscriptions');
  end if;
  if to_regclass('public.payments') is null then
    missing_dependencies := array_append(missing_dependencies, 'table public.payments');
  end if;
  if to_regclass('public.company_settings') is null then
    missing_dependencies := array_append(missing_dependencies, 'table public.company_settings');
  end if;
  if to_regclass('public.employees') is null then
    missing_dependencies := array_append(missing_dependencies, 'table public.employees');
  end if;
  if to_regclass('public.audit_logs') is null then
    missing_dependencies := array_append(missing_dependencies, 'table public.audit_logs');
  end if;
  if to_regtype('public.subscription_status') is null then
    missing_dependencies := array_append(missing_dependencies, 'type public.subscription_status');
  end if;
  if to_regtype('public.company_role') is null then
    missing_dependencies := array_append(missing_dependencies, 'type public.company_role');
  end if;
  if to_regprocedure('public.has_company_access(uuid)') is null then
    missing_dependencies := array_append(missing_dependencies, 'function public.has_company_access(uuid)');
  end if;
  if to_regtype('public.company_role') is not null
     and to_regprocedure('public.has_company_role(uuid, public.company_role[])') is null then
    missing_dependencies := array_append(
      missing_dependencies,
      'function public.has_company_role(uuid, public.company_role[])'
    );
  end if;

  if cardinality(missing_dependencies) > 0 then
    raise exception 'Cannot apply subscription and branding migration; missing prerequisites: %',
      array_to_string(missing_dependencies, ', ');
  end if;
end;
$$;

insert into public.subscription_plans (
  name, code, pricing_model, monthly_price_minor, currency,
  per_employee_price_minor, employee_limit, trial_days, is_active, features
)
values
  ('Starter', 'STARTER_FIXED', 'FIXED', 99900, 'INR', 0, 25, 0, true,
   jsonb_build_object('attendance', true, 'leaves', true, 'payroll', true, 'white_label', false)),
  ('Growth', 'GROWTH_PER_EMPLOYEE', 'PER_EMPLOYEE', 0, 'INR', 9900, 250, 0, true,
   jsonb_build_object('attendance', true, 'leaves', true, 'payroll', true, 'white_label', true)),
  ('Enterprise (Custom)', 'ENTERPRISE_CUSTOM', 'CUSTOM', 0, 'INR', 0, 250, 0, true,
   jsonb_build_object('attendance', true, 'leaves', true, 'payroll', true, 'white_label', true))
on conflict (code) do update
set pricing_model = excluded.pricing_model,
    monthly_price_minor = excluded.monthly_price_minor,
    per_employee_price_minor = excluded.per_employee_price_minor,
    employee_limit = excluded.employee_limit,
    trial_days = excluded.trial_days,
    is_active = excluded.is_active,
    features = excluded.features;

create or replace function public.get_company_usage(p_company_id uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  v_employee_count bigint := 0;
  v_employee_limit integer;
  v_subscription_id uuid;
  v_subscription_status public.subscription_status;
  v_subscription_start_at timestamptz;
  v_subscription_end_at timestamptz;
  v_trial_end_at timestamptz;
  v_plan_id uuid;
  v_plan_name text;
  v_plan_code text;
  v_pricing_model public.subscription_pricing;
  v_monthly_price_minor integer;
  v_currency text;
  v_per_employee_price_minor integer;
  v_trial_days integer;
  v_features jsonb;
begin
  if not public.has_company_access(p_company_id) then
    raise exception 'No access to company';
  end if;

  select coalesce(count(*), 0) into v_employee_count
  from public.employees
  where company_id = p_company_id
    and employment_status = 'ACTIVE';

  select
    s.id,
    s.status,
    s.start_at,
    s.end_at,
    s.trial_end_at,
    p.id,
    p.name,
    p.code,
    p.pricing_model,
    p.monthly_price_minor,
    p.currency,
    p.per_employee_price_minor,
    p.employee_limit,
    p.trial_days,
    p.features
  into
    v_subscription_id,
    v_subscription_status,
    v_subscription_start_at,
    v_subscription_end_at,
    v_trial_end_at,
    v_plan_id,
    v_plan_name,
    v_plan_code,
    v_pricing_model,
    v_monthly_price_minor,
    v_currency,
    v_per_employee_price_minor,
    v_employee_limit,
    v_trial_days,
    v_features
  from public.subscriptions s
  join public.subscription_plans p on p.id = s.plan_id
  where s.company_id = p_company_id
  order by s.created_at desc
  limit 1;

  return jsonb_build_object(
    'active_employees', v_employee_count,
    'employee_limit', v_employee_limit,
    'employee_limit_reached',
      v_employee_limit is not null and v_employee_count >= v_employee_limit,
    'subscription_id', v_subscription_id,
    'subscription_status', v_subscription_status,
    'subscription_start_at', v_subscription_start_at,
    'subscription_end_at', v_subscription_end_at,
    'trial_end_at', v_trial_end_at,
    'plan_name', v_plan_name,
    'current_plan',
      case when v_plan_id is null then null else jsonb_build_object(
        'id', v_plan_id,
        'name', v_plan_name,
        'code', v_plan_code,
        'pricing_model', v_pricing_model,
        'monthly_price_minor', v_monthly_price_minor,
        'currency', v_currency,
        'per_employee_price_minor', v_per_employee_price_minor,
        'employee_limit', v_employee_limit,
        'trial_days', v_trial_days,
        'features', v_features
      ) end
  );
end;
$$;

create or replace function public.change_company_subscription(
  p_company_id uuid,
  p_plan_id uuid,
  p_status public.subscription_status default 'SUSPENDED',
  p_start_at timestamptz default null,
  p_end_at timestamptz default null,
  p_trial_end_at timestamptz default null
)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  v_plan public.subscription_plans%rowtype;
  v_subscription public.subscriptions%rowtype;
  v_subscription_id uuid;
begin
  if auth.uid() is null then
    raise exception 'Authentication required';
  end if;
  if not public.is_super_admin()
     and not public.has_company_role(p_company_id, array['COMPANY_ADMIN']::public.company_role[]) then
    raise exception 'Super admin or company admin permission required';
  end if;

  select * into v_plan
  from public.subscription_plans
  where id = p_plan_id and is_active;
  if not found then raise exception 'Subscription plan not found'; end if;
  if p_status is null then raise exception 'Subscription status is required'; end if;
  if p_end_at is not null and coalesce(p_start_at, now()) > p_end_at then
    raise exception 'Subscription end date must be after start date';
  end if;

  select * into v_subscription
  from public.subscriptions
  where company_id = p_company_id
  order by created_at desc
  limit 1;

  if found then
    update public.subscriptions
    set plan_id = p_plan_id,
        status = p_status,
        start_at = coalesce(p_start_at, start_at, now()),
        end_at = coalesce(p_end_at, end_at),
        trial_end_at = p_trial_end_at,
        updated_at = now()
    where id = v_subscription.id
    returning id into v_subscription_id;
  else
    insert into public.subscriptions (
      company_id, plan_id, status, start_at, end_at, trial_end_at
    ) values (
      p_company_id, p_plan_id, p_status,
      coalesce(p_start_at, now()), p_end_at, p_trial_end_at
    ) returning id into v_subscription_id;
  end if;

  insert into public.audit_logs (
    company_id, actor_id, action, entity_type, entity_id, after_state
  ) values (
    p_company_id, auth.uid(), 'CHANGE_SUBSCRIPTION_PLAN', 'subscription', v_subscription_id,
    jsonb_build_object(
      'plan_code', v_plan.code,
      'status', p_status,
      'start_at', p_start_at,
      'end_at', p_end_at,
      'trial_end_at', p_trial_end_at
    )
  );
  return v_subscription_id;
end;
$$;

create or replace function public.update_company_branding(
  p_company_id uuid,
  p_brand_name text,
  p_brand_color text,
  p_logo_url text,
  p_login_tagline text
)
returns boolean
language plpgsql
security definer
set search_path = public
as $$
declare
  v_subscription_status public.subscription_status;
begin
  if not public.has_company_role(p_company_id, array['COMPANY_ADMIN']::public.company_role[]) then
    raise exception 'Company admin permission required';
  end if;

  select s.status into v_subscription_status
  from public.subscriptions s
  join public.subscription_plans p on p.id = s.plan_id
  where s.company_id = p_company_id
    and coalesce(p.features->>'white_label', 'false') = 'true'
  order by s.created_at desc
  limit 1;

  if v_subscription_status is null or v_subscription_status not in ('ACTIVE','TRIAL') then
    raise exception 'White-label branding is not available on the current plan';
  end if;
  if p_brand_color !~ '^#[0-9A-Fa-f]{6}$' then
    raise exception 'Brand color must be a six-digit hexadecimal value';
  end if;

  update public.company_settings
  set brand_name = nullif(trim(p_brand_name), ''),
      brand_color = p_brand_color,
      logo_url = nullif(trim(p_logo_url), ''),
      login_tagline = nullif(trim(p_login_tagline), ''),
      white_label_enabled = true,
      updated_at = now()
  where company_id = p_company_id;

  if not found then
    raise exception 'Company settings were not found for company %', p_company_id;
  end if;

  insert into public.audit_logs (
    company_id, actor_id, action, entity_type, entity_id, after_state
  ) values (
    p_company_id, auth.uid(), 'UPDATE_WHITE_LABEL_SETTINGS', 'company_settings', p_company_id,
    jsonb_build_object('brand_name', p_brand_name, 'brand_color', p_brand_color)
  );
  return true;
end;
$$;

revoke all on function public.get_company_usage(uuid) from public, anon;
grant execute on function public.get_company_usage(uuid) to authenticated;

revoke all on function public.change_company_subscription(
  uuid, uuid, public.subscription_status, timestamptz, timestamptz, timestamptz
) from public, anon;
grant execute on function public.change_company_subscription(
  uuid, uuid, public.subscription_status, timestamptz, timestamptz, timestamptz
) to authenticated;

revoke all on function public.update_company_branding(uuid, text, text, text, text) from public, anon;
grant execute on function public.update_company_branding(uuid, text, text, text, text) to authenticated;

create or replace function public.is_free_trial_locked(p_company_id uuid)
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
      and s.status in ('TRIAL', 'EXPIRED')
      and (
        (s.trial_end_at is not null and s.trial_end_at <= now())
        or (s.trial_end_at is null and s.end_at is not null and s.end_at <= now())
      )
  );
$$;

revoke all on function public.is_free_trial_locked(uuid) from public, anon;
grant execute on function public.is_free_trial_locked(uuid) to authenticated, service_role;

create or replace function public.enforce_free_trial_soft_lock()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if public.is_free_trial_locked(new.company_id) then
    raise exception 'FREE_TRIAL_EXPIRED: upgrade required';
  end if;
  return new;
end;
$$;

drop trigger if exists free_trial_employee_write_guard on public.employees;
create trigger free_trial_employee_write_guard
before insert or update of employment_status on public.employees
for each row execute function public.enforce_free_trial_soft_lock();

drop trigger if exists free_trial_qr_write_guard on public.qr_tokens;
create trigger free_trial_qr_write_guard
before insert or update on public.qr_tokens
for each row execute function public.enforce_free_trial_soft_lock();

drop trigger if exists free_trial_attendance_write_guard on public.attendance_records;
create trigger free_trial_attendance_write_guard
before insert or update on public.attendance_records
for each row execute function public.enforce_free_trial_soft_lock();

alter table public.subscriptions enable row level security;
alter table public.payments enable row level security;

drop policy if exists subscriptions_select_members on public.subscriptions;
create policy subscriptions_select_members on public.subscriptions
for select to authenticated using (public.has_company_access(company_id));

drop policy if exists payments_select_members on public.payments;
create policy payments_select_members on public.payments
for select to authenticated using (public.has_company_access(company_id));
