-- Master bootstrap bundle, part 1 of 2. Run before master_part2.sql.
-- Master bootstrap bundle assembled from supabase/migrations in filename order.
-- Use only once on a brand-new Supabase project; use Supabase CLI migrations for existing projects.
-- setup_initial_super_admin.sql is intentionally separate and must be run only after signup.

-- >>> BEGIN MIGRATION: 20261126000000_multi_tenant_foundation.sql
create extension if not exists pgcrypto;

create type public.company_status as enum ('PENDING','ACTIVE','SUSPENDED','REJECTED');
create type public.application_status as enum ('PENDING','APPROVED','REJECTED');
create type public.company_role as enum ('COMPANY_ADMIN','MANAGER','EMPLOYEE');
create type public.platform_role as enum ('SUPER_ADMIN');
create type public.subscription_status as enum ('TRIAL','ACTIVE','EXPIRED','SUSPENDED','CANCELLED');
create type public.subscription_pricing as enum ('PER_EMPLOYEE','FIXED');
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

-- <<< END MIGRATION: 20261126000000_multi_tenant_foundation.sql

-- >>> BEGIN MIGRATION: 20261126000100_auth_role_context.sql
create or replace function public.get_my_authorization_context()
returns jsonb
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  v_user_id uuid := auth.uid();
  v_is_super_admin boolean;
  v_memberships jsonb;
begin
  if v_user_id is null then
    return jsonb_build_object(
      'authenticated', false,
      'is_super_admin', false,
      'memberships', '[]'::jsonb
    );
  end if;

  v_is_super_admin := public.is_super_admin();

  select coalesce(jsonb_agg(jsonb_build_object(
    'company_id', cm.company_id,
    'role', cm.role,
    'is_active', cm.is_active,
    'company_name', c.name,
    'company_status', c.status,
    'timezone', c.timezone
  ) order by cm.joined_at), '[]'::jsonb)
  into v_memberships
  from public.company_members cm
  join public.companies c on c.id = cm.company_id
  where cm.user_id = v_user_id
    and cm.is_active = true;

  return jsonb_build_object(
    'authenticated', true,
    'is_super_admin', v_is_super_admin,
    'memberships', v_memberships
  );
end;
$$;

revoke all on function public.get_my_authorization_context() from public, anon;
grant execute on function public.get_my_authorization_context() to authenticated;

create or replace function public.update_my_profile(
  p_full_name text,
  p_phone text default null,
  p_avatar_url text default null
)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  v_user_id uuid := auth.uid();
begin
  if v_user_id is null then
    raise exception 'Authentication required';
  end if;
  if length(trim(p_full_name)) < 2 then
    raise exception 'Full name is required';
  end if;

  update public.profiles
  set full_name = trim(p_full_name),
      phone = nullif(trim(p_phone), ''),
      avatar_url = nullif(trim(p_avatar_url), ''),
      updated_at = now()
  where id = v_user_id;

  return v_user_id;
end;
$$;

revoke all on function public.update_my_profile(text, text, text) from public, anon;
grant execute on function public.update_my_profile(text, text, text) to authenticated;

-- <<< END MIGRATION: 20261126000100_auth_role_context.sql

-- >>> BEGIN MIGRATION: 20261126000200_company_application_hardening.sql
insert into public.subscription_plans (
  name, code, pricing_model, monthly_price_minor, currency,
  per_employee_price_minor, employee_limit, trial_days, is_active, features
)
values (
  'Platform Free Trial', 'FREE_TRIAL', 'FIXED', 0, 'INR',
  0, null, 14, true,
  jsonb_build_object('attendance', true, 'leaves', true, 'payroll', false)
)
on conflict (code) do update
set is_active = excluded.is_active,
    trial_days = excluded.trial_days,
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

-- <<< END MIGRATION: 20261126000200_company_application_hardening.sql

-- >>> BEGIN MIGRATION: 20261126000300_employee_organization_hardening.sql
create or replace function public.validate_employee_tenant_relations()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if new.branch_id is not null and not exists (
    select 1 from public.company_branches
    where id = new.branch_id and company_id = new.company_id
  ) then
    raise exception 'Branch must belong to the employee company';
  end if;
  if new.department_id is not null and not exists (
    select 1 from public.departments
    where id = new.department_id and company_id = new.company_id
  ) then
    raise exception 'Department must belong to the employee company';
  end if;
  if new.designation_id is not null and not exists (
    select 1 from public.designations
    where id = new.designation_id and company_id = new.company_id
  ) then
    raise exception 'Designation must belong to the employee company';
  end if;
  if length(trim(new.employee_code)) < 1 then
    raise exception 'Employee code is required';
  end if;
  if length(trim(new.full_name)) < 2 then
    raise exception 'Employee full name is required';
  end if;
  return new;
end;
$$;

drop trigger if exists employees_validate_tenant_relations on public.employees;
create trigger employees_validate_tenant_relations
before insert or update on public.employees
for each row execute function public.validate_employee_tenant_relations();

create or replace function public.validate_department_branch_tenant()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if new.branch_id is not null and not exists (
    select 1 from public.company_branches
    where id = new.branch_id and company_id = new.company_id
  ) then
    raise exception 'Department branch must belong to the department company';
  end if;
  return new;
end;
$$;

drop trigger if exists departments_validate_branch_tenant on public.departments;
create trigger departments_validate_branch_tenant
before insert or update on public.departments
for each row execute function public.validate_department_branch_tenant();

create index employees_company_name_idx on public.employees(company_id, full_name);
create index branches_company_name_idx on public.company_branches(company_id, name);
create index departments_company_name_idx on public.departments(company_id, name);
create index designations_company_name_idx on public.designations(company_id, name);

-- <<< END MIGRATION: 20261126000300_employee_organization_hardening.sql

-- >>> BEGIN MIGRATION: 20261126000400_secure_attendance_rpc.sql
create or replace function public.record_attendance_event(
  p_company_id uuid,
  p_event_type text,
  p_idempotency_key text,
  p_latitude double precision default null,
  p_longitude double precision default null,
  p_qr_token text default null
)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  v_employee public.employees%rowtype;
  v_record public.attendance_records%rowtype;
  v_event_id uuid;
  v_today date := (now() at time zone coalesce((
    select timezone from public.company_settings where company_id = p_company_id
  ), 'Asia/Kolkata'))::date;
  v_inside_geofence boolean := false;
  v_remote_allowed boolean := false;
  v_qr_valid boolean := false;
  v_attendance_status public.attendance_status;
begin
  if auth.uid() is null then raise exception 'Authentication required'; end if;
  if p_event_type not in ('CHECK_IN','CHECK_OUT','BREAK_START','BREAK_END') then
    raise exception 'Unsupported attendance event';
  end if;
  if p_idempotency_key is null or length(trim(p_idempotency_key)) < 16 then
    raise exception 'A valid idempotency key is required';
  end if;

  if not public.has_company_access(p_company_id) then
    raise exception 'No access to company';
  end if;

  select *
  into v_employee
  from public.employees
  where company_id = p_company_id
    and user_id = auth.uid()
  limit 1;

  if not found then raise exception 'No employee profile is linked to this account'; end if;

  select remote_attendance_enabled
  into v_remote_allowed
  from public.company_settings
  where company_id = p_company_id;

  if p_latitude is not null and p_longitude is not null then
    select exists (
      select 1
      from public.geofences g
      where g.company_id = p_company_id
        and g.is_active
        and 6371000 * 2 * asin(
          sqrt(
            sin(radians(p_latitude - g.latitude) / 2)^2 +
            cos(radians(g.latitude)) * cos(radians(p_latitude)) *
            sin(radians(p_longitude - g.longitude) / 2)^2
          )
        ) <= g.radius_meters
    ) into v_inside_geofence;
  end if;

  if p_qr_token is not null then
    select exists (
      select 1
      from public.qr_tokens
      where company_id = p_company_id
        and token_hash = encode(digest(trim(p_qr_token), 'sha256'), 'hex')
        and expires_at > now()
        and used_at is null
    ) into v_qr_valid;

    if v_qr_valid then
      update public.qr_tokens
      set used_at = now()
      where company_id = p_company_id
        and token_hash = encode(digest(trim(p_qr_token), 'sha256'), 'hex')
        and used_at is null;
    end if;
  end if;

  if p_event_type = 'CHECK_IN' or p_event_type = 'CHECK_OUT' then
    insert into public.attendance_records (
      company_id, employee_id, attendance_date, status,
      check_in_at, check_out_at,
      check_in_lat, check_in_lng, check_out_lat, check_out_lng,
      verified, verification_status, idempotency_key, sync_status
    )
    values (
      p_company_id, v_employee.id, v_today,
      'PRESENT',
      case when p_event_type = 'CHECK_IN' then now() else null end,
      case when p_event_type = 'CHECK_OUT' then now() else null end,
      case when p_event_type = 'CHECK_IN' then p_latitude else null end,
      case when p_event_type = 'CHECK_IN' then p_longitude else null end,
      case when p_event_type = 'CHECK_OUT' then p_latitude else null end,
      case when p_event_type = 'CHECK_OUT' then p_longitude else null end,
      false, 'UNAVAILABLE', p_idempotency_key, 'SYNCED'
    )
    on conflict (company_id, employee_id, attendance_date)
    do update set
      check_in_at = coalesce(attendance_records.check_in_at,
        case when p_event_type = 'CHECK_IN' then now() else null end),
      check_out_at = coalesce(attendance_records.check_out_at,
        case when p_event_type = 'CHECK_OUT' then now() else null end),
      check_in_lat = coalesce(attendance_records.check_in_lat,
        case when p_event_type = 'CHECK_IN' then p_latitude else null end),
      check_in_lng = coalesce(attendance_records.check_in_lng,
        case when p_event_type = 'CHECK_IN' then p_longitude else null end),
      check_out_lat = coalesce(attendance_records.check_out_lat,
        case when p_event_type = 'CHECK_OUT' then p_latitude else null end),
      check_out_lng = coalesce(attendance_records.check_out_lng,
        case when p_event_type = 'CHECK_OUT' then p_longitude else null end),
      sync_status = 'SYNCED',
      updated_at = now()
    returning * into v_record;
  else
    select *
    into v_record
    from public.attendance_records
    where company_id = p_company_id
      and employee_id = v_employee.id
      and attendance_date = v_today;
  end if;

  insert into public.attendance_events (
    company_id, employee_id, event_type, occurred_at,
    latitude, longitude, idempotency_key,
    payload, sync_status
  )
  values (
    p_company_id, v_employee.id, p_event_type, now(),
    p_latitude, p_longitude, p_idempotency_key,
    jsonb_build_object(
      'inside_geofence', v_inside_geofence,
      'remote_allowed', v_remote_allowed,
      'qr_valid', v_qr_valid
    ),
    'SYNCED'
  )
  on conflict (company_id, idempotency_key) do nothing
  returning id into v_event_id;

  if p_event_type = 'BREAK_START' and v_record.id is not null then
    insert into public.attendance_breaks (
      company_id, attendance_record_id, started_at
    ) values (p_company_id, v_record.id, now());
  elsif p_event_type = 'BREAK_END' and v_record.id is not null then
    update public.attendance_breaks
    set ended_at = now()
    where attendance_record_id = v_record.id
      and ended_at is null
      and id = (
        select id
        from public.attendance_breaks
        where attendance_record_id = v_record.id
          and ended_at is null
        order by started_at desc
        limit 1
      );
  end if;

  if v_event_id is null then
    select id into v_event_id
    from public.attendance_events
    where company_id = p_company_id and idempotency_key = p_idempotency_key;
  end if;
  return v_event_id;
end;
$$;

revoke all on function public.record_attendance_event(uuid, text, text, double precision, double precision, text) from public, anon;
grant execute on function public.record_attendance_event(uuid, text, text, double precision, double precision, text) to authenticated;

-- <<< END MIGRATION: 20261126000400_secure_attendance_rpc.sql

-- >>> BEGIN MIGRATION: 20261126000500_biometric_verification_hardening.sql
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values (
  'attendance-verifications',
  'attendance-verifications',
  false,
  5242880,
  array['image/jpeg', 'image/png', 'image/webp']
)
on conflict (id) do update
set public = false,
    file_size_limit = excluded.file_size_limit,
    allowed_mime_types = excluded.allowed_mime_types;

