do $$
declare
  admin_user_id uuid;
begin
  select id
  into admin_user_id
  from auth.users
  where lower(email) = lower('wazahul@gmail.com');

  if admin_user_id is null then
    raise exception 'No Supabase Auth user found for the configured administrator email';
  end if;

  insert into public.platform_roles (user_id, role)
  values (admin_user_id, 'SUPER_ADMIN'::public.platform_role)
  on conflict (user_id)
  do update set role = excluded.role;
end
$$;

select u.email, pr.role
from public.platform_roles pr
join auth.users u on u.id = pr.user_id
where pr.role = 'SUPER_ADMIN';
