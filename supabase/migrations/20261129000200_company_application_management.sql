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