create or replace function public.record_attendance_biometric(
  p_company_id uuid,
  p_attendance_record_id uuid,
  p_storage_path text,
  p_consent boolean
)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  v_record public.attendance_records%rowtype;
  v_employee public.employees%rowtype;
  v_retention_days integer;
  v_photo_id uuid;
  v_verification_id uuid;
begin
  if auth.uid() is null then
    raise exception 'Authentication required';
  end if;
  if not p_consent then
    raise exception 'Explicit biometric consent is required';
  end if;
  if p_storage_path is null or length(trim(p_storage_path)) < 5 then
    raise exception 'A verification image is required';
  end if;
  if not public.has_company_access(p_company_id) then
    raise exception 'No access to company';
  end if;

  select *
  into v_record
  from public.attendance_records
  where id = p_attendance_record_id
    and company_id = p_company_id;
  if not found then
    raise exception 'Attendance record not found';
  end if;

  select *
  into v_employee
  from public.employees
  where id = v_record.employee_id
    and company_id = p_company_id
    and user_id = auth.uid();
  if not found then
    raise exception 'Cannot attach biometric verification to another employee';
  end if;

  select coalesce(biometric_retention_days, 30)
  into v_retention_days
  from public.company_settings
  where company_id = p_company_id;
  v_retention_days := greatest(coalesce(v_retention_days, 30), 1);

  insert into public.attendance_photos (
    company_id,
    attendance_record_id,
    storage_path,
    consent_at,
    retained_until
  )
  values (
    p_company_id,
    p_attendance_record_id,
    trim(p_storage_path),
    now(),
    now() + make_interval(days => v_retention_days)
  )
  returning id into v_photo_id;

  insert into public.attendance_verifications (
    company_id,
    attendance_record_id,
    provider,
    verification_status,
    confidence,
    liveness_verified,
    verified_at
  )
  values (
    p_company_id,
    p_attendance_record_id,
    null,
    'UNAVAILABLE',
    null,
    false,
    null
  )
  returning id into v_verification_id;

  update public.attendance_records
  set verified = false,
      verification_status = 'UNAVAILABLE',
      updated_at = now()
  where id = p_attendance_record_id;

  insert into public.audit_logs (
    company_id, actor_id, action, entity_type, entity_id,
    after_state
  ) values (
    p_company_id, auth.uid(), 'SUBMIT_BIOMETRIC_CONSENT',
    'attendance_record', p_attendance_record_id,
    jsonb_build_object(
      'photo_id', v_photo_id,
      'verification_id', v_verification_id,
      'verification_status', 'UNAVAILABLE',
      'retention_days', v_retention_days
    )
  );

  return v_verification_id;
end;
$$;

revoke all on function public.record_attendance_biometric(uuid, uuid, text, boolean) from public, anon;
grant execute on function public.record_attendance_biometric(uuid, uuid, text, boolean) to authenticated;

create policy attendance_verifications_owner_select on public.attendance_verifications
for select to authenticated using (
  exists (
    select 1
    from public.attendance_records ar
    join public.employees e on e.id = ar.employee_id
    where ar.id = attendance_verifications.attendance_record_id
      and ar.company_id = attendance_verifications.company_id
      and (
        e.user_id = auth.uid()
        or public.has_company_role(ar.company_id, array['COMPANY_ADMIN','MANAGER']::public.company_role[])
      )
  )
);

create policy attendance_photos_owner_select on public.attendance_photos
for select to authenticated using (
  exists (
    select 1
    from public.attendance_records ar
    join public.employees e on e.id = ar.employee_id
    where ar.id = attendance_photos.attendance_record_id
      and ar.company_id = attendance_photos.company_id
      and (
        e.user_id = auth.uid()
        or public.has_company_role(ar.company_id, array['COMPANY_ADMIN','MANAGER']::public.company_role[])
      )
  )
);

-- <<< END MIGRATION: 20261126000500_biometric_verification_hardening.sql

-- >>> BEGIN MIGRATION: 20261126000600_shift_leave_hardening.sql
create or replace function public.submit_leave_request(
  p_company_id uuid,
  p_leave_type_id uuid,
  p_start_date date,
  p_end_date date,
  p_reason text default null
)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  v_employee public.employees%rowtype;
  v_request_id uuid;
  v_days numeric;
  v_available numeric;
  v_year integer;
begin
  if auth.uid() is null then raise exception 'Authentication required'; end if;
  if p_end_date < p_start_date then raise exception 'End date cannot precede start date'; end if;
  if not public.has_company_access(p_company_id) then raise exception 'No access to company'; end if;

  select * into v_employee
  from public.employees
  where company_id = p_company_id and user_id = auth.uid()
  limit 1;
  if not found then raise exception 'No employee profile is linked to this account'; end if;

  if not exists (
    select 1 from public.leave_types
    where id = p_leave_type_id and company_id = p_company_id and is_active
  ) then raise exception 'Invalid leave type'; end if;

  v_days := p_end_date - p_start_date + 1;
  v_year := extract(year from p_start_date)::integer;

  select greatest(coalesce(opening_balance,0) + coalesce(accrued,0) - coalesce(used,0), 0)
  into v_available
  from public.leave_balances
  where company_id = p_company_id
    and employee_id = v_employee.id
    and leave_type_id = p_leave_type_id
    and year = v_year;
  v_available := coalesce(v_available, 0);

  insert into public.leave_requests (
    company_id, employee_id, leave_type_id, start_date, end_date, reason, status
  ) values (
    p_company_id, v_employee.id, p_leave_type_id, p_start_date, p_end_date,
    nullif(trim(p_reason), ''), 'PENDING'
  ) returning id into v_request_id;

  insert into public.audit_logs (
    company_id, actor_id, action, entity_type, entity_id, after_state
  ) values (
    p_company_id, auth.uid(), 'SUBMIT_LEAVE_REQUEST', 'leave_request', v_request_id,
    jsonb_build_object('days', v_days, 'available_balance', v_available, 'status', 'PENDING')
  );
  return v_request_id;
end;
$$;

create or replace function public.decide_leave_request(
  p_leave_request_id uuid,
  p_decision public.leave_status,
  p_notes text default null
)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  v_request public.leave_requests%rowtype;
  v_days numeric;
  v_year integer;
begin
  if auth.uid() is null then raise exception 'Authentication required'; end if;
  if p_decision not in ('APPROVED','REJECTED') then
    raise exception 'Decision must be APPROVED or REJECTED';
  end if;

  select * into v_request
  from public.leave_requests
  where id = p_leave_request_id
  for update;
  if not found then raise exception 'Leave request not found'; end if;
  if v_request.status <> 'PENDING' then raise exception 'Leave request already decided'; end if;
  if not public.has_company_role(
    v_request.company_id,
    array['COMPANY_ADMIN','MANAGER']::public.company_role[]
  ) then
    raise exception 'No permission to decide leave requests';
  end if;

  v_days := v_request.end_date - v_request.start_date + 1;
  v_year := extract(year from v_request.start_date)::integer;

  update public.leave_requests
  set status = p_decision, updated_at = now()
  where id = p_leave_request_id;

  insert into public.leave_approvals (
    company_id, leave_request_id, approver_id, decision, notes
  ) values (
    v_request.company_id, p_leave_request_id, auth.uid(), p_decision,
    nullif(trim(p_notes), '')
  );

  if p_decision = 'APPROVED' then
    insert into public.leave_balances (
      company_id, employee_id, leave_type_id, year, opening_balance, accrued, used
    ) values (
      v_request.company_id, v_request.employee_id, v_request.leave_type_id, v_year, 0, 0, v_days
    )
    on conflict (company_id, employee_id, leave_type_id, year)
    do update set used = public.leave_balances.used + v_days;
  end if;

  insert into public.audit_logs (
    company_id, actor_id, action, entity_type, entity_id, after_state
  ) values (
    v_request.company_id, auth.uid(), 'DECIDE_LEAVE_REQUEST', 'leave_request', p_leave_request_id,
    jsonb_build_object('status', p_decision, 'days', v_days)
  );
  return p_leave_request_id;
end;
$$;

revoke all on function public.submit_leave_request(uuid, uuid, date, date, text) from public, anon;
grant execute on function public.submit_leave_request(uuid, uuid, date, date, text) to authenticated;

revoke all on function public.decide_leave_request(uuid, public.leave_status, text) from public, anon;
grant execute on function public.decide_leave_request(uuid, public.leave_status, text) to authenticated;

create index leave_requests_employee_status_idx
on public.leave_requests(company_id, employee_id, status);

-- <<< END MIGRATION: 20261126000600_shift_leave_hardening.sql

-- >>> BEGIN MIGRATION: 20261126000700_payroll_hardening.sql
create or replace function public.create_payroll_period(
  p_company_id uuid,
  p_period_start date,
  p_period_end date
)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  v_period_id uuid;
begin
  if auth.uid() is null then raise exception 'Authentication required'; end if;
  if not public.has_company_role(p_company_id, array['COMPANY_ADMIN']::public.company_role[]) then
    raise exception 'Company admin permission required';
  end if;
  if p_period_end < p_period_start then
    raise exception 'Period end cannot precede period start';
  end if;
  if exists (
    select 1 from public.payroll_periods
    where company_id = p_company_id
      and period_start = p_period_start
      and period_end = p_period_end
  ) then
    raise exception 'Payroll period already exists';
  end if;

  insert into public.payroll_periods (
    company_id, period_start, period_end, status
  ) values (
    p_company_id, p_period_start, p_period_end, 'DRAFT'
  ) returning id into v_period_id;

  insert into public.audit_logs (
    company_id, actor_id, action, entity_type, entity_id, after_state
  ) values (
    p_company_id, auth.uid(), 'CREATE_PAYROLL_PERIOD', 'payroll_period', v_period_id,
    jsonb_build_object('period_start', p_period_start, 'period_end', p_period_end, 'status', 'DRAFT')
  );
  return v_period_id;
end;
$$;

create or replace function public.calculate_payroll(
  p_company_id uuid,
  p_payroll_period_id uuid
)
returns integer
language plpgsql
security definer
set search_path = public
as $$
declare
  v_period public.payroll_periods%rowtype;
  v_employee record;
  v_structure public.salary_structures%rowtype;
  v_present_days integer;
  v_working_days integer;
  v_allowances integer;
  v_deductions integer;
  v_gross integer;
  v_net integer;
  v_count integer := 0;
begin
  if auth.uid() is null then raise exception 'Authentication required'; end if;
  if not public.has_company_role(p_company_id, array['COMPANY_ADMIN']::public.company_role[]) then
    raise exception 'Company admin permission required';
  end if;

  select * into v_period
  from public.payroll_periods
  where id = p_payroll_period_id
    and company_id = p_company_id
  for update;
  if not found then raise exception 'Payroll period not found'; end if;
  if v_period.status = 'LOCKED' then raise exception 'Payroll period is locked'; end if;

  delete from public.payroll_records
  where company_id = p_company_id
    and payroll_period_id = p_payroll_period_id;

  for v_employee in
    select id, employee_code, full_name
    from public.employees
    where company_id = p_company_id
      and employment_status = 'ACTIVE'
  loop
    select * into v_structure
    from public.salary_structures
    where company_id = p_company_id
      and employee_id = v_employee.id
      and effective_from <= v_period.period_end
      and (effective_to is null or effective_to >= v_period.period_start)
    order by effective_from desc
    limit 1;

    if found then
      v_working_days := greatest(v_period.period_end - v_period.period_start + 1, 1);
      select count(*)
      into v_present_days
      from public.attendance_records
      where company_id = p_company_id
        and employee_id = v_employee.id
        and attendance_date between v_period.period_start and v_period.period_end
        and status in ('PRESENT','LATE','EARLY_DEPARTURE');

      select coalesce(sum(
        case component_type
          when 'ALLOWANCE' then
            case when percentage is not null
              then round(v_structure.base_amount_minor * percentage / 100)
              else amount_minor
            end
          else 0
        end
      ), 0)
      into v_allowances
      from public.salary_components
      where company_id = p_company_id
        and salary_structure_id = v_structure.id;

      select coalesce(sum(
        case component_type
          when 'DEDUCTION' then
            case when percentage is not null
              then round(v_structure.base_amount_minor * percentage / 100)
              else amount_minor
            end
          else 0
        end
      ), 0)
      into v_deductions
      from public.salary_components
      where company_id = p_company_id
        and salary_structure_id = v_structure.id;

      v_gross := round(v_structure.base_amount_minor * v_present_days::numeric / v_working_days::numeric)
        + v_allowances;
      v_net := greatest(v_gross - v_deductions, 0);

      insert into public.payroll_records (
        company_id, payroll_period_id, employee_id,
        gross_amount_minor, deductions_minor, net_amount_minor,
        overtime_amount_minor, calculation_snapshot
      ) values (
        p_company_id, p_payroll_period_id, v_employee.id,
        v_gross, v_deductions, v_net, 0,
        jsonb_build_object(
          'base_amount_minor', v_structure.base_amount_minor,
          'present_days', v_present_days,
          'calendar_working_days', v_working_days,
          'allowances_minor', v_allowances,
          'deductions_minor', v_deductions,
          'employee_code', v_employee.employee_code,
          'calculated_at', now()
        )
      );
      v_count := v_count + 1;
    end if;
  end loop;

  update public.payroll_periods
  set status = 'CALCULATED', updated_at = now()
  where id = p_payroll_period_id;

  insert into public.audit_logs (
    company_id, actor_id, action, entity_type, entity_id, after_state
  ) values (
    p_company_id, auth.uid(), 'CALCULATE_PAYROLL', 'payroll_period', p_payroll_period_id,
    jsonb_build_object('status', 'CALCULATED', 'record_count', v_count)
  );
  return v_count;
