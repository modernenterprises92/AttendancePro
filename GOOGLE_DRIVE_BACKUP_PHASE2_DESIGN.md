# Google Drive Database Backup — Phase 2 Architecture and Rollout Plan

Status: **DESIGN ONLY — approval required before implementation**

Prepared: 2026-12-11

This design builds on [the completed Google Drive implementation audit](./GOOGLE_DRIVE_COMPLETE_AUDIT.md). It does not recreate or change the existing OAuth connection. No production code, database, secrets, or deployment were changed while preparing this document.

## 1. Decision summary

Build an off-site **logical PostgreSQL backup** pipeline using a dedicated server-side worker that runs a version-matched `pg_dump`/Supabase CLI, encrypts the archive independently of Google OAuth, and uploads it to the already-connected private `AttendancePro_Backups` Drive folder using resumable uploads.

Do not run `pg_dump` in the browser or a Supabase Edge Function. Edge Functions remain the authenticated control plane; a container with PostgreSQL tools performs long-running dump, verification, encryption, upload, retention, and staging-restore work.

The Drive copy is a **logical database backup**, not a physical Supabase platform snapshot or a complete Supabase-project export. Keep Supabase-managed backups/PITR enabled where available; the Drive archive is an additional off-site recovery copy.

### Proposed defaults (approval needed)

- Run one full logical backup per day and one additional full weekly backup.
- Use UTC for stored run timestamps; default schedules are 02:00 daily and 03:00 Sunday weekly, configurable by Super Admin.
- Initial retention proposal: 30 daily, 12 weekly, and 30 days for manual backups. This needs product-owner approval and must be editable.
- Keep production restore disabled in the application. Restore tests and any app-assisted restore target staging only.
- Use two distinct Super Admin approvals for any future production-restore runbook, in addition to the out-of-band change approval. Production restore is not part of this phase.
- Proposed execution platform: Google Cloud Run Jobs + Cloud Scheduler + Secret Manager. Confirm that this is acceptable and that the project can reach the Supabase database endpoint.

## 2. P0 gate: existing Drive connection

The current audit records these as unresolved P0 deployment/verification items:

1. Apply the existing Drive migration to the intended project after reviewing its migration history.
2. Set and verify the existing OAuth secrets and exact trusted origins.
3. Deploy the existing `google-drive-oauth` Edge Function with gateway JWT verification disabled only for its public OAuth callback; retain its in-function user and Super Admin checks.
4. Verify the frontend, Edge Function, migration, and Google OAuth client all target the same Supabase project.
5. In staging, test connect/consent, private-folder creation, refresh, temporary upload/delete, disconnect/revocation, denied consent, invalid/expired state, and non-Super Admin denial.

These are external deployment tasks; repository evidence cannot prove they are complete. No Supabase, Google Cloud, Vercel, or Google account credentials/deployment access were provided for this audit. **P0 is therefore still blocked, not resolved.** Do not deploy Phase 2 or claim the existing Drive integration is production-verified until the checklist above has recorded results against a disposable/staging project.

The existing OAuth implementation must remain backward-compatible. Phase 2 adds new tables, worker endpoints, and UI/API actions; it must not change existing OAuth request/response contracts, callback URI, state flow, scopes, or token-encryption format.

## 3. Architecture

```text
Super Admin browser
    | Supabase session; no DB password, Google token, or encryption private key
    v
New backup-admin Edge Function
    | validates user + SUPER_ADMIN; queues jobs and records approvals
    v
Supabase control tables <---- Cloud Scheduler (OIDC) ----> Cloud Run backup worker
                                                            | pg_dump over TLS
                                                            v
                                                     Supabase Postgres
                                                            |
                     age public-key encryption <-------------+
                                                            |
                     private Drive folder <--- resumable upload session
                             ^
                             | new server-only Drive transfer/token broker
                             | authenticates worker service identity; uses existing
                             | encrypted OAuth refresh token server-side
                             +---- google_drive_connections (existing table)
```

### Components and boundaries

