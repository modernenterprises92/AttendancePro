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
