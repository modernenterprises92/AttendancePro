-- Keep QR lifecycle fields, hashes, and site associations consistent.

alter table public.qr_tokens
  add column if not exists location_radius_meters integer;

do $$
begin
  if not exists (
    select 1
    from pg_constraint
    where conname = 'qr_tokens_location_radius_meters_check'
      and conrelid = 'public.qr_tokens'::regclass
  ) then
    alter table public.qr_tokens
      add constraint qr_tokens_location_radius_meters_check
      check (location_radius_meters is null or location_radius_meters between 1 and 100000);
  end if;
end;
$$;

update public.qr_tokens
set status = case
  when revoked_at is not null then 'REVOKED'
  when expires_at <= now()
    or (max_uses is not null and use_count >= max_uses) then 'EXPIRED'
  else 'ACTIVE'
end,
qr_metadata = coalesce(qr_metadata, '{}'::jsonb) || jsonb_build_object(
  'lifecycle_normalized_at', now()
)
where revoked_at is not null
   or expires_at <= now()
   or status <> case
     when revoked_at is not null then 'REVOKED'
     when expires_at <= now()
       or (max_uses is not null and use_count >= max_uses) then 'EXPIRED'
     else 'ACTIVE'
   end;

-- Remove lifecycle-history keys from metadata; these fields must live only in
-- status/revoked_at and in audit_logs.
update public.qr_tokens
set qr_metadata = coalesce(qr_metadata, '{}'::jsonb)
  - 'revoked_at'
  - 'archived_at'
  - 'rotated_at'
  - 'replaced_by';

alter table public.qr_tokens
  drop constraint if exists qr_tokens_location_coordinates_check;

alter table public.qr_tokens
  add constraint qr_tokens_location_coordinates_check
  check (
    (location_lat is null and location_lng is null)
    or (
      location_lat between -90 and 90
      and location_lng between -180 and 180
    )
  );

create or replace function public.renew_enterprise_attendance_qr(
  p_qr_id uuid,
  p_reset_use_count boolean default false
)
returns table(qr_id uuid, token_hash text, valid_from timestamptz, expires_at timestamptz)
language plpgsql
security definer
set search_path = public, extensions, pg_temp
as $$
declare
  v_old public.qr_tokens%rowtype;
  v_now timestamptz := clock_timestamp();
  v_timezone text;
  v_expiry timestamptz;
begin
  if auth.uid() is null then
    raise exception 'Authentication required';
  end if;

  select *
  into v_old
  from public.qr_tokens
  where id = p_qr_id
  for update;
  if not found then
    raise exception 'QR not found';
  end if;
  if not public.has_company_role(
    v_old.company_id,
    array['COMPANY_ADMIN']::public.company_role[]
  ) then
    raise exception 'Company admin permission required';
  end if;

  select coalesce(nullif(timezone, ''), 'UTC')
  into v_timezone
  from public.company_settings
  where company_id = v_old.company_id;
  v_timezone := coalesce(v_timezone, 'UTC');

  if coalesce(v_old.validity_days, 0) + coalesce(v_old.validity_months, 0)
     + coalesce(v_old.validity_years, 0) = 0 then
    v_old.validity_days := 30;
  end if;

  v_expiry := public.calculate_qr_expiry(
    v_now,
    greatest(coalesce(v_old.validity_days, 0), 0),
    greatest(coalesce(v_old.validity_months, 0), 0),
    greatest(coalesce(v_old.validity_years, 0), 0),
    v_timezone
  );
  if v_expiry <= v_now then
    raise exception 'QR renewal requires a positive validity period';
  end if;

  update public.qr_tokens
  set valid_from = v_now,
      expires_at = v_expiry,
      status = 'ACTIVE',
      revoked_at = null,
      revoked_by = null,
      used_at = null,
      use_count = case when coalesce(p_reset_use_count, false) then 0 else use_count end,
      qr_metadata = (
        coalesce(qr_metadata, '{}'::jsonb)
        - 'revoked_at'
        - 'archived_at'
        - 'rotated_at'
        - 'replaced_by'
      ) || jsonb_build_object(
        'renewed_at', v_now,
        'renewed_by', auth.uid(),
        'in_place_renewal', true
      )
  where id = p_qr_id
    and company_id = v_old.company_id;

  insert into public.audit_logs (
    company_id, actor_id, action, entity_type, entity_id, before_state, after_state
  ) values (
    v_old.company_id, auth.uid(), 'RENEW_ATTENDANCE_QR',
    'qr_token', p_qr_id, to_jsonb(v_old),
    jsonb_build_object(
      'status', 'ACTIVE',
      'revoked_at', null,
      'valid_from', v_now,
      'expires_at', v_expiry,
      'use_count_reset', coalesce(p_reset_use_count, false),
      'token_hash_preserved', true
    )
  );

  return query
  select v_old.id, v_old.token_hash, v_now, v_expiry;
