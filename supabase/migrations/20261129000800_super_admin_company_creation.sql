create or replace function public.create_company_as_super_admin(
  p_company_name text,
  p_admin_email text,
  p_company_email text default null,
  p_legal_name text default null,
  p_phone text default null,
  p_address text default null,
  p_timezone text default 'Asia/Kolkata'
)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  v_company_id uuid := gen_random_uuid();
  v_admin_user_id uuid;
  v_plan_id uuid;
  v_trial_days integer;
  v_timezone text := coalesce(nullif(trim(p_timezone), ''), 'Asia/Kolkata');
  v_slug_base text;
  v_slug text;
begin
  if auth.uid() is null or not public.is_super_admin() then
    raise exception 'Super admin permission required';
  end if;
  if length(trim(coalesce(p_company_name, ''))) < 2 then
    raise exception 'Company name must contain at least 2 characters';
  end if;
  if p_admin_email is null
    or p_admin_email !~* '^[^@\s]+@[^@\s]+\.[^@\s]+$' then
    raise exception 'A valid existing company admin account email is required';
  end if;
  if nullif(trim(p_company_email), '') is not null
    and p_company_email !~* '^[^@\s]+@[^@\s]+\.[^@\s]+$' then
    raise exception 'Company email is invalid';
  end if;
  if not exists (
    select 1 from pg_timezone_names where name = v_timezone
  ) then
    raise exception 'Unknown timezone';
  end if;

  select id into v_admin_user_id
  from auth.users
  where lower(btrim(email)) = lower(btrim(p_admin_email))
    and email_confirmed_at is not null;
  if v_admin_user_id is null then
    raise exception 'No confirmed Supabase Auth user found for the company admin email';
  end if;

  select id, trial_days
  into v_plan_id, v_trial_days
  from public.subscription_plans
  where is_active
  order by (code = 'FREE_TRIAL') desc, trial_days desc, created_at
  limit 1;
  if v_plan_id is null then
    raise exception 'No active subscription plan exists; create or activate a plan first';
  end if;

  v_slug_base := trim(both '-' from regexp_replace(lower(trim(p_company_name)), '[^a-z0-9]+', '-', 'g'));
  if v_slug_base = '' then
    v_slug_base := 'company';
  end if;
  v_slug := v_slug_base || '-' || substr(v_company_id::text, 1, 8);

  insert into public.companies (
    id, name, legal_name, slug, email, phone, address, timezone, status
  ) values (
    v_company_id,
    trim(p_company_name),
    nullif(trim(p_legal_name), ''),
    v_slug,
    nullif(lower(trim(p_company_email)), ''),
    nullif(trim(p_phone), ''),
    nullif(trim(p_address), ''),
    v_timezone,
    'ACTIVE'
  );

  insert into public.company_members (company_id, user_id, role)
  values (v_company_id, v_admin_user_id, 'COMPANY_ADMIN');

  insert into public.company_settings (company_id, brand_name, timezone)
  values (v_company_id, trim(p_company_name), v_timezone);

  insert into public.subscriptions (
    company_id, plan_id, status, start_at, end_at, trial_end_at
  ) values (
    v_company_id,
    v_plan_id,
    'TRIAL',
    now(),
    now() + make_interval(days => v_trial_days),
    now() + make_interval(days => v_trial_days)
  );

  insert into public.audit_logs (
    company_id, actor_id, action, entity_type, entity_id, after_state
  ) values (
    v_company_id,
    auth.uid(),
    'CREATE_COMPANY',
    'company',
    v_company_id,
    jsonb_build_object(
      'name', trim(p_company_name),
      'admin_user_id', v_admin_user_id,
      'plan_id', v_plan_id,
      'trial_days', v_trial_days
    )
  );

  return v_company_id;
end;
$$;

revoke all on function public.create_company_as_super_admin(text, text, text, text, text, text, text) from public, anon;
grant execute on function public.create_company_as_super_admin(text, text, text, text, text, text, text) to authenticated;

notify pgrst, 'reload schema';
