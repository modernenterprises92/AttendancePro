begin;

select plan(3);

select ok(
  position(
    '''site_gps_lat''' in pg_get_functiondef(
      'public.get_public_attendance_qr_info(text)'::regprocedure
    )
  ) > 0,
  'public QR info includes the site QR latitude snapshot'
);

select ok(
  position(
    '''site_gps_lng''' in pg_get_functiondef(
      'public.get_public_attendance_qr_info(text)'::regprocedure
    )
  ) > 0,
  'public QR info includes the site QR longitude snapshot'
);

select ok(
  has_function_privilege(
    'service_role',
    'public.get_public_attendance_qr_info(text)',
    'EXECUTE'
  )
  and not has_function_privilege(
    'authenticated',
    'public.get_public_attendance_qr_info(text)',
    'EXECUTE'
  ),
  'QR location metadata is only exposed through the trusted service role'
);

select * from finish();
rollback;