end;
$$;

revoke all on function public.renew_enterprise_attendance_qr(uuid, boolean)
  from public, anon;
grant execute on function public.renew_enterprise_attendance_qr(uuid, boolean)
  to authenticated;

create or replace function public.rotate_enterprise_attendance_qr(
  p_qr_id uuid,
  p_reset_use_count boolean default true
)
returns table(qr_id uuid, token text, valid_from timestamptz, expires_at timestamptz)
language plpgsql
security definer
set search_path = public, extensions, pg_temp
as $$
declare
  v_old public.qr_tokens%rowtype;
  v_now timestamptz := clock_timestamp();
  v_timezone text;
  v_expiry timestamptz;
  v_token text := encode(gen_random_bytes(32), 'hex');
begin
  if auth.uid() is null then
    raise exception 'Authentication required';
  end if;

  select *
  into v_old
  from public.qr_tokens
  where id = p_qr_id
  for update;
  if not found then
    raise exception 'QR not found';
  end if;
  if not public.has_company_role(
    v_old.company_id,
    array['COMPANY_ADMIN']::public.company_role[]
  ) then
    raise exception 'Company admin permission required';
  end if;

  select coalesce(nullif(timezone, ''), 'UTC')
  into v_timezone
  from public.company_settings
  where company_id = v_old.company_id;
  v_timezone := coalesce(v_timezone, 'UTC');

  if coalesce(v_old.validity_days, 0) + coalesce(v_old.validity_months, 0)
     + coalesce(v_old.validity_years, 0) = 0 then
    v_old.validity_days := 30;
  end if;

  v_expiry := public.calculate_qr_expiry(
    v_now,
    greatest(coalesce(v_old.validity_days, 0), 0),
    greatest(coalesce(v_old.validity_months, 0), 0),
    greatest(coalesce(v_old.validity_years, 0), 0),
    v_timezone
  );

  update public.qr_tokens
  set token_hash = encode(digest(v_token, 'sha256'), 'hex'),
      valid_from = v_now,
      expires_at = v_expiry,
      status = 'ACTIVE',
      revoked_at = null,
      revoked_by = null,
      used_at = null,
      use_count = case when coalesce(p_reset_use_count, true) then 0 else use_count end,
      qr_metadata = coalesce(qr_metadata, '{}'::jsonb) || jsonb_build_object(
        'rotated_at', v_now,
        'rotated_by', auth.uid()
      )
  where id = p_qr_id
    and company_id = v_old.company_id;

  insert into public.audit_logs (
    company_id, actor_id, action, entity_type, entity_id, before_state, after_state
  ) values (
    v_old.company_id, auth.uid(), 'ROTATE_ATTENDANCE_QR',
    'qr_token', p_qr_id, to_jsonb(v_old),
    jsonb_build_object(
      'status', 'ACTIVE',
      'revoked_at', null,
      'token_rotated', true,
      'valid_from', v_now,
      'expires_at', v_expiry
    )
  );

  return query
  select v_old.id, v_token, v_now, v_expiry;
end;
$$;

revoke all on function public.rotate_enterprise_attendance_qr(uuid, boolean)
  from public, anon;
grant execute on function public.rotate_enterprise_attendance_qr(uuid, boolean)
  to authenticated;

drop function if exists public.update_attendance_qr_gps(
  uuid, uuid, text, double precision, double precision, boolean
);

create or replace function public.update_attendance_qr_gps(
  p_company_id uuid,
  p_qr_id uuid,
  p_location_name text,
  p_location_lat double precision,
  p_location_lng double precision,
  p_location_radius_meters integer,
  p_sync_branch_geofence boolean default false
)
returns boolean
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_qr public.qr_tokens%rowtype;
  v_updated_rows integer;