1. **Existing OAuth Edge Function and connection table:** unchanged. They continue to own OAuth state and the encrypted refresh token.
2. **Backup admin Edge Function:** new authenticated browser API. It validates `auth.getUser()` and current `platform_roles.role = 'SUPER_ADMIN'` on every request. It can read status/history, change allowed schedule/retention settings, queue a manual backup, and create explicit restore-approval records. It never returns connection ciphertext, database secrets, access tokens, or upload-session URLs.
3. **Backup transfer broker:** a new service-to-service-only endpoint, separate from the browser API. It authenticates the worker's Google Cloud service identity using a short-lived OIDC identity token with an exact audience and service-account allow-list. It can create/complete resumable Drive uploads, read the configured private folder, refresh Google access internally, and issue constrained download/upload operations for a particular backup run. No browser-origin/CORS access is granted. Never place bearer tokens or resumable session URLs in logs.
4. **Cloud Run backup worker:** a container with pinned, compatible PostgreSQL/Supabase CLI and `age` versions. It reads a queued run, acquires the global lock, runs the database export, validates its contents, encrypts to the configured public recipient, calculates SHA-256 over the final encrypted artifact, uploads it, verifies the uploaded bytes, and writes status/audit metadata.
5. **Cloud Scheduler:** invokes the worker with OIDC on configured daily/weekly windows. The worker also consumes manual jobs from the queue. The scheduler has no database password or Google OAuth refresh token.
6. **Supabase control schema:** additive tables/RPCs for schedule configuration, run queue/history, lease/lock, restore approvals, and audit events. Client roles receive no direct writes; browser mutations use the admin Edge Function, worker mutations use narrowly scoped service credentials/RPCs.
7. **Restore worker/job:** a separately authorized operation, with a different service identity and restore-only access to the private decryption key. Its only automatic database target is a preconfigured staging project. Production database credentials are not mounted into this job.

The browser will see ordinary job metadata (including Drive file ID where authorized), never database credentials, OAuth secrets/tokens, encryption keys, decrypted dumps, or resumable upload URLs.

## 4. Backup format and completeness

### Chosen mechanism

Use the Supabase-documented logical dump workflow as the compatibility baseline, with the exact source project tested before deployment. Supabase documents separate role-only, schema, and data exports. For projects where the platform's CLI wrapper omits an object required by this project, use a reviewed `pg_dump` invocation against the direct connection or supported session pooler and record the precise scope. Do not replace the export with table-by-table REST/Data API reads.

For a single PostgreSQL database, `pg_dump` custom format (`-Fc`) is the preferred general archive candidate: it is compressed, supports object listing/selective restore, and is consumed by `pg_restore`. A Supabase-aware role/schema/data bundle may instead be required where managed-role filtering or provider restrictions make a raw archive unsafe. The exact artifact format is a staging-validation decision, not an assumption.

Capture and verify, to the maximum supported by the Supabase project:

- schema definitions and table data across required schemas;
- sequences and large objects where used;
- indexes, primary/foreign/check constraints, triggers, policies, functions, and grants that are part of the database export;
- required custom role definitions without attempting to export or restore Supabase-managed roles/passwords;
- installed extension names/versions and required project migration history as a separate manifest or migration artifact.

The worker must fail a run if an expected schema/object is omitted, the export exits unsuccessfully, or archive listing/integrity checks fail. Expected object coverage is maintained as a reviewed allow-list/manifest derived from staging; never silently treat an incomplete dump as successful.

### Known Supabase limitations

- `pg_dump` exports one database, not a whole PostgreSQL cluster. Cluster-wide objects such as roles/tablespaces require separate treatment. Supabase documents separate role-only output and notes that custom-role passwords may need to be reset after restore; Supabase-managed roles must not be recreated as if they were user-owned.
- An extension's SQL definition does not include its server-side shared libraries/control files. The destination must support and enable compatible extensions before restore.
- Supabase-managed schemas (`auth`, `storage`, `realtime`, and other internal schemas) have provider-owned objects. Custom triggers/policies on these schemas can require separate migration/diff handling. Validate the actual CLI dump and restore behavior; do not overwrite platform-managed objects indiscriminately.
- Database backups do not include Storage object bytes. Database metadata for buckets/files is not the objects themselves. A separate Storage-object backup/restore design is required if the recovery objective includes uploaded employee images or other files.
- Auth provider configuration, API keys, Edge Function deployments/secrets, project settings, network restrictions, and other Supabase service configuration are not fully represented by a SQL dump. Reprovision them from secured infrastructure/configuration procedures.
- A logical dump is not equivalent to Supabase physical backups/PITR, and does not provide PITR's WAL-based recovery. Keep native backups/PITR as a separate control where the plan supports them.
- Extension, role, encryption-root-key, auth, storage, and migration-history requirements must be verified in a clean staging Supabase project before relying on recovery.