end;
$$;

create or replace function public.lock_payroll_period(
  p_company_id uuid,
  p_payroll_period_id uuid
)
returns boolean
language plpgsql
security definer
set search_path = public
as $$
begin
  if auth.uid() is null then raise exception 'Authentication required'; end if;
  if not public.has_company_role(p_company_id, array['COMPANY_ADMIN']::public.company_role[]) then
    raise exception 'Company admin permission required';
  end if;
  update public.payroll_periods
  set status = 'LOCKED', locked_at = now(), locked_by = auth.uid(), updated_at = now()
  where id = p_payroll_period_id
    and company_id = p_company_id
    and status in ('CALCULATED','DRAFT');
  if not found then raise exception 'Payroll period cannot be locked'; end if;
  insert into public.audit_logs (
    company_id, actor_id, action, entity_type, entity_id, after_state
  ) values (
    p_company_id, auth.uid(), 'LOCK_PAYROLL_PERIOD', 'payroll_period', p_payroll_period_id,
    jsonb_build_object('status', 'LOCKED')
  );
  return true;
end;
$$;

revoke all on function public.create_payroll_period(uuid, date, date) from public, anon;
grant execute on function public.create_payroll_period(uuid, date, date) to authenticated;

revoke all on function public.calculate_payroll(uuid, uuid) from public, anon;
grant execute on function public.calculate_payroll(uuid, uuid) to authenticated;

revoke all on function public.lock_payroll_period(uuid, uuid) from public, anon;
grant execute on function public.lock_payroll_period(uuid, uuid) to authenticated;
alter table public.payroll_periods
add column if not exists updated_at timestamptz not null default now();


-- <<< END MIGRATION: 20261126000700_payroll_hardening.sql

-- >>> BEGIN MIGRATION: 20261126000800_subscription_white_label_hardening.sql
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

-- <<< END MIGRATION: 20261126000800_subscription_white_label_hardening.sql

-- >>> BEGIN MIGRATION: 20261127000000_phase12_security_remediation.sql
grant select on public.platform_roles to authenticated;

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
    execute format('drop policy if exists %I on public.%I', tenant_table || '_select', tenant_table);
  end loop;
end;
$$;

drop policy if exists attendance_photos_owner_select on public.attendance_photos;
drop policy if exists attendance_verifications_owner_select on public.attendance_verifications;
drop policy if exists subscriptions_select_members on public.subscriptions;
drop policy if exists payments_select_members on public.payments;

create policy company_branches_member_select on public.company_branches
for select to authenticated using (public.has_company_access(company_id));
create policy departments_member_select on public.departments
for select to authenticated using (public.has_company_access(company_id));
create policy designations_member_select on public.designations
for select to authenticated using (public.has_company_access(company_id));
create policy employees_scoped_select on public.employees
for select to authenticated using (
  public.has_company_access(company_id)
  and (
    user_id = auth.uid()
    or public.has_company_role(company_id, array['COMPANY_ADMIN','MANAGER']::public.company_role[])
  )
);
create policy shifts_member_select on public.shifts
for select to authenticated using (public.has_company_access(company_id));
create policy employee_shifts_scoped_select on public.employee_shifts
for select to authenticated using (
  public.has_company_access(company_id)
  and (
    exists (
      select 1 from public.employees e
      where e.id = employee_shifts.employee_id
        and e.company_id = employee_shifts.company_id
        and e.user_id = auth.uid()
    )
    or public.has_company_role(company_id, array['COMPANY_ADMIN','MANAGER']::public.company_role[])
  )
);
create policy attendance_records_scoped_select on public.attendance_records
for select to authenticated using (
  public.has_company_access(company_id)
  and (
    exists (
      select 1 from public.employees e
      where e.id = attendance_records.employee_id
        and e.company_id = attendance_records.company_id
        and e.user_id = auth.uid()
    )
    or public.has_company_role(company_id, array['COMPANY_ADMIN','MANAGER']::public.company_role[])
  )
);
create policy attendance_events_scoped_select on public.attendance_events
for select to authenticated using (
  public.has_company_access(company_id)
  and (
    exists (
      select 1 from public.employees e
      where e.id = attendance_events.employee_id
        and e.company_id = attendance_events.company_id
        and e.user_id = auth.uid()
    )
    or public.has_company_role(company_id, array['COMPANY_ADMIN','MANAGER']::public.company_role[])
  )
);
create policy attendance_breaks_scoped_select on public.attendance_breaks
for select to authenticated using (
  public.has_company_access(company_id)
  and (
    exists (
      select 1
      from public.attendance_records ar
      join public.employees e on e.id = ar.employee_id
      where ar.id = attendance_breaks.attendance_record_id
        and ar.company_id = attendance_breaks.company_id
        and e.user_id = auth.uid()
    )
    or public.has_company_role(company_id, array['COMPANY_ADMIN','MANAGER']::public.company_role[])
  )
);
create policy attendance_photos_scoped_select on public.attendance_photos
for select to authenticated using (
  public.has_company_access(company_id)
  and (
    exists (
      select 1
      from public.attendance_records ar
      join public.employees e on e.id = ar.employee_id
      where ar.id = attendance_photos.attendance_record_id
        and ar.company_id = attendance_photos.company_id
        and e.user_id = auth.uid()
    )
    or public.has_company_role(company_id, array['COMPANY_ADMIN']::public.company_role[])
  )
);
create policy attendance_verifications_scoped_select on public.attendance_verifications
for select to authenticated using (
  public.has_company_access(company_id)
  and (
    exists (
      select 1
      from public.attendance_records ar
      join public.employees e on e.id = ar.employee_id
      where ar.id = attendance_verifications.attendance_record_id
        and ar.company_id = attendance_verifications.company_id
        and e.user_id = auth.uid()
    )
    or public.has_company_role(company_id, array['COMPANY_ADMIN']::public.company_role[])
  )
);
create policy geofences_manager_select on public.geofences
for select to authenticated using (
  public.has_company_role(company_id, array['COMPANY_ADMIN','MANAGER']::public.company_role[])
);
create policy qr_tokens_admin_select on public.qr_tokens
for select to authenticated using (
  public.has_company_role(company_id, array['COMPANY_ADMIN']::public.company_role[])
);
create policy leave_types_member_select on public.leave_types
for select to authenticated using (public.has_company_access(company_id));
create policy leave_balances_scoped_select on public.leave_balances
for select to authenticated using (
  public.has_company_access(company_id)
  and (
    exists (
      select 1 from public.employees e
      where e.id = leave_balances.employee_id
        and e.company_id = leave_balances.company_id
        and e.user_id = auth.uid()
    )
    or public.has_company_role(company_id, array['COMPANY_ADMIN','MANAGER']::public.company_role[])
  )
);
create policy leave_requests_scoped_select on public.leave_requests
for select to authenticated using (
  public.has_company_access(company_id)
  and (
    exists (
      select 1 from public.employees e
      where e.id = leave_requests.employee_id
        and e.company_id = leave_requests.company_id
        and e.user_id = auth.uid()
    )
    or public.has_company_role(company_id, array['COMPANY_ADMIN','MANAGER']::public.company_role[])
  )
);
create policy leave_approvals_scoped_select on public.leave_approvals
for select to authenticated using (
  public.has_company_access(company_id)
  and (
    exists (
      select 1
      from public.leave_requests lr
      join public.employees e on e.id = lr.employee_id
      where lr.id = leave_approvals.leave_request_id
        and lr.company_id = leave_approvals.company_id
        and e.user_id = auth.uid()
    )
    or public.has_company_role(company_id, array['COMPANY_ADMIN','MANAGER']::public.company_role[])
  )
);
create policy company_holidays_member_select on public.company_holidays
for select to authenticated using (public.has_company_access(company_id));
create policy salary_structures_admin_select on public.salary_structures
for select to authenticated using (
  public.has_company_role(company_id, array['COMPANY_ADMIN']::public.company_role[])
);
create policy salary_components_admin_select on public.salary_components
for select to authenticated using (
  public.has_company_role(company_id, array['COMPANY_ADMIN']::public.company_role[])
);
create policy payroll_periods_admin_select on public.payroll_periods
for select to authenticated using (
  public.has_company_role(company_id, array['COMPANY_ADMIN']::public.company_role[])
);
create policy payroll_records_scoped_select on public.payroll_records
for select to authenticated using (
  public.has_company_access(company_id)
  and (
    exists (
      select 1 from public.employees e
      where e.id = payroll_records.employee_id
        and e.company_id = payroll_records.company_id
        and e.user_id = auth.uid()
    )
    or public.has_company_role(company_id, array['COMPANY_ADMIN']::public.company_role[])
  )
);
create policy payroll_adjustments_admin_select on public.payroll_adjustments
for select to authenticated using (
  public.has_company_role(company_id, array['COMPANY_ADMIN']::public.company_role[])
);
create policy payslips_scoped_select on public.payslips
for select to authenticated using (
  public.has_company_access(company_id)
  and (
    exists (
      select 1
      from public.payroll_records pr
      join public.employees e on e.id = pr.employee_id
      where pr.id = payslips.payroll_record_id
        and pr.company_id = payslips.company_id
        and e.user_id = auth.uid()
    )
    or public.has_company_role(company_id, array['COMPANY_ADMIN']::public.company_role[])
  )
);
create policy salary_payments_scoped_select on public.salary_payments
for select to authenticated using (
  public.has_company_access(company_id)
  and (
    exists (
      select 1
      from public.payroll_records pr
      join public.employees e on e.id = pr.employee_id
      where pr.id = salary_payments.payroll_record_id
        and pr.company_id = salary_payments.company_id
        and e.user_id = auth.uid()
    )
    or public.has_company_role(company_id, array['COMPANY_ADMIN']::public.company_role[])
  )
);
create policy subscriptions_admin_select on public.subscriptions
for select to authenticated using (
  public.has_company_role(company_id, array['COMPANY_ADMIN']::public.company_role[])
);
create policy payments_admin_select on public.payments
for select to authenticated using (
  public.has_company_role(company_id, array['COMPANY_ADMIN']::public.company_role[])
);

do $$
declare
  payroll_table text;
begin
  foreach payroll_table in array array[
    'payroll_periods','payroll_records','payroll_adjustments','payslips','salary_payments'
  ]
  loop
    execute format('drop policy if exists %I on public.%I', payroll_table || '_insert_admin', payroll_table);
    execute format('drop policy if exists %I on public.%I', payroll_table || '_update_admin', payroll_table);
    execute format('drop policy if exists %I on public.%I', payroll_table || '_delete_admin', payroll_table);
    execute format('revoke insert, update, delete on public.%I from authenticated', payroll_table);
  end loop;
end;
$$;

drop policy if exists attendance_verifications_upload_owner on storage.objects;
drop policy if exists attendance_verifications_insert_owner on storage.objects;
create policy attendance_verifications_insert_owner on storage.objects
for insert to authenticated with check (
  bucket_id = 'attendance-verifications'
  and name ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\.jpg$'
  and exists (
    select 1
    from public.attendance_records ar
    join public.employees e on e.id = ar.employee_id
    where ar.id::text = split_part(name, '/', 2)
      and ar.company_id::text = split_part(name, '/', 1)
      and e.company_id = ar.company_id
      and e.user_id = auth.uid()
      and public.has_company_access(ar.company_id)
  )
);

