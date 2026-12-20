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

  select * into v_qr
  from public.qr_tokens
  where token_hash = encode(digest(p_qr_token, 'sha256'), 'hex');
  if not found then
    return jsonb_build_object('available', false, 'error', 'INVALID_QR');
  end if;
  if v_qr.status = 'REVOKED' or v_qr.revoked_at is not null then
    return jsonb_build_object('available', false, 'error', 'REVOKED');
  end if;
  if v_qr.expires_at <= now() then
    return jsonb_build_object('available', false, 'error', 'EXPIRED');
  end if;
  if v_qr.max_uses is not null and v_qr.use_count >= v_qr.max_uses then
    return jsonb_build_object('available', false, 'error', 'USAGE_LIMIT_EXCEEDED');
  end if;
  if v_qr.valid_from > now() then
    return jsonb_build_object('available', false, 'error', 'NOT_YET_VALID');
  end if;
  if v_qr.status = 'EXPIRED' then
    return jsonb_build_object('available', false, 'error', 'EXPIRED');
  end if;
  if v_qr.status <> 'ACTIVE' then
    return jsonb_build_object('available', false, 'error', 'INVALID_QR');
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
    'attendance_mode', v_qr.attendance_mode
  );
end;
$$;

revoke all on function public.get_public_attendance_qr_info(text) from public, anon, authenticated;
grant execute on function public.get_public_attendance_qr_info(text) to service_role;

notify pgrst, 'reload schema';