The UI and report must call this feature a **database logical backup**, not “complete Supabase project backup.” Scope for Storage object bytes and project configuration needs a separate owner decision.

## 5. Encryption, integrity, and upload

### Encryption

- Encrypt the finished dump before it leaves the worker using `age` public-key encryption (or an equivalently reviewed streaming envelope-encryption format).
- The worker receives only one or more public recipient keys. Keep the matching private identity in a restore-only Secret Manager secret with tightly restricted access and offline recovery escrow.
- Do not derive encryption from OAuth or reuse `GOOGLE_TOKEN_ENCRYPTION_KEY`.
- Do not put private keys/passphrases in the repository, database, browser, artifact, logs, or ordinary worker environment. Mount them only in the isolated restore job at run time.
- Support key rotation by encrypting new archives to the active and retiring public recipients during transition; retain the old private key until every backup encrypted only to it expires and a verified replacement backup exists. Test recovery from escrow.

### SHA-256 and tamper evidence

- Stream the final encrypted artifact through SHA-256 and record digest, byte size, format, encryption recipient/key version, source project identifier, PostgreSQL/client versions, run ID, and start/end timestamps in the manifest/history.
- For end-to-end verification, download the uploaded Drive object through the server-side broker and recompute SHA-256; compare digest and byte size before setting status `SUCCEEDED`. Drive's own metadata/checksum is not a substitute for the required SHA-256 verification.
- On restore, verify SHA-256 before decryption, then require authenticated decryption and a successful archive listing before any database connection is opened.
- Sign the manifest with a separate KMS-managed signing key or equivalent so a compromised database record cannot silently rewrite both its digest and metadata. Store signature/key version with the run record.
- Never log dump contents, credentials, refresh tokens, access tokens, private keys, signed URLs, or resumable session URLs.

### Drive upload and permissions

- Use the existing OAuth account and app-owned private `AttendancePro_Backups` folder. Preserve the existing `drive.file` scope and folder metadata.
- Use Drive's resumable upload flow for potentially large artifacts. Enforce an upload size limit, retry/backoff, idempotency key, resumable-session expiry handling, and orphan cleanup.
- Backups remain private; do not create public links or share the folder. Restrict the Google account with MFA and limit other collaborators.
- File name proposal: `attendancepro_<environment>_<daily|weekly|manual>_<UTC timestamp>_<run-id>.dump.age`. Avoid employee/company names or other PII in names/Drive metadata.
- Treat the Drive file ID as operational metadata, not an authorization mechanism. Every history/download/delete/restore action still requires server-side Super Admin authorization.

## 6. Scheduling, jobs, retention, notifications

### Schedule and manual job

- Store enabled state, IANA timezone, local run times, weekly day, and retention values in a constrained configuration row.
- Cloud Scheduler triggers the worker; the worker computes due occurrences using the stored timezone. Use a unique `(schedule_type, scheduled_for_utc)` constraint so retries cannot create duplicate scheduled runs.
- The Super Admin “Run backup now” button enqueues a `MANUAL` run with actor ID and request time. It does not start a long-running dump in the browser request.
- Use job states such as `QUEUED`, `RUNNING`, `VERIFYING`, `SUCCEEDED`, `FAILED`, `CANCELLED`, `EXPIRED`; expose only safe failure categories and a correlation/run ID to the UI.
- Idempotency keys protect retries after timeouts. Never mark a run successful until the artifact is uploaded and independently verified.

### Concurrency

- Enforce one active backup/restore workflow globally using an atomic database lease plus a PostgreSQL advisory lock held by the worker's control connection.
- A partial unique index/transactional RPC prevents multiple active runs even when two workers start simultaneously.
- Lease includes a random owner token, expiry, heartbeat, job ID, and fencing/version number. A replacement worker may take over only after expiry and must not accept stale writes from a previous owner.
- Release the advisory lock and lease on normal completion; expire stale leases after crash. Mark interrupted runs failed/expired and clean partial Drive uploads only after checking no valid worker owns them.
- Restore and backup share the same global lock unless staging isolation is proven; conservative default is no overlapping database-intensive operation.

### Retention

