-- Before running this one-time script:
-- 1. Create and verify the intended administrator email in Supabase Auth.
-- 2. Replace REPLACE_WITH_SUPER_ADMIN_VERIFIED_EMAIL below with that exact email.
-- 3. Run the script once, and remove or keep this copy only outside version control.

do $$
declare
  admin_user_id uuid;
begin
  select id
  into admin_user_id
  from auth.users
  where lower(email) = lower('REPLACE_WITH_SUPER_ADMIN_VERIFIED_EMAIL');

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
