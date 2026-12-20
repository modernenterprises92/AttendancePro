create unique index if not exists employees_id_company_unique_idx
  on public.employees(id, company_id);

create unique index if not exists qr_tokens_id_company_unique_idx
  on public.qr_tokens(id, company_id);

create unique index if not exists attendance_records_id_company_unique_idx
  on public.attendance_records(id, company_id);

create table public.attendance_attempts (
  id uuid primary key default gen_random_uuid(),
  company_id uuid not null references public.companies(id) on delete cascade,
  employee_id uuid not null,
  user_id uuid not null references auth.users(id) on delete cascade,
  event_type text not null check (event_type in ('CHECK_IN', 'CHECK_OUT')),
  idempotency_key text not null,
  qr_token_id uuid,
  latitude double precision,
  longitude double precision,
  state text not null default 'STARTED'
    check (state in ('STARTED', 'VERIFYING', 'VERIFIED', 'REJECTED', 'FINALIZED', 'EXPIRED')),
  created_at timestamptz not null default now(),
  expires_at timestamptz not null,
  verified_at timestamptz,
  finalized_at timestamptz,
  unique (company_id, idempotency_key),
  unique (id, company_id),
  constraint attendance_attempts_employee_company_fkey
    foreign key (employee_id, company_id)
    references public.employees(id, company_id) on delete cascade,
  constraint attendance_attempts_qr_company_fkey
    foreign key (qr_token_id, company_id)
    references public.qr_tokens(id, company_id) on delete restrict,
  constraint attendance_attempts_gps_check check (
    (latitude is null and longitude is null)
    or (
      latitude between -90 and 90
      and longitude between -180 and 180
    )
  ),
  constraint attendance_attempts_expiry_check check (expires_at > created_at),
  constraint attendance_attempts_finalized_state_check check (
    (state = 'FINALIZED') = (finalized_at is not null)
  )
);

create index attendance_attempts_employee_created_idx
  on public.attendance_attempts(company_id, employee_id, created_at desc);
create index attendance_attempts_expiry_idx
  on public.attendance_attempts(state, expires_at)
  where state in ('STARTED', 'VERIFYING', 'VERIFIED');

alter table public.attendance_photos
  add column employee_id uuid,
  add column attendance_attempt_id uuid;

update public.attendance_photos photo
set employee_id = record.employee_id
from public.attendance_records record
where record.id = photo.attendance_record_id
  and record.company_id = photo.company_id;

alter table public.attendance_photos
  alter column attendance_record_id drop not null,
  alter column employee_id set not null,
  add constraint attendance_photos_employee_company_fkey
    foreign key (employee_id, company_id)
    references public.employees(id, company_id) on delete cascade,
  add constraint attendance_photos_attempt_company_fkey
    foreign key (attendance_attempt_id, company_id)
    references public.attendance_attempts(id, company_id) on delete restrict,
  add constraint attendance_photos_record_company_fkey
    foreign key (attendance_record_id, company_id)
    references public.attendance_records(id, company_id) on delete cascade,
  add constraint attendance_photos_record_or_attempt_check
    check (attendance_record_id is not null or attendance_attempt_id is not null);

create unique index attendance_photos_attempt_unique_idx
  on public.attendance_photos(attendance_attempt_id)
  where attendance_attempt_id is not null;

alter table public.attendance_verifications
  add column employee_id uuid,
  add column attendance_attempt_id uuid,
  add column identity_verified boolean,
  add column minimum_confidence_used numeric,
  add column challenge_id text;

update public.attendance_verifications verification
set employee_id = record.employee_id
from public.attendance_records record
where record.id = verification.attendance_record_id
  and record.company_id = verification.company_id;

alter table public.attendance_verifications
  alter column attendance_record_id drop not null,
  alter column employee_id set not null,
  add constraint attendance_verifications_employee_company_fkey
    foreign key (employee_id, company_id)
    references public.employees(id, company_id) on delete cascade,
  add constraint attendance_verifications_attempt_company_fkey
    foreign key (attendance_attempt_id, company_id)
    references public.attendance_attempts(id, company_id) on delete restrict,
  add constraint attendance_verifications_record_company_fkey
    foreign key (attendance_record_id, company_id)
    references public.attendance_records(id, company_id) on delete cascade,
  add constraint attendance_verifications_record_or_attempt_check
    check (attendance_record_id is not null or attendance_attempt_id is not null),
  add constraint attendance_verifications_confidence_check
    check (confidence is null or confidence between 0 and 1),
  add constraint attendance_verifications_minimum_confidence_check
    check (minimum_confidence_used is null or minimum_confidence_used between 0 and 1);

alter table public.attendance_verifications
  drop constraint if exists attendance_verifications_photo_id_fkey;
alter table public.attendance_verifications
  add constraint attendance_verifications_photo_id_fkey
    foreign key (photo_id) references public.attendance_photos(id) on delete set null;

create unique index attendance_verifications_attempt_unique_idx
  on public.attendance_verifications(attendance_attempt_id)
  where attendance_attempt_id is not null;

