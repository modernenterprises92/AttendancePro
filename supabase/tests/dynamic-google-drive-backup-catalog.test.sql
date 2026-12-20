begin;

select plan(6);

create table public.backup_catalog_probe (
  id uuid primary key,
  feature_column_added_later text
);

create table public.backup_catalog_sensitive_probe (
  id uuid primary key,
  access_token text
);

select ok(
  has_function_privilege('service_role', 'public.get_application_backup_catalog()', 'EXECUTE'),
  'only the service role can execute the backup catalog RPC'
);

select ok(
  not has_function_privilege('authenticated', 'public.get_application_backup_catalog()', 'EXECUTE'),
  'authenticated users cannot execute the backup catalog RPC'
);

select ok(
  (public.get_application_backup_catalog() -> 'tables')
    @> '[{"name":"backup_catalog_probe"}]'::jsonb,
  'new public application tables are discovered dynamically'
);

select ok(
  exists (
    select 1
    from jsonb_array_elements(public.get_application_backup_catalog() -> 'tables') as table_info(value)
    where table_info.value ->> 'name' = 'backup_catalog_probe'
      and table_info.value -> 'columns' @> '[{"name":"feature_column_added_later"}]'::jsonb
  ),
  'new columns are included in the discovered schema metadata'
);

select ok(
  not exists (
    select 1
    from jsonb_array_elements(public.get_application_backup_catalog() -> 'tables') as table_info(value)
    where table_info.value ->> 'name' = 'backup_catalog_sensitive_probe'
  ),
  'tables with token columns are excluded automatically'
);

select ok(
  exists (
    select 1
    from jsonb_array_elements(public.get_application_backup_catalog() -> 'excluded_tables') as excluded(value)
    where excluded.value ->> 'name' = 'google_drive_connections'
  ),
  'Google Drive encrypted credential storage is explicitly excluded'
);

select * from finish();
rollback;