- Retention is applied only to verified `SUCCEEDED` files and is configurable by backup class.
- Keep recent daily backups, a longer weekly tier, and a separately configurable manual tier. Proposed starting values are in Section 1 and require approval.
- Determine expiry from UTC completion timestamp and class; preview the exact files/count/bytes to delete before retention is enabled.
- Delete through the server-side broker, then record deletion result in an immutable audit event. If Drive deletion fails, retain the database history row and surface a warning; never silently delete the history or treat failure as success.
- Never delete the only verified backup, a backup currently being restored, or a backup inside an active legal/incident hold.
- Track Drive quota and projected usage. Alert before quota exhaustion; retention cannot guarantee future uploads if account quota is exhausted.

### Failure notifications

- Send notification only on final failure after bounded retries, plus configurable consecutive-failure alerting.
- Include run ID, safe failure category, time, and link to the authenticated admin page. Exclude DB endpoint/password, SQL, tokens, key material, user data, and raw provider response bodies.
- Proposed channel: email to a configured operations/Super Admin address, with optional existing incident webhook later. Store delivery credentials only in Secret Manager.
- Notification delivery is separately retried and audited; it must not change backup success/failure status.

## 7. History and audit records

Proposed additive tables (names are design placeholders):

- `backup_config`: schedule, timezone, enable flags, retention, upload/size limits, and allowed restore target class.
- `backup_jobs`: run ID, type, actor, schedule slot, state, timestamps, bytes, SHA-256, Drive file ID, manifest signature, versions, retry/lease metadata, and safe error code.
- `backup_worker_leases`: single active owner token, expiry, heartbeat, and fencing number.
- `backup_restore_approvals`: backup ID, target class/project ref, requestor, explicit confirmation, approver(s), approval expiry, single-use state, and completion result.
- `backup_audit_events`: append-only actor/service identity, action, object IDs, timestamp, result, and safe metadata; no secrets or dump content.

Enable and force RLS on all tables. Revoke direct `anon`/`authenticated` access. Super Admins access through the authenticated Edge Function; worker access uses service-role-protected RPC or a dedicated DB role with only required table/function grants. Do not give the worker unrestricted application table write access.

Audit connect/backup schedule changes, manual requests, job starts/completions/failures, retention previews/deletions, restore request/approval/denial/start/completion, and notification outcomes. Use database constraints/RPCs to make audit records insert-only for application paths. Send signed audit digests to an independent log destination if tamper evidence against database-owner compromise is required.

## 8. Restore procedure and approval

### Staging restore (mandatory before production use)

1. A Super Admin selects a verified backup and requests a staging restore. The UI shows source project/environment, backup timestamp, digest, size, target staging project, and expected data exposure.
2. Require an explicit second confirmation (type the staging project reference and confirm restore). Store the actor, backup ID, target, timestamp, and one-time approval token in the audit/approval table.
3. The restore job verifies the approval is unexpired and unused, and confirms the target ref is the allow-listed staging project and **not** the production project.
4. Download the private Drive file to a restricted ephemeral volume, verify SHA-256 and manifest signature, decrypt using restore-only key access, and validate the archive list.
5. Restore only into an isolated, disposable staging Supabase project created/reset for that test. Never run `pg_restore --clean`, `DROP`, or equivalent against production. Use an explicit staging project ref and a separate staging DB secret; reject missing/mismatched refs.
6. Provision required supported extensions and Supabase project settings before restore. Handle managed roles and Supabase-managed schemas per the tested runbook. Do not blindly replay provider-owned role/ownership statements.
7. Validate schema/object counts, constraints/indexes, RLS policies, functions/triggers, representative auth users, application smoke tests, and any project-specific invariants. Record outcomes, duration, and the tested backup ID.
8. Delete the staging database/project or sensitive temporary files under an approved retention policy. Record cleanup results.

### Production restore policy

- No application endpoint or scheduled worker may automatically restore production in this phase.
- A future production recovery requires a separate incident/change ticket, a verified backup, documented downtime/impact, a tested staging restore, explicit approval by two distinct Super Admins, and an operator reviewing the exact target project and command.
- Prefer restoring to a **new Supabase project** and validating it before traffic cutover. In-place restore is destructive and remains an out-of-band, manually executed disaster-recovery action.
- Never run production restore as a test, and never use production credentials in CI or staging restore jobs.
- Supabase Dashboard native restore also overwrites current database state and can cause downtime; preserve a pre-restore backup and follow the current provider procedure.

## 9. Migration and implementation plan

All schema changes are additive. No existing OAuth table format, OAuth state, route, or endpoint contract is changed.

