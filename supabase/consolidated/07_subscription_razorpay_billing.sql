-- Generated consolidated SQL. Original files in supabase/migrations are unchanged.

-- 07 ? Subscription plans, Razorpay orders, payments, and webhooks

-- Do not run this entire file inside an explicit transaction: existing enum upgrades

-- require a commit boundary before later statements use newly added enum labels.



-- BEGIN SOURCE: 20261126000800_subscription_white_label_hardening.sql

insert into public.subscription_plans (
  name, code, pricing_model, monthly_price_minor, currency,
  per_employee_price_minor, employee_limit, trial_days, is_active, features
)
values
  ('Starter', 'STARTER_FIXED', 'FIXED', 99900, 'INR', 0, 25, 14, true,
   jsonb_build_object('attendance', true, 'leaves', true, 'payroll', true, 'white_label', false)),
  ('Growth', 'GROWTH_PER_EMPLOYEE', 'PER_EMPLOYEE', 0, 'INR', 9900, 250, 14, true,
   jsonb_build_object('attendance', true, 'leaves', true, 'payroll', true, 'white_label', true))
on conflict (code) do update
set pricing_model = excluded.pricing_model,
    monthly_price_minor = excluded.monthly_price_minor,
    per_employee_price_minor = excluded.per_employee_price_minor,
    employee_limit = excluded.employee_limit,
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
  v_employee_count integer;
  v_employee_limit integer;
  v_subscription record;
begin
  if not public.has_company_access(p_company_id) then
    raise exception 'No access to company';
  end if;

  select count(*) into v_employee_count
  from public.employees
  where company_id = p_company_id
    and employment_status = 'ACTIVE';

  select s.status, s.end_at, s.trial_end_at, p.employee_limit, p.name
  into v_subscription
  from public.subscriptions s
  join public.subscription_plans p on p.id = s.plan_id
  where s.company_id = p_company_id
  order by s.created_at desc
  limit 1;

  v_employee_limit := v_subscription.employee_limit;

  return jsonb_build_object(
    'active_employees', v_employee_count,
    'employee_limit', v_employee_limit,
    'employee_limit_reached',
      v_employee_limit is not null and v_employee_count >= v_employee_limit,
    'subscription_status', v_subscription.status,
    'subscription_end_at', v_subscription.end_at,
    'trial_end_at', v_subscription.trial_end_at,
    'plan_name', v_subscription.name
  );
end;
$$;

create or replace function public.change_company_subscription(
  p_company_id uuid,
  p_plan_id uuid
)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  v_plan public.subscription_plans%rowtype;
  v_subscription_id uuid;
