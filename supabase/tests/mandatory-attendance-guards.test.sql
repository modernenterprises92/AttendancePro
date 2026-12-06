begin;

select plan(9);

select set_config('request.jwt.claim.sub', gen_random_uuid()::text, true);
select set_config('request.jwt.claim.role', 'authenticated', true);

select throws_ok(
  $$select public.record_attendance_event(
    gen_random_uuid(), 'CHECK_IN', 'legacy-check-in-key-0001',
    null::double precision, null::double precision, null::text, null::timestamptz
  )$$,
  'P0001',
  'CHECK_IN and CHECK_OUT require begin_attendance_attempt, face verification, and finalization',
  'seven-argument legacy RPC rejects check-in'
);

select throws_ok(
  $$select public.record_attendance_event(
    gen_random_uuid(), 'CHECK_OUT', 'legacy-check-out-key-0001',
    null::double precision, null::double precision, null::text
  )$$,
  'P0001',
  'CHECK_IN and CHECK_OUT require begin_attendance_attempt, face verification, and finalization',
  'six-argument legacy RPC rejects check-out'
);

select throws_ok(
  $$select public.begin_attendance_attempt(
    gen_random_uuid(), 'CHECK_IN', 'begin-attempt-key-000001',
    null::double precision, null::double precision, null::text
  )$$,
  'P0001',
  'Active company membership is required',
  'attempt cannot begin without active membership'
);

select throws_ok(
  $$select public.finalize_attendance_attempt(gen_random_uuid())$$,
  'P0001',
  'Attendance attempt was not found for this user',
  'unknown attempt cannot finalize'
);

select throws_ok(
  $$select public.admin_correct_attendance(
    gen_random_uuid(), gen_random_uuid(), current_date,
    'ABSENT'::public.attendance_status, null, null, 'test correction'
  )$$,
  'P0001',
  'Company admin permission required',
  'admin correction requires company admin membership'
);

select throws_ok(
  $$select public.set_employee_face_verification_required(
    gen_random_uuid(), gen_random_uuid(), false, 'test exemption'
  )$$,
  'P0001',
  'Company admin permission required',
  'only a company admin can change an employee face-verification requirement'
);

select ok(
  not has_function_privilege(
    'authenticated',
    'public.complete_attendance_attempt_verification(uuid,uuid,text,boolean,boolean,numeric,numeric,text,text,text,text,jsonb,text)',
    'EXECUTE'
  ),
  'authenticated clients cannot persist provider verification results'
);

select throws_ok(
  $$select public.set_employee_face_verification_required(
    gen_random_uuid(), gen_random_uuid(), false, 'x'
  )$$,
  'P0001',
  'A reason between 5 and 500 characters is required',
  'face-verification exemption audit reason must contain 5 to 500 characters'
);

select ok(
  exists (
    select 1
    from pg_constraint
    where conname = 'employees_attendance_mode_check'
      and conrelid = 'public.employees'::regclass
      and pg_get_constraintdef(oid) like '%QR_GPS%'
  ),
  'QR + GPS is allowed by the employee attendance mode constraint'
);

select * from finish();
rollback;
