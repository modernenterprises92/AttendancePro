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
