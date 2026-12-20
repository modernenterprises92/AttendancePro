create table if not exists public.platform_google_drive_backups (
  id uuid primary key default gen_random_uuid(),
  created_at timestamptz not null default now(),
  created_by uuid references auth.users(id) on delete set null,
  drive_file_id text not null,
  file_name text not null,
  file_size_bytes bigint not null check (file_size_bytes between 0 and 20971520),
  schema_version text not null,
  exported_table_count integer not null check (exported_table_count >= 0),
  exported_row_count bigint not null check (exported_row_count >= 0),
  warnings jsonb not null default '[]'::jsonb
    check (jsonb_typeof(warnings) = 'array')
);

alter table public.platform_google_drive_backups enable row level security;
alter table public.platform_google_drive_backups force row level security;
revoke all on public.platform_google_drive_backups from public, anon, authenticated;
grant all on public.platform_google_drive_backups to service_role;

create index if not exists platform_google_drive_backups_created_at_idx
  on public.platform_google_drive_backups (created_at desc);

create or replace function public.get_application_backup_catalog()
returns jsonb
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
declare
  v_tables jsonb;
  v_excluded_tables jsonb;
  v_migrations jsonb := '[]'::jsonb;
  v_schema_version text := 'unknown';
  v_migration_metadata_available boolean := false;
