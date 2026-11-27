# Attendance Pro User Manual

## Before you start

- Open the Attendance Pro website.
- To use Google sign-in, the Google provider must be enabled in the Supabase project.
- The latest database migrations must be applied and the latest app version deployed for employee account linking.
- Google sign-in does not need SMTP. Email-and-password sign-up may need SMTP when email confirmation is enabled.

## 1. Sign in

1. Select **Continue with Google** and choose your Google account, or enter your email and password.
2. After signing in, the dashboard shows your access level and available options.
3. If you see **No company role**, your account is not yet a member of an active company.

## 2. Register a company

1. Sign in and select **Submit company application**.
2. Enter the company details and submit the application.
3. The application status will show **PENDING** until a Super Admin reviews it.
4. A Super Admin opens **Company applications** from the dashboard, then selects **Approve** or **Reject**.
5. After approval, the applicant receives Company Admin access.

The first Super Admin is assigned by the project owner. The one-time SQL file is `supabase/setup_initial_super_admin.sql`. Run it in the Supabase SQL Editor only after the account exists, and confirm the email in the script is the correct trusted administrator.

## 3. Company Admin: add an employee

1. Open **Employees** or **Organization** from the dashboard.
2. Add the employee's code, name, and verified sign-in email.
3. Make sure the employee record is active and the email matches the employee's Google account exactly.

## 4. Employee: record attendance

1. Sign in with the same verified Google account used in the employee record.
2. The app links the matching employee record and adds the employee's company membership automatically.
3. From the dashboard, open **Attendance**.
4. Capture GPS if company policy requires it.
5. Select **Check in** when starting work and **Check out** when finishing. Use **Break start** and **Break end** for breaks.

If the dashboard says no employee record matches, ask the Company Admin to check that the email is correct, the employee is active, and the latest migration is applied. If multiple active employee records share the same email, the admin must resolve the duplicate.

Non-QR attendance actions can be saved offline and synced when the device reconnects. QR attendance requires an internet connection and a valid company token.

## 5. Company Admin: manage team attendance

1. Open **Attendance** from the dashboard.
2. In **Team attendance**, choose a date to view active employees' records.
3. Select **Correct** beside an employee, update the status or times, and enter a reason.
4. Save the correction. The change is audit logged, and GPS verification is cleared for the corrected record.

## 6. Selfie verification

Selfie verification is optional and requires your explicit consent. A selfie is not automatically verified; the status remains unavailable until a genuine verification provider is configured and validated.

## 7. Sign out

Select **Sign out** on the dashboard or company application page.
