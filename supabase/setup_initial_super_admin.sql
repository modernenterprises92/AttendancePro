-- Yeh ek baar chalane wali script hai; execution se pehle neeche diye instructions padhein:
-- 1. Supabase Auth mein intended administrator account banayein aur email verify karein.
-- 2. Neeche REPLACE_WITH_SUPER_ADMIN_VERIFIED_EMAIL ko usi verified email se badlein.
-- 3. Script ko SQL Editor mein sirf ek baar chalayein.
-- 4. Actual email ko Git mein commit na karein; execution ke baad is copy ko Git se hatayein ya outside version control rakhein.

do $$
declare
  admin_user_id uuid;
begin
  select id
  into admin_user_id
  from auth.users
  where lower(email) = lower('REPLACE_WITH_SUPER_ADMIN_VERIFIED_EMAIL');

  if admin_user_id is null then
    raise exception 'Configured administrator email ke liye koi Supabase Auth user nahi mila';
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
