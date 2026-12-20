-- Manual cleanup helper only. Is file ko kabhi migrations/ ya seed.sql mein na rakhein.
-- Is script ko install/run karne se company data delete nahi hota.
--
-- Hinglish safety guide:
-- * Pehle SELECT * FROM public.clean_company_help(); chala kar steps padhein.
-- * Preview read-only hai. Cleanup ke liye exact company name/token dena zaroori hai.
-- * Company rows default se safe hain; p_delete_company opt-in ek company ya ALL ko delete karta hai.
-- * Employees default se safe hain; sirf p_delete_employees => true par delete honge.
-- * ALL ka matlab default se har company ka operational data hai; company rows preserve hote hain.
-- * ALL ke company rows delete karne ke liye p_delete_company, employees option, preview aur alag token chahiye.
-- * Company delete ke liye employees bhi delete karne honge; linked company records cascade ho sakte hain.
-- * Auth users aur Storage objects is helper se delete nahi hote.
-- * Cleanup mein FK child tables pehle delete hote hain. Unknown dependency ya FK error
--   par operation error dega aur current call ke deletes rollback honge.

-- Purane manual cleanup function ke signatures remove karein; unka replacement neeche
-- preview, help aur token-guarded clean functions hain.
drop function if exists public.reset_tenant_operational_data(text, text, boolean);
drop function if exists public.reset_tenant_operational_data(text, text, boolean, boolean);
drop function if exists public.clean_company_help();
drop function if exists public.clean_company_preview(text, boolean);
drop function if exists public.clean_company_data(text, text, boolean);

create or replace function public.clean_company_help()
returns table (
  step_no integer,
  kab_chalaye text,
  kab_na_chalaye text,
  sql_command text
)
language sql
security definer
set search_path = public
as $function$
  select guidance.step_no, guidance.kab_chalaye, guidance.kab_na_chalaye,
         guidance.sql_command
  from (values
    (
      1,
      'Sabse pehle company ka exact naam dekhne ke liye.',
      'Agar SQL Editor mein galat project/database selected ho.',
      'select id, name, slug, status from public.companies order by name;'
    ),
    (
      2,
      'Ek company ke rows ka read-only preview dekhne ke liye; COMPANY_NAME ko exact naam se badlein.',
      'Agar company ka exact naam verify nahi kiya, ya abhi cleanup karna hai.',
      'select * from public.clean_company_preview(''COMPANY_NAME'', false);'
    ),
    (
      3,
      'Ek company ka operational data clean karne ke liye; employees safe rahenge.',
      'Preview aur backup check kiye bina, ya employees bhi delete karne hon.',
      'select public.clean_company_data(''COMPANY_NAME'', ''DELETE_COMPANY:COMPANY_NAME'', false);'
    ),
    (
      4,
      'Ek company ke operational data ke saath employees bhi delete karne ke liye.',
      'Employees ko preserve karna ho, ya preview/backup confirm na ho.',
      'select public.clean_company_data(''COMPANY_NAME'', ''DELETE_COMPANY:COMPANY_NAME'', true);'
    ),
    (
      5,
      'Company delete karne ka read-only preview; is output aur backup ko review kiye bina agla step na chalayein.',
      'Company delete karne ki approval na ho.',
      'select * from public.clean_company_preview(''COMPANY_NAME'', true, true);'
    ),
    (
      6,
      'Ek exact company, uske operational data aur employees ko permanently delete karne ke liye. Company ke linked setup/membership rows cascade ho sakte hain.',
      'Company preserve karni ho, employees delete nahi karne hon, ya preview/backup confirm na ho.',
      'select public.clean_company_data(''COMPANY_NAME'', ''DELETE_COMPANY_AND_DATA:COMPANY_NAME'', true, true);'
    ),
    (
      7,
      'Sab companies ka read-only preview dekhne ke liye.',
      'Sirf ek company clean karni ho, ya galat project selected ho.',
      'select * from public.clean_company_preview(''ALL'', false);'
    ),
    (
      8,
      'Sab companies ka operational data clean karne ke liye; employees safe rahenge.',
      'Agar ALL companies ka data clear karna explicitly approved na ho.',
      'select public.clean_company_data(''ALL'', ''DELETE_ALL_COMPANIES_DATA'', false);'
    ),
    (
      9,
      'Sab companies ke operational data aur employees clean karne ke liye.',
      'Employees preserve karne hon, ya har company ka data delete karna approved na ho.',
      'select public.clean_company_data(''ALL'', ''DELETE_ALL_COMPANIES_DATA'', true);'
    ),
    (
      10,
      'Sab company rows aur linked records delete karne se pehle read-only preview; output aur backup review karein.',
      'Har company ko permanently delete karne ki approval na ho.',
      'select * from public.clean_company_preview(''ALL'', true, true);'
    ),
    (
      11,
      'Sab companies, operational data, employees aur database se linked company records permanently delete karne ke liye.',
      'Preview/backup confirm na ho ya kisi company ko preserve karna ho. Yeh action irreversible ho sakta hai.',
      'select public.clean_company_data(''ALL'', ''DELETE_ALL_COMPANIES_AND_DATA'', true, true);'
    )
  ) as guidance(step_no, kab_chalaye, kab_na_chalaye, sql_command)
  order by guidance.step_no;