alter table public.attendance_events
  add column attendance_attempt_id uuid,
  add column verification_id uuid,
  add constraint attendance_events_attempt_company_fkey
    foreign key (attendance_attempt_id, company_id)
    references public.attendance_attempts(id, company_id) on delete restrict,
  add constraint attendance_events_verification_fkey
    foreign key (verification_id) references public.attendance_verifications(id) on delete restrict,
  add constraint attendance_events_attempt_verification_check
    check ((attendance_attempt_id is null) = (verification_id is null));

create unique index attendance_events_attempt_unique_idx
  on public.attendance_events(attendance_attempt_id)
  where attendance_attempt_id is not null;

create or replace function public.validate_attendance_evidence_tenant()
returns trigger
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_new jsonb;
  v_record_employee_id uuid;
  v_attempt_employee_id uuid;
  v_attempt_user_id uuid;
  v_photo record;
  v_company_id uuid;
  v_employee_id uuid;
  v_record_id uuid;
  v_attempt_id uuid;
  v_photo_id uuid;
begin
  v_new := to_jsonb(new);
  v_company_id := nullif(v_new->>'company_id', '')::uuid;
  v_employee_id := nullif(v_new->>'employee_id', '')::uuid;
  v_record_id := nullif(v_new->>'attendance_record_id', '')::uuid;
  v_attempt_id := nullif(v_new->>'attendance_attempt_id', '')::uuid;
  v_photo_id := nullif(v_new->>'photo_id', '')::uuid;

  if v_record_id is not null then
    select employee_id into v_record_employee_id
    from public.attendance_records
    where id = v_record_id
      and company_id = v_company_id;
    if not found or v_record_employee_id <> v_employee_id then
      raise exception 'Attendance evidence record does not match its company and employee';
    end if;
  end if;

  if v_attempt_id is not null then
    select employee_id, user_id
    into v_attempt_employee_id, v_attempt_user_id
    from public.attendance_attempts
    where id = v_attempt_id
      and company_id = v_company_id;
    if not found or v_attempt_employee_id <> v_employee_id then
      raise exception 'Attendance evidence attempt does not match its company and employee';
    end if;
  end if;

  if tg_table_name = 'attendance_verifications' and v_photo_id is not null then
    select company_id, employee_id, attendance_record_id, attendance_attempt_id
    into v_photo
    from public.attendance_photos
    where id = v_photo_id;
    if not found
       or v_photo.company_id <> v_company_id
       or v_photo.employee_id <> v_employee_id
       or v_photo.attendance_attempt_id is distinct from v_attempt_id
       or (v_record_id is not null
           and v_photo.attendance_record_id is distinct from v_record_id) then
      raise exception 'Verification photo does not match its attendance evidence';
    end if;
  end if;
  return new;
end;
$$;

create trigger attendance_photos_validate_tenant
before insert or update on public.attendance_photos
for each row execute function public.validate_attendance_evidence_tenant();

create trigger attendance_verifications_validate_tenant
before insert or update on public.attendance_verifications
for each row execute function public.validate_attendance_evidence_tenant();

create or replace function public.enforce_attempt_attendance_event()
returns trigger
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_attempt public.attendance_attempts%rowtype;
  v_verification public.attendance_verifications%rowtype;
begin
  if new.event_type not in ('CHECK_IN', 'CHECK_OUT') then
    return new;
  end if;
  if new.attendance_attempt_id is null or new.verification_id is null then
    raise exception 'Check-in and check-out require a finalized face-verified attendance attempt';
  end if;

  select * into v_attempt
  from public.attendance_attempts
  where id = new.attendance_attempt_id
    and company_id = new.company_id
  for update;
  if not found
     or v_attempt.employee_id <> new.employee_id
     or v_attempt.event_type <> new.event_type
     or v_attempt.idempotency_key <> new.idempotency_key
     or new.occurred_at <> v_attempt.created_at
     or new.latitude is distinct from v_attempt.latitude
     or new.longitude is distinct from v_attempt.longitude
     or v_attempt.state <> 'VERIFIED'
     or v_attempt.expires_at <= now() then
    raise exception 'Attendance attempt is invalid or not face verified';
  end if;

  select * into v_verification
  from public.attendance_verifications
  where id = new.verification_id
    and company_id = new.company_id
    and employee_id = new.employee_id
    and attendance_attempt_id = new.attendance_attempt_id
    and verification_status = 'VERIFIED'
  for update;
  if not found
     or v_verification.photo_id is null
     or v_verification.identity_verified is distinct from true
     or v_verification.liveness_verified is distinct from true
     or v_verification.confidence is null
     or v_verification.minimum_confidence_used is null
     or v_verification.confidence < v_verification.minimum_confidence_used
     or v_verification.provider_subject_id is null
     or v_verification.challenge_id is null then
    raise exception 'Attendance event verification evidence is incomplete';
  end if;
  return new;
end;
$$;

create trigger attendance_events_require_verified_attempt
before insert on public.attendance_events
for each row execute function public.enforce_attempt_attendance_event();