begin
  if not public.has_company_role(p_company_id, array['COMPANY_ADMIN']::public.company_role[]) then
    raise exception 'Company admin permission required';
  end if;

  select * into v_plan
  from public.subscription_plans
  where id = p_plan_id and is_active;
  if not found then raise exception 'Subscription plan not found'; end if;

  insert into public.subscriptions (
    company_id, plan_id, status, start_at, end_at
  ) values (
    p_company_id, p_plan_id, 'SUSPENDED', now(),
    now() + interval '1 month'
  ) returning id into v_subscription_id;

  insert into public.audit_logs (
    company_id, actor_id, action, entity_type, entity_id, after_state
  ) values (
    p_company_id, auth.uid(), 'CHANGE_SUBSCRIPTION_PLAN', 'subscription', v_subscription_id,
    jsonb_build_object('plan_code', v_plan.code, 'status', 'PENDING_PAYMENT_VERIFICATION')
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

revoke all on function public.change_company_subscription(uuid, uuid) from public, anon;

grant execute on function public.change_company_subscription(uuid, uuid) to authenticated;

revoke all on function public.update_company_branding(uuid, text, text, text, text) from public, anon;

grant execute on function public.update_company_branding(uuid, text, text, text, text) to authenticated;

DROP POLICY IF EXISTS subscriptions_select_members ON public.subscriptions;
create policy subscriptions_select_members on public.subscriptions
for select to authenticated using (public.has_company_access(company_id));

DROP POLICY IF EXISTS payments_select_members ON public.payments;
create policy payments_select_members on public.payments
for select to authenticated using (public.has_company_access(company_id));

-- END SOURCE: 20261126000800_subscription_white_label_hardening.sql

-- BEGIN SOURCE: 20261129000400_subscription_plan_management.sql

create or replace function public.save_subscription_plan(
  p_plan_id uuid,
  p_name text,
  p_code text,
  p_pricing_model public.subscription_pricing,
  p_monthly_price_minor integer,
  p_currency text,
  p_per_employee_price_minor integer,
  p_employee_limit integer,
  p_trial_days integer,
  p_is_active boolean,
  p_features jsonb
)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  v_before_state jsonb;
  v_existing_plan public.subscription_plans%rowtype;
  v_plan_id uuid;
begin
  if auth.uid() is null or not public.is_super_admin() then
    raise exception 'Super admin permission required';
  end if;
  if length(trim(coalesce(p_name, ''))) < 2
    or p_code !~ '^[A-Z0-9_]{2,40}$' then
    raise exception 'Plan name and uppercase plan code are required';
  end if;
  if p_monthly_price_minor < 0
    or p_per_employee_price_minor < 0
    or p_trial_days < 0
    or (p_employee_limit is not null and p_employee_limit < 1)
    or p_currency !~ '^[A-Z]{3}$'
    or jsonb_typeof(p_features) <> 'object' then
    raise exception 'Plan pricing, currency, trial, limit, or features are invalid';
  end if;

  if p_plan_id is null then
    insert into public.subscription_plans (
      name, code, pricing_model, monthly_price_minor, currency,
      per_employee_price_minor, employee_limit, trial_days, is_active, features
    ) values (
      trim(p_name), p_code, p_pricing_model, p_monthly_price_minor, p_currency,
      p_per_employee_price_minor, p_employee_limit, p_trial_days, p_is_active, p_features
    )
    returning id into v_plan_id;
  else
    select * into v_existing_plan
    from public.subscription_plans
    where id = p_plan_id
    for update;
    if not found then
      raise exception 'Subscription plan not found';
    end if;
    v_before_state := to_jsonb(v_existing_plan);

    if exists (select 1 from public.subscriptions where plan_id = p_plan_id)
      and (
        trim(p_name) is distinct from v_existing_plan.name
        or p_code is distinct from v_existing_plan.code
        or p_pricing_model is distinct from v_existing_plan.pricing_model
        or p_monthly_price_minor is distinct from v_existing_plan.monthly_price_minor
        or p_currency is distinct from v_existing_plan.currency
        or p_per_employee_price_minor is distinct from v_existing_plan.per_employee_price_minor
        or p_employee_limit is distinct from v_existing_plan.employee_limit
        or p_trial_days is distinct from v_existing_plan.trial_days
        or p_features is distinct from v_existing_plan.features
      ) then
      raise exception 'Plan has subscription history; only its active status can be changed';
    end if;

    update public.subscription_plans
    set name = trim(p_name),
        code = p_code,
        pricing_model = p_pricing_model,
        monthly_price_minor = p_monthly_price_minor,
        currency = p_currency,
        per_employee_price_minor = p_per_employee_price_minor,
        employee_limit = p_employee_limit,
        trial_days = p_trial_days,
        is_active = p_is_active,
        features = p_features
    where id = p_plan_id
    returning id into v_plan_id;
  end if;

  insert into public.audit_logs (
    actor_id, action, entity_type, entity_id, before_state, after_state
  ) values (
    auth.uid(),
    case when p_plan_id is null then 'CREATE_SUBSCRIPTION_PLAN' else 'UPDATE_SUBSCRIPTION_PLAN' end,
    'subscription_plan', v_plan_id, v_before_state,
    jsonb_build_object(
      'name', trim(p_name), 'code', p_code, 'pricing_model', p_pricing_model,
      'monthly_price_minor', p_monthly_price_minor, 'currency', p_currency,
      'per_employee_price_minor', p_per_employee_price_minor,
      'employee_limit', p_employee_limit, 'trial_days', p_trial_days,
      'is_active', p_is_active, 'features', p_features
    )
  );
  return v_plan_id;
end;
$$;

create or replace function public.delete_subscription_plan_if_unused(p_plan_id uuid)
returns boolean
language plpgsql
security definer
set search_path = public
as $$
declare
  v_plan public.subscription_plans%rowtype;
begin
  if auth.uid() is null or not public.is_super_admin() then
    raise exception 'Super admin permission required';
  end if;
  select * into v_plan
  from public.subscription_plans
  where id = p_plan_id
  for update;
  if not found then
    raise exception 'Subscription plan not found';
  end if;
  if exists (select 1 from public.subscriptions where plan_id = p_plan_id) then
    raise exception 'Plan has subscription history and cannot be permanently deleted; deactivate it instead';
  end if;

  insert into public.audit_logs (
    actor_id, action, entity_type, entity_id, before_state
  ) values (
    auth.uid(), 'DELETE_SUBSCRIPTION_PLAN', 'subscription_plan',
    p_plan_id, to_jsonb(v_plan)
  );
  delete from public.subscription_plans where id = p_plan_id;
  return true;
end;
$$;

revoke all on function public.save_subscription_plan(
  uuid, text, text, public.subscription_pricing, integer, text, integer, integer, integer, boolean, jsonb
) from public, anon;

grant execute on function public.save_subscription_plan(
  uuid, text, text, public.subscription_pricing, integer, text, integer, integer, integer, boolean, jsonb
) to authenticated;

revoke all on function public.delete_subscription_plan_if_unused(uuid) from public, anon;

grant execute on function public.delete_subscription_plan_if_unused(uuid) to authenticated;

-- END SOURCE: 20261129000400_subscription_plan_management.sql

-- BEGIN SOURCE: 20261206000100_subscription_plans_read_grant.sql

grant select on table public.subscription_plans to authenticated;

-- END SOURCE: 20261206000100_subscription_plans_read_grant.sql

-- BEGIN SOURCE: 20261208000000_razorpay_subscription_billing.sql

create table if not exists public.subscription_payment_orders (
  id uuid primary key default gen_random_uuid(),
  company_id uuid not null references public.companies(id) on delete cascade,
  plan_code text not null,
  amount_paise integer not null check (amount_paise > 0),
  currency text not null default 'INR' check (currency ~ '^[A-Z]{3}$'),
  razorpay_order_id text not null unique,
  razorpay_payment_id text unique,
  razorpay_signature text,
  status text not null default 'CREATED'
    check (status in ('CREATED', 'PAID', 'FAILED', 'REFUNDED')),
  created_by uuid not null references auth.users(id) on delete restrict,
  subscription_id uuid references public.subscriptions(id) on delete set null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create index if not exists subscription_payment_orders_company_created_idx
  on public.subscription_payment_orders(company_id, created_at desc);

alter table public.subscription_payment_orders enable row level security;

alter table public.subscription_payment_orders force row level security;

create or replace function public.is_active_company_admin(target_company_id uuid)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select exists (
    select 1
    from public.company_members cm
    join public.companies c on c.id = cm.company_id
    where cm.company_id = target_company_id
      and cm.user_id = auth.uid()
      and cm.role = 'COMPANY_ADMIN'
      and cm.is_active = true
      and c.status = 'ACTIVE'
  );
$$;

revoke all on function public.is_active_company_admin(uuid) from public, anon;

grant execute on function public.is_active_company_admin(uuid) to authenticated;

drop policy if exists subscription_payment_orders_admin_select
  on public.subscription_payment_orders;

DROP POLICY IF EXISTS subscription_payment_orders_admin_select ON public.subscription_payment_orders;
create policy subscription_payment_orders_admin_select
  on public.subscription_payment_orders
  for select to authenticated
  using (public.is_active_company_admin(company_id));

revoke all on public.subscription_payment_orders from public, anon, authenticated;

grant select (
  id,
  company_id,
  plan_code,
  amount_paise,
  currency,
  razorpay_order_id,
  razorpay_payment_id,
  status,
  created_by,
  subscription_id,
  created_at,
  updated_at
) on public.subscription_payment_orders to authenticated;

grant all on public.subscription_payment_orders to service_role;

create or replace function public.complete_razorpay_subscription_payment(
  p_razorpay_order_id text,
  p_razorpay_payment_id text,
  p_company_id uuid,
  p_plan_code text,
  p_razorpay_signature text default null
)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  v_order public.subscription_payment_orders%rowtype;
  v_plan_id uuid;
  v_current_end timestamptz;
  v_subscription_id uuid;
begin
  if p_razorpay_order_id is null or p_razorpay_payment_id is null
     or p_company_id is null or p_plan_code is null then
    raise exception 'Payment details are incomplete';
  end if;

  select * into v_order
  from public.subscription_payment_orders
  where razorpay_order_id = p_razorpay_order_id
  for update;

  if not found
     or v_order.company_id <> p_company_id
     or v_order.plan_code <> p_plan_code then
    raise exception 'Payment order was not found for this company and plan';
  end if;

  if v_order.status = 'PAID' then
    if v_order.razorpay_payment_id <> p_razorpay_payment_id then
      raise exception 'Payment order is already associated with another payment';
    end if;
    if p_razorpay_signature is not null then
      update public.subscription_payment_orders
      set razorpay_signature = coalesce(razorpay_signature, p_razorpay_signature),
          updated_at = now()
      where id = v_order.id;
    end if;
    return v_order.subscription_id;
  end if;

  if v_order.status <> 'CREATED'
     or (v_order.razorpay_payment_id is not null
         and v_order.razorpay_payment_id <> p_razorpay_payment_id) then
    raise exception 'Payment order is not payable';
  end if;

  perform 1
  from public.companies
  where id = p_company_id and status = 'ACTIVE'
  for update;
  if not found then
    raise exception 'Company is not active';
  end if;

  select id into v_plan_id
  from public.subscription_plans
  where code = p_plan_code;
  if not found then
    raise exception 'Subscription plan was not found';
  end if;

  select max(end_at) into v_current_end
  from public.subscriptions
  where company_id = p_company_id
    and status = 'ACTIVE';

  update public.subscriptions
  set status = 'EXPIRED',
      updated_at = now()
  where company_id = p_company_id
    and status = 'ACTIVE';

  insert into public.subscriptions (
    company_id, plan_id, status, start_at, end_at
  ) values (
    p_company_id,
    v_plan_id,
    'ACTIVE',
    now(),
    greatest(coalesce(v_current_end, now()), now()) + interval '1 month'
  ) returning id into v_subscription_id;

  update public.subscription_payment_orders
  set status = 'PAID',
      razorpay_payment_id = p_razorpay_payment_id,
      razorpay_signature = coalesce(p_razorpay_signature, razorpay_signature),
      subscription_id = v_subscription_id,
      updated_at = now()
  where id = v_order.id;

  return v_subscription_id;
end;
$$;

revoke all on function public.complete_razorpay_subscription_payment(
  text, text, uuid, text, text
) from public, anon, authenticated;

grant execute on function public.complete_razorpay_subscription_payment(
  text, text, uuid, text, text
) to service_role;

-- END SOURCE: 20261208000000_razorpay_subscription_billing.sql

-- BEGIN SOURCE: 20261208000100_subscription_plans_service_role_read.sql

grant select on table public.subscription_plans to service_role;

-- END SOURCE: 20261208000100_subscription_plans_service_role_read.sql
