create or replace function public.attendance_face_evidence_is_valid(
  p_provider_payload jsonb,
  p_minimum_confidence numeric
)
returns boolean
language plpgsql
immutable
set search_path = public, pg_temp
as $$
declare
  v_face_count jsonb;
  v_confidence jsonb;
  v_http_status jsonb;
begin
  if p_provider_payload is null
    or p_minimum_confidence is null
    or p_minimum_confidence not between 0 and 1
    or p_provider_payload->>'verified' is distinct from 'true'
    or p_provider_payload->>'face_match_verified' is distinct from 'true'
    or p_provider_payload->>'matched' is distinct from 'true'
    or p_provider_payload->>'identity_verified' is distinct from 'true'
    or p_provider_payload->>'liveness_verified' is distinct from 'true'
    or p_provider_payload->>'spoof_detected' = 'true'
    or p_provider_payload->>'low_quality' is distinct from 'false' then
    return false;
  end if;

  v_face_count := p_provider_payload->'face_count';
  if v_face_count is not null and v_face_count <> 'null'::jsonb then
    return jsonb_typeof(v_face_count) = 'number' and v_face_count = '1'::jsonb;
  end if;

  v_http_status := p_provider_payload->'provider_http_status';
  v_confidence := p_provider_payload->'normalized_confidence';
  return (
    p_provider_payload->>'enrolled' = 'true'
    or p_provider_payload->>'enrollment_confirmed' = 'true'
  )
    and case
      when jsonb_typeof(v_http_status) = 'number' then
        (v_http_status #>> '{}')::numeric between 200 and 299
      else false
    end
    and case
      when jsonb_typeof(v_confidence) = 'number' then
        (v_confidence #>> '{}')::numeric between p_minimum_confidence and 1
      else false
    end;
end;
$$;

revoke all on function public.attendance_face_evidence_is_valid(jsonb, numeric)
  from public, anon, authenticated;
grant execute on function public.attendance_face_evidence_is_valid(jsonb, numeric)
  to service_role;

create or replace function public.complete_attendance_attempt_verification(
  p_attempt_id uuid,
  p_company_id uuid,
  p_employee_id uuid,
  p_verification_id uuid,
  p_status text,
  p_identity_verified boolean,
  p_liveness_verified boolean,
  p_confidence numeric,
  p_minimum_confidence numeric,
  p_subject_id text,
  p_provider_request_id text,
  p_provider_model text,
  p_challenge_id text,
  p_provider_payload jsonb,
  p_failure_reason text default null
)
returns text
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_attempt public.attendance_attempts%rowtype;
  v_verification public.attendance_verifications%rowtype;
  v_status text := p_status;
begin
  if coalesce(auth.role(), '') <> 'service_role' then
    raise exception 'Trusted verification service required';
  end if;

  select * into v_attempt
  from public.attendance_attempts
  where id = p_attempt_id
    and company_id = p_company_id
    and employee_id = p_employee_id
  for update;
  if not found then
    raise exception 'Verification attempt does not match its company and employee';
  end if;

  select * into v_verification
  from public.attendance_verifications
  where id = p_verification_id
    and attendance_attempt_id = p_attempt_id
    and company_id = p_company_id
    and employee_id = p_employee_id
  for update;
  if not found then
    raise exception 'Verification evidence does not match its attempt, company, and employee';
  end if;

  if v_status = 'VERIFIED'
    and not public.attendance_face_evidence_is_valid(p_provider_payload, p_minimum_confidence) then
    v_status := 'FAILED';
  end if;

  return public.complete_attendance_attempt_verification(
    p_attempt_id,
    p_verification_id,
    v_status,
    p_identity_verified,
    p_liveness_verified,
    p_confidence,
    p_minimum_confidence,
    p_subject_id,
    p_provider_request_id,
    p_provider_model,
    p_challenge_id,
    p_provider_payload,
    p_failure_reason
  );
end;
$$;

revoke all on function public.complete_attendance_attempt_verification(
  uuid, uuid, uuid, uuid, text, boolean, boolean, numeric, numeric, text, text, text, text, jsonb, text
) from public, anon, authenticated;
grant execute on function public.complete_attendance_attempt_verification(
  uuid, uuid, uuid, uuid, text, boolean, boolean, numeric, numeric, text, text, text, text, jsonb, text
) to service_role;

create or replace function public.complete_zero_login_face_verification(
  p_attempt_id uuid,
  p_company_id uuid,
  p_employee_id uuid,
  p_verification_id uuid,
  p_status text,
  p_identity_verified boolean,
  p_liveness_verified boolean,
  p_confidence numeric,
  p_minimum_confidence numeric,
  p_subject_id text,
  p_provider_request_id text,
  p_provider_model text,
  p_challenge_id text,
  p_provider_payload jsonb,
  p_failure_reason text default null
)
returns text
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_attempt public.attendance_attempts%rowtype;
  v_verification public.attendance_verifications%rowtype;
  v_status text := p_status;
begin
  if coalesce(auth.role(), '') <> 'service_role' then
    raise exception 'Trusted verification service required';
  end if;

  select * into v_attempt
  from public.attendance_attempts
  where id = p_attempt_id
    and company_id = p_company_id
    and employee_id = p_employee_id
    and user_id is null
    and source in ('web_qr_pin', 'supervisor_kiosk')
  for update;
  if not found then
    raise exception 'Zero-login verification attempt does not match its company and employee';
  end if;

  select * into v_verification
  from public.attendance_verifications
  where id = p_verification_id
    and attendance_attempt_id = p_attempt_id
    and company_id = p_company_id
    and employee_id = p_employee_id
  for update;
  if not found then
    raise exception 'Verification evidence does not match its attempt, company, and employee';
  end if;

  if v_status = 'VERIFIED'
    and not public.attendance_face_evidence_is_valid(p_provider_payload, p_minimum_confidence) then
    v_status := 'FAILED';
  end if;

  return public.complete_zero_login_face_verification(
    p_attempt_id,
    p_verification_id,
    v_status,
    p_identity_verified,
    p_liveness_verified,
    p_confidence,
    p_minimum_confidence,
    p_subject_id,
    p_provider_request_id,
    p_provider_model,
    p_challenge_id,
    p_provider_payload,
    p_failure_reason
  );
end;
$$;

revoke all on function public.complete_zero_login_face_verification(
  uuid, uuid, uuid, uuid, text, boolean, boolean, numeric, numeric, text, text, text, text, jsonb, text
) from public, anon, authenticated;
grant execute on function public.complete_zero_login_face_verification(
  uuid, uuid, uuid, uuid, text, boolean, boolean, numeric, numeric, text, text, text, text, jsonb, text
) to service_role;

create or replace function public.finalize_zero_login_attendance_attempt(
  p_attempt_id uuid,
  p_company_id uuid,
  p_employee_id uuid
)
returns jsonb
language plpgsql
security definer
set search_path = public, extensions, pg_temp
as $$
declare
  v_attempt public.attendance_attempts%rowtype;
begin
  if coalesce(auth.role(), '') <> 'service_role' then
    raise exception 'Trusted attendance service required';
  end if;

  select * into v_attempt
  from public.attendance_attempts
  where id = p_attempt_id
    and company_id = p_company_id
    and employee_id = p_employee_id
    and user_id is null
    and source in ('web_qr_pin', 'supervisor_kiosk')
  for update;
  if not found then
    raise exception 'Attendance attempt does not match its company and employee';
  end if;

  return public.finalize_zero_login_attendance_attempt(p_attempt_id);
end;
$$;

revoke all on function public.finalize_zero_login_attendance_attempt(uuid, uuid, uuid)
  from public, anon, authenticated;
grant execute on function public.finalize_zero_login_attendance_attempt(uuid, uuid, uuid)
  to service_role;