$function$;

create or replace function public.clean_company_preview(
  p_company_name text,
  p_delete_employees boolean default false,
  p_delete_company boolean default false
)
returns table (
  table_name text,
  matching_rows bigint
)
language plpgsql
stable
security definer
set search_path = public
as $function$
declare
  v_company_name text := nullif(btrim(p_company_name), '');
  v_is_all boolean;
  v_company_id uuid;
  v_company_matches bigint;
  v_target_oids oid[] := array[]::oid[];
  v_protected_tables text[] := array[
    'companies',
    'company_members',
    'company_settings',
    'company_branches',
    'company_holidays',
    'departments',
    'designations',
    'geofences',
    'leave_types',
    'shifts',
    'subscription_plans',
    'platform_roles',
    'google_drive_connections'
  ];
  v_table record;
  v_sql text;
begin
  if v_company_name is null then
    raise exception 'Company name is required. Use an exact name or ALL.';
  end if;
  if p_delete_employees is null then
    raise exception 'p_delete_employees must be true or false.';
  end if;
  if p_delete_company is null then
    raise exception 'p_delete_company must be true or false.';
  end if;
  if to_regclass('public.companies') is null then
    raise exception 'Required table public.companies is missing.';
  end if;
  if p_delete_employees and to_regclass('public.employees') is null then
    raise exception 'Cannot include employees: required table public.employees is missing.';
  end if;
  if to_regclass('public.leave_approvals') is not null
     and not exists (
       select 1
       from information_schema.columns c
       where c.table_schema = 'public'
         and c.table_name = 'leave_approvals'
         and c.column_name = 'company_id'
     ) then
    raise exception 'public.leave_approvals exists but has no company_id column; preview stopped safely.';
  end if;

  v_is_all := upper(v_company_name) = 'ALL';
  if p_delete_company and not p_delete_employees then
    raise exception 'Company deletion also removes linked employees; set p_delete_employees to true.';
  end if;
  if not v_is_all then
    select count(*), (array_agg(c.id order by c.id))[1]
    into v_company_matches, v_company_id
    from public.companies c
    where lower(btrim(c.name)) = lower(v_company_name);

    if v_company_matches = 0 then
      raise exception 'No company found with name "%".', v_company_name;
    elsif v_company_matches > 1 then
      raise exception 'More than one company matches "%". Use a unique exact name.',
        v_company_name;
    end if;
  elsif p_delete_company then
    select count(*) into v_company_matches from public.companies;
  end if;

  if p_delete_company then
    if to_regclass('public.geofences') is not null then
      table_name := 'geofences (deleted before company row; audit trigger runs safely)';
      if v_is_all then
        execute 'select count(*) from public.geofences where company_id is not null'
          into matching_rows;
      else
        execute 'select count(*) from public.geofences where company_id = $1'
          into matching_rows
          using v_company_id;
      end if;
      return next;
    end if;
    table_name := case
      when v_is_all then 'companies (all company rows; linked rows may cascade)'
      else 'companies (company row; linked rows may cascade)'
    end;
    matching_rows := v_company_matches;
    return next;
  end if;

  if not p_delete_employees then
    v_protected_tables := array_append(v_protected_tables, 'employees');
  end if;

  -- Company_id wale public base tables automatic discover hote hain; future modules
  -- ko hardcoded list mein add karne ki zaroorat nahi.
  select coalesce(array_agg(t.oid order by t.oid), array[]::oid[])
  into v_target_oids
  from pg_catalog.pg_class t
  join pg_catalog.pg_namespace n on n.oid = t.relnamespace
  where n.nspname = 'public'
    and t.relkind in ('r', 'p')
    and not exists (
      select 1 from pg_catalog.pg_inherits i where i.inhrelid = t.oid
    )
    and t.relname::text <> all(v_protected_tables)
    and exists (
      select 1
      from information_schema.columns c
      where c.table_schema = 'public'
        and c.table_name::text = t.relname::text
        and c.column_name = 'company_id'
    );

  for v_table in
    select t.relname
    from pg_catalog.pg_class t
    where t.oid = any(v_target_oids)
    order by (t.relname = 'leave_approvals') desc, t.relname
  loop
    table_name := v_table.relname::text;
    if v_is_all then
      v_sql := format(
        'select count(*) from public.%I as row_data where row_data.company_id is not null',
        v_table.relname
      );
      execute v_sql into matching_rows;
    else
      v_sql := format(
        'select count(*) from public.%I as row_data where row_data.company_id = $1',
        v_table.relname
      );
      execute v_sql into matching_rows using v_company_id;
    end if;
    return next;
  end loop;
