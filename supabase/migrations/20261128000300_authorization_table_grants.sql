revoke all on table public.profiles, public.company_members, public.companies from anon;
revoke insert, update, delete on table public.profiles, public.company_members, public.companies
  from authenticated;

grant select on table public.profiles, public.company_members, public.companies
  to authenticated;
