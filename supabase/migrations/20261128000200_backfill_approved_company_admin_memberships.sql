with approved_applications as (
  select distinct on (application.id)
    application.applicant_id,
    (review_log.after_state ->> 'company_id')::uuid as company_id
  from public.company_applications application
  join public.audit_logs review_log
    on review_log.entity_type = 'company_application'
   and review_log.entity_id = application.id
   and review_log.action = 'REVIEW_COMPANY_APPLICATION'
  where application.status = 'APPROVED'
    and review_log.after_state ->> 'status' = 'APPROVED'
    and review_log.after_state ->> 'company_id' ~*
      '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
  order by application.id, review_log.created_at desc
)
insert into public.company_members (company_id, user_id, role)
select approved.company_id, approved.applicant_id, 'COMPANY_ADMIN'
from approved_applications approved
join public.companies company on company.id = approved.company_id
where not exists (
  select 1
  from public.company_members membership
  where membership.company_id = approved.company_id
    and membership.user_id = approved.applicant_id
)
on conflict (company_id, user_id) do nothing;
