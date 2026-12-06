# Attendance Pro Enterprise User Manual

**Application:** [https://attendance-pro-liard.vercel.app](https://attendance-pro-liard.vercel.app)

**Last checked against the application code:** December 6, 2026

This manual describes the controls and behavior currently implemented in the web app, Supabase Edge Functions, and database migrations. Some actions require an active Supabase deployment and a configured trusted face-verification provider. A control shown in this manual is not proof that the production database has received the required migrations.

## 1. System overview and access

### 1.1 Open the web app or install the PWA

The app works in a current browser at the URL above. Installation is optional; the installed PWA opens the same web application in a standalone window.

- **iPhone or iPad:** Open the site in Safari, tap **Share**, choose **Add to Home Screen**, then tap **Add**. If Safari offers **Open as Web App**, enable it for the app-like window.
- **Android:** Open the site in Chrome, tap the three-dot menu, choose **Install app** or **Add to Home screen**, and confirm. The exact menu label depends on the browser version.
- **Windows or desktop:** In a supported browser such as Chrome or Edge, use the install icon in the address bar or the browser menu's **Install this site as an app** option, if offered. Otherwise, use the site in a regular browser tab.

Camera and precise location access require a secure HTTPS origin. If an install option is absent, update the browser and open the production HTTPS address directly.

The app can cache its application shell for offline reopening, but this does **not** make sign-in, face verification, QR validation, or check-in/check-out work offline. If an update prompt says a new Attendance Pro update is ready, accept it to reload the new version.

### 1.2 Browser permissions and connectivity

- **Camera:** Required for selfie capture and the in-app **Scan QR with camera** control. The app does not request microphone audio. Selecting a saved QR image does not require camera access.
- **Location:** Required for GPS attendance, and for **Use current device location** when an admin fills geofence or QR coordinates. Allow location access and enable the device's location services.
- **Internet:** Required to sign in, load company data, submit check-in/check-out, validate QR tokens, upload attendance evidence, and contact the face provider. Face matching and liveness checks are server/provider operations, not offline checks.
- **HTTPS:** Required for browser camera and location APIs. Avoid embedded browsers inside messaging or social apps when they block these permissions; open the production site in Safari, Chrome, or another supported browser.

### 1.3 Attendance modes and verification

The employee's attendance mode is set under **Organization > Employees**:

- **Selfie + GPS:** Check-in and check-out require a current GPS location. When face verification is required, the employee must have an active face enrollment, give explicit consent for attendance selfie processing, capture a fresh selfie, and pass the configured provider's identity-match, liveness, and confidence checks. Starting an attempt is not the same as recording attendance; it is recorded only after successful verification and finalization.
- **GPS Only:** Check-in and check-out still require GPS and an online server finalization, but do not require face enrollment or a face check.
- **QR + GPS:** Check-in and check-out require a valid QR token, current GPS, and applicable QR/site/geofence policy. Face capture is not required.
- **Admin face-verification exemption:** A Company Admin can turn off the face requirement for an active employee with an audit reason. This is not a GPS bypass: GPS attendance and the applicable geofence policy still apply. The employee can see that the requirement is exempted by an admin.

Company-wide controls can disable face enrollment, face verification, GPS attendance, geofencing, or QR attendance. The Employee screen will block actions that are disabled by company policy. An employee-level face exemption is separate from changing the attendance mode to **GPS Only**.

### 1.4 Accounts, roles, and company scope

1. Sign in with an existing account, or select **Sign up** and verify the email address before using employee attendance.
2. The Company Admin creates an employee profile in **Organization > Employees**. The employee then signs in with the same verified email address.
3. The app links one active employee record to that account and assigns the `EMPLOYEE` company membership. The email must match exactly after normalization. If there are multiple active employee records for the same verified email, an admin must resolve the duplicate.
4. The Employees form does not provide a role selector. Company Admin access is granted through the approved company application or authorized company creation/provisioning process; an employee cannot promote their own account. A `MANAGER` role exists in the database, but there is no role-assignment control on the Organization page.
5. If an account has more than one active company membership, use the **Active company** selector in the app header. All organization, attendance, QR, and other company-scoped actions use the selected company. The server independently checks company membership and record ownership.

Company Admins see **Organization**, **Payroll**, and **Subscription** in addition to **Attendance** and **Leave & shifts**. Employees and other non-admin members do not see those Company Admin navigation items.

### 1.5 Online and offline behavior

The Attendance screen shows **Online** or **Offline** and a pending-sync count.

- Check-in and check-out are never queued for later. They need a live GPS reading, internet access, and server finalization.
- QR check-in/check-out also require internet; a QR token is not validated offline.
- The app can queue supported break events as `PENDING_SYNC` while offline. They are revalidated by the server when synchronization is possible.
- A QR image can be decoded on the device, but recording attendance from it still requires internet.

## 2. Company Admin user manual

### 2.1 Select the company workspace

1. Sign in with an active **COMPANY_ADMIN** membership.
2. If you have more than one membership, choose the intended company in the header's **Active company** selector. On mobile, the selector appears above the horizontal navigation.
3. Open **Organization** to manage the selected company's setup, or **Attendance** to manage QR codes and view team attendance.

The app scopes actions to the selected company. Before correcting a record or generating a QR, confirm the company name in the header. Do not reuse an old QR or attendance attempt after changing companies.

### 2.2 Onboard employees and organization records

Open **Organization** and choose a tab:

- **Branches:** Add a branch name, optional code, and address.
- **Departments** and **Designations:** Add the name and optional code.
- **Employees:** Add the employee code and full name. Add the employee's verified sign-in email, phone, joining date, branch, department, designation, and attendance policy as needed.
- **Geofences:** Add a named company-wide or branch-specific geofence.
- **Feature Controls:** Manage company-wide attendance features.

The Employees form creates an employee profile; it does not create an authentication account or send an invitation. Give the employee the app URL and have them sign up or sign in with the same verified email recorded on the profile. Employee access is automatically linked after successful sign-in. Use **Deactivate** to disable employee access while retaining the login account and attendance/payroll history; **Reactivate** restores employee access. **Delete** is a separate permanent action and may be blocked when records refer to the employee.

There is no role dropdown in the Employees form. Employee accounts are linked with the `EMPLOYEE` role. Do not tell an employee to change their role in their profile; Company Admin membership must be granted by the authorized approval/provisioning flow.

### 2.3 Configure attendance policy and geofences

On an employee row, set:

- **Attendance mode:** **Selfie + GPS**, **GPS Only**, or **QR + GPS**.
- **Enforce geofence:** Whether the employee must be inside an allowed active geofence when geofencing is enabled.
- **Assigned geofence:** Choose a particular allowed geofence or use the company/employee policy.

On **Geofences**:

1. Select the branch, or leave **Branch** as **Company-wide**.
2. Enter a geofence name, latitude, longitude, and radius in meters. Radius must be between 1 and 100,000 meters.
3. **Use current device location** can fill latitude and longitude after browser location permission is granted. Verify the coordinates and radius before saving.
4. Use **Edit** to change a geofence or the Active/Inactive control to enable or disable it.

When geofencing is enabled and required, GPS attendance must satisfy the server's active geofence policy. A QR code does not bypass GPS, employee/site association, or geofence checks.

### 2.4 Company-wide and employee-level controls

Under **Organization > Feature Controls**, select the available controls and click **Save feature controls**:

- **Face enrollment**
- **Face verification**
- **GPS attendance**
- **Geofencing**
- **QR attendance**
- **Remote attendance**

The Remote attendance switch is present as a company setting; it does not add a separate employee attendance mode to the current Attendance screen.

Employee-level controls currently exposed are:

- **Attendance mode**, **Enforce geofence**, and **Assigned geofence** on the employee row.
- A face-verification requirement control in **Attendance > Team attendance**. **Allow without face** requires confirmation and an audit reason of 5-500 characters. **Require face** restores the face-verification requirement and also requires a reason.

There are no separate per-employee GPS or face-enrollment switches. Company-wide feature controls govern those capabilities; enrollment status and face-verification requirement are managed separately.

### 2.5 Admin face enrollment

Admin enrollment is available for an active employee when company face enrollment is enabled and a trusted provider is configured.

1. Go to **Organization > Employees**, find the employee, and click **Enroll face**.
2. In **Admin face enrollment**, choose **Open Camera** and then **Take Photo**, or choose **Upload Photo**. The camera defaults to the user-facing camera. Use a clear, front-facing image in good light; keep the face unobstructed.
3. Confirm that the employee has explicitly consented by checking the consent box.
4. Click **Save Face Enrollment**. Wait for the provider to confirm live enrollment and return to the employee list.

The enrollment photo must be a JPEG after processing and under 1.5 MB. The UI accepts an image file under 10 MB and compresses/resizes it before upload. The provider must confirm liveness and confidence at or above the configured threshold. To replace an existing template, use **Enroll face** again for that employee. The app sends the existing provider subject identifier; the provider must confirm enrollment under that same subject for the replacement to succeed.

**Revoking an employee's enrollment:** The Organization list does not expose a direct admin **Withdraw enrollment** button for another employee. The employee can revoke their own enrollment from **Attendance > Face enrollment and attendance verification**. If provider deletion is pending, the employee sees **Retry provider deletion** and the employee row in Organization shows **Deletion pending · Retry** for an admin to retry. Do not mark an enrollment deleted until the provider confirms deletion.

### 2.6 Generate and manage attendance QR codes

Open **Attendance** and use **Company attendance QR**:

1. Enter a **QR name** and choose **QR scope**:
   - **Company QR**: all authorized company sites.
   - **Site QR**: one assigned branch; select **Assigned site**.
2. Optionally enter an attendance location name and coordinates. **Use current latitude and longitude** fills the coordinates from the current device after location permission is granted.
3. Set **Valid from** in the displayed company timezone. Choose a validity period preset or **Custom** days/months/years and check the calculated expiry.
4. Choose **Attendance mode**: **Check-in only**, **Check-out only**, or **Check-in and check-out**.
5. Set a maximum scan/usage limit if needed. The initial UI value is 500; the supported range is 1-1,000,000. **Prevent duplicate active QR for this site** is available for site QR codes.
6. Click **Generate secure QR**. Use **Download PNG**, **Print**, or **Share** where the browser supports sharing. Display the QR only at its intended, controlled location.
7. Check the QR entry's status, site, validity, usage count, and remaining uses in **QR management**. Use **Scan history** to review recent QR attendance events.
8. Use **Revoke** to disable an active code immediately. **Regenerate** creates a replacement and revokes the old token.

The QR contains a secret token; the database stores its hash. Treat the displayed token/QR as a credential and do not post it publicly. Expired, revoked, not-yet-valid, exhausted, wrong-scope, or wrong-mode tokens cannot be used.

**Native camera limitation:** The generated QR currently encodes the token text, not a web URL. Scanning it with the phone's native camera does not automatically open Attendance Pro or redirect to login. Employees should sign in to the web app first and use **Attendance > Scan QR with camera**, **Choose QR image**, or enter the token manually in **QR token (optional)**. No separate QR-reader app is needed when using the web app's built-in scanner.

### 2.7 Team attendance, verification history, and corrections

On **Attendance**, Company Admins see **Team attendance** above their own attendance controls:

1. Select the **Attendance date**.
2. Review active employees, status, check-in/out times, face-verification requirement, and available face-verification history.
3. Verification history can show status, time, identity/liveness results, confidence and minimum confidence, and provider request ID.
4. Click **Correct** to change an employee's attendance status: `PRESENT`, `ABSENT`, `HALF_DAY`, `LATE`, `EARLY_DEPARTURE`, or `ON_LEAVE`. Enter a reason and save. Corrections are audit-logged. The check-in/out fields are read-only in this UI and manual time changes are not supported.

Understand these different status fields:

- Face-verification results include states such as `PENDING`, `VERIFYING`, `VERIFIED`, `FAILED`, and `UNAVAILABLE`.
- An admin exemption is recorded as `ADMIN_EXEMPT` in the attendance event/audit data and can appear as `EXEMPT` on the attendance record; the employee UI describes it as **Exempted by a company admin**. A GPS-only event is labelled `GPS_ONLY` in its event data.
- The attendance record's `status` (for example `PRESENT` or `ABSENT`) is separate from its face-verification status.

An exempted or GPS-only attendance event is not a provider-verified face match.

### 2.8 Biometric privacy, storage, and retention

- Enrollment and attendance require explicit consent as shown in the respective UI. Admin enrollment requires the admin to confirm that the employee has consented.
- The provider returns a subject identifier used to match future verification requests. The app stores the identifier and verification metadata, not the provider's biometric template itself. The provider manages its own template storage and deletion behavior.
- Enrollment images are temporarily uploaded to the private `attendance-verifications` bucket so the provider can fetch them. The provider receives a signed image URL that expires after 60 seconds. The Edge Function attempts to delete the temporary enrollment image after processing; if cleanup fails, the UI reports a warning and an administrator should investigate.
- Attendance selfies are also stored in the private bucket and linked to attendance evidence. They are **not** guaranteed to be absent from storage: the database applies the company's `biometric_retention_days`, defaulting to 30 days and clamping the value to 1-365 days. The retention setting is not exposed as a control on the current Organization page.
- Attendance verification also uses a 60-second signed image URL for the provider; it is not a permanent public URL. Failed/incomplete uploads are cleaned up where possible.
- The `cleanup-attendance-verifications` Edge Function removes expired objects and metadata, but automatic deletion depends on the project owner configuring a scheduled invocation. Verify the schedule in the Supabase project.
- **Delete stored selfie data** is available to an employee for today's attendance record. It deletes the stored image but retains the verification decision/audit metadata. Provider template deletion is a separate action under **Withdraw enrollment**.
- Never put a provider secret or Supabase service-role key in the browser or a `VITE_` variable. For deployment details, see [BIOMETRIC_PROVIDER_SETUP.md](./BIOMETRIC_PROVIDER_SETUP.md).

## 3. Employee user manual

### 3.1 First-time sign-in and device setup

1. Ask your Company Admin to create an active employee profile with your sign-in email.
2. Open the production URL and choose **Sign up** if you do not already have an account. Use the same email as the employee profile and verify the email address.
3. Sign in. The app links the verified email to the active employee profile. If the profile was added after you signed in, sign out and sign in again.
4. If you belong to multiple companies, choose the right company from **Active company** in the app header.
5. For a home-screen install, follow the platform steps in [Section 1.1](#11-open-the-web-app-or-install-the-pwa).
6. In the browser's site settings, allow **Camera** for selfie capture and the in-app QR scanner, and **Location** for check-in/check-out. Enable the phone's location services and use the website over HTTPS.

If you see **Employee profile not linked** or **Your account is not linked to an employee record**, check that the email is verified and exactly matches the active employee profile. Contact the Company Admin if it does not.

### 3.2 Enroll your face and give consent

For **Selfie + GPS** attendance when the company requires face verification:

1. Open **Attendance** and scroll to **Face enrollment and attendance verification**.
2. Check **I explicitly consent to secure face enrollment for identity verification. I can withdraw this consent and request template deletion.**
3. Click **Capture enrollment selfie**. Allow camera access, use the front camera, position your face clearly in even lighting, and click **Take photo** once the preview is ready. If multiple cameras are available, choose one from **Camera**.
4. Review the preview and click **Enroll face**. If already enrolled, the button reads **Re-enroll face**.
5. Wait for the configured provider to confirm enrollment. A local photo preview alone does not mean enrollment succeeded.

If the provider is unavailable or face enrollment is disabled by the company, ask the Company Admin to check provider configuration and **Feature Controls**.

### 3.3 Daily check-in and check-out

For a face-required **Selfie + GPS** employee:

1. Open **Attendance** and check the selected company.
2. In **Face enrollment and attendance verification**, check **I explicitly consent to processing this selfie for attendance verification. It may be deleted according to the company retention policy.**
3. In **Record attendance**, click **Capture GPS** and allow location. Wait for **GPS captured**.
4. Click **Check in** when your shift starts. A pending attempt is created and the camera opens when face verification is required. The message that the attempt is awaiting verification means **no attendance has been recorded yet**.
5. Center your face in the camera, use even lighting, remove anything obscuring your face, and click **Take photo**. Review the preview; retake it if needed.
6. Click **Verify face & finalize attendance**. Wait until the app confirms that check-in was recorded after face identity and liveness verification.
7. At shift end, repeat the process with a fresh GPS reading and a fresh selfie for **Check out**. Check-out requires its own verified attempt.

The provider must confirm both identity match and liveness and meet the configured confidence threshold. If verification fails or is unavailable, the attempt is not recorded. Retry with a fresh attempt and selfie after addressing the displayed error.

For **GPS Only**, **QR + GPS**, or an admin-approved face exemption, capture GPS and click **Check in** or **Check out**. Face capture is skipped, but GPS, internet, active company membership, and applicable geofence rules still apply. **QR + GPS** additionally requires a valid QR token. An admin exemption does not change your attendance mode.

### 3.4 QR attendance

1. Sign in to Attendance Pro in your mobile browser/PWA.
2. Ask the Company Admin for the active QR intended for your company or site. A site QR is restricted to its assigned branch.
3. On **Attendance**, capture GPS. Put the QR token in **QR token (optional)** by clicking **Scan QR with camera**, selecting **Choose QR image**, or entering the token.
4. Complete **Check in** or **Check out** and any face/GPS checks required by your employee policy. QR codes do not bypass face verification, GPS, branch, or geofence policy.

The app does not currently encode a login link in its QR. A native phone camera scan will not automatically open the app or redirect you to sign in. Use the built-in scanner after signing in. QR attendance must be online even if the image itself can be decoded offline.

### 3.5 Confirmation, breaks, and consent withdrawal

- The check-in and check-out cards show the recorded times. **Recent events** lists event type, time, and sync status. Wait for the server confirmation before assuming an event was recorded.
- Use **Break start** and **Break end** for break events. Supported break events may be saved as `PENDING_SYNC` while offline and synchronized later. Check-in/check-out cannot be queued offline.
- To revoke face enrollment consent, go to **Face enrollment and attendance verification** and click **Withdraw enrollment**. Confirm the request. Local consent is revoked immediately; the provider template is deleted only after provider confirmation.
- If provider deletion cannot be confirmed, enrollment is marked as revoked/deletion pending and future face-required check-ins are blocked. Click **Retry provider deletion** when available, or ask your Company Admin to retry it from **Organization > Employees**.
- **Delete stored selfie data** is separate from withdrawing enrollment. It removes the stored image for today's attendance record while retaining the verification decision/audit record. It does not delete the provider's enrolled template.

## 4. Troubleshooting and common errors

| Message or symptom | What it means | What to do |
|---|---|---|
| **Employee profile not linked** / **Your account is not linked to an employee record** | No active employee profile matches this signed-in account. | Verify your email address and confirm it is verified. Ask the Company Admin to check the active employee profile email and status. If the profile was just added, sign out and sign in again. |
| **Multiple active employee records use this email** | The same email matches more than one active employee profile. | Ask the Company Admin to correct the duplicate employee records; do not create another login account. |
| **Attendance record must belong to the same company** | The database has rejected an evidence link whose legacy validation requires an attendance record/company match. | Ask the Supabase project administrator to apply the forward migration `20261206000200_fix_attempt_scoped_evidence_tenant.sql`. Then refresh the app, confirm the active company, and start a fresh check-in/out attempt. Do not rerun the old attendance-attempt table-creation migration. |
| **Camera permission was denied** / camera preview will not start | The browser or operating system has blocked camera access, or the camera is busy. | Open the site directly in Safari/Chrome rather than an embedded in-app browser. In browser/site settings allow Camera, close other apps using it, return to the Attendance page, and retry. Camera access needs HTTPS. |
| **Location permission was denied** / **Unable to access your current location** | The browser or device has blocked location access or cannot get a current fix. | Allow Location for the site, enable device location services and precise location, move to an area with a clearer GPS signal, then click **Capture GPS** again. |
| Low confidence, liveness failure, or face verification `FAILED` | The provider did not confirm a live match above the configured threshold. | Use even lighting without strong backlight, face the camera at eye level, keep your face unobstructed and centered, and retake a fresh selfie. If it continues, contact the Company Admin to check enrollment/provider configuration. |
| **Face verification is not configured** / provider unavailable | A trusted provider is not configured or could not be reached. | Face enrollment and verification require the configured online provider. Ask the Company Admin/project operator to check provider configuration and service health. GPS Only or an approved exemption may be used only if company policy permits it. |
| **is awaiting face verification** / **No attendance has been recorded yet** | An attendance attempt started but has not been finalized. | Capture the attempt selfie and click **Verify face & finalize attendance**. If the attempt expired or verification failed, start a fresh check-in/out attempt. |
| **Attendance attempt has expired** | The temporary server-side attempt expired before verification/finalization completed. | Start a new attempt, capture a fresh GPS reading and selfie, and complete verification promptly. |
| **Attendance record must belong to the same company** after switching companies | A stale attempt or record may have been used with a different company scope, or the latest trigger migration is not applied. | Verify the active company, reload the page, and make a fresh attempt. If the same error remains, have the project administrator apply the forward migration above and confirm the migration is deployed. |
| QR is shown as **EXPIRED**, **REVOKED**, invalid, not yet valid, or exhausted | The token is outside its validity window, was revoked/replaced, has reached its usage limit, or is not for this company/site/action. | Ask the Company Admin to check **QR management** and generate/regenerate a valid QR. Use the new QR and confirm the right site and check-in/check-out mode. |
| Native camera shows token text but does not open Attendance Pro | Current Attendance Pro QR images contain a token, not a login/deep-link URL. | Sign in to the web app and use **Scan QR with camera**, **Choose QR image**, or **QR token (optional)**. This is the current supported QR workflow. |
| **QR attendance requires an internet connection and was not queued** | QR validation and check-in/check-out are online-only. | Reconnect to the internet, reopen Attendance Pro, capture GPS, and start a new check-in/out attempt with a valid QR. |
| App shows **Offline** or check-in/check-out cannot be submitted | The browser has no usable network connection. | Restore internet access and retry. Do not expect check-in/check-out to sync later; only supported break events can be queued offline. |
| Dark spinner or stale screen after minimizing/backgrounding the PWA | The browser may have throttled network work while the app was backgrounded. | Restore internet and wait for the background refresh. If an account-refresh banner appears, click **Retry refresh**. If the screen still does not recover, reload the app and sign in again if asked. A pending attempt can be recovered while it remains valid; otherwise start a fresh one. |
| **Provider deletion pending** / **Deletion pending · Retry** | Consent was revoked locally, but the provider has not confirmed template deletion. | Do not re-enroll until deletion is confirmed. Retry **Retry provider deletion** when the provider is available, or contact the Company Admin/project operator. |
| **Attendance QR could not be created** or a migration/function error | The target Supabase database may not have the required current migrations or permissions. | Ask the Supabase project administrator to check migration status and Edge Function/database logs. Do not paste service-role keys or provider secrets into chat, the browser, or GitHub. |

### Quick privacy and security reminders

- Never share your password, QR token, signed image URL, provider secret, or service-role key.
- Use the QR only at its intended office/site and replace it if it may have been exposed.
- A successful selfie upload is not a successful attendance event; wait for verification and finalization.
- Contact your Company Admin for account, employee-profile, company-policy, geofence, and QR issues. Contact the project operator for migrations, provider secrets, scheduled retention cleanup, and Supabase infrastructure issues.
