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

create policy subscriptions_select_members on public.subscriptions
for select to authenticated using (public.has_company_access(company_id));

create policy payments_select_members on public.payments
for select to authenticated using (public.has_company_access(company_id));
