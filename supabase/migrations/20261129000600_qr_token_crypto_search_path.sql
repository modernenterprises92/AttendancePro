alter function public.create_attendance_qr_token(uuid, integer, integer)
  set search_path = public, extensions;

alter function public.record_attendance_event(uuid, text, text, double precision, double precision, text)
  set search_path = public, extensions;

notify pgrst, 'reload schema';
