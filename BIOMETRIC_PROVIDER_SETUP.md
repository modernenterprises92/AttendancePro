# Biometric Provider Adapter Setup

## Important

Attendance Pro does not simulate face matching or liveness. Until a real provider implements this contract and is configured, enrollment and selfie verification are unavailable. Selfie verification is optional: attendance may be recorded without a face result, but it remains unverified.

The provider receives temporary private image URLs and employee/company identifiers. Complete a privacy, data-processing, retention, residency, and security review with the provider before enabling it.

## Required Supabase secrets

Configure these only as Supabase Edge Function secrets:

| Secret | Requirement |
|---|---|
| `FACE_VERIFICATION_URL` | HTTPS endpoint implementing `enroll`, `verify`, and `delete` actions. |
| `FACE_VERIFICATION_SECRET` | High-entropy shared secret used for request bearer authentication and response HMAC verification. |
| `FACE_VERIFICATION_MIN_CONFIDENCE` | Optional decimal from `0` to `1`; defaults to `0.8`. Confirm that the provider uses this scale. |
| `ALLOWED_APP_ORIGINS` | Comma-separated exact trusted browser origins. |

Do not set these as `VITE_` variables. Never expose the Supabase service-role key or provider secret in browser code, logs, source control, or support tickets.

Deploy:

```powershell
npx supabase functions deploy manage-biometric-enrollment
npx supabase functions deploy verify-attendance
npx supabase functions deploy delete-attendance-verification
npx supabase functions deploy cleanup-attendance-verifications
```

## Request contract

All actions are POST JSON requests to `FACE_VERIFICATION_URL`. The Edge Function adds:

```http
Authorization: Bearer <FACE_VERIFICATION_SECRET>
Content-Type: application/json
```

The `challenge_id` is a fresh UUID for each request. When an image is included, the provider receives a 60-second signed URL. Fetch it promptly; do not log, persist, share, or reuse it.

### Enrollment

```json
{
  "action": "enroll",
  "challenge_id": "request-specific-uuid",
  "image_url": "short-lived-private-signed-url",
  "employee_id": "employee-uuid",
  "company_id": "company-uuid",
  "existing_subject_id": null
}
```

Successful response body:

```json
{
  "challenge_id": "request-specific-uuid",
  "issued_at": "2026-11-29T08:54:00Z",
  "request_id": "provider-unique-request-id",
  "enrolled": true,
  "subject_id": "opaque-provider-subject",
  "liveness_verified": true,
  "confidence": 0.96,
  "model": "provider-model-version"
}
```

Re-enrollment includes the existing subject ID. The provider should atomically replace or securely delete the old provider-side template. The application stores only the opaque subject ID and enrollment/consent status.

### Attendance verification

```json
{
  "action": "verify",
  "challenge_id": "request-specific-uuid",
  "image_url": "short-lived-private-signed-url",
  "employee_id": "employee-uuid",
  "attendance_record_id": "attendance-record-uuid",
  "company_id": "company-uuid"
}
```

Successful match response body:

```json
{
  "challenge_id": "request-specific-uuid",
  "issued_at": "2026-11-29T08:54:00Z",
  "request_id": "provider-unique-request-id",
  "verified": true,
  "identity_verified": true,
  "subject_id": "same-opaque-provider-subject-as-enrollment",
  "liveness_verified": true,
  "confidence": 0.96,
  "model": "provider-model-version"
}
```

The Edge Function independently requires the returned subject ID to equal the employee’s currently enrolled subject and confidence to meet the configured threshold. Client input cannot set trusted verification fields.

### Template deletion

```json
{
  "action": "delete",
  "challenge_id": "request-specific-uuid",
  "employee_id": "employee-uuid",
  "company_id": "company-uuid",
  "subject_id": "opaque-provider-subject"
}
```

Successful deletion response body:

```json
{
  "challenge_id": "request-specific-uuid",
  "issued_at": "2026-11-29T08:54:00Z",
  "request_id": "provider-unique-request-id",
  "deleted": true
}
```

The app considers a template deleted only after `deleted` is exactly `true`. If the provider is unavailable or does not confirm deletion, consent is revoked locally and deletion remains visibly pending for retry.

## Required response authentication and freshness

For every success response, sign the exact UTF-8 response body bytes before JSON parsing:

```text
signature = lowercase_hex(HMAC-SHA256(FACE_VERIFICATION_SECRET, raw_response_body))
```

Return the signature header:

```http
X-Face-Provider-Signature: sha256=<64 lowercase hexadecimal characters>
```

Every response must contain:

- The exact `challenge_id` from that request.
- `issued_at` in parseable RFC 3339/ISO timestamp form. The app allows at most 30 seconds in the future and rejects responses older than 120 seconds.
- A non-empty provider `request_id`, no longer than 200 characters. It must be unique for provider operations.
- Action-specific fields listed above.

The response body is limited to 32 KiB. Provider requests time out after 15 seconds. A timeout, invalid signature, stale challenge, missing request ID, wrong subject, failed liveness, or low confidence is not a successful verification.

## Provider and privacy requirements

- Keep biometric templates on the provider side in a protected, tenant-safe store.
- Bind subject IDs to the employee and company identifiers passed by the server.
- Do not use client-submitted confidence, identity, liveness, or verified fields.
- Securely delete transient selfies after processing unless a separately approved retention policy requires otherwise.
- Do not log signed URLs, image data, secrets, or templates.
- Support idempotent deletion/retry; deletion can be retried after an ambiguous network timeout.
- Test incorrect employee, incorrect subject, liveness failure, threshold boundary, replayed/stale challenge, wrong HMAC, timeout, provider outage, re-enrollment and deletion before production.
- Keep provider request IDs and non-biometric audit metadata only as long as needed by the organization’s audit policy.

## Status and deployment

The repository provides the application-side adapter, not a provider implementation. No provider credentials are included, and no live provider call has been made. Validate the provider contract in a staging environment before enabling it for real employees.