create or replace function public.validate_tenant_foreign_keys()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if tg_table_name = 'employee_shifts' then
    if not exists (select 1 from public.employees where id = new.employee_id and company_id = new.company_id)
       or not exists (select 1 from public.shifts where id = new.shift_id and company_id = new.company_id) then
      raise exception 'Employee and shift must belong to the same company';
    end if;
  elsif tg_table_name = 'attendance_records' or tg_table_name = 'attendance_events' then
    if not exists (select 1 from public.employees where id = new.employee_id and company_id = new.company_id) then
      raise exception 'Employee must belong to the attendance company';
    end if;
  elsif tg_table_name = 'attendance_breaks' or tg_table_name = 'attendance_photos'
        or tg_table_name = 'attendance_verifications' then
    if not exists (
      select 1 from public.attendance_records
      where id = new.attendance_record_id and company_id = new.company_id
    ) then
      raise exception 'Attendance record must belong to the same company';
    end if;
  elsif tg_table_name = 'leave_balances' then
    if not exists (select 1 from public.employees where id = new.employee_id and company_id = new.company_id)
       or not exists (select 1 from public.leave_types where id = new.leave_type_id and company_id = new.company_id) then
      raise exception 'Employee and leave type must belong to the same company';
    end if;
  elsif tg_table_name = 'leave_requests' then
    if not exists (select 1 from public.employees where id = new.employee_id and company_id = new.company_id)
       or not exists (select 1 from public.leave_types where id = new.leave_type_id and company_id = new.company_id) then
      raise exception 'Employee and leave type must belong to the same company';
    end if;
  elsif tg_table_name = 'leave_approvals' then
    if not exists (
      select 1 from public.leave_requests
      where id = new.leave_request_id and company_id = new.company_id
    ) then
      raise exception 'Leave request must belong to the same company';
    end if;
  elsif tg_table_name = 'salary_structures' then
    if not exists (select 1 from public.employees where id = new.employee_id and company_id = new.company_id) then
      raise exception 'Employee must belong to the salary company';
    end if;
  elsif tg_table_name = 'payments' then
    if new.subscription_id is not null and not exists (
      select 1 from public.subscriptions
      where id = new.subscription_id and company_id = new.company_id
    ) then
      raise exception 'Subscription must belong to the payment company';
    end if;
  elsif tg_table_name = 'salary_components' then
    if not exists (
      select 1 from public.salary_structures
      where id = new.salary_structure_id and company_id = new.company_id
    ) then
      raise exception 'Salary structure must belong to the same company';
    end if;
  elsif tg_table_name = 'payroll_records' then
    if not exists (select 1 from public.employees where id = new.employee_id and company_id = new.company_id)
       or not exists (select 1 from public.payroll_periods where id = new.payroll_period_id and company_id = new.company_id) then
      raise exception 'Employee and payroll period must belong to the same company';
    end if;
  elsif tg_table_name = 'payroll_adjustments' then
    if not exists (
      select 1 from public.payroll_records
      where id = new.payroll_record_id and company_id = new.company_id
    ) then
      raise exception 'Payroll record must belong to the same company';
    end if;
  elsif tg_table_name = 'payslips' or tg_table_name = 'salary_payments' then
    if not exists (
      select 1 from public.payroll_records
      where id = new.payroll_record_id and company_id = new.company_id
    ) then
      raise exception 'Payroll record must belong to the same company';
    end if;
  elsif tg_table_name = 'geofences' or tg_table_name = 'qr_tokens' then
    if new.branch_id is not null and not exists (
      select 1 from public.company_branches
      where id = new.branch_id and company_id = new.company_id
    ) then
      raise exception 'Branch must belong to the same company';
    end if;
  end if;
  return new;
end;
$$;

do $$
declare
  linked_table text;
begin
  foreach linked_table in array array[
    'employee_shifts','attendance_records','attendance_events',
    'attendance_breaks','attendance_photos','attendance_verifications',
    'leave_balances','leave_requests','leave_approvals',
    'salary_structures','payments','salary_components','payroll_records',
    'payroll_adjustments','payslips','salary_payments','geofences','qr_tokens'
  ]
  loop
    execute format('drop trigger if exists %I on public.%I', linked_table || '_validate_tenant_links', linked_table);
    execute format(
      'create trigger %I before insert or update on public.%I for each row execute function public.validate_tenant_foreign_keys()',
      linked_table || '_validate_tenant_links', linked_table
    );
  end loop;
end;
$$;

update public.attendance_photos
set retained_until = coalesce(retained_until, created_at + interval '30 days');
update public.attendance_photos
set retained_until = least(retained_until, created_at + interval '365 days');
alter table public.attendance_photos alter column retained_until set not null;
create index if not exists attendance_photos_retention_idx
on public.attendance_photos(retained_until);

create or replace function public.record_attendance_biometric(
  p_company_id uuid,
  p_attendance_record_id uuid,
  p_storage_path text,
  p_consent boolean
)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  v_record public.attendance_records%rowtype;
  v_employee public.employees%rowtype;
  v_retention_days integer;
  v_photo_id uuid;
  v_verification_id uuid;
begin
  if auth.uid() is null then raise exception 'Authentication required'; end if;
  if not p_consent then raise exception 'Explicit biometric consent is required'; end if;
  if p_storage_path is null or p_storage_path !~* (
    '^' || p_company_id::text || '/' || p_attendance_record_id::text ||
    '/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\.jpg$'
  ) then
    raise exception 'Verification image path is invalid';
  end if;
  if not public.has_company_access(p_company_id) then raise exception 'No access to company'; end if;

  select * into v_record
  from public.attendance_records
  where id = p_attendance_record_id and company_id = p_company_id;
  if not found then raise exception 'Attendance record not found'; end if;

  select * into v_employee
  from public.employees
  where id = v_record.employee_id and company_id = p_company_id and user_id = auth.uid();
  if not found then raise exception 'Cannot attach biometric verification to another employee'; end if;

  if not exists (
    select 1 from storage.objects
    where bucket_id = 'attendance-verifications' and name = p_storage_path
  ) then
    raise exception 'Verification image was not uploaded to the attendance record';
  end if;

  select biometric_retention_days into v_retention_days
  from public.company_settings where company_id = p_company_id;
  v_retention_days := least(greatest(coalesce(v_retention_days, 30), 1), 365);

  insert into public.attendance_photos (
    company_id, attendance_record_id, storage_path, consent_at, retained_until
  ) values (
    p_company_id, p_attendance_record_id, p_storage_path, now(),
    now() + make_interval(days => v_retention_days)
  ) returning id into v_photo_id;

  insert into public.attendance_verifications (
    company_id, attendance_record_id, provider, verification_status,
    confidence, liveness_verified, verified_at
  ) values (
    p_company_id, p_attendance_record_id, null, 'UNAVAILABLE', null, false, null
  ) returning id into v_verification_id;

  update public.attendance_records
  set verified = false, verification_status = 'UNAVAILABLE', updated_at = now()
  where id = p_attendance_record_id;

  insert into public.audit_logs (
    company_id, actor_id, action, entity_type, entity_id, after_state
  ) values (
    p_company_id, auth.uid(), 'SUBMIT_BIOMETRIC_CONSENT',
    'attendance_record', p_attendance_record_id,
    jsonb_build_object(
      'photo_id', v_photo_id,
      'verification_id', v_verification_id,
      'verification_status', 'UNAVAILABLE',
      'retention_days', v_retention_days
    )
  );
  return v_verification_id;
end;
$$;

revoke all on function public.record_attendance_biometric(uuid, uuid, text, boolean) from public, anon;
grant execute on function public.record_attendance_biometric(uuid, uuid, text, boolean) to authenticated;

create or replace function public.record_attendance_event(
  p_company_id uuid,
  p_event_type text,
  p_idempotency_key text,
  p_latitude double precision default null,
  p_longitude double precision default null,
  p_qr_token text default null
)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  v_employee public.employees%rowtype;
  v_record public.attendance_records%rowtype;
  v_event_id uuid;
  v_today date := (now() at time zone coalesce((
    select timezone from public.company_settings where company_id = p_company_id
  ), 'Asia/Kolkata'))::date;
  v_inside_geofence boolean := false;
  v_has_active_geofence boolean := false;
  v_remote_allowed boolean := false;
  v_qr_valid boolean := false;
  v_qr_token_id uuid;
  v_attendance_status public.attendance_status;
begin
  if auth.uid() is null then raise exception 'Authentication required'; end if;
  if p_event_type not in ('CHECK_IN','CHECK_OUT','BREAK_START','BREAK_END') then
    raise exception 'Unsupported attendance event';
  end if;
  if p_idempotency_key is null or length(trim(p_idempotency_key)) < 16 then
    raise exception 'A valid idempotency key is required';
  end if;
  if not public.has_company_access(p_company_id) then raise exception 'No access to company'; end if;

  select * into v_employee
  from public.employees
  where company_id = p_company_id and user_id = auth.uid()
  limit 1;
  if not found then raise exception 'No employee profile is linked to this account'; end if;

  select remote_attendance_enabled into v_remote_allowed
  from public.company_settings where company_id = p_company_id;

  select exists (
    select 1 from public.geofences
    where company_id = p_company_id and is_active
  ) into v_has_active_geofence;

  if p_latitude is not null and p_longitude is not null then
    select exists (
      select 1 from public.geofences g
      where g.company_id = p_company_id and g.is_active
        and 6371000 * 2 * asin(sqrt(
          sin(radians(p_latitude - g.latitude) / 2)^2 +
          cos(radians(g.latitude)) * cos(radians(p_latitude)) *
          sin(radians(p_longitude - g.longitude) / 2)^2
        )) <= g.radius_meters
    ) into v_inside_geofence;
  end if;

  if p_qr_token is not null and p_event_type in ('CHECK_IN','CHECK_OUT') then
    update public.qr_tokens set used_at = now()
    where company_id = p_company_id
      and token_hash = encode(digest(trim(p_qr_token), 'sha256'), 'hex')
      and expires_at > now()
      and used_at is null
    returning id into v_qr_token_id;
    v_qr_valid := found;
  end if;

  if p_qr_token is not null and p_event_type in ('CHECK_IN','CHECK_OUT') and not v_qr_valid then
    raise exception 'QR attendance token is invalid, expired, or already used';
  end if;

  if p_event_type in ('CHECK_IN','CHECK_OUT')
     and v_has_active_geofence
     and not v_remote_allowed
     and not v_inside_geofence
     and not v_qr_valid then
    raise exception 'Attendance requires an active geofence, a valid QR token, or remote attendance permission';
  end if;

  if p_event_type in ('CHECK_IN','CHECK_OUT') then
    insert into public.attendance_records (
      company_id, employee_id, attendance_date, status,
      check_in_at, check_out_at, check_in_lat, check_in_lng,
      check_out_lat, check_out_lng, verified, verification_status,
      idempotency_key, sync_status
    ) values (
      p_company_id, v_employee.id, v_today, 'PRESENT',
      case when p_event_type = 'CHECK_IN' then now() else null end,
      case when p_event_type = 'CHECK_OUT' then now() else null end,
      case when p_event_type = 'CHECK_IN' then p_latitude else null end,
      case when p_event_type = 'CHECK_IN' then p_longitude else null end,
      case when p_event_type = 'CHECK_OUT' then p_latitude else null end,
      case when p_event_type = 'CHECK_OUT' then p_longitude else null end,
      false, 'UNAVAILABLE', p_idempotency_key, 'SYNCED'
    )
    on conflict (company_id, employee_id, attendance_date)
    do update set
      check_in_at = coalesce(attendance_records.check_in_at,
        case when p_event_type = 'CHECK_IN' then now() else null end),
      check_out_at = coalesce(attendance_records.check_out_at,
        case when p_event_type = 'CHECK_OUT' then now() else null end),
      check_in_lat = coalesce(attendance_records.check_in_lat,
        case when p_event_type = 'CHECK_IN' then p_latitude else null end),
      check_in_lng = coalesce(attendance_records.check_in_lng,
        case when p_event_type = 'CHECK_IN' then p_longitude else null end),
      check_out_lat = coalesce(attendance_records.check_out_lat,
        case when p_event_type = 'CHECK_OUT' then p_latitude else null end),
      check_out_lng = coalesce(attendance_records.check_out_lng,
        case when p_event_type = 'CHECK_OUT' then p_longitude else null end),
      sync_status = 'SYNCED', updated_at = now()
    returning * into v_record;
  else
    select * into v_record from public.attendance_records
    where company_id = p_company_id
      and employee_id = v_employee.id
      and attendance_date = v_today;
  end if;

  insert into public.attendance_events (
    company_id, employee_id, event_type, occurred_at, latitude, longitude,
    idempotency_key, payload, sync_status
  ) values (
    p_company_id, v_employee.id, p_event_type, now(), p_latitude, p_longitude,
    p_idempotency_key,
    jsonb_build_object(
      'inside_geofence', v_inside_geofence,
      'remote_allowed', v_remote_allowed,
      'qr_valid', v_qr_valid
    ),
    'SYNCED'
  )
  on conflict (company_id, idempotency_key) do nothing
  returning id into v_event_id;

  if v_event_id is not null and p_event_type in ('BREAK_START','BREAK_END') and v_record.id is not null then
    perform 1 from public.attendance_records where id = v_record.id for update;
    if p_event_type = 'BREAK_START' then
      insert into public.attendance_breaks (
        company_id, attendance_record_id, started_at
      )
      select p_company_id, v_record.id, now()
      where not exists (
        select 1 from public.attendance_breaks
        where attendance_record_id = v_record.id and ended_at is null
      );
    else
      update public.attendance_breaks
      set ended_at = now()
      where attendance_record_id = v_record.id
        and ended_at is null
        and id = (
          select id from public.attendance_breaks
          where attendance_record_id = v_record.id and ended_at is null
          order by started_at desc limit 1
        );
    end if;
  end if;

  if v_event_id is null then
    select id into v_event_id from public.attendance_events
    where company_id = p_company_id and idempotency_key = p_idempotency_key;
  end if;
  return v_event_id;
