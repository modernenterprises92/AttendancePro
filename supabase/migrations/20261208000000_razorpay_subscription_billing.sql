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
