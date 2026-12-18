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