end;
$$;

revoke all on function public.record_attendance_event(uuid, text, text, double precision, double precision, text) from public, anon;
grant execute on function public.record_attendance_event(uuid, text, text, double precision, double precision, text) to authenticated;

-- <<< END MIGRATION: 20261127000000_phase12_security_remediation.sql

-- >>> BEGIN MIGRATION: 20261128000000_employee_verified_email_link.sql
create or replace function public.link_employee_account()
returns text
language plpgsql
security definer
set search_path = public
as $$
declare
  v_user_id uuid := auth.uid();
  v_email text;
  v_email_confirmed boolean;
  v_match_count integer;
  v_employee_id uuid;
  v_company_id uuid;
  v_employee_user_id uuid;
  v_membership_active boolean;
  v_was_linked boolean := false;
begin
  if v_user_id is null then
    raise exception 'Authentication required';
  end if;

  select lower(btrim(email)), email_confirmed_at is not null
  into v_email, v_email_confirmed
  from auth.users
  where id = v_user_id;

  if v_email is null or not coalesce(v_email_confirmed, false) then
    return 'EMAIL_NOT_VERIFIED';
  end if;

  select count(*)
  into v_match_count
  from public.employees e
  join public.companies c on c.id = e.company_id
  where lower(btrim(e.email)) = v_email
    and e.employment_status = 'ACTIVE'
    and c.status = 'ACTIVE';

  if v_match_count = 0 then
    return 'NO_MATCH';
  end if;
  if v_match_count > 1 then
    raise exception 'Multiple active employee records use this email; ask the company admin to resolve them';
  end if;

  select e.id, e.company_id, e.user_id
  into v_employee_id, v_company_id, v_employee_user_id
  from public.employees e
  join public.companies c on c.id = e.company_id
  where lower(btrim(e.email)) = v_email
    and e.employment_status = 'ACTIVE'
    and c.status = 'ACTIVE'
  for update of e;

  if v_employee_user_id is not null and v_employee_user_id <> v_user_id then
    raise exception 'This employee record is already linked to another account';
  end if;

  if v_employee_user_id is null then
    update public.employees
    set user_id = v_user_id, updated_at = now()
    where id = v_employee_id and user_id is null;

    if not found then
      raise exception 'Employee account was linked concurrently; sign in again';
    end if;
    v_was_linked := true;
  end if;

  insert into public.company_members (company_id, user_id, role)
  values (v_company_id, v_user_id, 'EMPLOYEE')
  on conflict (company_id, user_id) do nothing;

  select is_active
  into v_membership_active
  from public.company_members
  where company_id = v_company_id and user_id = v_user_id;

  if not found or not v_membership_active then
    raise exception 'Company membership is inactive; contact the company admin';
  end if;

  if v_was_linked then
    return 'LINKED';
  end if;
  return 'ALREADY_LINKED';
end;
$$;

revoke all on function public.link_employee_account() from public, anon;
grant execute on function public.link_employee_account() to authenticated;

-- <<< END MIGRATION: 20261128000000_employee_verified_email_link.sql

-- >>> BEGIN MIGRATION: 20261128000100_admin_attendance_corrections.sql
create or replace function public.admin_correct_attendance(
  p_company_id uuid,
  p_employee_id uuid,
  p_attendance_date date,
  p_status public.attendance_status,
  p_check_in_at timestamptz,
  p_check_out_at timestamptz,
  p_reason text
)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  v_record public.attendance_records%rowtype;
  v_before_state jsonb;
  v_idempotency_key text;
  v_exists boolean;
begin
  if auth.uid() is null then
    raise exception 'Authentication required';
  end if;
  if not exists (
    select 1
    from public.company_members
    where company_id = p_company_id
      and user_id = auth.uid()
      and role = 'COMPANY_ADMIN'
      and is_active
  ) then
    raise exception 'Company admin permission required';
  end if;
  if p_reason is null or length(trim(p_reason)) < 5 or length(trim(p_reason)) > 500 then
    raise exception 'Correction reason must be between 5 and 500 characters';
  end if;
  if p_status not in (
    'PRESENT', 'ABSENT', 'HALF_DAY', 'LATE', 'EARLY_DEPARTURE', 'ON_LEAVE'
  ) then
    raise exception 'Unsupported attendance status for correction';
  end if;
  if p_check_out_at is not null and p_check_in_at is null then
    raise exception 'Check-in time is required when a check-out time is set';
  end if;
  if p_check_in_at is not null and p_check_out_at is not null
     and p_check_out_at <= p_check_in_at then
    raise exception 'Check-out time must be after check-in time';
  end if;
  if p_status in ('ABSENT', 'ON_LEAVE')
     and (p_check_in_at is not null or p_check_out_at is not null) then
    raise exception 'Absent or on-leave records cannot include check-in/out times';
  end if;
  if p_status in ('PRESENT', 'HALF_DAY', 'LATE', 'EARLY_DEPARTURE')
     and p_check_in_at is null then
    raise exception 'A check-in time is required for this attendance status';
  end if;

  perform 1
  from public.employees
  where id = p_employee_id and company_id = p_company_id
  for update;
  if not found then
    raise exception 'Employee does not belong to this company';
  end if;

  select *
  into v_record
  from public.attendance_records
  where company_id = p_company_id
    and employee_id = p_employee_id
    and attendance_date = p_attendance_date
  for update;
  v_exists := found;

  if v_exists then
    v_before_state := jsonb_build_object(
      'status', v_record.status,
      'check_in_at', v_record.check_in_at,
      'check_out_at', v_record.check_out_at,
      'attendance_date', v_record.attendance_date
    );
    update public.attendance_records
    set status = p_status,
        check_in_at = p_check_in_at,
        check_out_at = p_check_out_at,
        check_in_lat = null,
        check_in_lng = null,
        check_out_lat = null,
        check_out_lng = null,
        verified = false,
        verification_status = 'UNAVAILABLE',
        correction_requested = false,
        sync_status = 'SYNCED',
        updated_at = now()
    where id = v_record.id
    returning * into v_record;
  else
    v_idempotency_key := 'admin-correction-' || gen_random_uuid()::text;
    insert into public.attendance_records (
      company_id, employee_id, attendance_date, status,
      check_in_at, check_out_at, verified, verification_status,
      idempotency_key, sync_status, correction_requested
    ) values (
      p_company_id, p_employee_id, p_attendance_date, p_status,
      p_check_in_at, p_check_out_at, false, 'UNAVAILABLE',
      v_idempotency_key, 'SYNCED', false
    )
    returning * into v_record;
  end if;

  insert into public.audit_logs (
    company_id, actor_id, action, entity_type, entity_id,
    before_state, after_state
  ) values (
    p_company_id, auth.uid(), 'ADMIN_CORRECT_ATTENDANCE',
    'attendance_record', v_record.id, v_before_state,
    jsonb_build_object(
      'attendance_date', p_attendance_date,
      'status', p_status,
      'check_in_at', p_check_in_at,
      'check_out_at', p_check_out_at,
      'reason', trim(p_reason)
    )
  );

  return v_record.id;
end;
$$;

revoke all on function public.admin_correct_attendance(
  uuid, uuid, date, public.attendance_status, timestamptz, timestamptz, text
) from public, anon;
grant execute on function public.admin_correct_attendance(
  uuid, uuid, date, public.attendance_status, timestamptz, timestamptz, text
) to authenticated;

-- <<< END MIGRATION: 20261128000100_admin_attendance_corrections.sql

-- >>> BEGIN MIGRATION: 20261128000200_backfill_approved_company_admin_memberships.sql
with approved_applications as (
  select distinct on (application.id)
    application.applicant_id,
    (review_log.after_state ->> 'company_id')::uuid as company_id
  from public.company_applications application
  join public.audit_logs review_log
    on review_log.entity_type = 'company_application'
   and review_log.entity_id = application.id
   and review_log.action = 'REVIEW_COMPANY_APPLICATION'
  where application.status = 'APPROVED'
    and review_log.after_state ->> 'status' = 'APPROVED'
    and review_log.after_state ->> 'company_id' ~*
      '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
  order by application.id, review_log.created_at desc
)
insert into public.company_members (company_id, user_id, role)
select approved.company_id, approved.applicant_id, 'COMPANY_ADMIN'
from approved_applications approved
join public.companies company on company.id = approved.company_id
where not exists (
  select 1
  from public.company_members membership
  where membership.company_id = approved.company_id
    and membership.user_id = approved.applicant_id
)
on conflict (company_id, user_id) do nothing;

-- <<< END MIGRATION: 20261128000200_backfill_approved_company_admin_memberships.sql

-- >>> BEGIN MIGRATION: 20261128000300_authorization_table_grants.sql
revoke all on table public.profiles, public.company_members, public.companies from anon;
revoke insert, update, delete on table public.profiles, public.company_members, public.companies
  from authenticated;

grant select on table public.profiles, public.company_members, public.companies
  to authenticated;

-- <<< END MIGRATION: 20261128000300_authorization_table_grants.sql

-- >>> BEGIN MIGRATION: 20261128000400_employee_attendance_table_grants.sql
revoke all on table
  public.company_branches,
  public.departments,
  public.designations,
  public.employees,
  public.attendance_records,
  public.attendance_events
from anon;

revoke delete on table
  public.company_branches,
  public.departments,
  public.designations,
  public.employees
from authenticated;
revoke update on table public.employees, public.attendance_records, public.attendance_events
from authenticated;
revoke insert, delete on table public.attendance_records, public.attendance_events
from authenticated;

grant select, insert, update on table
  public.company_branches,
  public.departments,
  public.designations
to authenticated;
grant select, insert on table public.employees to authenticated;
grant select on table public.attendance_records, public.attendance_events
to authenticated;

-- <<< END MIGRATION: 20261128000400_employee_attendance_table_grants.sql

-- >>> BEGIN MIGRATION: 20261129000000_organization_record_management.sql
grant update on table public.employees to authenticated;
grant delete on table
  public.company_branches,
  public.departments,
  public.designations
to authenticated;

