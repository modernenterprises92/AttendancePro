begin;

select plan(20);

insert into public.companies (id, name, slug)
values
  ('11111111-1111-4111-8111-111111111111', 'Multi-site test', 'multi-site-test'),
  ('22222222-2222-4222-8222-222222222222', 'Other tenant test', 'other-tenant-test');

insert into public.company_branches (id, company_id, name)
values
  ('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaa1', '11111111-1111-4111-8111-111111111111', 'Site A'),
  ('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaa2', '11111111-1111-4111-8111-111111111111', 'Site B'),
  ('bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbb1', '22222222-2222-4222-8222-222222222222', 'Other tenant site');

insert into public.geofences (id, company_id, branch_id, name, latitude, longitude, radius_meters)
values
  ('cccccccc-cccc-4ccc-8ccc-ccccccccccc1', '11111111-1111-4111-8111-111111111111', 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaa1', 'Fence A', 19.1400, 72.9300, 100),
  ('cccccccc-cccc-4ccc-8ccc-ccccccccccc2', '11111111-1111-4111-8111-111111111111', 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaa2', 'Fence B', 19.1500, 72.9400, 100),
  ('cccccccc-cccc-4ccc-8ccc-ccccccccccc3', '11111111-1111-4111-8111-111111111111', null, 'Company-wide fence', 19.1550, 72.9450, 100),
  ('dddddddd-dddd-4ddd-8ddd-ddddddddddd1', '22222222-2222-4222-8222-222222222222', 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbb1', 'Other tenant fence', 19.1600, 72.9500, 100);

insert into public.employees (id, company_id, employee_code, full_name, branch_id, assigned_geofence_ids)
values (
  'eeeeeeee-eeee-4eee-8eee-eeeeeeeeeee1',
  '11111111-1111-4111-8111-111111111111',
  'MULTI-001',
  'Multi Site Employee',
  'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaa1',
  array[
    'cccccccc-cccc-4ccc-8ccc-ccccccccccc1'::uuid,
    'cccccccc-cccc-4ccc-8ccc-ccccccccccc2'::uuid
  ]
);

insert into public.employees (id, company_id, employee_code, full_name, branch_id, assigned_geofence_id)
values (
  'eeeeeeee-eeee-4eee-8eee-eeeeeeeeeee2',
  '11111111-1111-4111-8111-111111111111',
  'SINGLE-001',
  'Legacy Assignment Employee',
  'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaa1',
  'cccccccc-cccc-4ccc-8ccc-ccccccccccc1'
);

insert into public.employees (id, company_id, employee_code, full_name, assigned_geofence_ids)
values
  (
    'eeeeeeee-eeee-4eee-8eee-eeeeeeeeeee3',
    '11111111-1111-4111-8111-111111111111',
    'NO-BASE-BRANCH',
    'Multi Site Employee Without Base Branch',
    array['cccccccc-cccc-4ccc-8ccc-ccccccccccc2'::uuid]
  ),
  (
    'eeeeeeee-eeee-4eee-8eee-eeeeeeeeeee4',
    '11111111-1111-4111-8111-111111111111',
    'COMPANY-WIDE-FENCE',
    'Employee With Company-wide Fence',
    array['cccccccc-cccc-4ccc-8ccc-ccccccccccc3'::uuid]
  );

select is(
  (select cardinality(assigned_geofence_ids) from public.employees where id = 'eeeeeeee-eeee-4eee-8eee-eeeeeeeeeee1'),
  2,
  'employee retains multiple authorized geofence IDs'
);

select ok(
  (select assigned_geofence_id = any(assigned_geofence_ids) from public.employees where id = 'eeeeeeee-eeee-4eee-8eee-eeeeeeeeeee1'),
  'legacy single-geofence column mirrors a selected geofence'
);

select is(
  (select assigned_geofence_ids from public.employees where id = 'eeeeeeee-eeee-4eee-8eee-eeeeeeeeeee2'),
  array['cccccccc-cccc-4ccc-8ccc-ccccccccccc1'::uuid],
  'legacy single-geofence assignments are backfilled to the array'
);

select ok(
  public.employee_is_authorized_for_site(
    '11111111-1111-4111-8111-111111111111',
    'eeeeeeee-eeee-4eee-8eee-eeeeeeeeeee1',
    'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaa2'
  ),
  'site QR authorization accepts a selected non-base branch'
);

select ok(
  not public.employee_is_authorized_for_site(
    '11111111-1111-4111-8111-111111111111',
    'eeeeeeee-eeee-4eee-8eee-eeeeeeeeeee1',
    'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbb1'
  ),
  'site authorization cannot cross company boundaries'
);

select ok(
  public.employee_is_authorized_for_site(
    '11111111-1111-4111-8111-111111111111',
    'eeeeeeee-eeee-4eee-8eee-eeeeeeeeeee3',
    'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaa2'
  ),
  'an assigned branch geofence authorizes a site without requiring a primary branch'
);

select ok(
  public.employee_is_authorized_for_site(
    '11111111-1111-4111-8111-111111111111',
    'eeeeeeee-eeee-4eee-8eee-eeeeeeeeeee4',
    'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaa2'
  ),
  'an assigned company-wide geofence authorizes an active company branch'
);

select ok(
  position(
    '(v_employee.branch_id is not null or cardinality(v_employee.assigned_geofence_ids) > 0)'
    in pg_get_functiondef(
      'public.begin_zero_login_attendance_attempt(text,text,text,text,text,uuid,double precision,double precision,uuid,uuid)'::regprocedure
    )
  ) > 0,
  'kiosk site checks include authorized geofences when an employee has no base branch'
);

select is(
  public.match_employee_attendance_geofence(
    '11111111-1111-4111-8111-111111111111',
    'eeeeeeee-eeee-4eee-8eee-eeeeeeeeeee1',
    19.1500,
    72.9400
  ),
  'cccccccc-cccc-4ccc-8ccc-ccccccccccc2'::uuid,
  'GPS match resolves the employee authorized site'
);

update public.geofences
set is_active = false
where id = 'cccccccc-cccc-4ccc-8ccc-ccccccccccc2';

select ok(
  (
    select assigned_geofence_ids = array['cccccccc-cccc-4ccc-8ccc-ccccccccccc1'::uuid]
      and assigned_geofence_id = 'cccccccc-cccc-4ccc-8ccc-ccccccccccc1'::uuid
    from public.employees
    where id = 'eeeeeeee-eeee-4eee-8eee-eeeeeeeeeee1'
  ),
  'deactivating an assigned geofence removes it and resyncs the legacy assignment'
);

select throws_ok(
  $$update public.employees
    set assigned_geofence_ids = array['cccccccc-cccc-4ccc-8ccc-ccccccccccc2'::uuid]
    where id = 'eeeeeeee-eeee-4eee-8eee-eeeeeeeeeee1'$$,
  'P0001',
  'Every authorized geofence must belong to the employee company and be active',
  'inactive geofences cannot be assigned directly'
);

select is(
  public.match_employee_attendance_geofence(
    '11111111-1111-4111-8111-111111111111',
    'eeeeeeee-eeee-4eee-8eee-eeeeeeeeeee1',
    19.1500,
    72.9400
  ),
  null::uuid,
  'inactive assigned geofences cannot match attendance'
);

select ok(
  not public.employee_is_authorized_for_site(
    '11111111-1111-4111-8111-111111111111',
    'eeeeeeee-eeee-4eee-8eee-eeeeeeeeeee1',
    'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaa2'
  ),
  'inactive assigned sites cannot authorize a site QR'
);

update public.geofences
set is_active = true
where id = 'cccccccc-cccc-4ccc-8ccc-ccccccccccc2';

select is(
  public.match_employee_attendance_geofence(
    '11111111-1111-4111-8111-111111111111',
    'eeeeeeee-eeee-4eee-8eee-eeeeeeeeeee1',
    19.1700,
    72.9700
  ),
  null,
  'GPS outside every assigned geofence has no match'
);

select ok(
  exists (
    select 1
    from pg_trigger
    where tgrelid = 'public.attendance_attempts'::regclass
      and tgname = 'attendance_attempts_set_matched_geofence'
      and not tgisinternal
  ),
  'attendance attempts record the matched geofence'
);

select ok(
  exists (
    select 1
    from pg_trigger
    where tgrelid = 'public.attendance_records'::regclass
      and tgname = 'attendance_records_set_matched_geofences'
      and not tgisinternal
  ),
  'attendance records retain matched check-in and check-out sites'
);

select ok(
  exists (
    select 1
    from pg_trigger
    where tgrelid = 'public.attendance_events'::regclass
      and tgname = 'attendance_events_set_geofence_metadata'
      and not tgisinternal
  ),
  'attendance event payloads include matched-site metadata'
);

select throws_ok(
  $$update public.employees
    set assigned_geofence_ids = array['dddddddd-dddd-4ddd-8ddd-ddddddddddd1'::uuid]
    where id = 'eeeeeeee-eeee-4eee-8eee-eeeeeeeeeee1'$$,
  'P0001',
  'Every authorized geofence must belong to the employee company and be active',
  'cross-company geofence assignments are rejected'
);

select ok(
  not has_function_privilege(
    'authenticated',
    'public.employee_is_authorized_for_site(uuid,uuid,uuid)',
    'EXECUTE'
  ),
  'site authorization helper is not directly executable by authenticated clients'
);

select ok(
  not has_function_privilege(
    'authenticated',
    'public.match_employee_attendance_geofence(uuid,uuid,double precision,double precision)',
    'EXECUTE'
  ),
  'geofence matching helper is not directly executable by authenticated clients'
);

select * from finish();
rollback;
