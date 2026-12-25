create extension if not exists pgcrypto;

create type public.company_status as enum ('PENDING','ACTIVE','SUSPENDED','REJECTED');
create type public.application_status as enum ('PENDING','APPROVED','REJECTED');
create type public.company_role as enum ('COMPANY_ADMIN','MANAGER','EMPLOYEE');
create type public.platform_role as enum ('SUPER_ADMIN');
create type public.subscription_status as enum ('TRIAL','ACTIVE','EXPIRED','SUSPENDED','CANCELLED');
create type public.subscription_pricing as enum ('PER_EMPLOYEE','FIXED','CUSTOM');
create type public.attendance_status as enum ('PRESENT','ABSENT','HALF_DAY','LATE','EARLY_DEPARTURE','ON_LEAVE','PENDING_SYNC');
create type public.leave_status as enum ('PENDING','APPROVED','REJECTED','CANCELLED');

create table public.profiles (
  id uuid primary key references auth.users(id) on delete cascade,
  full_name text,
  phone text,
  avatar_url text,
  preferred_locale text not null default 'en',
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table public.platform_roles (
  user_id uuid primary key references auth.users(id) on delete cascade,
  role public.platform_role not null,
  created_at timestamptz not null default now(),
  created_by uuid references auth.users(id)
);

create table public.companies (
  id uuid primary key default gen_random_uuid(),
  name text not null,
  legal_name text,
  slug text not null unique,
  email text,
  phone text,
  address text,
  timezone text not null default 'Asia/Kolkata',
  status public.company_status not null default 'PENDING',
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint companies_slug_format check (slug ~ '^[a-z0-9]+(?:-[a-z0-9]+)*$')
);

create table public.company_applications (
  id uuid primary key default gen_random_uuid(),
  applicant_id uuid not null references auth.users(id) on delete cascade,
  company_name text not null,
  legal_name text,
  email text not null,
  phone text,
  address text,
  timezone text not null default 'Asia/Kolkata',
  status public.application_status not null default 'PENDING',
  review_notes text,
  reviewed_by uuid references auth.users(id),
  reviewed_at timestamptz,
  created_at timestamptz not null default now(),
  constraint company_applications_email_format check (email ~* '^[^@\s]+@[^@\s]+\.[^@\s]+$')
);

create table public.company_members (
  id uuid primary key default gen_random_uuid(),
  company_id uuid not null references public.companies(id) on delete cascade,
  user_id uuid not null references auth.users(id) on delete cascade,
  role public.company_role not null,
  is_active boolean not null default true,
  joined_at timestamptz not null default now(),
  unique (company_id, user_id)
);

create table public.company_branches (
  id uuid primary key default gen_random_uuid(),
  company_id uuid not null references public.companies(id) on delete cascade,
  name text not null,
  code text,
  address text,
  timezone text,
  is_active boolean not null default true,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table public.departments (
  id uuid primary key default gen_random_uuid(),
  company_id uuid not null references public.companies(id) on delete cascade,
  name text not null,
  code text,
  branch_id uuid references public.company_branches(id),
  is_active boolean not null default true,
  created_at timestamptz not null default now()
);

create table public.designations (
  id uuid primary key default gen_random_uuid(),
  company_id uuid not null references public.companies(id) on delete cascade,
  name text not null,
  code text,
  is_active boolean not null default true,
  created_at timestamptz not null default now()
);

create table public.employees (
  id uuid primary key default gen_random_uuid(),
  company_id uuid not null references public.companies(id) on delete cascade,
  user_id uuid references auth.users(id) on delete set null,
  employee_code text not null,
  full_name text not null,
  email text,
  phone text,
  branch_id uuid references public.company_branches(id),
  department_id uuid references public.departments(id),
  designation_id uuid references public.designations(id),
  joining_date date,
  employment_status text not null default 'ACTIVE',
  salary_type text not null default 'MONTHLY',
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (company_id, employee_code)
);

create table public.subscription_plans (
  id uuid primary key default gen_random_uuid(),
  name text not null,
  code text not null unique,
  pricing_model public.subscription_pricing not null,
  monthly_price_minor integer not null check (monthly_price_minor >= 0),
  currency text not null default 'INR',
  per_employee_price_minor integer not null default 0 check (per_employee_price_minor >= 0),
  employee_limit integer check (employee_limit is null or employee_limit > 0),
  trial_days integer not null default 14 check (trial_days >= 0),
  is_active boolean not null default true,
  features jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now()
);

create table public.subscriptions (
  id uuid primary key default gen_random_uuid(),
  company_id uuid not null references public.companies(id) on delete cascade,
  plan_id uuid not null references public.subscription_plans(id),
  status public.subscription_status not null,
  start_at timestamptz not null,
  end_at timestamptz,
  trial_end_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table public.payments (
  id uuid primary key default gen_random_uuid(),
  company_id uuid not null references public.companies(id) on delete cascade,
  subscription_id uuid references public.subscriptions(id),
  provider text,
  provider_payment_id text,
  provider_verification jsonb,
  amount_minor integer not null check (amount_minor >= 0),
  currency text not null default 'INR',
  status text not null default 'PENDING',
  paid_at timestamptz,
  created_at timestamptz not null default now()
);

create table public.shifts (
  id uuid primary key default gen_random_uuid(),
  company_id uuid not null references public.companies(id) on delete cascade,
  name text not null,
  code text,
  shift_type text not null default 'FIXED',
  start_time time,
  end_time time,
  grace_minutes integer not null default 0,
  break_minutes integer not null default 0,
  overtime_enabled boolean not null default false,
  rules jsonb not null default '{}'::jsonb,
  is_active boolean not null default true,
  created_at timestamptz not null default now()
);

create table public.employee_shifts (
  id uuid primary key default gen_random_uuid(),
  company_id uuid not null references public.companies(id) on delete cascade,
  employee_id uuid not null references public.employees(id) on delete cascade,
  shift_id uuid not null references public.shifts(id) on delete cascade,
  effective_from date not null,
  effective_to date,
  created_at timestamptz not null default now()
);

create table public.attendance_records (
  id uuid primary key default gen_random_uuid(),
  company_id uuid not null references public.companies(id) on delete cascade,
  employee_id uuid not null references public.employees(id) on delete cascade,
  attendance_date date not null,
  status public.attendance_status not null default 'PRESENT',
  check_in_at timestamptz,
  check_out_at timestamptz,
  check_in_lat double precision,
  check_in_lng double precision,
  check_out_lat double precision,
  check_out_lng double precision,
  verified boolean not null default false,
  verification_status text not null default 'UNAVAILABLE',
  idempotency_key text not null,
  sync_status text not null default 'SYNCED',
  correction_requested boolean not null default false,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (company_id, employee_id, attendance_date),
  unique (company_id, idempotency_key)
);

create table public.attendance_events (
  id uuid primary key default gen_random_uuid(),
  company_id uuid not null references public.companies(id) on delete cascade,
  employee_id uuid not null references public.employees(id) on delete cascade,
  event_type text not null,
  occurred_at timestamptz not null,
  latitude double precision,
  longitude double precision,
  idempotency_key text not null,
  payload jsonb not null default '{}'::jsonb,
  sync_status text not null default 'PENDING_SYNC',
  created_at timestamptz not null default now(),
  unique (company_id, idempotency_key)
);

create table public.attendance_breaks (
  id uuid primary key default gen_random_uuid(),
  company_id uuid not null references public.companies(id) on delete cascade,
  attendance_record_id uuid not null references public.attendance_records(id) on delete cascade,
  started_at timestamptz not null,
  ended_at timestamptz,
  created_at timestamptz not null default now()
);

create table public.attendance_photos (
  id uuid primary key default gen_random_uuid(),
  company_id uuid not null references public.companies(id) on delete cascade,
  attendance_record_id uuid not null references public.attendance_records(id) on delete cascade,
  storage_path text not null,
  consent_at timestamptz,
  retained_until timestamptz,
  created_at timestamptz not null default now()
);

create table public.attendance_verifications (
  id uuid primary key default gen_random_uuid(),
  company_id uuid not null references public.companies(id) on delete cascade,
  attendance_record_id uuid not null references public.attendance_records(id) on delete cascade,
  provider text,
  verification_status text not null default 'UNAVAILABLE',
  confidence numeric,
  liveness_verified boolean,
  provider_payload jsonb,
  verified_at timestamptz,
  created_at timestamptz not null default now()
);

create table public.geofences (
  id uuid primary key default gen_random_uuid(),
  company_id uuid not null references public.companies(id) on delete cascade,
  branch_id uuid references public.company_branches(id),
  name text not null,
  latitude double precision not null,
  longitude double precision not null,
  radius_meters integer not null check (radius_meters > 0),
  is_active boolean not null default true,
  created_at timestamptz not null default now()
);

create table public.qr_tokens (
  id uuid primary key default gen_random_uuid(),
  company_id uuid not null references public.companies(id) on delete cascade,
  branch_id uuid references public.company_branches(id),
  token_hash text not null unique,
  expires_at timestamptz not null,
  used_at timestamptz,
  created_at timestamptz not null default now()
);

create table public.leave_types (
  id uuid primary key default gen_random_uuid(),
  company_id uuid not null references public.companies(id) on delete cascade,
  name text not null,
  code text not null,
  is_paid boolean not null default false,
  annual_allowance numeric(7,2) not null default 0,
  is_active boolean not null default true,
  created_at timestamptz not null default now(),
  unique (company_id, code)
);

create table public.leave_balances (
  id uuid primary key default gen_random_uuid(),
  company_id uuid not null references public.companies(id) on delete cascade,
  employee_id uuid not null references public.employees(id) on delete cascade,
  leave_type_id uuid not null references public.leave_types(id) on delete cascade,
  year integer not null,
  opening_balance numeric(7,2) not null default 0,
  accrued numeric(7,2) not null default 0,
  used numeric(7,2) not null default 0,
  unique (company_id, employee_id, leave_type_id, year)
);

create table public.leave_requests (
  id uuid primary key default gen_random_uuid(),
  company_id uuid not null references public.companies(id) on delete cascade,
  employee_id uuid not null references public.employees(id) on delete cascade,
  leave_type_id uuid not null references public.leave_types(id),
  start_date date not null,
  end_date date not null,
  reason text,
  status public.leave_status not null default 'PENDING',
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint leave_request_dates check (end_date >= start_date)
);

create table public.leave_approvals (
  id uuid primary key default gen_random_uuid(),
  company_id uuid not null references public.companies(id) on delete cascade,
  leave_request_id uuid not null references public.leave_requests(id) on delete cascade,
  approver_id uuid not null references auth.users(id),
  decision public.leave_status not null,
  notes text,
  decided_at timestamptz not null default now()
);

create table public.company_holidays (
  id uuid primary key default gen_random_uuid(),
  company_id uuid not null references public.companies(id) on delete cascade,
  name text not null,
  holiday_date date not null,
  is_optional boolean not null default false,
  created_at timestamptz not null default now(),
  unique (company_id, holiday_date)
);

create table public.salary_structures (
  id uuid primary key default gen_random_uuid(),
  company_id uuid not null references public.companies(id) on delete cascade,
  employee_id uuid not null references public.employees(id) on delete cascade,
  base_amount_minor integer not null check (base_amount_minor >= 0),
  currency text not null default 'INR',
  effective_from date not null,
  effective_to date,
  is_locked boolean not null default false,
  created_at timestamptz not null default now()
);

create table public.salary_components (
  id uuid primary key default gen_random_uuid(),
  company_id uuid not null references public.companies(id) on delete cascade,
  salary_structure_id uuid not null references public.salary_structures(id) on delete cascade,
  name text not null,
  component_type text not null check (component_type in ('ALLOWANCE','DEDUCTION')),
  amount_minor integer not null default 0,
  percentage numeric(7,4),
  rules jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now()
);

create table public.payroll_periods (
  id uuid primary key default gen_random_uuid(),
  company_id uuid not null references public.companies(id) on delete cascade,
  period_start date not null,
  period_end date not null,
  status text not null default 'DRAFT',
  locked_at timestamptz,
  locked_by uuid references auth.users(id),
  created_at timestamptz not null default now(),
  constraint payroll_period_dates check (period_end >= period_start)
);

create table public.payroll_records (
  id uuid primary key default gen_random_uuid(),
  company_id uuid not null references public.companies(id) on delete cascade,
  payroll_period_id uuid not null references public.payroll_periods(id) on delete cascade,
  employee_id uuid not null references public.employees(id) on delete cascade,
  gross_amount_minor integer not null default 0,
  deductions_minor integer not null default 0,
  net_amount_minor integer not null default 0,
  overtime_amount_minor integer not null default 0,
  calculation_snapshot jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now()
);

create table public.payroll_adjustments (
  id uuid primary key default gen_random_uuid(),
  company_id uuid not null references public.companies(id) on delete cascade,
  payroll_record_id uuid not null references public.payroll_records(id) on delete cascade,
  adjustment_type text not null,
  amount_minor integer not null,
  reason text not null,
  requested_by uuid not null references auth.users(id),
  approved_by uuid references auth.users(id),
  approved_at timestamptz,
  created_at timestamptz not null default now()
);

create table public.payslips (
  id uuid primary key default gen_random_uuid(),
  company_id uuid not null references public.companies(id) on delete cascade,
  payroll_record_id uuid not null references public.payroll_records(id) on delete cascade,
  storage_path text,
  issued_at timestamptz,
  created_at timestamptz not null default now()
);

create table public.salary_payments (
  id uuid primary key default gen_random_uuid(),
  company_id uuid not null references public.companies(id) on delete cascade,
  payroll_record_id uuid not null references public.payroll_records(id) on delete cascade,
  amount_minor integer not null check (amount_minor >= 0),
  paid_at timestamptz,
  payment_reference text,
  recorded_by uuid references auth.users(id),
  created_at timestamptz not null default now()
);

create table public.notifications (
  id uuid primary key default gen_random_uuid(),
  company_id uuid references public.companies(id) on delete cascade,
  user_id uuid not null references auth.users(id) on delete cascade,
  title text not null,
  body text,
  is_read boolean not null default false,
  data jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now()
);

create table public.audit_logs (
  id uuid primary key default gen_random_uuid(),
  company_id uuid references public.companies(id),
  actor_id uuid references auth.users(id),
  action text not null,
  entity_type text not null,
  entity_id uuid,
  before_state jsonb,
  after_state jsonb,
  ip_address text,
  user_agent text,
  created_at timestamptz not null default now()
);

create table public.user_devices (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users(id) on delete cascade,
  device_id text not null,
  platform text,
  push_token text,
  last_seen_at timestamptz,
  created_at timestamptz not null default now(),
  unique (user_id, device_id)
);

create table public.company_settings (
  id uuid primary key default gen_random_uuid(),
  company_id uuid not null unique references public.companies(id) on delete cascade,
  logo_url text,
  brand_name text,
  brand_color text,
  login_tagline text,
  timezone text not null default 'Asia/Kolkata',
  remote_attendance_enabled boolean not null default false,
  white_label_enabled boolean not null default false,
  attendance_rules jsonb not null default '{}'::jsonb,
  biometric_consent_required boolean not null default true,
  biometric_retention_days integer,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create index companies_status_idx on public.companies(status);
create index company_applications_applicant_status_idx
  on public.company_applications(applicant_id, status);
create index company_members_company_user_idx
  on public.company_members(company_id, user_id) where is_active;
create index employees_company_status_idx
  on public.employees(company_id, employment_status);
create index attendance_records_company_employee_date_idx
  on public.attendance_records(company_id, employee_id, attendance_date);
create index attendance_events_company_sync_idx
  on public.attendance_events(company_id, sync_status);
create index leave_requests_company_status_idx
  on public.leave_requests(company_id, status);
create index payroll_periods_company_status_idx
  on public.payroll_periods(company_id, status);
create index audit_logs_company_created_idx
  on public.audit_logs(company_id, created_at desc);

create or replace function public.is_super_admin()
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select exists (
    select 1
    from public.platform_roles
    where user_id = auth.uid() and role = 'SUPER_ADMIN'
  );
$$;

create or replace function public.has_company_access(target_company_id uuid)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select public.is_super_admin() or exists (
    select 1
    from public.company_members
    where company_id = target_company_id
      and user_id = auth.uid()
      and is_active = true
  );
$$;

create or replace function public.has_company_role(target_company_id uuid, required_roles public.company_role[])
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select public.is_super_admin() or exists (
    select 1
    from public.company_members
    where company_id = target_company_id
      and user_id = auth.uid()
      and is_active = true
      and role = any(required_roles)
  );
$$;

create or replace function public.handle_new_user()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  insert into public.profiles (id, full_name, phone, avatar_url)
  values (
    new.id,
    coalesce(new.raw_user_meta_data ->> 'full_name', ''),
    new.raw_user_meta_data ->> 'phone',
    new.raw_user_meta_data ->> 'avatar_url'
  )
  on conflict (id) do nothing;
  return new;
end;
$$;

drop trigger if exists on_auth_user_created on auth.users;
create trigger on_auth_user_created
after insert on auth.users
for each row execute function public.handle_new_user();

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

  insert into public.company_applications (
    applicant_id, company_name, legal_name, email, phone, address, timezone
  ) values (
    auth.uid(), trim(p_company_name), nullif(trim(p_legal_name), ''),
    lower(trim(p_email)), nullif(trim(p_phone), ''),
    nullif(trim(p_address), ''), coalesce(nullif(trim(p_timezone), ''), 'Asia/Kolkata')
  )
  returning id into v_id;

  insert into public.audit_logs (actor_id, action, entity_type, entity_id, after_state)
  values (auth.uid(), 'SUBMIT_COMPANY_APPLICATION', 'company_application', v_id,
          jsonb_build_object('company_name', p_company_name, 'status', 'PENDING'));
  return v_id;
end;
$$;

create or replace function public.review_company_application(
  p_application_id uuid,
  p_decision public.application_status,
  p_review_notes text default null
)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  v_application public.company_applications%rowtype;
  v_company_id uuid;
  v_plan_id uuid;
  v_slug_base text;
  v_slug text;
begin
  if not public.is_super_admin() then
    raise exception 'Only a super admin may review company applications';
  end if;
  if p_decision not in ('APPROVED','REJECTED') then
    raise exception 'Decision must be APPROVED or REJECTED';
  end if;

  select * into v_application
  from public.company_applications
  where id = p_application_id
  for update;

  if not found then raise exception 'Application not found'; end if;
  if v_application.status <> 'PENDING' then
    raise exception 'Application has already been reviewed';
  end if;

  if p_decision = 'REJECTED' then
    update public.company_applications
    set status = 'REJECTED', review_notes = p_review_notes,
        reviewed_by = auth.uid(), reviewed_at = now()
    where id = p_application_id;
  else
    v_company_id := gen_random_uuid();
    v_slug_base := regexp_replace(lower(v_application.company_name), '[^a-z0-9]+', '-', 'g');
    v_slug_base := trim(both '-' from v_slug_base);
    v_slug := v_slug_base || '-' || substr(v_company_id::text, 1, 8);

    insert into public.companies (
      id, name, legal_name, slug, email, phone, address, timezone, status
    ) values (
      v_company_id,
      v_application.company_name,
      v_application.legal_name,
      v_slug,
      v_application.email,
      v_application.phone,
      v_application.address,
      v_application.timezone,
      'ACTIVE'
    );

    insert into public.company_members (company_id, user_id, role)
    values (v_company_id, v_application.applicant_id, 'COMPANY_ADMIN');

    insert into public.company_settings (company_id, brand_name, timezone)
    values (v_company_id, v_application.company_name, v_application.timezone);

    select id into v_plan_id
    from public.subscription_plans
    where is_active = true
    order by trial_days desc, created_at
    limit 1;

    if v_plan_id is not null then
      insert into public.subscriptions (
        company_id, plan_id, status, start_at, end_at, trial_end_at
      )
      select v_company_id, v_plan_id, 'TRIAL', now(),
             now() + make_interval(days => trial_days),
             now() + make_interval(days => trial_days)
      from public.subscription_plans where id = v_plan_id;
    end if;

    update public.company_applications
    set status = 'APPROVED', review_notes = p_review_notes,
        reviewed_by = auth.uid(), reviewed_at = now()
    where id = p_application_id;
  end if;

  insert into public.audit_logs (
    company_id, actor_id, action, entity_type, entity_id,
    before_state, after_state
  ) values (
    v_company_id, auth.uid(), 'REVIEW_COMPANY_APPLICATION',
    'company_application', p_application_id,
    jsonb_build_object('status', v_application.status),
    jsonb_build_object('status', p_decision, 'company_id', v_company_id)
  );

  return coalesce(v_company_id, p_application_id);
end;
$$;

alter table public.profiles enable row level security;
alter table public.platform_roles enable row level security;
alter table public.companies enable row level security;
alter table public.company_applications enable row level security;
alter table public.company_members enable row level security;
alter table public.company_branches enable row level security;
alter table public.departments enable row level security;
alter table public.designations enable row level security;
alter table public.employees enable row level security;
alter table public.subscription_plans enable row level security;
alter table public.subscriptions enable row level security;
alter table public.payments enable row level security;
alter table public.shifts enable row level security;
alter table public.employee_shifts enable row level security;
alter table public.attendance_records enable row level security;
alter table public.attendance_events enable row level security;
alter table public.attendance_breaks enable row level security;
alter table public.attendance_photos enable row level security;
alter table public.attendance_verifications enable row level security;
alter table public.geofences enable row level security;
alter table public.qr_tokens enable row level security;
alter table public.leave_types enable row level security;
alter table public.leave_balances enable row level security;
alter table public.leave_requests enable row level security;
alter table public.leave_approvals enable row level security;
alter table public.company_holidays enable row level security;
alter table public.salary_structures enable row level security;
alter table public.salary_components enable row level security;
alter table public.payroll_periods enable row level security;
alter table public.payroll_records enable row level security;
alter table public.payroll_adjustments enable row level security;
alter table public.payslips enable row level security;
alter table public.salary_payments enable row level security;
alter table public.notifications enable row level security;
alter table public.audit_logs enable row level security;
alter table public.user_devices enable row level security;
alter table public.company_settings enable row level security;

alter table public.profiles force row level security;
alter table public.platform_roles force row level security;
alter table public.companies force row level security;
alter table public.company_applications force row level security;
alter table public.company_members force row level security;
alter table public.company_branches force row level security;
alter table public.departments force row level security;
alter table public.designations force row level security;
alter table public.employees force row level security;
alter table public.subscription_plans force row level security;
alter table public.subscriptions force row level security;
alter table public.payments force row level security;
alter table public.shifts force row level security;
alter table public.employee_shifts force row level security;
alter table public.attendance_records force row level security;
alter table public.attendance_events force row level security;
alter table public.attendance_breaks force row level security;
alter table public.attendance_photos force row level security;
alter table public.attendance_verifications force row level security;
alter table public.geofences force row level security;
alter table public.qr_tokens force row level security;
alter table public.leave_types force row level security;
alter table public.leave_balances force row level security;
alter table public.leave_requests force row level security;
alter table public.leave_approvals force row level security;
alter table public.company_holidays force row level security;
alter table public.salary_structures force row level security;
alter table public.salary_components force row level security;
alter table public.payroll_periods force row level security;
alter table public.payroll_records force row level security;
alter table public.payroll_adjustments force row level security;
alter table public.payslips force row level security;
alter table public.salary_payments force row level security;
alter table public.notifications force row level security;
alter table public.audit_logs force row level security;
alter table public.user_devices force row level security;
alter table public.company_settings force row level security;

revoke all on public.platform_roles from anon, authenticated;
revoke insert, update, delete on public.companies from authenticated;

create policy profiles_select_own on public.profiles
for select to authenticated using (id = auth.uid() or public.is_super_admin());
create policy profiles_update_own on public.profiles
for update to authenticated using (id = auth.uid()) with check (id = auth.uid());

create policy platform_roles_select_own on public.platform_roles
for select to authenticated using (user_id = auth.uid() or public.is_super_admin());

create policy company_applications_select_owner_or_super_admin on public.company_applications
for select to authenticated using (
  applicant_id = auth.uid() or public.is_super_admin()
);
create policy company_applications_insert_owner on public.company_applications
for insert to authenticated with check (
  applicant_id = auth.uid()
  and status = 'PENDING'
  and reviewed_by is null
  and reviewed_at is null
);

create policy companies_select_members_or_super_admin on public.companies
for select to authenticated using (public.has_company_access(id));
create policy companies_update_super_admin on public.companies
for update to authenticated using (public.is_super_admin())
with check (public.is_super_admin());

create policy company_members_select on public.company_members
for select to authenticated using (
  user_id = auth.uid()
  or public.has_company_role(company_id, array['COMPANY_ADMIN']::public.company_role[])
  or public.is_super_admin()
);

create policy company_settings_select on public.company_settings
for select to authenticated using (public.has_company_access(company_id));
create policy company_settings_update_admin on public.company_settings
for update to authenticated using (
  public.has_company_role(company_id, array['COMPANY_ADMIN']::public.company_role[])
) with check (
  public.has_company_role(company_id, array['COMPANY_ADMIN']::public.company_role[])
);

create policy subscription_plans_select on public.subscription_plans
for select to authenticated using (is_active = true or public.is_super_admin());

create policy notifications_select_own on public.notifications
for select to authenticated using (
  user_id = auth.uid()
  or public.is_super_admin()
);
create policy notifications_update_own on public.notifications
for update to authenticated using (user_id = auth.uid())
with check (user_id = auth.uid());

create policy user_devices_select_own on public.user_devices
for select to authenticated using (user_id = auth.uid());
create policy user_devices_insert_own on public.user_devices
for insert to authenticated with check (user_id = auth.uid());
create policy user_devices_update_own on public.user_devices
for update to authenticated using (user_id = auth.uid())
with check (user_id = auth.uid());
create policy user_devices_delete_own on public.user_devices
for delete to authenticated using (user_id = auth.uid());

create policy audit_logs_select on public.audit_logs
for select to authenticated using (
  public.is_super_admin()
  or (company_id is not null and public.has_company_role(
    company_id, array['COMPANY_ADMIN']::public.company_role[]
  ))
);

do $$
declare
  tenant_table text;
begin
  foreach tenant_table in array array[
    'company_branches','departments','designations','employees',
    'subscriptions','payments','shifts','employee_shifts',
    'attendance_records','attendance_events','attendance_breaks',
    'attendance_photos','attendance_verifications','geofences','qr_tokens',
    'leave_types','leave_balances','leave_requests','leave_approvals',
    'company_holidays','salary_structures','salary_components',
    'payroll_periods','payroll_records','payroll_adjustments','payslips',
    'salary_payments'
  ]
  loop
    execute format(
      'create policy %I_select on public.%I for select to authenticated using (public.has_company_access(company_id))',
      tenant_table || '_select', tenant_table
    );
  end loop;
end;
$$;

do $$
declare
  admin_table text;
begin
  foreach admin_table in array array[
    'company_branches','departments','designations','employees',
    'shifts','employee_shifts','geofences','leave_types','leave_balances',
    'company_holidays','salary_structures','salary_components',
    'payroll_periods','payroll_records','payroll_adjustments','payslips',
    'salary_payments'
  ]
  loop
    execute format(
      'create policy %I_insert_admin on public.%I
       for insert to authenticated
       with check (public.has_company_role(company_id, array[''COMPANY_ADMIN'']::public.company_role[]))',
      admin_table || '_insert_admin', admin_table
    );
    execute format(
      'create policy %I_update_admin on public.%I
       for update to authenticated
       using (public.has_company_role(company_id, array[''COMPANY_ADMIN'']::public.company_role[]))
       with check (public.has_company_role(company_id, array[''COMPANY_ADMIN'']::public.company_role[]))',
      admin_table || '_update_admin', admin_table
    );
    execute format(
      'create policy %I_delete_admin on public.%I
       for delete to authenticated
       using (public.has_company_role(company_id, array[''COMPANY_ADMIN'']::public.company_role[]))',
      admin_table || '_delete_admin', admin_table
    );
  end loop;
end;
$$;

revoke all on table public.company_applications from anon;
revoke update, delete on table public.company_applications from authenticated;