create or replace function public.delete_employee_if_unreferenced(
  p_company_id uuid,
  p_employee_id uuid
)
returns boolean
language plpgsql
security definer
set search_path = public
as $$
declare
  v_employee public.employees%rowtype;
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

  select * into v_employee
  from public.employees
  where id = p_employee_id and company_id = p_company_id
  for update;
  if not found then
    raise exception 'Employee not found';
  end if;

  if exists (select 1 from public.attendance_records where employee_id = p_employee_id)
    or exists (select 1 from public.attendance_events where employee_id = p_employee_id)
    or exists (select 1 from public.leave_requests where employee_id = p_employee_id)
    or exists (select 1 from public.leave_balances where employee_id = p_employee_id)
    or exists (select 1 from public.employee_shifts where employee_id = p_employee_id)
    or exists (select 1 from public.salary_structures where employee_id = p_employee_id)
    or exists (select 1 from public.payroll_records where employee_id = p_employee_id) then
    raise exception 'Employee has linked history and cannot be permanently deleted. Deactivate the employee instead.';
  end if;

  insert into public.audit_logs (
    company_id, actor_id, action, entity_type, entity_id, before_state
  ) values (
    p_company_id, auth.uid(), 'DELETE_EMPLOYEE', 'employee', p_employee_id,
    to_jsonb(v_employee)
  );

  update public.company_members
  set is_active = false
  where company_id = p_company_id
    and user_id = v_employee.user_id
    and role = 'EMPLOYEE';

  delete from public.employees
  where id = p_employee_id and company_id = p_company_id;

  return true;
end;
$$;

revoke all on function public.delete_employee_if_unreferenced(uuid, uuid) from public, anon;
grant execute on function public.delete_employee_if_unreferenced(uuid, uuid) to authenticated;

-- <<< END MIGRATION: 20261129000000_organization_record_management.sql

-- >>> BEGIN MIGRATION: 20261129000100_leave_shift_record_management.sql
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

-- <<< END MIGRATION: 20261129000100_leave_shift_record_management.sql

-- >>> BEGIN MIGRATION: 20261129000200_company_application_management.sql
create or replace function public.update_company_application(
  p_application_id uuid,
  p_company_name text,
  p_legal_name text,
  p_email text,
  p_phone text,
  p_address text,
  p_timezone text
)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  v_application public.company_applications%rowtype;
  v_after_state jsonb;
begin
  if auth.uid() is null then
    raise exception 'Authentication required';
  end if;
  select * into v_application
  from public.company_applications
  where id = p_application_id
  for update;
  if not found then
    raise exception 'Company application not found';
  end if;
  if v_application.status <> 'PENDING' then
    raise exception 'Only pending company applications can be edited';
  end if;
  if v_application.applicant_id <> auth.uid() and not public.is_super_admin() then
    raise exception 'No permission to edit this company application';
  end if;
  if length(trim(coalesce(p_company_name, ''))) < 2 then
    raise exception 'Company name is required';
  end if;
  if p_email !~* '^[^@\s]+@[^@\s]+\.[^@\s]+$' then
    raise exception 'Valid company email is required';
  end if;

  update public.company_applications
  set company_name = trim(p_company_name),
      legal_name = nullif(trim(p_legal_name), ''),
      email = lower(trim(p_email)),
      phone = nullif(trim(p_phone), ''),
      address = nullif(trim(p_address), ''),
      timezone = coalesce(nullif(trim(p_timezone), ''), 'Asia/Kolkata')
  where id = p_application_id
  returning to_jsonb(company_applications) into v_after_state;

  insert into public.audit_logs (
    actor_id, action, entity_type, entity_id, before_state, after_state
  ) values (
    auth.uid(), 'UPDATE_COMPANY_APPLICATION', 'company_application',
    p_application_id, to_jsonb(v_application), v_after_state
  );
  return p_application_id;
end;
$$;

create or replace function public.delete_company_application(p_application_id uuid)
returns boolean
language plpgsql
security definer
set search_path = public
as $$
declare
  v_application public.company_applications%rowtype;
begin
  if auth.uid() is null then
    raise exception 'Authentication required';
  end if;
  select * into v_application
  from public.company_applications
  where id = p_application_id
  for update;
  if not found then
    raise exception 'Company application not found';
  end if;
  if v_application.status <> 'PENDING' then
    raise exception 'Only pending company applications can be permanently deleted';
  end if;
  if v_application.applicant_id <> auth.uid() and not public.is_super_admin() then
    raise exception 'No permission to delete this company application';
  end if;

  insert into public.audit_logs (
    actor_id, action, entity_type, entity_id, before_state
  ) values (
    auth.uid(), 'DELETE_COMPANY_APPLICATION', 'company_application',
    p_application_id, to_jsonb(v_application)
  );
  delete from public.company_applications where id = p_application_id;
  return true;
end;
$$;

revoke all on function public.update_company_application(uuid, text, text, text, text, text, text) from public, anon;
grant execute on function public.update_company_application(uuid, text, text, text, text, text, text) to authenticated;
revoke all on function public.delete_company_application(uuid) from public, anon;
grant execute on function public.delete_company_application(uuid) to authenticated;

-- <<< END MIGRATION: 20261129000200_company_application_management.sql

-- >>> BEGIN MIGRATION: 20261129000300_payroll_record_management.sql
create or replace function public.save_salary_structure(
  p_company_id uuid,
  p_structure_id uuid,
  p_employee_id uuid,
  p_base_amount_minor integer,
  p_effective_from date,
  p_effective_to date
)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  v_structure public.salary_structures%rowtype;
  v_structure_id uuid;
begin
  if auth.uid() is null or not public.has_company_role(
    p_company_id, array['COMPANY_ADMIN']::public.company_role[]
  ) then
    raise exception 'Company admin permission required';
  end if;
  if p_base_amount_minor < 0 then
    raise exception 'Salary amount cannot be negative';
  end if;
  if p_effective_to is not null and p_effective_to < p_effective_from then
    raise exception 'Salary end date cannot precede its start date';
  end if;
  if not exists (
    select 1 from public.employees
    where id = p_employee_id and company_id = p_company_id
  ) then
    raise exception 'Employee does not belong to this company';
  end if;

  if p_structure_id is not null then
    select * into v_structure
    from public.salary_structures
    where id = p_structure_id and company_id = p_company_id
    for update;
    if not found then
      raise exception 'Salary structure not found';
    end if;
    if v_structure.is_locked then
      raise exception 'Locked salary structures cannot be edited';
    end if;
    if p_employee_id <> v_structure.employee_id then
      raise exception 'A salary structure cannot be reassigned to another employee';
    end if;
    if exists (
      select 1
      from public.payroll_records pr
      join public.payroll_periods pp on pp.id = pr.payroll_period_id
      where pr.company_id = p_company_id
        and pr.employee_id = v_structure.employee_id
        and pp.period_start <= coalesce(v_structure.effective_to, 'infinity'::date)
        and pp.period_end >= v_structure.effective_from
    ) then
      raise exception 'Salary structure is referenced by payroll history and cannot be changed';
    end if;

    update public.salary_structures
    set employee_id = p_employee_id,
        base_amount_minor = p_base_amount_minor,
        effective_from = p_effective_from,
        effective_to = p_effective_to
    where id = p_structure_id
    returning id into v_structure_id;
  else
    insert into public.salary_structures (
      company_id, employee_id, base_amount_minor, currency,
      effective_from, effective_to, is_locked
    ) values (
      p_company_id, p_employee_id, p_base_amount_minor, 'INR',
      p_effective_from, p_effective_to, false
    )
    returning id into v_structure_id;
  end if;

  insert into public.audit_logs (
    company_id, actor_id, action, entity_type, entity_id, before_state, after_state
  ) values (
    p_company_id, auth.uid(),
    case when p_structure_id is null then 'CREATE_SALARY_STRUCTURE' else 'UPDATE_SALARY_STRUCTURE' end,
    'salary_structure', v_structure_id,
    case when p_structure_id is null then null else to_jsonb(v_structure) end,
    jsonb_build_object(
      'employee_id', p_employee_id,
      'base_amount_minor', p_base_amount_minor,
      'effective_from', p_effective_from,
      'effective_to', p_effective_to
    )
  );
  return v_structure_id;
end;
$$;

create or replace function public.delete_salary_structure_if_unused(
  p_company_id uuid,
  p_structure_id uuid
)
returns boolean
language plpgsql
security definer
set search_path = public
as $$
declare
  v_structure public.salary_structures%rowtype;
begin
  if auth.uid() is null or not public.has_company_role(
    p_company_id, array['COMPANY_ADMIN']::public.company_role[]
  ) then
    raise exception 'Company admin permission required';
  end if;
  select * into v_structure
  from public.salary_structures
  where id = p_structure_id and company_id = p_company_id
  for update;
  if not found then
    raise exception 'Salary structure not found';
  end if;
  if v_structure.is_locked or exists (
    select 1
    from public.payroll_records pr
    join public.payroll_periods pp on pp.id = pr.payroll_period_id
    where pr.company_id = p_company_id
      and pr.employee_id = v_structure.employee_id
      and pp.period_start <= coalesce(v_structure.effective_to, 'infinity'::date)
      and pp.period_end >= v_structure.effective_from
  ) then
    raise exception 'Salary structure is locked or referenced by payroll history';
  end if;

  insert into public.audit_logs (
    company_id, actor_id, action, entity_type, entity_id, before_state
  ) values (
    p_company_id, auth.uid(), 'DELETE_SALARY_STRUCTURE',
    'salary_structure', p_structure_id, to_jsonb(v_structure)
  );
  delete from public.salary_structures
  where id = p_structure_id and company_id = p_company_id;
  return true;
end;
$$;

create or replace function public.correct_payroll_record(
  p_company_id uuid,
  p_payroll_record_id uuid,
  p_gross_amount_minor integer,
  p_deductions_minor integer,
  p_overtime_amount_minor integer,
  p_reason text
)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  v_record public.payroll_records%rowtype;
  v_period public.payroll_periods%rowtype;
  v_after_state jsonb;
  v_net bigint;
begin
  if auth.uid() is null or not public.has_company_role(
    p_company_id, array['COMPANY_ADMIN']::public.company_role[]
  ) then
    raise exception 'Company admin permission required';
  end if;
  if p_gross_amount_minor < 0 or p_deductions_minor < 0 or p_overtime_amount_minor < 0 then
    raise exception 'Payroll amounts cannot be negative';
  end if;
  if p_reason is null or length(trim(p_reason)) < 5 or length(trim(p_reason)) > 500 then
    raise exception 'Correction reason must be between 5 and 500 characters';
  end if;

  select * into v_record
  from public.payroll_records
  where id = p_payroll_record_id and company_id = p_company_id
  for update;
  if not found then
    raise exception 'Payroll record not found';
  end if;
  select * into v_period
  from public.payroll_periods
  where id = v_record.payroll_period_id and company_id = p_company_id
  for update;
  if v_period.status = 'LOCKED' then
    raise exception 'Locked payroll records cannot be edited';
  end if;
  if exists (
    select 1 from public.salary_payments where payroll_record_id = p_payroll_record_id
  ) or exists (
    select 1 from public.payslips
    where payroll_record_id = p_payroll_record_id and issued_at is not null
  ) then
    raise exception 'Payroll record has payment or issued payslip history and cannot be edited';
  end if;

  v_net := greatest(
    p_gross_amount_minor::bigint + p_overtime_amount_minor::bigint - p_deductions_minor::bigint,
    0
  );
  if v_net > 2147483647 then
    raise exception 'Net pay exceeds the supported amount';
  end if;

  update public.payroll_records
  set gross_amount_minor = p_gross_amount_minor,
      deductions_minor = p_deductions_minor,
      overtime_amount_minor = p_overtime_amount_minor,
      net_amount_minor = v_net::integer,
      calculation_snapshot = calculation_snapshot || jsonb_build_object(
        'manual_correction_reason', trim(p_reason),
        'manual_correction_at', now(),
        'manual_correction_by', auth.uid()
      )
  where id = p_payroll_record_id
  returning to_jsonb(payroll_records) into v_after_state;

  insert into public.audit_logs (
    company_id, actor_id, action, entity_type, entity_id, before_state, after_state
  ) values (
    p_company_id, auth.uid(), 'CORRECT_PAYROLL_RECORD', 'payroll_record',
    p_payroll_record_id, to_jsonb(v_record),
    v_after_state || jsonb_build_object('reason', trim(p_reason))
  );
  return p_payroll_record_id;
end;
$$;

create or replace function public.delete_payroll_period_if_empty(
  p_company_id uuid,
  p_payroll_period_id uuid
)
returns boolean
language plpgsql
security definer
set search_path = public
as $$
declare
  v_period public.payroll_periods%rowtype;