begin
  select coalesce(
    jsonb_agg(
      jsonb_build_object(
        'name', discovered.table_name,
        'columns', discovered.columns,
        'primary_key_columns', discovered.primary_key_columns
      )
      order by discovered.table_name
    ),
    '[]'::jsonb
  )
  into v_tables
  from (
    select
      table_info.table_name,
      (
        select coalesce(
          jsonb_agg(
            jsonb_build_object(
              'name', column_info.column_name,
              'data_type', column_info.data_type,
              'udt_name', column_info.udt_name,
              'nullable', column_info.is_nullable = 'YES',
              'ordinal_position', column_info.ordinal_position
            )
            order by column_info.ordinal_position
          ),
          '[]'::jsonb
        )
        from information_schema.columns column_info
        where column_info.table_schema = 'public'
          and column_info.table_name = table_info.table_name
      ) as columns,
      (
        select coalesce(
          jsonb_agg(attribute.attname::text order by key_column.ordinality),
          '[]'::jsonb
        )
        from pg_catalog.pg_index primary_index
        cross join lateral unnest(primary_index.indkey)
          with ordinality as key_column(attnum, ordinality)
        join pg_catalog.pg_attribute attribute
          on attribute.attrelid = primary_index.indrelid
          and attribute.attnum = key_column.attnum
        where primary_index.indrelid = format('public.%I', table_info.table_name)::regclass
          and primary_index.indisprimary
          and key_column.ordinality <= primary_index.indnkeyatts
      ) as primary_key_columns
    from information_schema.tables table_info
    where table_info.table_schema = 'public'
      and table_info.table_type = 'BASE TABLE'
      and table_info.table_name not in (
        'attendance_attempts',
        'attendance_photos',
        'attendance_verifications',
        'employee_qr_credentials',
        'google_drive_connections',
        'google_drive_oauth_states',
        'platform_google_drive_backups',
        'qr_tokens',
        'schema_migrations',
        'user_devices'
      )
      and table_info.table_name !~* '(^|_)(auth|oauth|secret|secrets|credential|credentials|token|tokens|internal)(_|$)'
      and not exists (
        select 1
        from information_schema.columns sensitive_column
        where sensitive_column.table_schema = 'public'
          and sensitive_column.table_name = table_info.table_name
          and sensitive_column.column_name ~* '(^|_)(password|passwd|secret|secrets|token|tokens|credential|credentials|authorization|api_key|service_role_key|private_key|pin|pin_hash|push_token|otp|verification_code)(_|$)'
      )
  ) discovered;

  select coalesce(
    jsonb_agg(
      jsonb_build_object(
        'name', table_info.table_name,
        'reason',
        case
          when table_info.table_name in (
            'attendance_attempts',
            'attendance_photos',
            'attendance_verifications',
            'employee_qr_credentials',
            'google_drive_connections',
            'google_drive_oauth_states',
            'platform_google_drive_backups',
            'qr_tokens',
            'schema_migrations',
            'user_devices'
          )
          then 'internal, temporary, biometric-evidence, or credential data'
          when table_info.table_name ~* '(^|_)(auth|oauth|secret|secrets|credential|credentials|token|tokens|internal)(_|$)'
          then 'internal or sensitive table name'
          else 'contains a sensitive credential or token column'
        end
      )
      order by table_info.table_name
    ),
    '[]'::jsonb
  )
  into v_excluded_tables
  from information_schema.tables table_info
  where table_info.table_schema = 'public'
    and table_info.table_type = 'BASE TABLE'
    and (
      table_info.table_name in (
        'attendance_attempts',
        'attendance_photos',
        'attendance_verifications',
        'employee_qr_credentials',
        'google_drive_connections',
        'google_drive_oauth_states',
        'platform_google_drive_backups',
        'qr_tokens',
        'user_devices'
      )
      or table_info.table_name ~* '(^|_)(auth|oauth|secret|secrets|credential|credentials|token|tokens|internal)(_|$)'
      or exists (
        select 1
        from information_schema.columns sensitive_column
        where sensitive_column.table_schema = 'public'
          and sensitive_column.table_name = table_info.table_name
          and sensitive_column.column_name ~* '(^|_)(password|passwd|secret|secrets|token|tokens|credential|credentials|authorization|api_key|service_role_key|private_key|pin|pin_hash|push_token|otp|verification_code)(_|$)'
      )
    );

  if to_regclass('supabase_migrations.schema_migrations') is not null then
    begin
      execute
        'select coalesce(jsonb_agg(version order by version), ''[]''::jsonb) '
        'from supabase_migrations.schema_migrations'
      into v_migrations;
      v_migration_metadata_available := true;
      if jsonb_array_length(v_migrations) > 0 then
        v_schema_version := v_migrations ->> (jsonb_array_length(v_migrations) - 1);
      end if;
    exception when others then
      v_migrations := '[]'::jsonb;
      v_migration_metadata_available := false;
    end;
  end if;

  return jsonb_build_object(
    'schema_version', v_schema_version,
    'database_version', current_setting('server_version'),
    'migration_metadata_available', v_migration_metadata_available,
    'applied_migrations', v_migrations,
    'tables', v_tables,
    'excluded_tables', v_excluded_tables
  );
end;
$$;

revoke all on function public.get_application_backup_catalog() from public, anon, authenticated;
grant execute on function public.get_application_backup_catalog() to service_role;

notify pgrst, 'reload schema';

with catalog as (
  select public.get_application_backup_catalog() as data
)
select
  'BACKUP_CATALOG_READY' as setup_status,
  catalog.data->>'schema_version' as schema_version,
  jsonb_array_length(catalog.data->'tables') as eligible_table_count,
  jsonb_array_length(catalog.data->'excluded_tables') as excluded_table_count,
  catalog.data->>'migration_metadata_available' as migration_metadata_available,
  coalesce(connection.status, 'NOT_CONNECTED') as drive_status,
  connection.folder_name as drive_folder_name,
  latest_backup.created_at as latest_backup_at,
  latest_backup.file_name as latest_backup_file,
  latest_backup.drive_file_id as latest_drive_file_id,
  latest_backup.exported_row_count as latest_exported_rows
from catalog
left join public.google_drive_connections connection on connection.id = 1
left join lateral (
  select created_at, file_name, drive_file_id, exported_row_count
  from public.platform_google_drive_backups
  order by created_at desc
  limit 1
) latest_backup on true;
