# Attendance Pro User Manual

## 1. Sign in or create an account

1. Open the deployed app URL.
2. Choose **Continue with Google** to use a Google account. Google provider must first be enabled in the Supabase project.
3. Or use the email-and-password form. If email confirmation is enabled, Supabase must be able to send confirmation emails.
4. After sign-in, the dashboard shows the account role and company.

Google sign-in does not require SMTP. Email-and-password confirmation emails do.

## 2. Register and approve a company

1. A new applicant signs in and opens **Submit company application**.
2. Enter company details and submit the application.
3. The application stays **PENDING** until a Super Admin reviews it.
4. A Super Admin opens `/app/platform/applications` and chooses **Approve** or **Reject**.
5. After approval, the applicant becomes the company's **Company Admin**.

The initial Super Admin must be assigned by a trusted project owner. The one-time SQL file is `supabase/setup_initial_super_admin.sql`; run it in the Supabase SQL Editor only after the account exists, and verify the email in the script first.

## 3. Company Admin tasks

From the dashboard, a Company Admin can open **Organization** to add company branches, departments, designations, and employee records. The employee form records details such as employee code, name, and email.

## 4. Employee attendance

The attendance screen provides **Check in**, **Check out**, **Break start**, and **Break end** actions. It can save non-QR attendance actions offline and synchronize them when the device reconnects.

**Current limitation:** adding an employee record does not yet link that record to the employee's Google/login account or grant the required company membership. Therefore, an employee cannot currently use the attendance screen just by signing in. The employee-account linking/invitation flow must be implemented before employee attendance can be used end to end.

After that flow is available, the employee will sign in, open **Open attendance**, capture GPS if required by company policy, then choose **Check in** or **Check out**. QR attendance requires an online connection and a valid company token.

## 5. Selfie verification

Selfie verification is optional and requires explicit consent. A selfie is not proof of verification by itself; the status remains unavailable until a genuine verification provider is configured and validated.

## 6. Sign out

Use **Sign out** on the dashboard or company application page.