begin
  if auth.uid() is null or not public.has_company_role(
    p_company_id, array['COMPANY_ADMIN']::public.company_role[]
  ) then
    raise exception 'Company admin permission required';
  end if;
  select * into v_period
  from public.payroll_periods
  where id = p_payroll_period_id and company_id = p_company_id
  for update;
  if not found then
    raise exception 'Payroll period not found';
  end if;
  if v_period.status <> 'DRAFT' or exists (
    select 1 from public.payroll_records where payroll_period_id = p_payroll_period_id
  ) then
    raise exception 'Only empty draft payroll periods can be permanently deleted';
  end if;
  insert into public.audit_logs (
    company_id, actor_id, action, entity_type, entity_id, before_state
  ) values (
    p_company_id, auth.uid(), 'DELETE_EMPTY_PAYROLL_PERIOD',
    'payroll_period', p_payroll_period_id, to_jsonb(v_period)
  );
  delete from public.payroll_periods
  where id = p_payroll_period_id and company_id = p_company_id;
  return true;
end;
$$;

revoke all on function public.save_salary_structure(uuid, uuid, uuid, integer, date, date) from public, anon;
grant execute on function public.save_salary_structure(uuid, uuid, uuid, integer, date, date) to authenticated;
revoke all on function public.delete_salary_structure_if_unused(uuid, uuid) from public, anon;
grant execute on function public.delete_salary_structure_if_unused(uuid, uuid) to authenticated;
revoke all on function public.correct_payroll_record(uuid, uuid, integer, integer, integer, text) from public, anon;
grant execute on function public.correct_payroll_record(uuid, uuid, integer, integer, integer, text) to authenticated;
revoke all on function public.delete_payroll_period_if_empty(uuid, uuid) from public, anon;
grant execute on function public.delete_payroll_period_if_empty(uuid, uuid) to authenticated;

-- <<< END MIGRATION: 20261129000300_payroll_record_management.sql

-- >>> BEGIN MIGRATION: 20261129000400_subscription_plan_management.sql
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

-- <<< END MIGRATION: 20261129000400_subscription_plan_management.sql

-- >>> BEGIN MIGRATION: 20261129000500_qr_attendance_and_leave_permissions.sql
grant select, insert, update on table public.shifts to authenticated;
grant select, insert, update on table public.leave_types to authenticated;
grant select, insert, update, delete on table public.company_holidays to authenticated;

alter table public.qr_tokens
  add column if not exists use_count integer not null default 0,
  add column if not exists max_uses integer not null default 1;

alter table public.qr_tokens
  drop constraint if exists qr_tokens_use_limits_check;
alter table public.qr_tokens
  add constraint qr_tokens_use_limits_check
  check (use_count >= 0 and max_uses > 0 and use_count <= max_uses);

create or replace function public.count_attendance_qr_token_use()
returns trigger
language plpgsql
set search_path = public
as $$
begin
  -- The attendance RPC claims a token by setting used_at; keep it active until its use limit.
  if old.used_at is null and new.used_at is not null then
    new.use_count := old.use_count + 1;
    if new.use_count < new.max_uses then
      new.used_at := null;
    end if;
  end if;
  return new;
end;
$$;

drop trigger if exists qr_tokens_count_use on public.qr_tokens;
create trigger qr_tokens_count_use
before update of used_at on public.qr_tokens
for each row
execute function public.count_attendance_qr_token_use();

drop policy if exists shifts_admin_insert on public.shifts;
create policy shifts_admin_insert on public.shifts
for insert to authenticated
with check (public.has_company_role(company_id, array['COMPANY_ADMIN']::public.company_role[]));

drop policy if exists shifts_admin_update on public.shifts;
create policy shifts_admin_update on public.shifts
for update to authenticated
using (public.has_company_role(company_id, array['COMPANY_ADMIN']::public.company_role[]))
with check (public.has_company_role(company_id, array['COMPANY_ADMIN']::public.company_role[]));

drop policy if exists leave_types_admin_insert on public.leave_types;
create policy leave_types_admin_insert on public.leave_types
for insert to authenticated
with check (public.has_company_role(company_id, array['COMPANY_ADMIN']::public.company_role[]));

drop policy if exists leave_types_admin_update on public.leave_types;
create policy leave_types_admin_update on public.leave_types
for update to authenticated
using (public.has_company_role(company_id, array['COMPANY_ADMIN']::public.company_role[]))
with check (public.has_company_role(company_id, array['COMPANY_ADMIN']::public.company_role[]));

drop policy if exists company_holidays_admin_insert on public.company_holidays;
create policy company_holidays_admin_insert on public.company_holidays
for insert to authenticated
with check (public.has_company_role(company_id, array['COMPANY_ADMIN']::public.company_role[]));

drop policy if exists company_holidays_admin_update on public.company_holidays;
create policy company_holidays_admin_update on public.company_holidays
for update to authenticated
using (public.has_company_role(company_id, array['COMPANY_ADMIN']::public.company_role[]))
with check (public.has_company_role(company_id, array['COMPANY_ADMIN']::public.company_role[]));

drop policy if exists company_holidays_admin_delete on public.company_holidays;
create policy company_holidays_admin_delete on public.company_holidays
for delete to authenticated
using (public.has_company_role(company_id, array['COMPANY_ADMIN']::public.company_role[]));

create or replace function public.create_attendance_qr_token(
  p_company_id uuid,
  p_valid_for_seconds integer default 120,
  p_max_uses integer default 500
)
returns table (token text, expires_at timestamptz)
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  v_token text;
  v_expires_at timestamptz;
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
  if p_valid_for_seconds is null or p_valid_for_seconds not between 30 and 900 then
    raise exception 'QR token validity must be between 30 and 900 seconds';
  end if;
  if p_max_uses is null or p_max_uses not between 1 and 1000 then
    raise exception 'QR token usage limit must be between 1 and 1000';
  end if;

  v_token := encode(gen_random_bytes(32), 'hex');
  v_expires_at := now() + make_interval(secs => p_valid_for_seconds);

  insert into public.qr_tokens (company_id, token_hash, expires_at, max_uses)
  values (
    p_company_id,
    encode(digest(v_token, 'sha256'), 'hex'),
    v_expires_at,
    p_max_uses
  );

  insert into public.audit_logs (
    company_id, actor_id, action, entity_type, after_state
  ) values (
    p_company_id,
    auth.uid(),
    'CREATE_ATTENDANCE_QR_TOKEN',
    'qr_token',
    jsonb_build_object('expires_at', v_expires_at, 'max_uses', p_max_uses)
  );

  return query select v_token, v_expires_at;
end;
$$;

revoke all on function public.create_attendance_qr_token(uuid, integer, integer) from public, anon;
grant execute on function public.create_attendance_qr_token(uuid, integer, integer) to authenticated;

alter function public.record_attendance_event(uuid, text, text, double precision, double precision, text)
  set search_path = public, extensions;

notify pgrst, 'reload schema';

-- <<< END MIGRATION: 20261129000500_qr_attendance_and_leave_permissions.sql

-- >>> BEGIN MIGRATION: 20261129000600_qr_token_crypto_search_path.sql
alter function public.create_attendance_qr_token(uuid, integer, integer)
  set search_path = public, extensions;

alter function public.record_attendance_event(uuid, text, text, double precision, double precision, text)
  set search_path = public, extensions;

notify pgrst, 'reload schema';

-- <<< END MIGRATION: 20261129000600_qr_token_crypto_search_path.sql

-- >>> BEGIN MIGRATION: 20261129000700_employee_access_deactivation.sql
create or replace function public.set_employee_access_status(
  p_company_id uuid,
  p_employee_id uuid,
  p_is_active boolean
)
returns boolean
language plpgsql
security definer
set search_path = public
as $$
declare
  v_employee public.employees%rowtype;
  v_membership_role public.company_role;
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
  if p_is_active is null then
    raise exception 'Active status is required';
  end if;

  select * into v_employee
  from public.employees
  where id = p_employee_id and company_id = p_company_id
  for update;
  if not found then
    raise exception 'Employee not found';
  end if;
  select role into v_membership_role
  from public.company_members
  where company_id = p_company_id and user_id = v_employee.user_id;

  update public.employees
  set employment_status = case when p_is_active then 'ACTIVE' else 'INACTIVE' end,
      updated_at = now()
  where id = p_employee_id and company_id = p_company_id;

  if v_employee.user_id is not null then
    if p_is_active then
      insert into public.company_members (company_id, user_id, role, is_active)
      values (p_company_id, v_employee.user_id, 'EMPLOYEE', true)
      on conflict (company_id, user_id) do update
      set is_active = true
      where company_members.role = 'EMPLOYEE';
    else
      update public.company_members
      set is_active = false
      where company_id = p_company_id
        and user_id = v_employee.user_id
        and role = 'EMPLOYEE';
    end if;
  end if;

  insert into public.audit_logs (
    company_id, actor_id, action, entity_type, entity_id, before_state, after_state
  ) values (
    p_company_id,
    auth.uid(),
    case when p_is_active then 'REACTIVATE_EMPLOYEE_ACCESS' else 'DEACTIVATE_EMPLOYEE_ACCESS' end,
    'employee',
    p_employee_id,
    jsonb_build_object('employment_status', v_employee.employment_status),
    jsonb_build_object(
      'employment_status', case when p_is_active then 'ACTIVE' else 'INACTIVE' end,
      'company_membership_revoked',
      not p_is_active and coalesce(v_membership_role = 'EMPLOYEE', false)
    )
  );

  return true;
end;
$$;

revoke all on function public.set_employee_access_status(uuid, uuid, boolean) from public, anon;
grant execute on function public.set_employee_access_status(uuid, uuid, boolean) to authenticated;

-- <<< END MIGRATION: 20261129000700_employee_access_deactivation.sql

-- >>> BEGIN MIGRATION: 20261129000800_super_admin_company_creation.sql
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

-- <<< END MIGRATION: 20261129000800_super_admin_company_creation.sql

-- >>> BEGIN MIGRATION: 20261130000000_security_hardening.sql
alter table public.employees
  add column if not exists biometric_subject_id text;

alter table public.attendance_verifications
  add column if not exists provider_request_id text,
  add column if not exists provider_subject_id text,
  add column if not exists provider_model text;

alter table public.attendance_records
  drop constraint if exists attendance_records_check_times_check;
alter table public.attendance_records
  add constraint attendance_records_check_times_check
  check (
    (check_out_at is null or check_in_at is not null)
    and (check_out_at is null or check_in_at is null or check_out_at > check_in_at)
  );

create unique index if not exists company_applications_pending_unique_idx
  on public.company_applications(applicant_id, lower(btrim(company_name)))
  where status = 'PENDING';

create unique index if not exists employees_active_email_unique_idx
  on public.employees(company_id, lower(btrim(email)))
  where employment_status = 'ACTIVE' and email is not null;

alter table public.leave_balances
  drop constraint if exists leave_balances_non_negative_check;
alter table public.leave_balances
  add constraint leave_balances_non_negative_check
  check (used >= 0 and accrued >= 0 and opening_balance >= 0);

create index if not exists company_members_active_user_company_idx
  on public.company_members(user_id, company_id)
  where is_active;

create index if not exists employees_company_active_user_idx
  on public.employees(company_id, user_id)
  where employment_status = 'ACTIVE';

create index if not exists attendance_events_company_employee_occurred_idx
  on public.attendance_events(company_id, employee_id, occurred_at desc);

create index if not exists leave_requests_company_status_dates_idx
  on public.leave_requests(company_id, status, start_date, end_date);

create or replace function public.record_attendance_event(
  p_company_id uuid,
  p_event_type text,
  p_idempotency_key text,
  p_latitude double precision default null,
  p_longitude double precision default null,
  p_qr_token text default null
)
returns uuid
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  v_employee public.employees%rowtype;
  v_record public.attendance_records%rowtype;
  v_event_id uuid;
  v_existing_event public.attendance_events%rowtype;
  v_today date := (now() at time zone coalesce((
    select timezone from public.company_settings where company_id = p_company_id
  ), 'Asia/Kolkata'))::date;
  v_inside_geofence boolean := false;
  v_has_active_geofence boolean := false;
  v_remote_allowed boolean := false;
  v_qr_valid boolean := false;
  v_qr_token_id uuid;