1. **Phase 0 — close P0:** complete and evidence the existing Drive connection staging checklist in Section 2. This needs project/operator access and real Google consent; it cannot be marked done from source review alone.
2. **Phase 1 — approve decisions:** approve the execution platform, schedule timezone/times, retention defaults, notification recipient/channel, archive scope (especially auth/storage), staging project, key escrow approach, and production restore policy.
3. **Phase 2 — database/API implementation:** add backup control/history/lease/audit/approval tables and RLS/grants via a new migration; add server-side admin and worker endpoints; add focused authorization, concurrency, retry, retention, and audit tests. Preserve all existing OAuth behavior.
4. **Phase 3 — worker:** build a pinned container with pg_dump/Supabase CLI, age, and checksum/signature tools; configure non-logging secret injection; implement export → scope checks → encrypt → upload → download/hash verify → finalize.
5. **Phase 4 — staging deployment:** use a dedicated staging Supabase project, disposable Google account/folder where possible, staging-only DB credential, and test-only encryption recipient. Do not point the worker at production.
6. **Phase 5 — restore drill:** restore a generated archive into a separate disposable staging project; test application/auth/schema/extension behavior; test wrong digest, wrong key, missing extension, timeout, duplicate job, stale lease, quota failure, notification failure, and interrupted resumable upload.
7. **Phase 6 — production approval and rollout:** only after Phase 0-5 sign-off, back up and review the production migration diff, apply the additive migration, set production secrets, deploy the worker/functions, run a manual production backup, independently verify download/decryption only in staging, then enable daily/weekly schedules. Do not run any production restore.
8. **Phase 7 — operations:** monitor missed schedules, consecutive failures, checksum failures, Drive quota, restore-drill age, key-rotation window, and retention deletion failures.

No phase after design should run automatically without the owner's approval. Production migration, deployment, scheduled backup enablement, and any restore are separate approval points.

## 10. Deployment instructions (planned; placeholders only)

The commands below are a deployment outline, not executed commands. Replace placeholders in a reviewed change window. Do not paste credentials into source control, chat, shell history, CI logs, Vercel variables, or browser-visible `VITE_` variables.

### A. P0: verify the current Google Drive connection in staging

1. Confirm the staging Supabase project ref, staging site origin, migration history, Google Cloud OAuth client, and a disposable Google account.
2. Take/confirm a staging database backup; apply only the existing `20261210000100_google_drive_connection.sql` if it is pending and reviewed.
3. Configure the existing Drive secrets in Supabase staging Edge Function secrets: OAuth client ID/secret, exact staging callback URL, `GOOGLE_TOKEN_ENCRYPTION_KEY`, and exact staging `ALLOWED_APP_ORIGINS`. Confirm Supabase runtime URL/anon/service-role values are present.
4. Add the exact callback URI and staging origin to the Google OAuth client; keep production and staging credentials/origins separated.
5. Deploy the existing function to staging only:

   ```powershell
   npx supabase functions deploy google-drive-oauth --project-ref <STAGING_PROJECT_REF> --no-verify-jwt
   ```

6. Confirm gateway JWT verification is disabled for this callback function only and the deployed source still performs all user/role/state checks.
7. Execute the live test cases listed in Section 2 and record observed results. Do not copy tokens or secrets into the report.

### B. Provision the Phase 2 worker (after design approval)

1. Create a separate Google Cloud service account for the backup worker and a different service account for restore tests. Grant each only required Run/Secret Manager/Cloud Scheduler permissions. Restore identity alone can read the encryption private key.
2. Create Secret Manager entries for the source database connection string, staging-only connection string, notification credentials, and restore private identity. Use separate values and IAM policies per environment. No DB secret goes to Vercel or the browser.
3. Configure a Cloud Run Job with a pinned container image, memory/CPU/timeout/disk based on measured staging dump size, minimal service account, and a private networking/egress policy. Ensure the worker can reach the project's direct IPv6 endpoint or approved session pooler.
4. Configure Cloud Scheduler daily/weekly triggers with OIDC audience restricted to the worker endpoint/job. Disable public unauthenticated invocation.
5. Configure the worker's server-to-server identity with the new transfer broker. The broker must validate exact service-account identity/audience and only expose per-run Drive operations; it must not alter or weaken the existing OAuth admin endpoints.
6. Configure separate test and production encryption recipients. Retain private key material in restore-only Secret Manager access plus an offline recovery escrow.
7. Configure an alert recipient and verify notification redaction using synthetic failures.