begin
  if auth.uid() is null then
    raise exception 'Authentication required';
  end if;
  if p_company_id is null then
    raise exception 'Company is required';
  end if;
  if not public.has_company_role(
    p_company_id,
    array['COMPANY_ADMIN']::public.company_role[]
  ) then
    raise exception 'Company admin permission required';
  end if;

  select *
  into v_qr
  from public.qr_tokens
  where id = p_qr_id
    and company_id = p_company_id
  for update;

  if not found then
    raise exception 'QR not found in the selected company';
  end if;
  if (p_location_lat is null) <> (p_location_lng is null)
     or p_location_lat is not null and (p_location_lat < -90 or p_location_lat > 90)
     or p_location_lng is not null and (p_location_lng < -180 or p_location_lng > 180) then
    raise exception 'Invalid attendance location coordinates';
  end if;
  if p_location_radius_meters is not null
     and p_location_radius_meters not between 1 and 100000 then
    raise exception 'GPS radius must be between 1 and 100000 meters';
  end if;
  if coalesce(p_sync_branch_geofence, false)
     and (v_qr.branch_id is null or p_location_lat is null or p_location_lng is null) then
    raise exception 'A site QR and valid coordinates are required to update its geofence';
  end if;

  update public.qr_tokens
  set location_name = nullif(btrim(coalesce(p_location_name, '')), ''),
      location_lat = p_location_lat,
      location_lng = p_location_lng,
      location_radius_meters = coalesce(p_location_radius_meters, location_radius_meters)
  where id = p_qr_id
    and company_id = p_company_id;
  get diagnostics v_updated_rows = row_count;
  if v_updated_rows <> 1 then
    raise exception 'QR GPS update did not update exactly one company-scoped row';
  end if;

  if coalesce(p_sync_branch_geofence, false)
     and v_qr.branch_id is not null
     and p_location_lat is not null
     and p_location_lng is not null then
    update public.geofences
    set latitude = p_location_lat,
        longitude = p_location_lng,
        radius_meters = coalesce(p_location_radius_meters, radius_meters)
    where company_id = p_company_id
      and branch_id = v_qr.branch_id
      and is_active;
  end if;

  return true;
end;
$$;

revoke all on function public.update_attendance_qr_gps(
  uuid, uuid, text, double precision, double precision, integer, boolean
) from public, anon;
grant execute on function public.update_attendance_qr_gps(
  uuid, uuid, text, double precision, double precision, integer, boolean
) to authenticated;

create or replace function public.archive_attendance_qr(p_qr_id uuid)
returns boolean
language plpgsql
security definer
set search_path = public, extensions, pg_temp
as $$
declare
  v_old public.qr_tokens%rowtype;
begin
  if auth.uid() is null then
    raise exception 'Authentication required';
  end if;

  select *
  into v_old
  from public.qr_tokens
  where id = p_qr_id
  for update;
  if not found then
    raise exception 'QR not found';
  end if;
  if not public.has_company_role(
    v_old.company_id,
    array['COMPANY_ADMIN']::public.company_role[]
  ) then
    raise exception 'Company admin permission required';
  end if;

  update public.qr_tokens
  set status = 'REVOKED',
      revoked_at = coalesce(revoked_at, now()),
      revoked_by = auth.uid(),
      qr_metadata = coalesce(qr_metadata, '{}'::jsonb) || jsonb_build_object(
        'archived_at', now(),
        'archived_by', auth.uid()
      )
  where id = p_qr_id
    and company_id = v_old.company_id;

  insert into public.audit_logs (
    company_id, actor_id, action, entity_type, entity_id, before_state, after_state
  ) values (
    v_old.company_id, auth.uid(), 'ARCHIVE_ATTENDANCE_QR',
    'qr_token', p_qr_id, to_jsonb(v_old),
    jsonb_build_object('status', 'REVOKED', 'archived', true)
  );

  return true;
end;
$$;

revoke all on function public.archive_attendance_qr(uuid)
  from public, anon;
grant execute on function public.archive_attendance_qr(uuid)
  to authenticated;

-- Retire the legacy replacement RPC; it created a second QR row and revoked
-- the old row, which conflicts with in-place renew and explicit token rotate.
drop function if exists public.regenerate_enterprise_attendance_qr(uuid);