begin
  if auth.uid() is null then
    raise exception 'Authentication required';
  end if;
  if p_event_type not in ('CHECK_IN','CHECK_OUT','BREAK_START','BREAK_END') then
    raise exception 'Unsupported attendance event';
  end if;
  if p_idempotency_key is null or char_length(trim(p_idempotency_key)) < 16 then
    raise exception 'A valid idempotency key is required';
  end if;
  if not public.has_company_access(p_company_id) then
    raise exception 'No access to company';
  end if;

  select *
  into v_employee
  from public.employees
  where company_id = p_company_id
    and user_id = auth.uid()
    and employment_status = 'ACTIVE'
  limit 1;
  if not found then
    raise exception 'No active employee profile is linked to this account';
  end if;

  select *
  into v_existing_event
  from public.attendance_events
  where company_id = p_company_id
    and idempotency_key = p_idempotency_key
  for update;
  if found then
    if v_existing_event.employee_id <> v_employee.id then
      raise exception 'Idempotency key belongs to another employee';
    end if;
    return v_existing_event.id;
  end if;

  select remote_attendance_enabled
  into v_remote_allowed
  from public.company_settings
  where company_id = p_company_id;
  v_remote_allowed := coalesce(v_remote_allowed, false);

  select exists (
    select 1
    from public.geofences
    where company_id = p_company_id and is_active
  ) into v_has_active_geofence;

  if p_latitude is not null and p_longitude is not null
     and p_latitude between -90 and 90
     and p_longitude between -180 and 180 then
    select exists (
      select 1
      from public.geofences g
      where g.company_id = p_company_id
        and g.is_active
        and 6371000 * 2 * asin(sqrt(
          sin(radians(p_latitude - g.latitude) / 2)^2 +
          cos(radians(g.latitude)) * cos(radians(p_latitude)) *
          sin(radians(p_longitude - g.longitude) / 2)^2
        )) <= g.radius_meters
    ) into v_inside_geofence;
  else
    v_inside_geofence := false;
  end if;

  if p_qr_token is not null and p_event_type in ('CHECK_IN','CHECK_OUT') then
    update public.qr_tokens
    set used_at = now()
    where company_id = p_company_id
      and token_hash = encode(digest(trim(p_qr_token), 'sha256'), 'hex')
      and expires_at > now()
      and used_at is null
    returning id into v_qr_token_id;
    v_qr_valid := found;
  end if;

  if p_qr_token is not null
     and p_event_type in ('CHECK_IN','CHECK_OUT')
     and not v_qr_valid then
    raise exception 'QR attendance token is invalid, expired, or already used';
  end if;

  if p_event_type in ('CHECK_IN','CHECK_OUT')
     and v_has_active_geofence
     and not v_remote_allowed
     and not v_inside_geofence
     and not v_qr_valid then
    raise exception 'Attendance requires an active geofence, a valid QR token, or remote attendance permission';
  end if;

  select *
  into v_record
  from public.attendance_records
  where company_id = p_company_id
    and employee_id = v_employee.id
    and attendance_date = v_today
  for update;

  if p_event_type = 'CHECK_IN' then
    if found and v_record.check_in_at is not null then
      raise exception 'Employee has already checked in today';
    end if;
    insert into public.attendance_records (
      company_id, employee_id, attendance_date, status,
      check_in_at, check_in_lat, check_in_lng,
      verified, verification_status, idempotency_key, sync_status
    ) values (
      p_company_id, v_employee.id, v_today, 'PRESENT', now(),
      p_latitude, p_longitude, false, 'UNAVAILABLE', p_idempotency_key, 'SYNCED'
    )
    on conflict (company_id, employee_id, attendance_date)
    do update set
      check_in_at = coalesce(attendance_records.check_in_at, now()),
      check_in_lat = coalesce(attendance_records.check_in_lat, p_latitude),
      check_in_lng = coalesce(attendance_records.check_in_lng, p_longitude),
      sync_status = 'SYNCED',
      updated_at = now()
    returning * into v_record;
  elsif p_event_type = 'CHECK_OUT' then
    if not found or v_record.check_in_at is null then
      raise exception 'Check-in is required before check-out';
    end if;
    if v_record.check_out_at is not null then
      raise exception 'Employee has already checked out today';
    end if;
    if exists (
      select 1 from public.attendance_breaks
      where attendance_record_id = v_record.id and ended_at is null
    ) then
      raise exception 'All breaks must be ended before check-out';
    end if;
    update public.attendance_records
    set check_out_at = now(),
        check_out_lat = p_latitude,
        check_out_lng = p_longitude,
        sync_status = 'SYNCED',
        updated_at = now()
    where id = v_record.id
    returning * into v_record;
  elsif p_event_type = 'BREAK_START' then
    if not found or v_record.check_in_at is null or v_record.check_out_at is not null then
      raise exception 'A valid active check-in is required before starting a break';
    end if;
  elsif p_event_type = 'BREAK_END' then
    if not found or v_record.check_in_at is null or v_record.check_out_at is not null then
      raise exception 'A valid active check-in is required before ending a break';
    end if;
  end if;

  insert into public.attendance_events (
    company_id, employee_id, event_type, occurred_at, latitude, longitude,
    idempotency_key, payload, sync_status
  ) values (
    p_company_id, v_employee.id, p_event_type, now(), p_latitude, p_longitude,
    p_idempotency_key,
    jsonb_build_object(
      'inside_geofence', v_inside_geofence,
      'remote_allowed', v_remote_allowed,
      'qr_valid', v_qr_valid
    ),
    'SYNCED'
  )
  returning id into v_event_id;

  if p_event_type = 'BREAK_START' then
    insert into public.attendance_breaks (company_id, attendance_record_id, started_at)
    select p_company_id, v_record.id, now()
    where not exists (
      select 1
      from public.attendance_breaks
      where attendance_record_id = v_record.id and ended_at is null
    );
  elsif p_event_type = 'BREAK_END' then
    update public.attendance_breaks
    set ended_at = now()
    where attendance_record_id = v_record.id
      and ended_at is null
      and id = (
        select id
        from public.attendance_breaks
        where attendance_record_id = v_record.id and ended_at is null
        order by started_at desc
        limit 1
      );
  end if;

  return v_event_id;
end;
$$;

revoke all on function public.record_attendance_event(uuid, text, text, double precision, double precision, text) from public, anon;
grant execute on function public.record_attendance_event(uuid, text, text, double precision, double precision, text) to authenticated;

create or replace function public.set_employee_access_status(
  p_company_id uuid,
  p_employee_id uuid,
  p_is_active boolean
)
returns boolean
language plpgsql
security definer
set search_path = public
as $$
declare
  v_employee public.employees%rowtype;
begin
  if auth.uid() is null then
    raise exception 'Authentication required';
  end if;
  if not public.has_company_role(p_company_id, array['COMPANY_ADMIN']::public.company_role[]) then
    raise exception 'Company admin permission required';
  end if;
  if p_is_active is null then
    raise exception 'Active status is required';
  end if;

  select * into v_employee
  from public.employees
  where id = p_employee_id and company_id = p_company_id
  for update;
  if not found then
    raise exception 'Employee not found';
  end if;

  update public.employees
  set employment_status = case when p_is_active then 'ACTIVE' else 'INACTIVE' end,
      updated_at = now()
  where id = p_employee_id and company_id = p_company_id;

  if v_employee.user_id is not null then
    if p_is_active then
      update public.company_members
      set is_active = true
      where company_id = p_company_id
        and user_id = v_employee.user_id
        and role = 'EMPLOYEE';
      if not found then
        insert into public.company_members (company_id, user_id, role, is_active)
        values (p_company_id, v_employee.user_id, 'EMPLOYEE', true)
        on conflict (company_id, user_id) do update
        set is_active = true
        where company_members.role = 'EMPLOYEE';
      end if;
    else
      update public.company_members
      set is_active = false
      where company_id = p_company_id
        and user_id = v_employee.user_id;
    end if;
  end if;

  insert into public.audit_logs (
    company_id, actor_id, action, entity_type, entity_id, before_state, after_state
  ) values (
    p_company_id, auth.uid(),
    case when p_is_active then 'REACTIVATE_EMPLOYEE_ACCESS' else 'DEACTIVATE_EMPLOYEE_ACCESS' end,
    'employee', p_employee_id,
    jsonb_build_object('employment_status', v_employee.employment_status),
    jsonb_build_object(
      'employment_status', case when p_is_active then 'ACTIVE' else 'INACTIVE' end,
      'all_company_memberships_revoked', not p_is_active
    )
  );
  return true;
end;
$$;

revoke all on function public.set_employee_access_status(uuid, uuid, boolean) from public, anon;
grant execute on function public.set_employee_access_status(uuid, uuid, boolean) to authenticated;

create or replace function public.record_attendance_biometric(
  p_company_id uuid,
  p_attendance_record_id uuid,
  p_storage_path text,
  p_consent boolean
)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  v_record public.attendance_records%rowtype;
  v_employee public.employees%rowtype;
  v_retention_days integer;
  v_photo_id uuid;
  v_verification_id uuid;
begin
  if auth.uid() is null then
    raise exception 'Authentication required';
  end if;
  if not p_consent then
    raise exception 'Explicit biometric consent is required';
  end if;
  if p_storage_path is null or p_storage_path !~* (
    '^' || p_company_id::text || '/' || p_attendance_record_id::text ||
    '/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\.jpg$'
  ) then
    raise exception 'Verification image path is invalid';
  end if;
  if not public.has_company_access(p_company_id) then
    raise exception 'No access to company';
  end if;

  select * into v_record
  from public.attendance_records
  where id = p_attendance_record_id and company_id = p_company_id;
  if not found then
    raise exception 'Attendance record not found';
  end if;

  select * into v_employee
  from public.employees
  where id = v_record.employee_id
    and company_id = p_company_id
    and user_id = auth.uid()
    and employment_status = 'ACTIVE';
  if not found then
    raise exception 'Cannot attach biometric verification to another or inactive employee';
  end if;
  if v_employee.biometric_subject_id is null or char_length(trim(v_employee.biometric_subject_id)) < 8 then
    raise exception 'Employee biometric enrollment is required';
  end if;

  if not exists (
    select 1
    from storage.objects
    where bucket_id = 'attendance-verifications'
      and name = p_storage_path
  ) then
    raise exception 'Verification image was not uploaded to the attendance record';
  end if;

  select biometric_retention_days
  into v_retention_days
  from public.company_settings
  where company_id = p_company_id;
  v_retention_days := least(greatest(coalesce(v_retention_days, 30), 1), 365);

  insert into public.attendance_photos (
    company_id, attendance_record_id, storage_path, consent_at, retained_until
  ) values (
    p_company_id, p_attendance_record_id, p_storage_path, now(),
    now() + make_interval(days => v_retention_days)
  ) returning id into v_photo_id;

  insert into public.attendance_verifications (
    company_id, attendance_record_id, provider, verification_status,
    confidence, liveness_verified, verified_at,
    provider_subject_id
  ) values (
    p_company_id, p_attendance_record_id, null, 'UNAVAILABLE',
    null, false, null, v_employee.biometric_subject_id
  ) returning id into v_verification_id;

  update public.attendance_records
  set verified = false,
      verification_status = 'UNAVAILABLE',
      updated_at = now()
  where id = p_attendance_record_id;

  insert into public.audit_logs (
    company_id, actor_id, action, entity_type, entity_id, after_state
  ) values (
    p_company_id, auth.uid(), 'SUBMIT_BIOMETRIC_CONSENT',
    'attendance_record', p_attendance_record_id,
    jsonb_build_object(
      'photo_id', v_photo_id,
      'verification_id', v_verification_id,
      'verification_status', 'UNAVAILABLE',
      'retention_days', v_retention_days
    )
  );
  return v_verification_id;
end;
$$;

revoke all on function public.record_attendance_biometric(uuid, uuid, text, boolean) from public, anon;
grant execute on function public.record_attendance_biometric(uuid, uuid, text, boolean) to authenticated;

revoke execute on function public.is_super_admin() from public, anon;
revoke execute on function public.has_company_access(uuid) from public, anon;
revoke execute on function public.has_company_role(uuid, public.company_role[]) from public, anon;
grant execute on function public.is_super_admin() to authenticated;
grant execute on function public.has_company_access(uuid) to authenticated;
grant execute on function public.has_company_role(uuid, public.company_role[]) to authenticated;

-- <<< END MIGRATION: 20261130000000_security_hardening.sql

