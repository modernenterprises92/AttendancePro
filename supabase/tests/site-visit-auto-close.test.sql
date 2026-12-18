begin;

select plan(5);

insert into public.companies (id, name, slug)
values ('33333333-3333-4333-8333-333333333333', 'Site visit trigger test', 'site-visit-trigger-test');

insert into public.employees (id, company_id, employee_code, full_name)
values (
  'eeeeeeee-eeee-4eee-8eee-eeeeeeeeeee5',
  '33333333-3333-4333-8333-333333333333',
  'VISIT-001',
  'Site Visit Test Employee'
);

insert into public.attendance_site_visits (
  id, company_id, employee_id, attendance_date, site_name,
  gps_lat, gps_lng, check_in_at, verification_method, verified_at
)
values (
  'ffffffff-ffff-4fff-8fff-fffffffffff1',
  '33333333-3333-4333-8333-333333333333',
  'eeeeeeee-eeee-4eee-8eee-eeeeeeeeeee5',
  date '2026-12-18',
  'Site A',
  19.14,
  72.93,
  timestamptz '2026-12-18 09:00:00+00',
  'REMOTE_GPS',
  timestamptz '2026-12-18 09:00:00+00'
);

select ok(
  (select check_out_at is null
   from public.attendance_site_visits
   where id = 'ffffffff-ffff-4fff-8fff-fffffffffff1'),
  'site visit remains open before the next payroll attendance check-in'
);

insert into public.attendance_records (
  id, company_id, employee_id, attendance_date, check_in_at,
  check_in_lat, check_in_lng, idempotency_key
)
values (
  'ffffffff-ffff-4fff-8fff-fffffffffff2',
  '33333333-3333-4333-8333-333333333333',
  'eeeeeeee-eeee-4eee-8eee-eeeeeeeeeee5',
  date '2026-12-18',
  timestamptz '2026-12-18 10:00:00+00',
  19.15,
  72.94,
  'site-visit-trigger-check-in'
);

select is(
  (select check_out_at
   from public.attendance_site_visits
   where id = 'ffffffff-ffff-4fff-8fff-fffffffffff1'),
  timestamptz '2026-12-18 10:00:00+00',
  'the next normal attendance check-in closes the open site visit'
);

select is(
  (select duration_minutes
   from public.attendance_site_visits
   where id = 'ffffffff-ffff-4fff-8fff-fffffffffff1'),
  60,
  'auto-close computes the visit duration in whole minutes'
);

select is(
  (select closure_reason
   from public.attendance_site_visits
   where id = 'ffffffff-ffff-4fff-8fff-fffffffffff1'),
  'AUTO_CLOSED_ON_NEXT_CHECK_IN',
  'the visit snapshot records why it was closed'
);

select is(
  (select attendance_record_id
   from public.attendance_site_visits
   where id = 'ffffffff-ffff-4fff-8fff-fffffffffff1'),
  'ffffffff-ffff-4fff-8fff-fffffffffff2'::uuid,
  'auto-closed visit is linked to the existing payroll attendance record'
);

select * from finish();
rollback;