### C. Database migration and rollout

1. Add a new timestamped additive migration only after implementation approval. Review generated SQL, RLS, grants, indexes, constraints, and rollback/forward-fix procedure.
2. Apply it first to staging using the repository's normal migration workflow; verify no pre-existing migration drift.
3. Deploy the new backup admin/transfer functions and worker to staging; never replace the existing OAuth function with a different contract.
4. Run concurrent-job, manual backup, schedule, retention preview, integrity, failed notification, and restore approval tests.
5. Complete a staging restore into a different project and obtain operator sign-off.
6. For production enablement, back up the DB, check migration history and dry-run, obtain approval, apply additive migration, deploy server components, configure secrets from Secret Manager/Supabase dashboard, and run a manual backup before enabling schedules.
7. Verify the production archive by downloading it through the worker and checking SHA-256; decrypt/restore only into the separate staging target.

### D. Operator restore runbook

1. Open a recovery/incident ticket; identify the approved backup by run ID and verified digest.
2. Obtain explicit Super Admin approval in the application for a staging restore and independently confirm target project ref.
3. Run only the staging restore job. Confirm it rejects the production ref and any unapproved/unexpired token.
4. Verify SHA-256, signature, authenticated decryption, archive listing, extension prerequisites, and migration/application checks.
5. Execute the tested Supabase restore procedure for that artifact format. Never include a production connection string in this job.
6. Record results and securely clean up staging data.
7. If production recovery is required, use a separate two-person approved incident runbook and Supabase-supported recovery process; this phase does not automate it.

## 11. Acceptance criteria

- A daily full logical database backup, weekly full backup, and Super Admin manual backup can each run and appear in history.
- History includes UTC date/time, size, status, digest, and Drive file ID.
- Backup contains verified expected schemas/data/objects; omissions fail the job rather than returning success.
- Artifact is encrypted before upload using a key independent of Google OAuth.
- Uploaded Drive bytes are downloaded and SHA-256 verified before `SUCCEEDED`.
- A second simultaneous job is rejected/deferred; a crashed worker's stale lease can be safely recovered.
- Retention preview exactly matches files that would be removed; only expired verified files are deleted and each deletion is audited.
- Failure notification contains only safe metadata and is sent after final failure.
- Non-Super Admins cannot inspect history, change settings, request backups, delete artifacts, or approve restores through UI or direct API calls.
- No browser bundle/API response contains DB credentials, Google refresh/access tokens, encryption private keys, or upload-session URLs.
- A backup has been restored and application-validated in a separate disposable staging database/project without touching production.
- Production restore remains manual, explicitly approved, and not callable through the Phase 2 automatic worker.
- Existing Google Drive connect/status/test/disconnect flows continue to pass unchanged.

## 12. Decisions required before implementation

Please approve or change these choices:

1. **Worker platform:** Google Cloud Run Jobs (recommended) or the project's existing trusted job platform.
2. **Retention:** proposed 30 daily / 12 weekly / 30 days manual, or specify another policy.
3. **Schedule:** proposed UTC 02:00 daily and Sunday 03:00 weekly, or select timezone/times.
4. **Backup scope:** database-only with documented Supabase service/storage limitations, or include a separately designed Storage-object backup phase.
5. **Notifications:** recipient and approved channel.
6. **Staging:** provide/identify a separate Supabase staging project and disposable OAuth account. Never supply secrets in chat.
7. **Production recovery:** accept no automated production restore in Phase 2; retain separate dual-approval manual runbook.

## 13. References

- Supabase database backups, retention, PITR, and Storage limitation: https://supabase.com/docs/guides/platform/backups
- Supabase CLI backup and restore workflow, role-only/schema/data dumps, and managed-schema caveats: https://supabase.com/docs/guides/platform/migrating-within-supabase/backup-restore
- Supabase PostgreSQL connection methods for migrations, `pg_dump`, backup and restore: https://supabase.com/docs/guides/database/connecting-to-postgres
- PostgreSQL `pg_dump` format, consistency, single-database scope, and extension-file limitation: https://www.postgresql.org/docs/current/app-pgdump.html
- PostgreSQL `pg_restore` behavior and restore warnings: https://www.postgresql.org/docs/current/app-pgrestore.html
- Google Drive resumable upload guidance: https://developers.google.com/workspace/drive/api/guides/manage-uploads
- `age` encryption project: https://github.com/FiloSottile/age

