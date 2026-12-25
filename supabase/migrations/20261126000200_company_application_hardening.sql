insert into public.subscription_plans (
  name, code, pricing_model, monthly_price_minor, currency,
  per_employee_price_minor, employee_limit, trial_days, is_active, features
)
values (
  'Platform Free Trial', 'FREE_TRIAL', 'FIXED', 0, 'INR',
  0, 10, 14, true,
  jsonb_build_object('attendance', true, 'leaves', true, 'payroll', false, 'white_label', false)
)
on conflict (code) do update
set pricing_model = excluded.pricing_model,
    monthly_price_minor = excluded.monthly_price_minor,
    per_employee_price_minor = excluded.per_employee_price_minor,
    employee_limit = excluded.employee_limit,
    trial_days = excluded.trial_days,
    is_active = excluded.is_active,
    features = excluded.features;

create or replace function public.submit_company_application(
  p_company_name text,
  p_legal_name text,
  p_email text,
  p_phone text,
  p_address text,
  p_timezone text default 'Asia/Kolkata'
)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  v_id uuid;
begin
  if auth.uid() is null then
    raise exception 'Authentication required';
  end if;
  if length(trim(p_company_name)) < 2 then
    raise exception 'Company name is required';
  end if;
  if p_email !~* '^[^@\s]+@[^@\s]+\.[^@\s]+$' then
    raise exception 'Valid email is required';
  end if;
  if exists (
    select 1
    from public.company_applications
    where applicant_id = auth.uid() and status = 'PENDING'
  ) then
    raise exception 'You already have a pending company application';
  end if;

  insert into public.company_applications (
    applicant_id, company_name, legal_name, email, phone, address, timezone
  ) values (
    auth.uid(), trim(p_company_name), nullif(trim(p_legal_name), ''),
    lower(trim(p_email)), nullif(trim(p_phone), ''),
    nullif(trim(p_address), ''), coalesce(nullif(trim(p_timezone), ''), 'Asia/Kolkata')
  )
  returning id into v_id;

  insert into public.audit_logs (actor_id, action, entity_type, entity_id, after_state)
  values (
    auth.uid(), 'SUBMIT_COMPANY_APPLICATION', 'company_application', v_id,
    jsonb_build_object('company_name', p_company_name, 'status', 'PENDING')
  );
  return v_id;
end;
$$;

revoke all on function public.submit_company_application(text, text, text, text, text, text) from public, anon;
grant execute on function public.submit_company_application(text, text, text, text, text, text) to authenticated;

revoke all on function public.review_company_application(uuid, public.application_status, text) from public, anon;
grant execute on function public.review_company_application(uuid, public.application_status, text) to authenticated;

grant select on table public.company_applications to authenticated;
