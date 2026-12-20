begin;

select plan(4);

select ok(
  exists (
    select 1
    from pg_trigger trigger_row
    where trigger_row.tgrelid = 'public.attendance_photos'::regclass
      and trigger_row.tgname = 'attendance_photos_validate_tenant'
      and not trigger_row.tgisinternal
      and trigger_row.tgfoid = 'public.validate_attendance_evidence_tenant()'::regprocedure
  ),
  'attendance photos use the attempt-aware tenant validator'
);

select ok(
  exists (
    select 1
    from pg_trigger trigger_row
    where trigger_row.tgrelid = 'public.attendance_verifications'::regclass
      and trigger_row.tgname = 'attendance_verifications_validate_tenant'
      and not trigger_row.tgisinternal
      and trigger_row.tgfoid = 'public.validate_attendance_evidence_tenant()'::regprocedure
  ),
  'attendance verifications use the attempt-aware tenant validator'
);

select ok(
  not exists (
    select 1
    from pg_trigger
    where tgrelid = 'public.attendance_photos'::regclass
      and tgname = 'attendance_photos_validate_tenant_links'
      and not tgisinternal
  ),
  'legacy attendance photo record-only validator is removed'
);

select ok(
  not exists (
    select 1
    from pg_trigger
    where tgrelid = 'public.attendance_verifications'::regclass
      and tgname = 'attendance_verifications_validate_tenant_links'
      and not tgisinternal
  ),
  'legacy verification record-only validator is removed'
);

select * from finish();
rollback;
