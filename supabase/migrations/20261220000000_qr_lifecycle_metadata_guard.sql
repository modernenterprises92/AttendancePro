update public.qr_tokens
set qr_metadata = coalesce(qr_metadata, '{}'::jsonb) - array[
  'revoked_at',
  'archived_at',
  'rotated_at',
  'rotated_by',
  'replaced_by',
  'renewed_at',
  'renewed_by',
  'in_place_renewal'
]::text[]
where coalesce(qr_metadata, '{}'::jsonb) ?| array[
  'revoked_at',
  'archived_at',
  'rotated_at',
  'rotated_by',
  'replaced_by',
  'renewed_at',
  'renewed_by',
  'in_place_renewal'
];

create or replace function public.strip_qr_lifecycle_metadata()
returns trigger
language plpgsql
set search_path = pg_catalog, public
as $$
begin
  new.qr_metadata := coalesce(new.qr_metadata, '{}'::jsonb) - array[
	'revoked_at',
	'archived_at',
	'rotated_at',
	'rotated_by',
	'replaced_by',
	'renewed_at',
	'renewed_by',
	'in_place_renewal'
  ]::text[];
  return new;
end;
$$;

revoke all on function public.strip_qr_lifecycle_metadata() from public, anon, authenticated;

drop trigger if exists qr_tokens_strip_lifecycle_metadata on public.qr_tokens;
create trigger qr_tokens_strip_lifecycle_metadata
before insert or update on public.qr_tokens
for each row execute function public.strip_qr_lifecycle_metadata();