alter table public.attendance_attempts enable row level security;
alter table public.attendance_attempts force row level security;
revoke all on public.attendance_attempts from public, anon, authenticated;
grant select on public.attendance_attempts to authenticated;
grant select, insert, update, delete on public.attendance_attempts to service_role;

create policy attendance_attempts_scoped_select
on public.attendance_attempts
for select to authenticated
using (
  public.has_company_access(company_id)
  and (
    user_id = auth.uid()
    or public.has_company_role(company_id, array['COMPANY_ADMIN', 'MANAGER']::public.company_role[])
  )
);

revoke insert, update, delete on public.attendance_photos, public.attendance_verifications
  from public, anon, authenticated;
grant select, insert, update, delete on public.attendance_photos, public.attendance_verifications
  to service_role;

drop policy if exists attendance_photos_owner_select on public.attendance_photos;
drop policy if exists attendance_photos_scoped_select on public.attendance_photos;
create policy attendance_photos_attempt_scoped_select
on public.attendance_photos
for select to authenticated
using (
  public.has_company_access(company_id)
  and (
    exists (
      select 1 from public.employees employee
      where employee.id = attendance_photos.employee_id
        and employee.company_id = attendance_photos.company_id
        and employee.user_id = auth.uid()
        and employee.employment_status = 'ACTIVE'
    )
    or public.has_company_role(company_id, array['COMPANY_ADMIN', 'MANAGER']::public.company_role[])
  )
);

drop policy if exists attendance_verifications_owner_select on public.attendance_verifications;
drop policy if exists attendance_verifications_scoped_select on public.attendance_verifications;
create policy attendance_verifications_attempt_scoped_select
on public.attendance_verifications
for select to authenticated
using (
  public.has_company_access(company_id)
  and (
    exists (
      select 1 from public.employees employee
      where employee.id = attendance_verifications.employee_id
        and employee.company_id = attendance_verifications.company_id
        and employee.user_id = auth.uid()
        and employee.employment_status = 'ACTIVE'
    )
    or public.has_company_role(company_id, array['COMPANY_ADMIN', 'MANAGER']::public.company_role[])
  )
);

drop policy if exists attendance_verifications_insert_owner on storage.objects;
create policy attendance_verifications_insert_owner on storage.objects
for insert to authenticated
with check (
  bucket_id = 'attendance-verifications'
  and (
    (
      name ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\.jpg$'
      and exists (
        select 1
        from public.attendance_attempts attempt
        join public.employees employee
          on employee.id = attempt.employee_id
         and employee.company_id = attempt.company_id
        where attempt.id::text = split_part(name, '/', 2)
          and attempt.company_id::text = split_part(name, '/', 1)
          and attempt.user_id = auth.uid()
          and attempt.state in ('STARTED', 'VERIFYING')
          and attempt.expires_at > now()
          and employee.user_id = auth.uid()
          and employee.employment_status = 'ACTIVE'
          and public.has_company_access(attempt.company_id)
      )
    )
    or (
      name ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\.jpg$'
      and exists (
        select 1
        from public.attendance_records record
        join public.employees employee on employee.id = record.employee_id
        where record.id::text = split_part(name, '/', 2)
          and record.company_id::text = split_part(name, '/', 1)
          and employee.user_id = auth.uid()
          and employee.employment_status = 'ACTIVE'
          and public.has_company_access(record.company_id)
      )
    )
  )
);

drop policy if exists attendance_verifications_select_owner on storage.objects;
create policy attendance_verifications_select_owner on storage.objects
for select to authenticated
using (
  bucket_id = 'attendance-verifications'
  and exists (
    select 1
    from public.attendance_photos photo
    where photo.storage_path = name
      and public.has_company_access(photo.company_id)
      and (
        exists (
          select 1 from public.employees employee
          where employee.id = photo.employee_id
            and employee.company_id = photo.company_id
            and employee.user_id = auth.uid()
            and employee.employment_status = 'ACTIVE'
        )
        or public.has_company_role(photo.company_id, array['COMPANY_ADMIN', 'MANAGER']::public.company_role[])
      )
  )
);

drop policy if exists attendance_verifications_delete_owner on storage.objects;
create policy attendance_verifications_delete_owner on storage.objects
for delete to authenticated
using (
  bucket_id = 'attendance-verifications'
  and exists (
    select 1
    from public.attendance_photos photo
    where photo.storage_path = name
      and public.has_company_access(photo.company_id)
      and (
        exists (
          select 1 from public.employees employee
          where employee.id = photo.employee_id
            and employee.company_id = photo.company_id
            and employee.user_id = auth.uid()
            and employee.employment_status = 'ACTIVE'
        )
        or public.has_company_role(photo.company_id, array['COMPANY_ADMIN', 'MANAGER']::public.company_role[])
      )
  )
);

revoke all on function public.validate_attendance_evidence_tenant() from public, anon, authenticated;
revoke all on function public.enforce_attempt_attendance_event() from public, anon, authenticated;
