alter type public.attendance_status add value if not exists 'REMOTE';
alter type public.attendance_status add value if not exists 'LEAVE';
alter type public.attendance_status add value if not exists 'REGULARIZED';

grant select on table public.subscription_plans to service_role;