create or replace function public.get_public_attendance_qr_info(p_qr_token text)
returns jsonb
language plpgsql
security definer
set search_path = public, extensions, pg_temp
as $$
declare
  v_qr public.qr_tokens%rowtype;
  v_company_name text;
  v_site_name text;
  v_site_latitude double precision;
  v_site_longitude double precision;
  v_geofence_latitude double precision;
  v_geofence_longitude double precision;
begin
  if coalesce(auth.role(), '') <> 'service_role' then
    raise exception 'Trusted attendance service required';
  end if;
  if p_qr_token !~ '^[a-f0-9]{64}$' then
    return jsonb_build_object('available', false, 'error', 'INVALID_QR');
  end if;

  select *
  into v_qr
  from public.qr_tokens
  where token_hash = encode(digest(p_qr_token, 'sha256'), 'hex');
  if not found then
    return jsonb_build_object('available', false, 'error', 'INVALID_QR');
  end if;

  -- qr_metadata lifecycle-history keys are ignored. Canonical lifecycle state
  -- is status/revoked_at, with expiry and use limits checked server-side.
  if v_qr.status = 'REVOKED' or v_qr.revoked_at is not null then
    return jsonb_build_object('available', false, 'error', 'REVOKED');
  end if;
  if v_qr.status = 'EXPIRED' or v_qr.expires_at <= now() then
    return jsonb_build_object('available', false, 'error', 'EXPIRED');
  end if;
  if v_qr.status <> 'ACTIVE' then
    return jsonb_build_object('available', false, 'error', 'INVALID_QR');
  end if;
  if v_qr.valid_from > now() then
    return jsonb_build_object('available', false, 'error', 'NOT_YET_VALID');
  end if;
  if v_qr.max_uses is not null and v_qr.use_count >= v_qr.max_uses then
    return jsonb_build_object('available', false, 'error', 'USAGE_LIMIT_EXCEEDED');
  end if;

  select company.name, coalesce(
    nullif(btrim(v_qr.location_name), ''),
    nullif(btrim(v_qr.name), ''),
    branch.name
  )
  into v_company_name, v_site_name
  from public.companies company
  join public.company_settings settings on settings.company_id = company.id
  left join public.company_branches branch
    on branch.id = v_qr.branch_id and branch.company_id = company.id
  where company.id = v_qr.company_id
    and company.status = 'ACTIVE'
    and settings.qr_attendance_enabled
    and settings.allow_web_qr_pin_punch
    and (v_qr.branch_id is null or branch.is_active);
  if not found then
    return jsonb_build_object('available', false, 'error', 'ATTENDANCE_METHOD_DISABLED');
  end if;

  v_site_latitude := v_qr.location_lat;
  v_site_longitude := v_qr.location_lng;
  if v_qr.branch_id is not null
     and (v_site_latitude is null or v_site_longitude is null) then
    select fence.latitude, fence.longitude
    into v_geofence_latitude, v_geofence_longitude
    from public.geofences fence
    where fence.company_id = v_qr.company_id
      and fence.is_active
      and (fence.branch_id = v_qr.branch_id or fence.branch_id is null)
    order by coalesce(fence.branch_id = v_qr.branch_id, false) desc, fence.id
    limit 1;
    if found then
      v_site_latitude := coalesce(v_site_latitude, v_geofence_latitude);
      v_site_longitude := coalesce(v_site_longitude, v_geofence_longitude);
    end if;
  end if;

  return jsonb_build_object(
    'available', true,
    'company_name', v_company_name,
    'branch_id', v_qr.branch_id,
    'site_name', v_site_name,
    'site_gps_lat', v_site_latitude,
    'site_gps_lng', v_site_longitude,
    'site_gps_radius_meters', case
      when v_qr.location_lat is not null and v_qr.location_lng is not null
        then coalesce(v_qr.location_radius_meters, 100)
      else null
    end,
    'attendance_mode', v_qr.attendance_mode
  );
end;
$$;

revoke all on function public.get_public_attendance_qr_info(text)
  from public, anon, authenticated;
grant execute on function public.get_public_attendance_qr_info(text)
  to service_role;

notify pgrst, 'reload schema';
