create table if not exists public.google_drive_oauth_states (
  state_hash text primary key,
  user_id uuid not null references auth.users(id) on delete cascade,
  return_origin text not null,
  expires_at timestamptz not null,
  created_at timestamptz not null default now(),
  constraint google_drive_oauth_states_hash_format
    check (state_hash ~ '^[A-Za-z0-9_-]{43}$'),
  constraint google_drive_oauth_states_origin_format
    check (return_origin ~ '^https?://[^/]+$')
);

create index if not exists google_drive_oauth_states_expires_at_idx
  on public.google_drive_oauth_states (expires_at);

alter table public.google_drive_oauth_states enable row level security;
alter table public.google_drive_oauth_states force row level security;
revoke all on public.google_drive_oauth_states from public, anon, authenticated;
grant all on public.google_drive_oauth_states to service_role;

create table if not exists public.google_drive_connections (
  id smallint primary key default 1,
  status text not null default 'NOT_CONNECTED',
  connected_email text,
  folder_id text,
  folder_name text,
  refresh_token_ciphertext text,
  connected_by uuid references auth.users(id) on delete set null,
  connected_at timestamptz,
  last_verified_at timestamptz,
  updated_at timestamptz not null default now(),
  constraint google_drive_connections_singleton check (id = 1),
  constraint google_drive_connections_status_check
    check (status in ('NOT_CONNECTED', 'CONNECTED', 'CONNECTION_FAILED', 'TOKEN_EXPIRED', 'DISCONNECTED')),
  constraint google_drive_connections_connected_token_check
    check (status <> 'CONNECTED' or refresh_token_ciphertext is not null),
  constraint google_drive_connections_disconnected_token_check
    check (status <> 'DISCONNECTED' or refresh_token_ciphertext is null)
);

alter table public.google_drive_connections enable row level security;
alter table public.google_drive_connections force row level security;
revoke all on public.google_drive_connections from public, anon, authenticated;
grant all on public.google_drive_connections to service_role;