end;
$function$;

create or replace function public.clean_company_data(
  p_company_name text,
  p_token text,
  p_delete_employees boolean default false,
  p_delete_company boolean default false
)
returns bigint
language plpgsql
security definer
set search_path = public
as $function$
declare
  v_company_name text := nullif(btrim(p_company_name), '');
  v_exact_company_name text;
  v_is_all boolean;
  v_company_id uuid;
  v_company_matches bigint;
  v_target_oids oid[] := array[]::oid[];
  v_remaining_oids oid[];
  v_delete_order oid[] := array[]::oid[];
  v_current_oid oid;
  v_protected_tables text[] := array[
    'companies',
    'company_members',
    'company_settings',
    'company_branches',
    'company_holidays',
    'departments',
    'designations',
    'geofences',
    'leave_types',
    'shifts',
    'subscription_plans',
    'platform_roles',
    'google_drive_connections'
  ];
  v_relation record;
  v_lock record;
  v_rows bigint;
  v_total_rows bigint := 0;
  v_sql text;
begin
  if v_company_name is null then
    raise exception 'Company name is required. Use an exact name or ALL.';
  end if;
  if p_delete_employees is null then
    raise exception 'p_delete_employees must be true or false.';
  end if;
  if p_delete_company is null then
    raise exception 'p_delete_company must be true or false.';
  end if;
  if p_delete_company and not p_delete_employees then
    raise exception 'Company deletion also removes linked employees; set p_delete_employees to true.';
  end if;
  if to_regclass('public.companies') is null then
    raise exception 'Required table public.companies is missing.';
  end if;
  if p_delete_employees and to_regclass('public.employees') is null then
    raise exception 'Cannot include employees: required table public.employees is missing.';
  end if;
  if to_regclass('public.leave_approvals') is not null
     and not exists (
       select 1
       from information_schema.columns c
       where c.table_schema = 'public'
         and c.table_name = 'leave_approvals'
         and c.column_name = 'company_id'
     ) then
    raise exception 'public.leave_approvals exists but has no company_id column; cleanup stopped safely.';
  end if;

  v_is_all := upper(v_company_name) = 'ALL';
  if v_is_all then
    if p_delete_company then
      if p_token is distinct from 'DELETE_ALL_COMPANIES_AND_DATA' then
        raise exception 'Confirmation mismatch. Pass exactly DELETE_ALL_COMPANIES_AND_DATA to delete company rows.';
      end if;
      select count(*) into v_company_matches from public.companies;
      if v_company_matches = 0 then
        raise exception 'No company rows found for deletion. No data was deleted.';
      end if;
    elsif p_token is distinct from 'DELETE_ALL_COMPANIES_DATA' then
      raise exception 'Confirmation mismatch for ALL. Pass exactly DELETE_ALL_COMPANIES_DATA.';
    end if;
  else
    select count(*),
           (array_agg(c.id order by c.id))[1],
           (array_agg(c.name order by c.id))[1]
    into v_company_matches, v_company_id, v_exact_company_name
    from public.companies c
    where lower(btrim(c.name)) = lower(v_company_name);

    if v_company_matches = 0 then
      raise exception 'No company found with name "%". No data was deleted.', v_company_name;
    elsif v_company_matches > 1 then
      raise exception 'More than one company matches "%". No data was deleted.',
        v_company_name;
    end if;
    if p_token is distinct from (case
      when p_delete_company then 'DELETE_COMPANY_AND_DATA:' || v_exact_company_name
      else 'DELETE_COMPANY:' || v_exact_company_name
    end) then
      if p_delete_company then
        raise exception 'Confirmation mismatch. Pass exactly: DELETE_COMPANY_AND_DATA:%',
          v_exact_company_name;
      end if;
      raise exception 'Confirmation mismatch. Pass exactly: DELETE_COMPANY:%',
        v_exact_company_name;
    end if;
  end if;

  if not p_delete_employees then
    v_protected_tables := array_append(v_protected_tables, 'employees');
  end if;

  -- Har current/future company_id table discover hota hai; master/setup tables
  -- protected list se exclude hote hain. Child partitions root ke through handle honge.
  select coalesce(array_agg(t.oid order by t.oid), array[]::oid[])
  into v_target_oids
  from pg_catalog.pg_class t
  join pg_catalog.pg_namespace n on n.oid = t.relnamespace
  where n.nspname = 'public'
    and t.relkind in ('r', 'p')
    and not exists (
      select 1 from pg_catalog.pg_inherits i where i.inhrelid = t.oid
    )
    and t.relname::text <> all(v_protected_tables)
    and exists (
      select 1
      from information_schema.columns c
      where c.table_schema = 'public'
        and c.table_name::text = t.relname::text
        and c.column_name = 'company_id'
    );

  -- Stable order mein locks lene se concurrent writes ke saath race ka risk kam hota hai.
  for v_lock in
    select n.nspname, t.relname
    from pg_catalog.pg_class t
    join pg_catalog.pg_namespace n on n.oid = t.relnamespace
    where t.oid = any(v_target_oids)
       or t.oid = to_regclass('public.companies')
    order by n.nspname, t.relname
  loop
    execute format('lock table %I.%I in share row exclusive mode',
      v_lock.nspname, v_lock.relname);
  end loop;

  -- Target table ko koi non-target/protected table FK se reference kare to pehle
  -- abort karein; warna delete blocked ho sakta hai ya protected row cascade ho sakti hai.
  select child_ns.nspname as child_schema,
         child.relname as child_table,
         parent.relname as target_table
  into v_relation
  from pg_catalog.pg_constraint fk
  join pg_catalog.pg_class child on child.oid = fk.conrelid
  join pg_catalog.pg_namespace child_ns on child_ns.oid = child.relnamespace
  join pg_catalog.pg_class parent on parent.oid = fk.confrelid
  where fk.contype = 'f'
    and fk.confrelid = any(v_target_oids)
    and not (fk.conrelid = any(v_target_oids))
  limit 1;

  if found then
    raise exception
      'Cleanup stopped before deleting data: %.% references public.%. Review this FK dependency first.',
      v_relation.child_schema, v_relation.child_table, v_relation.target_table;
  end if;

  -- Child-first FK order: leave_approvals ko pehle tabhi select karein jab uska koi
  -- blocking child baaki na ho. SET NULL / SET DEFAULT relationships cycle nahi banayenge.
  v_remaining_oids := v_target_oids;
  while cardinality(v_remaining_oids) > 0 loop
    select candidate.relid
    into v_current_oid
    from unnest(v_remaining_oids) as candidate(relid)
    where not exists (
      select 1
      from pg_catalog.pg_constraint fk
      where fk.contype = 'f'
        and fk.confdeltype in ('a', 'r', 'c')
        and fk.confrelid = candidate.relid
        and fk.conrelid = any(v_remaining_oids)
        and fk.conrelid <> candidate.relid
    )
    order by (candidate.relid = to_regclass('public.leave_approvals')::oid) desc,
             candidate.relid
    limit 1;

    if v_current_oid is null then
      raise exception
        'Cleanup stopped before deleting data: a blocking foreign-key cycle exists.';
    end if;
    v_delete_order := array_append(v_delete_order, v_current_oid);
    v_remaining_oids := array_remove(v_remaining_oids, v_current_oid);
    v_current_oid := null;
  end loop;

  -- Geofence delete trigger writes an audit row referencing its company.
  -- Remove these rows while the company still exists; audit_logs are then handled
  -- by the normal tenant-table cleanup before company rows are deleted.
  if p_delete_company and to_regclass('public.geofences') is not null then
    if v_is_all then
      delete from public.geofences where company_id is not null;
    else
      delete from public.geofences where company_id = v_company_id;
    end if;
    get diagnostics v_rows = row_count;
    v_total_rows := v_total_rows + v_rows;
    raise notice 'Deleted % geofences before company rows so audit triggers can reference existing companies.', v_rows;
  end if;

  -- Sir selected company ke rows ya ALL companies ke tenant rows delete honge.
  foreach v_current_oid in array v_delete_order loop
    select n.nspname, t.relname
    into v_relation
    from pg_catalog.pg_class t
    join pg_catalog.pg_namespace n on n.oid = t.relnamespace
    where t.oid = v_current_oid;

    if v_is_all then
      v_sql := format(
        'delete from %I.%I as row_data where row_data.company_id is not null',
        v_relation.nspname, v_relation.relname
      );
      execute v_sql;
    else
      v_sql := format(
        'delete from %I.%I as row_data where row_data.company_id = $1',
        v_relation.nspname, v_relation.relname
      );
      execute v_sql using v_company_id;
    end if;

    get diagnostics v_rows = row_count;
    v_total_rows := v_total_rows + v_rows;
    raise notice 'Deleted % rows from %.%', v_rows,
      v_relation.nspname, v_relation.relname;
  end loop;

  if p_delete_company then
    if v_is_all then
      delete from public.companies;
    else
      delete from public.companies where id = v_company_id;
    end if;
    get diagnostics v_rows = row_count;
    if v_rows = 0 or (not v_is_all and v_rows <> 1) then
      raise exception 'Expected company rows were not deleted; cleanup is being rolled back.';
    end if;
    v_total_rows := v_total_rows + v_rows;
    raise notice 'Deleted % explicitly confirmed company rows; linked rows followed database foreign-key rules.', v_rows;
  end if;

  raise notice 'Cleanup complete: % explicitly counted rows deleted. Cascaded rows are not included in this count.',
    v_total_rows;
  return v_total_rows;
exception
  when foreign_key_violation then
    raise exception
      'Cleanup rolled back safely because of a foreign-key violation. No partial cleanup was committed. Database error: %',
      sqlerrm;
end;
$function$;

revoke all on function public.clean_company_help()
  from public, anon, authenticated;
grant execute on function public.clean_company_help()
  to service_role, authenticated;

revoke all on function public.clean_company_preview(text, boolean, boolean)
  from public, anon, authenticated;
grant execute on function public.clean_company_preview(text, boolean, boolean)
  to service_role;

revoke all on function public.clean_company_data(text, text, boolean, boolean)
  from public, anon, authenticated;
grant execute on function public.clean_company_data(text, text, boolean, boolean)
  to service_role;

-- File ko supabase/migrations/ ya seed.sql mein mat rakhein.
-- Pehle preview karein, phir exact token ke saath cleanup call alag se chalayein.
-- Script run hone ke baad help table SQL Editor ke result panel mein khulega.
select * from public.clean_company_help();
