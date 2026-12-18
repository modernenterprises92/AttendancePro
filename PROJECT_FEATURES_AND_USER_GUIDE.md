# Attendance Pro Enterprise — Project Features & User Guide

> **Scope:** Yeh guide repository ke React/Vite pages, attendance components, PWA helpers, Supabase Edge Functions aur SQL migrations ke code par based hai. “Available” ka matlab feature ka current source mein UI/backend support hona hai; billing keys, biometric provider, deployed migrations aur company configuration phir bhi correctly set hone chahiye.

## Environment Variables & Manual Supabase Deployment

Templates `supabase\Secrets\` folder mein service-wise alag hain. Inmein sirf safe placeholders hain—real secrets kabhi template ya Git mein na likhein:

| Template | Kahan use hota hai |
|---|---|
| `shared.env.example` | Shared `ALLOWED_APP_ORIGINS` allow-list |
| `face-verification.env.example` | Face provider URL, secret aur confidence threshold |
| `razorpay.env.example` | Edge Function ke Razorpay API aur webhook secrets |
| `google-drive.env.example` | Google OAuth callback aur encrypted token storage |

`ALLOWED_APP_ORIGINS` mein har exact origin comma-separated dein; trailing slash ya path nahi. Sirf jis service ko configure kar rahe hain uska template copy karein, placeholders replace karein, aur usi file ko deploy karein:

```powershell
Copy-Item supabase\Secrets\shared.env.example supabase\Secrets\shared.env
Copy-Item supabase\Secrets\face-verification.env.example supabase\Secrets\face-verification.env
Copy-Item supabase\Secrets\razorpay.env.example supabase\Secrets\razorpay.env
Copy-Item supabase\Secrets\google-drive.env.example supabase\Secrets\google-drive.env

npx supabase secrets set --env-file .\supabase\Secrets\google-drive.env --project-ref YOUR_PROJECT_REF
# Zaroorat ke mutabik doosri service file ke liye bhi uska path dekar wahi command chalayein.
```

In files ko sirf required service vars ke saath bharein; placeholders chhod kar upload na karein. Supabase ke built-in `SUPABASE_URL`, `SUPABASE_ANON_KEY`, aur `SUPABASE_SERVICE_ROLE_KEY` ko templates mein add karne ki zaroorat nahi. Dashboard se configure karte waqt **Supabase Dashboard → Edge Functions → Secrets** mein wahi values set karein.

Vite ke public frontend values ke liye:

```powershell
Copy-Item .env.example .env.local
# .env.local mein VITE_SUPABASE_URL, VITE_SUPABASE_ANON_KEY aur zaroorat par VITE_RAZORPAY_KEY_ID bharein.
```

`VITE_RAZORPAY_KEY_ID` sirf `.env.local` ya Vercel ke frontend environment variables mein hota hai—Razorpay Edge Function secrets mein nahi. Koi service secret `VITE_` variable, frontend ya Git mein na rakhein.

**Dashboard se manually deploy:** Dashboard ke **Edge Functions** section mein har zaroori function ko uske source ke saath deploy karein; local helper modules (jaise `faceProvider.ts`) hon to unhe bhi include karein. Public entrypoints ke liye **Verify JWT** sirf in functions par OFF karein: `google-drive-oauth` (Google ka GET callback), `razorpay-webhook` (provider webhook), aur `web-qr-punch` (public QR/PIN punch). Inmein in-function OAuth state/role, Razorpay signature, ya employee PIN/QR checks phir bhi mandatory hain. Baaki functions—khaaskar `create-razorpay-order`, `verify-razorpay-payment`, `verify-attendance`, aur biometric enrollment—par **Verify JWT ON** rakhein; unke signed-in user checks ko gateway se bypass na karein.

Deployment se pehle production Supabase project/domain ke secrets aur origin allow-list verify karein. Frontend build validate karne ke liye:

```powershell
npm run build
```

Project root se pehle linked Supabase project/ref verify karein. Pending database migration aur functions deploy karne ke commands:

```powershell
Set-Location 'F:\destop\Attendance Pro Enterprise'
npx supabase db push
npx supabase functions deploy verify-attendance
npx supabase functions deploy google-drive-oauth --no-verify-jwt
npx supabase functions deploy web-qr-punch --no-verify-jwt
npm run build
```

`verify-attendance` par **Verify JWT ON** hi rakhein; is function ko `--no-verify-jwt` ke saath deploy na karein. Google OAuth callback aur public Web QR routes par gateway JWT off hai, lekin unke internal OAuth-state / QR / PIN checks mandatory hain. `npx supabase db push` canonical migration history ke hisaab se sirf pending version apply karta hai; timestamped migration SQL ko manually replay na karein. Production se pehle linked project/ref aur configured secrets dobara check karein.

## Practical User Manual

Yeh quick manual company aur site users ke daily tasks ke liye hai. Neeche ke button/route names current app UI ke mutabik hain. Jahan requested workflow app mein maujood nahi hai, wahan us limitation ko clearly mark kiya gaya hai.

### 1. Roles & Access Overview

Login ke baad account ke active company membership aur role ke hisaab se pages dikhte hain. Agar aapki multiple company memberships hain, sahi company select karein. Company-scoped records ek doosri company ko visible nahi hone chahiye.

| Role | Kya kar sakta hai | Kya role nahi hai / limitation |
|---|---|---|
| **Super Admin** | Platform-wide company applications, companies, subscription plans aur **Backup settings** manage kar sakta hai. Active company selector se company choose karke **Organization** aur **Attendance** ke QR/Kiosk controls bhi manage kar sakta hai. Google Drive par manual application snapshot `AttendancePro_Backups` mein upload kar sakta hai. | Automatic schedule, restore, ya full PostgreSQL/`pg_dump` archive UI se available nahi hai. |
| **Company Admin** | Apni company ke **Organization**, feature switches, branches/sites, employee profiles, PIN/badges, attendance QR, leave policies, payroll/advances, reports aur subscription manage karta hai. | Sirf apni company ka data manage karta hai. |
| **Manager** | Apni company mein attendance/leave review aur approval, aur company setting ON hone par kiosk operate kar sakta hai. | App mein alag `SUPERVISOR` role nahi hai. Manager ke paas Company Admin ke Organization, Payroll, Reports aur Subscription pages ka access nahi hota. |
| **Employee / Field Staff** | Login ke saath apni attendance, leave aur locked payslips dekh sakta hai. Company/site QR se bina employee app login ke bhi punch kar sakta hai. | Bina login wala web QR flow **Employee Code + 4-digit PIN** maangta hai; PIN ya QR ko public group mein share na karein. |

**Kiosk operator** ek alag `SUPERVISOR` role nahi: operator ko company ka `MANAGER` access assign hona chahiye aur **Supervisor Kiosk mode** ON hona chahiye. User pehle `/signup` par apna account banaye aur email verify kare; phir Company Admin **Organization → Kiosk Operator Login** mein verified email enter karke **Assign Manager access** kare. Password admin set ya dekh nahi sakta. **Active kiosk operators** se list review karein; **Remove Kiosk Access** se access revoke karein. Super Admin company controls manage kar sakta hai, lekin kiosk chalane ke liye us account ko bhi us company mein `COMPANY_ADMIN` ya `MANAGER` membership chahiye. Public Web QR employee ke liye `/q/:qrToken` route use karta hai; is flow ke liye employee ka app login/PWA install zaroori nahi.

| App route | Navigation label | Access |
|---|---|---|
| `/app/attendance` | Attendance | Active company membership |
| `/app/leave` | Leave & shifts | Active company membership |
| `/app/my-payslips` | My payslips | Company Admin, Manager, Employee |
| `/app/company/organization`, `/app/payroll`, `/app/reports`, `/app/subscription` | Organization, Payroll, Reports, Subscription | Company Admin |
| `/app/platform/companies`, `/app/platform/applications`, `/app/platform/plans`, `/app/platform/backup` | Companies, Applications, Subscription plans, Backup settings | Super Admin |
| `/q/:qrToken` | Public QR punch | Public link; employee authenticates with Code + PIN |

### 2. Company Admin Controls & Multi-Site QR Setup

#### Company aur employee settings

1. **Organization** page mein **Branches** tab se har site/branch banayein. Zaroorat ke mutabik **Geofences** tab mein site ka location aur radius configure karein.
2. Organization page ke **Zero-Login QR & Kiosk Attendance Settings** card mein required switches ON karein:
   - **QR attendance** — QR punch ke liye.
   - **Public Web QR + PIN punch** — bina employee login ke phone-camera web punch ke liye.
   - **Supervisor Kiosk mode** — signed-in admin/manager kiosk ke liye.
   Card **Organization** page ke top par dikhta hai; switch badalne ke baad **Save feature controls** dabayein. Company-level switch OFF ho to employee permission ON karne se bhi us mode ka access nahi milta.
3. **Employees** tab mein employee ka **Employee code**, **Full name**, email (agar login linking chahiye), status aur base **Branch** set karein. Multi-site staff ke liye **Authorized sites / geofences** list mein har active site select karein jahan employee attendance punch kar sakta hai. Ek hi employee profile/account use karein; `Branch` base site hi rahegi.
4. Employee row par **Allow Web QR + PIN (also gates kiosk Code + PIN)** ON karein jab employee ko PIN-based web punch ya kiosk fallback dena ho.
5. **Set PIN** se apna 4-digit PIN enter karein, ya **Generate / reset PIN** se naya PIN banayein. PIN screen par sirf issue/reset ke waqt dikhaya jata hai; employee ko securely de dein. PIN bhoolne par admin reset kare.
6. Badge ke liye **Generate / rotate badge** chunein, phir one-time token wali screen se **Download PNG** ya **Print badge** karein. QR badge lost/expose ho to **Revoke badge** ya naya badge generate/rotate karein; purane badge par bharosa na karein.
7. Multi-site employee ke liye **Authorized sites** mein uske approved active geofences select karein. Admin employee row ke site checkboxes ya employee edit form se assignment badal sakta hai. Punch GPS ko in assigned active geofences mein se kisi ek ke andar hona chahiye; site-specific QR/Kiosk ke liye QR/Kiosk site bhi authorized list mein honi chahiye. Purana single **Assigned geofence** data migration ke dauran automatically preserve hota hai.

#### Company QR ya Site QR banana

1. **Attendance** page ke QR section mein QR scope chunein:
   - **Company QR — all authorized sites**: company ke authorized site context ke liye.
   - **Site QR — one assigned branch**: sirf QR banate waqt select ki hui site ke liye; punch karne wale employee ko us site ka authorized geofence assign hona chahiye.
2. **Valid from** aur **Validity period** set karein (`1 day` se `2 years`, ya **Custom** days/months/years). **Set maximum scan/usage limit** optional hai. **Attendance mode** mein **Check-in only**, **Check-out only**, ya **Check-in and check-out** chunein. Expired, not-yet-valid, use-limit-reached ya revoked QR accept nahi hota.
3. **Generate secure QR** dabayein. Zaroorat par **Download PNG**, **Print**, ya **Share** use karein. QR link `/q/<qrToken>` par khulta hai.
4. Access band karna ho to **Revoke** karein. Naya code chahiye to **Regenerate** karein; purane QR/link ko replace karke naye ko hi distribute karein. **Scan history** se recent usage review karein.
5. WhatsApp ya kisi aur app ke in-app browser mein camera/GPS kaam na kare to link menu se **Open in Chrome** (Android) ya **Open in Safari** (iPhone) karein. Browser permission aur device Location ON rakhein.

QR ke liye company ka QR attendance aur Public Web QR switch, active employee, PIN, aur employee ka Web QR permission sab required hain. Site QR/Kiosk site ko employee ke base Branch ya **Authorized sites** assignment se match hona chahiye. Employee badge ko kiosk mein scan karne ke liye per-employee PIN setting zaroori nahi; fallback **Code + PIN** ke liye zaroori hai.

**Multi-site example:** Bhandup, Chandak Unicorn aur Runawal Plaza par kaam karne wale employee ka ek hi record banayein. Base **Branch** Bhandup rakhein, teeno sites ke active geofences **Authorized sites** mein check karein, aur har site ke liye sahi branch-linked geofence/QR configure karein. Attendance record aur recent event mein matched check-in/check-out site dikhai degi. Kisi site ka geofence inactive ya employee ki authorized list se hata ho to wahan punch reject hoga.

### 3. Field Attendance — Bina Employee App Login

#### Mode A — Phone Camera + Web QR + 4-digit PIN

1. Phone ka normal Camera app khol kar company/site QR scan karein aur link open karein. App install ya employee sign-in ki zaroorat nahi.
2. Screen par **Employee Code** aur apna 4-digit PIN enter karein. Shared phone ho to employee code remember na karein.
3. Submit ke waqt page fresh GPS fix leta hai; GPS, geofence, site/branch aur company/employee policy checks pass hone chahiye.
4. Agar account par face verification required hai, camera/selfie, consent aur on-screen face verification steps complete karein. Required face check ko skip nahi kiya ja sakta.
5. Confirmation screen ka wait karein. System aaj ka next valid punch (In ya Out) select karta hai; QR ka configured attendance mode us punch ko allow karna chahiye. Screen error dikhaye to same request ko baar-baar submit karne ke bajaye neeche troubleshooting dekhein.

#### Mode B — Supervisor Kiosk QR Scanner

1. Company Admin ya Manager account se **Attendance** page khol kar **Open Kiosk Mode** chunein.
2. **Active site** select karein. Employee ke base Branch ya **Authorized sites** assignment mein selected site honi chahiye.
3. Worker ka **Employee QR badge** scan karein. Badge/camera available na ho to **Code + PIN** mode mein Employee Code aur PIN enter karke **Punch** karein; is fallback ke liye employee Web QR/PIN permission ON honi chahiye.
4. Required GPS/geofence aur face-verification checks complete hone dein. Successful punch par visual/audio confirmation aayegi; badge scanner next worker ke liye ready ho jata hai.

Kiosk phone ke bina workers ke liye useful hai, lekin operator ko apna authorized company login chahiye. Kiosk browser tab ko public-facing display par khula chhodne ke bajaye operator ke control mein rakhein.

### Aapke sawaal — QR aur Kiosk

1. **QR badge kaam kaise karega?** Company Admin **Organization → Employees** mein employee ka **Employee QR Badge: Generate / Rotate** kare. One-time badge ko phone par dikhayein ya **Download PNG / Print badge** se print karein. Authorized operator apne signed-in kiosk device par **Attendance → Open Kiosk Mode → active site → Scan Badge** kare aur employee ka QR scan kare. Server badge active/revoked status, company, employee aur site assignment verify karke punch process karta hai; GPS/geofence aur required face checks bhi lagu rehte hain. Success par confirmation dikhegi aur scanner agle employee ke liye ready hoga. Badge scan mein employee PIN nahi chahiye; **Code + PIN** fallback mein chahiye.
2. **Agar badge QR employee ke phone mein ho to scan kaise hoga?** Kiosk scanner wala phone/tablet employee ke phone par dikhaya QR scan karega. Ek hi phone apni screen ka QR aam taur par khud scan nahi kar sakta; doosra kiosk device use karein ya badge print karein. Kiosk scan ke waqt internet, HTTPS aur camera permission chahiye.
3. **Employee QR badge aur No-Login Web QR ek hi hain?** Nahi. Employee badge employee ki pehchan wala credential hai aur signed-in Supervisor Kiosk mein scan hota hai. No-Login Web QR company/site attendance QR hai; employee apne phone camera se use kholta hai aur Employee Code + 4-digit PIN enter karta hai.
4. **Kya kiosk operator QR scan karke login kar sakta hai?** Abhi nahi. Kiosk kholne wale operator ko pehle apne authorized Company Admin/Manager account se sign in karna hota hai. Employee badge scan operator login nahi karta.
5. **Badge ka raw token kho jaye ya database mein hash dikhe to kya karein?** Purana raw token/hash wapas nahi nikala ja sakta. Admin naya badge **Generate / Rotate** kare aur nayi copy phone/print par de; rotate karne se purana badge invalid ho jata hai. Badge secret ko public jagah share na karein.
6. **Kya QR badge scan karne ke liye alag scanner app chahiye?** Nahi. Attendance Pro ke **Supervisor Kiosk → Scan Badge** mein built-in camera scanner hai. Authorized operator kiosk ko phone/tablet par khol kar camera permission de; scanner employee ke phone par dikhaye ya printed badge ko read karega. Iske liye employee ko Attendance Pro mein login karne ki zaroorat nahi, lekin kiosk operator ko login karna hota hai.
7. **Kya employee phone camera se scan karke direct attendance laga sakta hai?** Haan—employee company/site ka **Web Attendance QR** phone ke normal Camera app se scan karke link khol sakta hai; phir Employee Code + 4-digit PIN enter kare aur required GPS/geofence/face checks complete kare. Iske liye company ka QR attendance aur Public Web QR setting, employee permission/PIN aur active QR enabled hona chahiye; internet bhi zaroori hai. **Employee QR badge** ko camera se scan karna direct employee punch nahi hai—badge kiosk scanner ke liye hai.
8. **Agar internet na ho to attendance kaise lagegi?** QR punch aur Supervisor Kiosk badge punch offline record nahi hote; server ko QR/badge, PIN, GPS/geofence aur duplicate punch verify karne ke liye internet chahiye. Connection aane par online punch karein. App ke current offline queue mein check-in/check-out queue nahi hote (sirf supported break events sync ho sakte hain). Agar punch us waqt mumkin na ho, Company Admin se baad mein **manual attendance** record/regularize karwayein; admin ko actual time aur reason verify karke enter karna chahiye.
9. **QR card ke Regenerate, Scan history aur Revoke buttons kya karte hain?**
   - **Regenerate:** Naya QR token banata hai aur purane QR ko revoke karta hai. Purana print/link kaam karna band kar dega—naya QR dobara download/print/share karein.
   - **Scan history:** Is QR se bane recent attendance records dikhata hai (maximum 100), jaise employee, Check In/Out, time aur sync status. Yeh failed/invalid QR scan attempts ki list nahi hai.
   - **Revoke:** Isi QR ko turant band karta hai; naya QR apne aap nahi banta. Dobara QR chahiye to Regenerate karein ya naya QR generate karein.

### 4. Leaves, Advances, Payroll & A4 Landscape Reports

#### Leave workflow

1. Employee **Leave & shifts** page mein leave type, dates, reason aur zaroorat par half-day request submit kare. Admin/Manager pending request approve ya reject karte hain.
2. Company Admin **Leave types** section mein CL, SL, EL aur LWP ke paid flag, annual quota, monthly accrual aur half-day support ko company policy ke mutabik configure kare. Seeded CL/SL/EL paid ho sakte hain, lekin annual quota/accrual configure na ho to entitlement zero ho sakta hai. LWP unpaid hota hai.
3. Half-day ko **0.5 day** count kiya jata hai, jab leave type half-day support karta ho. Available paid entitlement se zyada leave ya unpaid leave ka hissa payroll mein unpaid/LWP count hota hai. Approved leave apne aap punch/attendance event nahi banata.

#### Payroll aur salary advances

1. Company Admin **Payroll** page par salary structure, effective dates, salary components, payroll period aur advance ledger sahi rakhe. Calculation se pehle period mein diye gaye advances record karna behtar hai.
2. Period banayein, **Calculate** karein, Draft rows verify karein, phir final payslips ke liye period **Lock** karein. Employee payslips Locked period mein available hote hain.
3. Calculation ka simple breakdown:

| Report/payroll value | Matlab |
|---|---|
| **Gross Salary** | Working days ke proportion mein base salary + configured allowances. Present/eligible paid days, paid leave aur half-days payable-day count ko affect karte hain. |
| **Advance Issued** | Chune hue report/period range mein employee ko issue kiye gaye advances. |
| **Advance Deducted** | Payroll mein outstanding advance ke against recover hui amount; pre-advance net pay se zyada recover nahi ho sakti. |
| **Net Payable** | Gross ke baad configured deductions aur advance recovery ghata kar bachi payable amount. |
| **Closing Advance Balance** | Opening balance + period ke naye advances − advance deducted; bacha hua balance aage carry hota hai. |

**Important current limitation:** Payroll UI mein **Monthly Installment Cap** setting hai, lekin latest `calculate_payroll` migration configured cap ko normal recalculation formula mein apply nahi karti. Isliye is cap par rely karne se pehle actual payroll output verify karein; safe payroll policy/behavior ke liye fix aur deployed migration zaroori hai. Overtime minutes se overtime pay automatically calculate nahi hota; amount ko company policy ke mutabik review karein.

#### Attendance & Payroll Reports — PDF/print

1. Company Admin **Reports** page khole. Monthly/yearly period, Calendar/Financial year, All Employees/Employee-Wise aur available filters select kare.
2. Report preview mein company name/header, date range, attendance/leave aur payroll metrics verify karein.
3. Best PDF output ke liye **Download PDF** chunein; app A4 Landscape table layout aur repeatable column headings/borders generate karta hai.
4. Browser se **Print / Save as PDF** karte waqt paper size **A4**, orientation **Landscape**, scale **Fit to page** rakhein. Zaroorat na ho to browser headers/footers off karein. Bahut saare columns hon to Employee-Wise ya narrower report/filter use karein.

### 5. Super Admin Google Drive Connection & Backup Boundary

1. Super Admin **Platform → Backup settings** (`/app/platform/backup`) khole.
2. **Connect Google Drive** dabayein aur authorized Google account se consent flow complete karein. Connection `AttendancePro_Backups` private app folder ke liye hai.
3. Status **Connected** aur connected account/folder verify karein. **Test Connection** temporary test file create/check karke delete karta hai; actual snapshot ke liye **Backup Now to Drive** use karein.
4. Backup mein runtime par `public` schema ki eligible tables discover hoti hain. Har table ka current column/type/primary-key metadata RPC se aata hai; rows `SELECT *` aur 500-row pages se read hote hain. Isliye naye public table aur naye columns code mein static list update kiye bina agle snapshot mein aate hain. Migration versions, schema/database version, UTC + Asia/Kolkata export time, per-table row counts aur warnings JSON file mein hote hain.
5. OAuth state/connection, QR/PIN credentials, QR token hashes, device push tokens, biometric evidence/temporary attendance-attempt tables, backup history aur sensitive credential/token columns wali tables jaan-bujhkar exclude hoti hain. Table read fail ho to us table ka naam/code warning mein dikhega; remaining tables ka snapshot phir bhi upload hoga. **20 MiB se badi file upload nahi hoti**; Drive par chhoti file multipart se aur 5 MiB se badi file resumable upload se bheji jati hai.
6. Token expire ya connection fail ho to **Reconnect Google Drive** try karein. Access hatane ke liye **Disconnect Google Drive** chunein; phir connect flow se dobara authorize karein. Client secret, refresh token, Supabase keys ya service-role key browser/chat mein share na karein.

**Scope aur recovery boundary:** Yeh app-table JSON snapshot hai, exact PostgreSQL dump nahi. Ismein row data aur column/type/key metadata hai, lekin full DDL (constraints/indexes/triggers/functions/RLS policies), Supabase Auth users, Storage object bytes, extensions ya Supabase-managed schemas nahi. Export multiple paginated REST requests se banta hai, isliye concurrently badalte database ka transactionally consistent point-in-time snapshot nahi; migration/restore ke liye is file ko `pg_dump`/Supabase CLI ka substitute na samjhein. UI se backup schedule/history listing/restore abhi nahi hai. Full recovery ke liye Supabase managed backups/PITR ya authorized `pg_dump`/Supabase CLI archive use karein; PITR platform backup alag hota hai aur uski availability/retention plan par depend karti hai.

### 6. Common Errors & Quick Troubleshooting

| Error/symptom | Kya check karein |
|---|---|
| **Employee profile not linked** / `NO_MATCH` | Login email verified hona chahiye aur employee record ke email se exact match karna chahiye; record ACTIVE aur company ACTIVE hon. Employee login auto-link ke liye email ko active companies mein exactly ek active employee record se match hona chahiye. Admin se Organization → Employees mein email/status verify karayein, phir sign out/in karein. |
| Multiple employee rows / “Multiple active employee records use this email” | Same email multiple active employee records (possibly different companies mein) par laga ho sakta hai. Naya duplicate employee banane ke bajaye Company Admin se records/linkage resolve karayein. |
| Employee ko attendance page par profile nahi milta | Sahi company select karein; employee ka linked account, active company membership aur employee status verify karayein. Kiosk/Web QR ke liye branch assignment aur employee permissions bhi check karein. |
| Camera ya GPS permission blocked | HTTPS par Chrome/Safari mein link kholein, site settings mein Camera aur Location allow karein, device Location ON karein. WhatsApp/other in-app browser se **Open in Chrome / Safari** karein. |
| Wrong PIN | Employee Code aur current PIN check karein. Company Admin **Set PIN** ya **Generate / reset PIN** use kare. 5 failed attempts ke baad 15-minute lock lagta hai; wait karein, repeated guessing na karein. |
| QR expired, revoked, not-yet-valid ya use limit reached | Admin Attendance QR section mein status/validity check karke valid QR regenerate kare aur workers ko naya QR/link de. Revoked QR ko reuse nahi kiya ja sakta. |
| Site QR/kiosk branch mismatch | Employee ke base **Branch** ya **Authorized sites** mein selected Site QR/Kiosk site verify karein; saath hi site ka active geofence, GPS aur branch status check karein. |
| Required face check fail | Camera permission, lighting, consent/enrollment status aur company face-verification configuration check karein. Required verification ko bypass karne ke bajaye Admin se profile/policy verify karayein. |
| PDF mein columns/header chhote ya cut | **Download PDF** use karein. Browser print mein A4 + Landscape + Fit to page set karein; narrow filter ya Employee-Wise view se columns kam karein. |
| Drive connect/test/backup fail | Super Admin OAuth configuration, server secrets, applied latest migration aur deployed `google-drive-oauth` function verify karein. 20 MiB size error aaye to data volume kam karein; table warning aaye to named table/read permission check karein. |

**Related implementation references:** [`src/pages/app/OrganizationPage.jsx`](./src/pages/app/OrganizationPage.jsx), [`src/pages/app/AttendancePage.jsx`](./src/pages/app/AttendancePage.jsx), [`src/components/attendance/SupervisorKiosk.jsx`](./src/components/attendance/SupervisorKiosk.jsx), [`src/pages/public/PublicQrPunchPage.jsx`](./src/pages/public/PublicQrPunchPage.jsx), [`src/pages/app/LeaveShiftPage.jsx`](./src/pages/app/LeaveShiftPage.jsx), [`src/pages/app/PayrollPage.jsx`](./src/pages/app/PayrollPage.jsx), [`src/pages/app/ReportsPage.jsx`](./src/pages/app/ReportsPage.jsx), [`src/pages/app/PlatformBackupSettingsPage.jsx`](./src/pages/app/PlatformBackupSettingsPage.jsx).

## 1. System Overview & Architecture

**Attendance Pro Enterprise** ek multi-tenant attendance, leave aur payroll SaaS app hai. Frontend React/Vite PWA hai; static app Vercel par serve ho sakti hai. Supabase Auth sign-in, Postgres data/RPCs, Row Level Security (RLS), private Storage aur Edge Functions handle karta hai. React routes lazy-load hote hain aur `ProtectedRoute` user, company membership, role ya Super Admin access check karta hai.

### Company isolation aur roles

- Business records `company_id` ke saath store/query hote hain. RLS policies aur security-definer RPCs active company membership, role, employee ownership aur same-company IDs validate karte hain.
- Company switcher sirf un accounts ko dikhta hai jin ke paas ek se zyada memberships hain. Har company-scoped action mein active company context use hota hai.
- **Super Admin** platform companies, pending applications aur subscription plans manage karta hai.
- **Company Admin** apni company ka organization, attendance policy, QR, payroll, subscription aur manual attendance manage karta hai.
- **Manager** ko route/data access ke hisaab se attendance/leave review aur on-duty approvals mil sakte hain. Current Organization UI mein Manager role assign karne ka control nahi hai.
- **Employee** apne linked employee profile ke through attendance, leave aur apne locked payslips use karta hai.

### PWA, offline aur responsive UI

- `vite-plugin-pwa` manifest aur service worker ke zariye app shell/static assets ko install/cache karne mein madad karta hai. Iska matlab yeh nahi ki poora HR portal ya Supabase data offline available hai.
- `OfflineStatus` Online/Offline state aur IndexedDB mein current user/company ke pending queue count dikhata hai.
- `offlineAttendanceQueue` idempotency key ke saath user/company scoped **break events** (`BREAK_START`, `BREAK_END`) rakh sakta hai. Internet lautne par Attendance page in events ko server par retry karta hai.
- **Check-in/check-out offline nahi hote**: face verification/finalization, QR validation aur attendance writes ke liye internet chahiye. Purane/offline check-in/out queue records ko sync karne ke bajaye blocked mark kiya jata hai, taaki stale punch/face evidence se attendance create na ho.
- App shell mobile par horizontally scrollable navigation aur desktop par sidebar use karta hai. Attendance, shift, payroll forms responsive grids/tables use karte hain; camera preview mobile-friendly `playsInline` mode mein hai. Camera/GPS ke liye browser permission aur HTTPS zaroori hai.

### Main code locations

- Routes/role gates: [`src/App.jsx`](./src/App.jsx), [`src/components/auth/ProtectedRoute.jsx`](./src/components/auth/ProtectedRoute.jsx), [`src/layouts/AppLayout.jsx`](./src/layouts/AppLayout.jsx)
- Supabase client/auth context: [`src/lib/supabase.js`](./src/lib/supabase.js), [`src/context/useAuth.js`](./src/context/useAuth.js)
- PWA queue/status: [`src/lib/offlineAttendanceQueue.js`](./src/lib/offlineAttendanceQueue.js), [`src/components/pwa/OfflineStatus.jsx`](./src/components/pwa/OfflineStatus.jsx), [`vite.config.js`](./vite.config.js)
- Database policy history: [`supabase/migrations/`](./supabase/migrations/)
- Edge Functions: [`supabase/functions/`](./supabase/functions/)

## 2. Role-Based Master Feature Catalog

Har feature ke neeche **Kya Hai**, **Iske Fayde**, aur **Use Kaise Karein** diya hai. Access current route guards aur database policies ke mutabik hota hai.

### A. Super Admin / Platform Owner Features

#### A1. Company application review & approval

**Kya Hai (Feature)**
Signed-in applicant **Company application** page se company name, legal name, contact, address aur timezone submit karta hai. Application status applicant ko dikhta hai. Super Admin page par pending applications review, approve ya reject hoti hain; rejection ke liye reason mandatory hai. Approval company aur company-admin membership/setup flow trigger karta hai.

**Iske Fayde (Benefits)**
Har nayi company controlled approval se onboard hoti hai; timezone aur business contact approval se pehle capture hote hain. Pending application duplicate submit karne se UI rokta hai.

**Use Kaise Karein (Step-by-Step)**
1. Applicant sign in karke **Company application** khole, required company name/email bhare aur timezone confirm kare.
2. Submit ke baad **My applications** mein status dekhe. Pending application ko wahi se edit/delete kiya ja sakta hai.
3. Super Admin **Platform → Applications** mein pending request khole.
4. **Approve** se application accept kare; **Reject** dabane par rejection reason enter kare.
5. Approval ke baad applicant ko company access na dikhe to sign out/in karke membership refresh karayein; approved application ke liye duplicate request na banayein.

**Source:** [`src/pages/app/CompanyApplicationPage.jsx`](./src/pages/app/CompanyApplicationPage.jsx), [`src/pages/app/SuperAdminApplicationsPage.jsx`](./src/pages/app/SuperAdminApplicationsPage.jsx), migrations `20261126000200_company_application_hardening.sql`, `20261129000200_company_application_management.sql`.

#### A2. Multi-tenant company directory/creation

**Kya Hai (Feature)**  
**Platform → Companies** company directory aur Super Admin company creation form hai. Direct creation mein Company Admin ka Supabase Auth login pehle se maujood aur verified hona chahiye; yeh form account ya invitation create nahi karta. New company ko trial subscription ke saath create kiya jata hai.

**Iske Fayde (Benefits)**  
Platform owner authorized verified user ko company admin bana sakta hai aur company timezone/contact ko setup ke waqt define kar sakta hai.

**Use Kaise Karein (Step-by-Step)**
1. Super Admin **Platform → Companies** khole.
2. Company name, existing verified Admin login email aur optional legal/contact details bhare.
3. Company timezone select/enter karke **Create company** dabaye.
4. Company directory mein company name, slug, timezone aur status verify kare.

**Current UI boundary:** directory company creation/list/status display deta hai; yahan se company suspend/edit lifecycle control expose nahi hota.

**Source:** [`src/pages/app/PlatformCompaniesPage.jsx`](./src/pages/app/PlatformCompaniesPage.jsx), migration `20261129000800_super_admin_company_creation.sql`.

#### A3. Subscription plan/pricing management

**Kya Hai (Feature)**  
**Platform → Subscription plans** par plan create/edit, active/inactive status, currency, employee limit, trial duration, fixed ya per-employee pricing, aur features JSON object configure hota hai. Subscription history wale plans permanently delete nahi kiye ja sakte.

**Iske Fayde (Benefits)**  
Different customer tiers/pricing ko app deploy kiye baghair configure kiya ja sakta hai; plan features aur employee limits centralized rehte hain.

**Use Kaise Karein (Step-by-Step)**
1. Super Admin **Platform → Subscription plans** khole.
2. Name/code, pricing model, price, currency, optional employee limit, trial days aur valid JSON features set kare.
3. **Active and available for subscription** tick karke **Create plan** dabaye.
4. Existing plan badalne ke liye **Edit** use kare; unused plan remove karne ke liye **Delete** use kare.
5. Validation/deletion error aaye to plan history/JSON object check karein; history-linked plan delete nahi hoga.

**Source:** [`src/pages/app/PlatformPlansPage.jsx`](./src/pages/app/PlatformPlansPage.jsx), migration `20261129000400_subscription_plan_management.sql`.

### B. Company Admin & Manager Features

#### B1. Organization, employees, locations aur company controls

**Kya Hai (Feature)**  
**Organization** page mein branches, departments, designations, employees, geofences aur company-wide attendance feature toggles hain. Employee profile create/edit karte waqt attendance mode, department/designation/base branch, multiple authorized geofences, joining date aur verified sign-in email set kiya ja sakta hai. Existing `assigned_geofence_id` legacy assignment preserve hoti hai. Profile create karne se Auth account/invitation nahi banta; employee verified email se sign in karega. Active employee access deactivate/reactivate ho sakta hai. History-linked employee hard-delete RPC se protect hota hai.

Company-wide controls: face enrollment, face verification, GPS, geofencing, QR aur remote attendance. Remote setting apne aap har employee ke liye geofence bypass nahi hai; assigned/employee-required fence aur QR/site rules phir bhi lag sakte hain.

**Iske Fayde (Benefits)**  
Branches/departments/sites ek company ke andar scoped rehte hain; ek employee ko alag-alag authorized geofences assign kiye ja sakte hain. Har assignment employee ki company se hi validate hoti hai. Deactivation account/history ko preserve karte hue attendance access rokta hai.

**Use Kaise Karein (Step-by-Step)**
1. **Organization** mein pehle branch, department/designation aur geofence banayein.
2. Geofence ke liye map/device se coordinates lein, branch (optional), radius aur active status confirm karein.
3. **Employees → Add employee** mein employee code, name, verified sign-in email, org assignments aur attendance mode (`SELFIE_GPS`, `GPS_ONLY`, `QR_GPS`) set karein.
4. Employee ko app URL aur profile wale verified email se sign-in instructions dein; profile sign-in ke baad link hota hai.
5. Employee rows se attendance mode, geofence requirement/assignment, enrollment aur access state manage karein.
6. **Feature Controls** par company-wide policies badal kar **Save feature controls** dabayein.
7. Employee access rokne ke liye **Deactivate**; wapas dene ke liye **Reactivate** use karein. Delete alag permanent action hai aur referenced data hone par block ho sakta hai.

**Source:** [`src/pages/app/OrganizationPage.jsx`](./src/pages/app/OrganizationPage.jsx), migrations `20261126000300_employee_organization_hardening.sql`, `20261129000000_organization_record_management.sql`, `20261129000700_employee_access_deactivation.sql`.

#### B2. Per-employee security controls

**Kya Hai (Feature)**  
Attendance > Team attendance mein Company Admin per-employee face-verification requirement ko audit reason ke saath require/exempt kar sakta hai. Naye attendance controls mein GPS required, geofence required aur face enrollment allowed toggles bhi admin reason ke saath hain. GPS ko disable nahi kiya ja sakta jab geofence required ya assigned ho. Organization employee row par attendance mode/geofence assignment aur admin face enrollment bhi available hai.

**Iske Fayde (Benefits)**  
Company-wide defaults ke bawajood role/site-specific controls; exemption/toggle changes audit log mein actor aur reason ke saath aate hain. Face enrollment disable karna existing biometric template ko delete nahi karta.

**Use Kaise Karein (Step-by-Step)**
1. Admin **Attendance → Team attendance** mein employee find kare.
2. Face requirement ko badalne ke liye **Allow without face / Require face** use kare aur confirmation/audit reason de.
3. GPS, Geofence ya Enrollment toggle par click karke 5–500 character reason enter kare.
4. GPS disable karne se pehle geofence requirement off kare aur saare authorized geofences hataaye; server invalid combination reject karega.
5. Enrollment disable karne par nayi face enrollment rukti hai; existing template ko remove karne ke liye Organization/biometric withdrawal flow alag use karein.

**Source:** [`src/components/attendance/TeamAttendanceManager.jsx`](./src/components/attendance/TeamAttendanceManager.jsx), [`src/pages/app/AttendancePage.jsx`](./src/pages/app/AttendancePage.jsx), Edge Function [`manage-biometric-enrollment`](./supabase/functions/manage-biometric-enrollment/index.ts), migrations `20261130000800_admin_face_verification_exemptions.sql`, `20261202000000_admin_feature_controls_and_enrollment.sql`, `20261209000000_attendance_shift_rules_and_on_duty.sql`.

#### B3. QR Attendance tokens

**Kya Hai (Feature)**  
Company Admin **Attendance → Company attendance QR** mein secure company-wide ya single-site QR generate karta hai. Valid-from time/company timezone, days/months/years validity, check-in/check-out/both mode, optional max uses, duplicate-active protection, location label/coordinates configure hote hain. QR regenerate karne par old token revoke hota hai; active token immediately revoke bhi ho sakta hai.

**Iske Fayde (Benefits)**  
Branch-scoped, time-limited/use-limited QR ko operational site par print/share kiya ja sakta hai. Token raw form mein QR create samay milta hai; DB token hash aur server-side attendance policy use karta hai.

**Use Kaise Karein (Step-by-Step)**
1. **Attendance → Company attendance QR** kholein.
2. QR name, `COMPANY` ya `SITE` scope/site, optional location name/coordinates set karein.
3. Company timezone mein start date/time aur expiry preset/custom duration choose karein.
4. Maximum use, attendance mode aur duplicate-active preference set karke **Generate secure QR** dabayein.
5. Preview se **Download PNG**, **Print** ya supported device par **Share** karein.
6. QR management mein validity/use count check karein; zaroorat par **Scan history**, **Regenerate** ya **Revoke** karein.
7. Employee app mein sign in karke built-in QR camera/image scanner/token entry use kare. Server valid QR, branch/site, GPS aur required geofence verify karta hai.

**Important:** QR image direct `https://<APP_ORIGIN>/q/<qr_token>` link encode karti hai. Employee apne phone camera se link khol sakta hai; signed-in app ke scanner mein QR scan karne ka purana flow bhi supported hai. Har punch online validate hota hai.

**Source:** [`src/pages/app/AttendancePage.jsx`](./src/pages/app/AttendancePage.jsx), [`QR_ADMIN_USER_GUIDE.md`](./QR_ADMIN_USER_GUIDE.md), migration `20261130000200_enterprise_qr_attendance.sql`.

#### B3A. Zero-Employee-Login Web QR + Supervisor Kiosk

**Kya Hai (Feature)**
Company Admin **Organization → Feature Controls** mein `Public Web QR + PIN punch` aur `Supervisor Kiosk mode` ko alag-alag on/off karta hai; dono default off hain. Employee row par **Allow Web QR + PIN** alag per-employee permission hai. Admin har active employee ka 4-digit PIN set ya generate/reset kar sakta hai, aur employee badge QR generate/rotate, download ya print kar sakta hai. PIN bcrypt hash aur badge SHA-256 hash server-only credential table mein rehte hain; raw credential Admin action ke baad sirf ek baar UI memory mein dikhte hain.

**Direct phone-camera Web QR punch**
1. Company/site QR employee phone camera se scan karke `/q/<qr_token>` kholein; app install ya employee Google/app sign-in ki zaroorat nahi.
2. Employee Code + 4-digit PIN enter karein. **Remember employee code** optional hai; PIN kabhi device par save nahi hota.
3. Current GPS allow karein. Employee par existing face verification required ho to camera selfie ke saath enrolled identity + liveness verification aur explicit punch consent bhi required hai; photo-only se attendance record nahi banta.
4. Server QR validity, company aur employee switches, active employee, PIN lockout, site, GPS/geofence, duplicate punch aur existing face policy verify karta hai. Agla valid event automatic CHECK_IN ya CHECK_OUT hota hai.

**Supervisor Kiosk**
1. Signed-in Company Admin ya Manager **Attendance → Supervisor Kiosk → Open Kiosk Mode** khole aur active site choose kare.
2. Employee badge continuously scan kare, ya **Code + PIN** fallback tab use kare. Fallback PIN ke liye employee ka **Allow Web QR + PIN** switch on hona chahiye.
3. Badge same company ke active employee ka revocable token hona chahiye; employee sirf apne base Branch ya authorized active geofence wali site par punch kar sakta hai. Company-wide role permission site-scoped assignment table nahi hai, isliye Company Admin/Manager apni company ke active sites par kiosk chala sakta hai.
4. Employee ki existing GPS/geofence aur required enrolled face identity/liveness policies enforce hoti hain. Success par site, source, supervisor, event aur timestamp audit hote hain; visual/audio confirmation ke baad scanner next worker ke liye ready hota hai.

**Security / setup notes:** 5 incorrect PIN attempts ke baad 15-minute employee lockout hota hai; PIN aur badge secrets frontend query mein available nahi hain. Camera/GPS ke liye HTTPS aur browser permissions chahiye. WhatsApp/in-app browser mein problem ho to menu se Chrome/Safari mein page kholein. Badge kho jaye to **Generate / rotate badge** purana token invalidate karta hai. PIN ya badge raw value dobara retrieve nahi ki ja sakti—rotate/regenerate karke nayi copy share/print karein.

**Staging deployment (PowerShell):** pehle Supabase staging project link karke migration aur functions test karein. `ALLOWED_APP_ORIGINS` mein Vercel app ka exact origin/origins configure karein; production tabhi deploy karein jab staging checks pass hon.
```powershell
$StagingProjectRef = "your-staging-project-ref"
$StagingAppOrigin = "https://your-staging-app.vercel.app"
npx supabase link --project-ref $StagingProjectRef
npx supabase secrets set "ALLOWED_APP_ORIGINS=$StagingAppOrigin"
npx supabase db push
npx supabase functions deploy web-qr-punch --no-verify-jwt
npx supabase functions deploy manage-qr-credentials
npm run build
```
`web-qr-punch` par JWT gateway verification disabled hai, isliye uske public Web QR requests PIN/QR validation se secure hote hain; kiosk path apna Supabase session server-side verify karta hai. Service-role key aur face-provider secrets sirf Supabase Edge Function secrets mein rahen—kabhi `VITE_` variable, Vercel frontend variable ya browser code mein nahi. Production deploy mein staging variables ko production project/domain se badlein aur pehle staging test/verification complete karein.

**Source:** [`src/pages/public/PublicQrPunchPage.jsx`](./src/pages/public/PublicQrPunchPage.jsx), [`src/components/attendance/SupervisorKiosk.jsx`](./src/components/attendance/SupervisorKiosk.jsx), Edge Functions [`web-qr-punch`](./supabase/functions/web-qr-punch/index.ts) and [`manage-qr-credentials`](./supabase/functions/manage-qr-credentials/index.ts), migration [`20261211000100_zero_login_qr_attendance.sql`](./supabase/migrations/20261211000100_zero_login_qr_attendance.sql).

#### B4. Admin manual attendance & regularization

**Kya Hai (Feature)**  
Company Admin ke Team attendance table mein **Add manual attendance** punch add/merge karta hai; **Correct** status-only correction karta hai aur punch timestamps ko change nahi karta. Manual/status corrections ke liye mandatory 5–500 character reason, `marked_by`, `source=admin_manual` aur audit before/after state persist hota hai.

**Iske Fayde (Benefits)**  
Missed punch/final correction traceable rehti hai, duplicate employee/date rows nahi banti, aur self-attendance face-evidence guard ko manual path se alag rakha gaya hai.

**Use Kaise Karein (Step-by-Step)**
1. **Attendance → Team attendance** mein date choose karein.
2. **Add manual attendance** se active employee, punch type (`check_in`, `check_out`, `both`), status aur local time enter karein.
3. Reason (5–500 chars) likhkar save karein. `LEAVE` status ke liye punch times nahi hote.
4. Sirf status fix karna ho to **Correct** choose karein, allowed status select karein aur reason dein; timestamps unchanged rehte hain.
5. Table mein **Admin manual** source, status, check-in/out aur late/work/overtime metrics verify karein.

**Status/source nuance:** manual statuses mein `PRESENT`, `HALF_DAY`, `REMOTE`, `LEAVE`, `REGULARIZED` aate hain; status correction set mein `PRESENT`, `ABSENT`, `HALF_DAY`, `LATE`, `EARLY_DEPARTURE`, `ON_LEAVE` aate hain. Manager UI mein approval ho sakti hai, lekin manual write RPC Company Admin-only hai.

**Source:** [`src/components/attendance/TeamAttendanceManager.jsx`](./src/components/attendance/TeamAttendanceManager.jsx), migration [`20261208000200_admin_manual_attendance.sql`](./supabase/migrations/20261208000200_admin_manual_attendance.sql).

#### B5. Shifts, grace/late rules, holidays aur leave

**Kya Hai (Feature)**  
**Leave & shifts** mein leave types/requests, company holidays aur company shifts configure hote hain. Default leave codes CL (Casual), SL (Sick), EL (Earned) aur LWP (Loss of Pay) seed hote hain; Comp-Off ya doosre company-specific types Company Admin add kar sakta hai. Admin har type ka paid flag, annual quota, monthly accrual, half-day support aur active state set karta hai. Quota/accrual default `0` hai, isliye company ko apni policy configure karni chahiye. Paid entitlement mein annual quota ya monthly accrual (annual cap tak), opening/accrued balance aur already-used days ka hisaab hota hai. Paid entitlement se zyada approved din unpaid/LWP ke roop mein allocate hote hain; LWP type hamesha unpaid hota hai. Half-day request `0.5` din hoti hai.

Shift mein start/end, grace, break, overtime enablement, weekly-off weekdays, half-day threshold, overtime threshold aur effective-date employee assignment hoti hai. Attendance write par database trigger company timezone mein assigned shift ke mutabik `late_minutes`, `working_minutes`, `overtime_minutes` calculate karta hai aur self punches ko `PRESENT`, `LATE` ya short-worked threshold par `HALF_DAY` mark karta hai. Overnight shift supported hai.

- Late status tab lagta hai jab check-in shift start + grace se **aage** ho; `late_minutes` shift start se whole minutes count karta hai.
- Working minutes mein check-in/out elapsed time se recorded break duration minus hota hai.
- Half-day status configured `half_day_minutes` se kam worked time par lagta hai; `0` par scheduled shift ka aadha threshold use hota hai.
- Overtime tab banta hai jab overtime enabled ho aur worked minutes scheduled working duration + `overtime_after_minutes` se zyada hon.
- Weekly offs shift config mein hain; holidays `company_holidays` mein date-based records hain.

**Iske Fayde (Benefits)**  
Late/half-day/overtime ka status client clock par depend nahi, database record write par company timezone se calculate hota hai. Effective-dated shift assignment se employee schedule badla ja sakta hai.

**Use Kaise Karein (Step-by-Step)**
1. **Leave & shifts → Shifts** mein Company Admin shift name, type, local start/end, grace (jaise 10–15m), break, half-day/overtime thresholds aur weekly off days set kare.
2. Shift save kare; UI par company timezone confirm kare.
3. **Assign shift to employee** mein active employee, shift aur effective-from/to dates dekar assign kare. Naya assignment overlapping purana assignment close karta hai; overlapping future assignment ho to pehle usko resolve karein.
4. **Holidays** tab mein company holiday date/name add karein; optional holiday flag available hai.
5. **Leave** tab par employee ko CL/SL/EL ke current available balance dikhte hain. Leave type, date range (ya same-date half-day) aur reason dekar request submit karein. Company Admin/Manager ko pending request ke saath us type ka balance dikhta hai; approve karne par paid quota tak paid days aur bacha hua hissa unpaid hota hai. Overlapping pending/approved requests reject hote hain. Admin leave types ke quota/accrual/paid/half-day options configure kar sakta hai.
6. Team attendance/payroll report mein generated status/minutes review karein.

**Payroll/leave integration:** approved leave request apne aap daily attendance record `ON_LEAVE` nahi banati. Payroll scheduled working days par saved attendance (half-day = `0.5`) aur approved paid leave ko payable days mein count karta hai; approved LWP/unpaid leave aur unapproved absences payable nahi hote. Assigned shift ke weekly offs aur non-optional holidays denominator se exclude hote hain; employee shift assignment na ho to Saturday/Sunday default weekly off hai. Unlocked/Draft payroll mein leave approval ya correction ke baad recalculate karein; Locked payroll pehle audited lifecycle ke mutabik unlock karna hoga.

**Source:** [`src/pages/app/LeaveShiftPage.jsx`](./src/pages/app/LeaveShiftPage.jsx), leave/payroll migration [`20261210000000_leave_entitlements_half_days_payroll.sql`](./supabase/migrations/20261210000000_leave_entitlements_half_days_payroll.sql), shift migration [`20261209000000_attendance_shift_rules_and_on_duty.sql`](./supabase/migrations/20261209000000_attendance_shift_rules_and_on_duty.sql), existing leave/shift migration `20261126000600_shift_leave_hardening.sql`.

#### B6. Payroll lifecycle, salary advance ledger aur audited unlock/archive

**Kya Hai (Feature)**  
Company Admin salary structures, salary advances aur payroll periods ka lifecycle manage karta hai: **Draft → Locked ↔ Unlocked**, aur finalized Locked periods ko **Archived / Unarchive** kar sakta hai. Recalculation/correction, lock, audited unlock, archive/restore aur Draft deletion server RPCs se company scope mein validate hote hain. Unlock reason (`unlocked_by`, `unlocked_at`, `unlock_reason`) aur archive metadata (`archived_by`, `archived_at`, `archive_reason`) period par persist hote hain; audit log har transition ka before/after record rakhta hai.

Salary advance ledger pay date/reference/reason rakhta hai. Advance monthly salary se bada ho to admin ko warning aur confirmation milti hai. Payroll recovery net pay negative nahi hone deti aur baaki balance future payroll ke liye carry karti hai. **Current migration caveat:** `20261210000000_leave_entitlements_half_days_payroll.sql` ke latest `calculate_payroll` replacement mein configured monthly recovery cap apply nahi hota, chahe earlier `20261209000200_salary_advance_installments.sql` formula cap-aware ho. Blank cap/zero/positive cap ke intended semantics UI aur earlier RPC mein diye gaye hain, lekin latest calculation ke saath in par rely karne se pehle deployed calculation/fix verify karein.

Company Admin selected Draft/Unlocked period ke advance summary mein total taken, opening balance, period mein issue hua advance, current deduction, remaining due aur complete transaction history dekh sakta hai. Cap badalne par 5–500 character reason aur audit event zaroori hai. Agar payroll row pehle se hai aur payment, payslip ya adjustment history nahi hai, to RPC us employee ki deduction/allocation turant dobara set karta hai; aisi financial history ho to change block hota hai. Existing payroll calculation ke baad naya advance record kiya jaye to calculation automatic nahi badalti—Draft/Unlocked period ko dobara calculate karein. Calculation aur cap update baad ke payroll period mein advance recovery pehle se ho chuki ho to chronological consistency ke liye block hote hain.

Draft period deletion se payroll record aur uski advance-allocation rows delete/reverse hoti hain, aur deletion se pehle snapshot audit log mein store hota hai. Payment, payslip ya adjustment history wale Draft ko delete/recalculate nahi kiya ja sakta. Historical `CALCULATED` periods migration ke waqt Draft mein map hote hain.

Payroll page selected period ke attendance records ka monthly summary (`Present`, `Late`, `Half-day`, `Overtime minutes`, `Leave`, `Admin regularized`) aur calculation snapshot mein paid leave, unpaid leave/LWP aur unpaid absence days dikhata hai. Base salary scheduled payable-day units ke hisaab se prorate hoti hai; attendance + paid leave se zyada ek scheduled day pay nahi hota. Configured allowance/deduction components apne saved rules ke mutabik apply hote hain, isliye company policy ke against unhe bhi review karein. CSV export aur browser print bhi available hain.

**Iske Fayde (Benefits)**  
Installment cap se salary advance poora ek hi mahine mein recover karne ka pressure kam hota hai; net payout kabhi negative nahi hota aur outstanding amount visible rehta hai. Employee ko payslip screen/PDF mein current deduction aur remaining advance balance dikhte hain. Locked/archived payroll par direct edit/delete blocked hai; audited recovery allocation recalculation, cap changes aur Draft deletion ke baad ledger balance consistent rehta hai. Active/Archived filter se main list clean rehti hai, payslip history safe rehti hai, aur attendance/source report payroll-period review ke liye exportable hai.

**Use Kaise Karein (Step-by-Step)**
1. **Payroll → Configure salary** mein active employee, base amount aur effective dates save karein.
2. Leave types/quota configure karne ke liye Company Admin **Leave types** section mein paid flag, annual quota, monthly accrual aur half-day support set kare; values company policy ke mutabik honi chahiye.
3. **Record salary advance** mein actually paid amount/date/reference aur reason record karein. Amount effective monthly salary se zyada ho to warning ko review karke hi confirm karein. Best practice: payroll calculate karne se pehle advance ledger mein entry karein.
4. Period start/end banakar period select karein, phir **Calculate** dabayein. Calculation ke baad naya advance record kiya ho to pehle se calculated payroll automatic update nahi hota. Draft/Unlocked period par **Edit / Recalculate** chalayein (payment, issued payslip ya adjustment history ho to server block karega); warna agle eligible payroll calculation mein outstanding balance recover hoga.
5. Selected Draft/Unlocked period ke **Employee advance balances — Month Year** section mein employee ka total taken, opening balance, period issuance, this month's deduction aur remaining due review karein. Header mein selected payroll month/year aur exact date range dikhte hain. **Monthly Installment Cap** blank/zero/positive amount aur audit reason ke saath set ho sakta hai; lekin latest `calculate_payroll` replacement normal recalculation mein configured cap apply nahi karta. Cap save karne par existing eligible payroll row/allocation update ho sakti hai, par baad ki recalculation cap ko honor na kare—payroll result verify karein aur cap behavior fix/deployment tak is control par rely na karein. **View history** se employee-wise advance aur recovery events check karein.
6. Draft payroll rows verify/correct karein. Confirmed Draft ko **Lock** karein; employee payslips sirf Locked state mein available hain.
7. Locked period edit karne ke liye **Unlock (Audited)** chunein aur 5–500 character reason dein. Payment/issued-payslip restrictions apply hote hain. Unlocked period recalculate/correct karke **Re-Lock** karein.
8. Old Locked period par **Archive** chunein aur reason dein; **Archived** filter mein jaakar slips view/export ya reason ke saath **Unarchive** karein.
9. Sirf Draft period **Delete Draft** se permanently delete hota hai; confirmation mein linked advance deductions release hone ki baat verify karein. Locked/Unlocked/Archived period hard-delete nahi hota.
10. Attendance summary/counts review karke **Export CSV** ya **Print report** use karein. Payroll PDF mein advance summary snapshot available ho to opening amount, period issuance, deduction aur remaining balance bhi dikhte hain.

**Advance eligibility rule:** advance ka `paid_on` payroll period ke end date tak hona chahiye. Calculation outstanding ledger balance ko pre-advance net pay tak recover karti hai; bacha hua balance aage carry hota hai. Latest calculation migration configured monthly cap apply nahi karti (upar caveat dekhein). Recalculate karne par pehle wali advance allocations safely replace hoti hain, lekin period locked/archived ho, payment/issued payslip/adjustment history ho, ya later payroll mein recovery pehle se ho to recalculate blocked hai. Payroll periods ko chronological order mein process karein. Locked period ke case mein admin ko audited unlock try karna hoga; financial history maujood ho to unlock bhi allowed nahi ho sakta.

**Calculation boundary:** payroll calculation paid leave, half-day, shift weekly offs, non-optional holidays, LWP/unpaid leave aur absence ko payable-day calculation mein include karta hai. Approved leave reports aur payroll snapshot mein paid/unpaid days alag dikhte hain. Attendance overtime minutes se overtime pay automatically derive nahi hota; overtime amount payroll record mein alag field hai, jise admin company policy ke mutabik verify/correct kare.

**Source:** [`src/pages/app/PayrollPage.jsx`](./src/pages/app/PayrollPage.jsx), [`src/pages/app/MyPayslipsPage.jsx`](./src/pages/app/MyPayslipsPage.jsx), migrations [`20261207000300_audited_payroll_unlock.sql`](./supabase/migrations/20261207000300_audited_payroll_unlock.sql), [`20261207000400_salary_advance_ledger.sql`](./supabase/migrations/20261207000400_salary_advance_ledger.sql), [`20261209000100_payroll_lifecycle_archive.sql`](./supabase/migrations/20261209000100_payroll_lifecycle_archive.sql), and [`20261209000200_salary_advance_installments.sql`](./supabase/migrations/20261209000200_salary_advance_installments.sql).

#### B7. Attendance & Payroll Reports Generator

**Kya Hai (Feature)**

Company Admin ke liye **Reports** page company-scoped attendance, approved leave, on-duty aur payroll/advance data ko ek exportable report mein dikhata hai. Period **Monthly** (month + year) ya **Yearly** (Calendar Jan–Dec / Financial Apr–Mar) ho sakta hai; scope **All Employees** ya **Employee-Wise** hai. Employee-wise monthly view day-by-day rows deta hai, jabki yearly view month-by-month breakdown deta hai. Optional filters department, location aur Active / All employees hain.

Metrics mein Working Days, Present, On-Duty/Field, Late Marks/Minutes, Half-Days, Approved Leaves, paid leave days, unpaid leave/LWP days, unpaid absence days, Absent, Admin-Regularized, Overtime Hours, Gross Salary, Advance Issued in Report Range, Advance Deducted, Net Payable aur Closing Advance Balance shamil hain. Har employee row/month mein payroll status **Draft**, **Unlocked**, **Locked**, **Archived**, ya **No Payroll Record** dikhata hai. Draft/Unlocked gross, net aur advance deduction calculated/provisional hain; Locked/Archived finalized hain. Report ka advance balance admin ke payroll advance summary ke live ledger applications ko include karta hai. Employee apne **My payslips** page par finalized payslips ke saath paid leave, LWP/unpaid leave aur unpaid absence days ke Monthly/Yearly totals aur PDF report dekh/download kar sakta hai.

**Iske Fayde (Benefits)**

Admin ko ek hi jagah company-wide comparison ya selected employee ka audit-friendly breakdown milta hai. INR amounts screen aur CSV mein `₹1,100.00` format mein consistent hain; company totals har employee ka closing advance balance ek baar sum karte hain. CSV mein company, period, scope, payroll status, generated timestamp, clear missing-payroll note aur totals row shamil hote hain. **Print / Save as PDF** report rules/legend aur Prepared By / Authorized Signatory block ke saath clean print layout deta hai. Employee self-report aur employee balance RPC sirf uske own company-linked finalized payslips/recoveries expose karte hain.

**Use Kaise Karein (Step-by-Step)**
1. Company Admin role mein sign in karke correct **Active company → Reports** kholein.
2. **Monthly** select karke month/year choose karein, ya **Yearly** select karke year aur Calendar / Financial (Apr–Mar) basis choose karein.
3. **All Employees** company summary ke liye chunein; individual report ke liye **Employee-Wise** chunein, naam/code search karein aur employee select karein.
4. Zarurat par Department, Location aur Active / All status filters lagayein; phir **Generate report** dabayein. Filter badalne ke baad nayi report generate karni hoti hai.
5. Results verify karein: All Employees mode mein har employee ki row, payroll state aur totals row; Employee-Wise monthly mode mein daily schedule/status ke saath payroll-state summary; yearly mode mein har month ka payroll status aur metrics dikhte hain. Draft/Unlocked deduction ko final received salary na samjhein.
6. **Export CSV / Excel** se CSV download karein, ya **Print / Save as PDF** dabakar browser print dialog mein Save as PDF chunein. Mobile par wide tables horizontal scroll hoti hain.
7. Employee apne **My payslips → My monthly / yearly payroll report** mein period/year select karke on-screen finalized totals dekhe aur **Download selected report PDF** use kare.

**Calculation boundary:** Assigned employee ke effective shift ke configured weekly offs aur non-optional company holidays working-day count se exclude hote hain. Effective shift na ho to Mon–Fri default (Saturday/Sunday weekly off) aur non-optional holidays use hote hain. Joining date se pehle din count nahi hote. Missing attendance ko Absent sirf ACTIVE employees ke scheduled working days par infer kiya jata hai; inactive employees ke liye schema mein exit date nahi, isliye sirf explicit `ABSENT` record count hota hai. Future attendance dates clip hote hain aur header `Attendance data through` date dikhata hai. Payroll records, status, gross aur advance deduction selected report/payroll period ke liye dikhte hain, including current month ka period jo abhi month-end tak run hota hai. **Advance Issued in Report Range** report ke calendar/date range mein paid advances hain; Payroll page ka **Issued This Period** selected payroll-period dates use karta hai, jo standard month-periods mein match hote hain. Advance Deducted period-linked payroll applications hain. Admin Closing Advance Balance matching payroll period ka `get_payroll_advance_balances` Remaining Due use karta hai (Payroll page ke same source se); payroll period na ho to attendance data-through date ka ledger snapshot use hota hai. Draft/Unlocked allocations provisional hain aur recalculation/draft deletion ke baad live reload hoti hain. All Employees total har employee ka closing balance ek baar sum karta hai. `₹0.00` gross ke saath **No Payroll Record** ho to salary estimate nahi hoti; saved record ho to uska current state aur zero amount explicitly dikhte hain. Employee self-service RPCs Draft/Unlocked recoveries ko expose nahi karte.

**Source:** [`src/pages/app/ReportsPage.jsx`](./src/pages/app/ReportsPage.jsx), [`src/lib/attendancePayrollReport.js`](./src/lib/attendancePayrollReport.js), payroll advance summary [`src/pages/app/PayrollPage.jsx`](./src/pages/app/PayrollPage.jsx), employee self-report [`src/pages/app/MyPayslipsPage.jsx`](./src/pages/app/MyPayslipsPage.jsx), migrations [`20261209000300_attendance_payroll_reports.sql`](./supabase/migrations/20261209000300_attendance_payroll_reports.sql) and [`20261209000400_reports_advance_status_alignment.sql`](./supabase/migrations/20261209000400_reports_advance_status_alignment.sql). Admin report route Company Admin-only hai; database reads company ID ke saath scoped hain, aur advance balance RPC caller ke company role / own employee identity validate karta hai.

#### B8. Razorpay billing, plan upgrade aur white-label

**Kya Hai (Feature)**  
**Subscription** page active plans, company usage, payment history aur white-label branding dikhata hai. Checkout order `create-razorpay-order` Edge Function server par plan amount calculate karke banata hai; `verify-razorpay-payment` signature/provider payment verify karta hai; `razorpay-webhook` independently signed webhook/payment ko process karta hai. Plan activation server-confirmed payment ke baad hota hai.

**Iske Fayde (Benefits)**  
Frontend se price trust nahi kiya jata; per-employee billing active employee count se server par calculate hoti hai. Payment signature/webhook validation aur DB RPC transition se subscription update controlled rehta hai.

**Use Kaise Karein (Step-by-Step)**
1. Platform Admin se **Platform → Subscription plans** par active plan, price, currency, limit aur trial duration confirm karein.
2. Company Admin **Subscription** page par usage/current plan aur available plan verify kare.
3. Checkout ke liye Vercel frontend par public `VITE_RAZORPAY_KEY_ID` configure karein.
4. Supabase Edge Function secrets mein `RAZORPAY_KEY_ID`, `RAZORPAY_KEY_SECRET`, `RAZORPAY_WEBHOOK_SECRET` rakhein; secret values kabhi `VITE_` variable mein nahi.
5. Razorpay dashboard mein payment webhook ko deployed `razorpay-webhook` Edge Function URL par set karein; configured origin allow-list ko deployed site origin tak limit karein.
6. **Subscribe and pay** se test payment verify karein. Payment history/status aur subscription usage reload karke confirm karein.
7. Live mode se pehle test/live key pair, webhook secret, URL, allowed origin aur test transaction ka end-to-end status verify karein.

**Current boundary:** code server-verified payment-based plan activation dikhata hai; is UI/flow se automatic recurring Razorpay mandate/auto-renewal assume na karein. White-label settings isi page par save hote hain.

**Source:** [`src/pages/app/SubscriptionPage.jsx`](./src/pages/app/SubscriptionPage.jsx), Edge Functions [`create-razorpay-order`](./supabase/functions/create-razorpay-order/index.ts), [`verify-razorpay-payment`](./supabase/functions/verify-razorpay-payment/index.ts), [`razorpay-webhook`](./supabase/functions/razorpay-webhook/index.ts), migration `20261208000000_razorpay_subscription_billing.sql`, [`RAZORPAY_BILLING_SETUP.md`](./RAZORPAY_BILLING_SETUP.md).

### C. Employee / Field Staff Features

#### C1. Office/geofence punch-in/out with selfie, GPS & face verification

**Kya Hai (Feature)**  
Attendance page employee profile ke mode aur company policy ke mutabik check-in/out attempt shuru karta hai. Selfie-required mode mein fresh camera selfie, explicit consent, active face enrollment aur Edge Function/provider identity + liveness + confidence verification ke baad hi DB attendance final hoti hai. GPS/geofence/branch rules aur active membership server par dobara check hote hain.

**Iske Fayde (Benefits)**  
Attempt start hona attendance record hone ke barabar nahi; unverified selfie, offline punch, invalid geofence ya duplicate punch server reject karta hai. Every event idempotency key ke saath record hota hai.

**Use Kaise Karein (Step-by-Step)**
1. Sign in karke sahi **Active company** select karein.
2. Company policy ke hisaab se enrollment aur consent complete karein; Attendance page par **Capture GPS** dabakar permission dein.
3. **Record attendance → Check in** dabayein. Selfie-required ho to camera se fresh selfie lein, preview verify karein aur **Verify face & finalize attendance** dabayein.
4. Check-out ke liye current GPS ke saath **Check out** karein aur fresh selfie verify karein (agar policy require karti hai).
5. Status/punch event page par confirm karein; pending verification message ka matlab record abhi finalize nahi hua.

**Source:** [`src/pages/app/AttendancePage.jsx`](./src/pages/app/AttendancePage.jsx), Edge Functions [`verify-attendance`](./supabase/functions/verify-attendance/index.ts), [`manage-biometric-enrollment`](./supabase/functions/manage-biometric-enrollment/index.ts), migrations `20261130000700_mandatory_face_attendance.sql`, `20261202000000_admin_feature_controls_and_enrollment.sql`.

#### C2. Field / On-Duty attendance

**Kya Hai (Feature)**  
Attendance page ka **Field / On-Duty mode** office/site geofence ke bahar client visit/site work record karne ke liye hai. Is path mein geofence bypass sirf dedicated RPC se hota hai; valid fresh GPS, `SELFIE_GPS` employee mode, mandatory face-verification policy aur server-verified selfie/liveness phir bhi required hain. Visit purpose/client/site note 5–500 characters ka hota hai. QR ke saath combine nahi hota. Request manager/admin approval ke liye pending rehti hai.

**Iske Fayde (Benefits)**  
Field visit ko office punch se alag evidence/approval milta hai; note/event record aur approval history company-scoped/audit logged hoti hai, bina normal office geofence rule ko sab employees ke liye off kiye.

**Use Kaise Karein (Step-by-Step)**
1. Employee ka mode **Selfie + GPS** ho, face verification/enrollment enabled ho aur consent diya ho—warna admin se policy check karwayein.
2. Attendance mein **Field / On-Duty mode** tick karein; QR field disabled rahega.
3. Client/site purpose note enter karke **Capture fresh GPS** dabayein. Live fix ek minute ke andar capture karein.
4. **Check in** karein, camera se fresh selfie capture karke verify/finalize karein. Check-out par bhi fresh GPS/selfie flow use karein.
5. Team Attendance mein Company Admin/Manager request ka note/status dekhe aur **Approve** ya **Reject** kare.

**Important boundary:** punch finalize hone par attendance row likhi jaati hai; approval `on_duty_attendance` request ko review karta hai, attendance row ko automatically erase/convert nahi karta. Rejected request ke baad policy ke mutabik admin attendance separately review kare.

**Source:** [`src/pages/app/AttendancePage.jsx`](./src/pages/app/AttendancePage.jsx), [`src/components/attendance/TeamAttendanceManager.jsx`](./src/components/attendance/TeamAttendanceManager.jsx), migration [`20261209000000_attendance_shift_rules_and_on_duty.sql`](./supabase/migrations/20261209000000_attendance_shift_rules_and_on_duty.sql).

#### C3. Dynamic QR attendance

**Kya Hai (Feature)**  
Employee Attendance page ka live camera scanner, saved QR image decoder ya token input use karke company/site attendance QR apply karta hai. QR check-in/out internet, GPS aur account session ke bina complete nahi hota.

**Iske Fayde (Benefits)**  
Server QR expiry, max uses, check-in/out scope, employee/site association, geofence aur duplicate punch check karta hai. QR tokens raw value ke bajaye hashed store hote hain.

**Use Kaise Karein (Step-by-Step)**
1. Admin se active site/company QR lein.
2. Sign in karke sahi company select karein.
3. **Scan QR with camera**, **Choose QR image**, ya token entry use karein.
4. GPS capture karke Check in/Check out karein; QR mode plus face/GPS policy ke mutabik prompts follow karein.
5. Token invalid/expired/used ho to admin se fresh/regenerated QR lein.

#### C4. Additional site visits & daily attendance timeline

**Kya Hai (Feature)**  
Employee Attendance page par **Additional site visit** ke alag **Site check-in / Site check-out** controls hain. Har action fresh GPS aur server-side company membership, active employee, QR validity, site authorization aur active geofence policy verify karke `attendance_site_visits` mein save hota hai. Optional note aur QR/site GPS snapshot bhi record hota hai. Naye site check-in par server pichhla open visit auto-close karta hai. Yeh site visit payroll attendance row/day create ya modify nahi karta.

**Use Kaise Karein (Step-by-Step)**
1. Sign in karke sahi company select karein; site QR ho to Attendance page ke QR scanner, image reader ya token field se scan karein.
2. **Capture fresh GPS** dabayein. Live GPS fix ek minute se purana na ho.
3. Site par pahunchne par **Site check-in** dabayein aur optional visit note likhein. Company policy ke hisaab se authorized active geofence/site QR ya remote attendance enablement zaroori hoga.
4. Nikalte waqt fresh GPS ke saath **Site check-out** dabayein; server open visit ko close karke duration save karta hai. Agle site par Site check-in karne se pehle wala open visit auto-close ho jata hai.
5. Employee Attendance, Team Attendance, monthly attendance statement aur employee Reports timeline mein first/last punch, breaks, net worked time aur site visits dekhein. Payroll attendance ka ek hi record/day rehta hai; bina payroll record wali site visits ko supplemental timeline mein alag dikhaya jata hai.

**Security/Policy boundary:** Site visit action offline queue mein nahi jata; internet aur GPS zaroori hain. QR/site employee ke active authorized site/geofence aur company scope se match hona chahiye. Normal daily **Check in / Check out** payroll punch se alag visit controls use hote hain.

**Source:** [`src/pages/app/AttendancePage.jsx`](./src/pages/app/AttendancePage.jsx), [`src/lib/attendanceTimeline.js`](./src/lib/attendanceTimeline.js), [`src/components/attendance/AttendanceDayTimeline.jsx`](./src/components/attendance/AttendanceDayTimeline.jsx), migration [`20261218000000_attendance_site_visit_snapshots.sql`](./supabase/migrations/20261218000000_attendance_site_visit_snapshots.sql).

#### C5. Offline queue & reconnect sync

**Kya Hai (Feature)**  
IndexedDB queue `BREAK_START`/`BREAK_END` ko user/company scope aur unique idempotency key ke saath temporarily store karti hai. Online event par Attendance page replays pending break events; synced entries queue se remove hoti hain aur errors par pending rehti hain.

**Iske Fayde (Benefits)**  
Network interruption mein supported break event lost hone ka risk kam hota hai aur duplicate retries server key se idempotent hoti hain.

**Use Kaise Karein (Step-by-Step)**
1. Network ke bina break start/end karein; UI saved/pending message aur OfflineStatus check karein.
2. Network lautne par Attendance page/app active rakhein; `online` event par retry hota hai.
3. Pending counter clear hona ya synchronization message aana verify karein.
4. Offline check-in/out ke liye queue par bharosa na karein; internet par fresh punch + face verification karein. QR attendance bhi offline submit nahi hoti.

**Source:** [`src/lib/offlineAttendanceQueue.js`](./src/lib/offlineAttendanceQueue.js), [`src/components/pwa/OfflineStatus.jsx`](./src/components/pwa/OfflineStatus.jsx).

#### C5. Leave requests, attendance statement & payslips

**Kya Hai (Feature)**  
Employee **Leave & shifts** se date-range ya supported `0.5` half-day request, available CL/SL/EL balances aur request status dekhta hai. Approved leave paid quota tak paid hoti hai; excess days ya LWP unpaid hote hain. Attendance page ke **Monthly attendance statement** se saved attendance rows ka PDF milta hai. **My payslips** mein Company Admin ke Locked/Archived (finalized Locked) period ka PDF download hota hai; Draft/Unlocked payroll employee se hidden rehta hai. Payslip aur Monthly/Yearly self-report mein paid leave, LWP/unpaid leave aur unpaid absence day counts aate hain. Naye payroll snapshots mein salary advance ka is mahine ka deduction aur remaining balance screen aur PDF dono mein dikhte hain; purane snapshots mein value na ho to unavailable bataya jata hai.

**Iske Fayde (Benefits)**  
Employee apne company-linked records hi dekh sakta hai; attendance slip saved status/time dikhati hai aur missing date ko apne aap absence nahi banati. Payslip net pay ke saath advance deduction aur baaki due ko transparent banata hai.

**Use Kaise Karein (Step-by-Step)**
1. **Leave & shifts → Leave** mein current CL/SL/EL balances dekhein; active leave type, start/end date (half-day ke liye same date aur checkbox) aur reason select karke submit karein.
2. Pending/approved/rejected status dekhein; correction ke liye request pending ho to edit/delete options use karein.
3. Attendance → Monthly attendance statement mein month select karke **Download attendance PDF** dabayein.
4. Navigation se **My payslips** kholein; locked period par **Download PDF** dabayein.
5. Monthly/Yearly payroll report ke liye period mode/year select karke totals review karein aur **Download selected report PDF** dabayein.
6. Payslip/employee record missing ho to active company, employee profile-link aur payroll lock status admin se verify karwayein.

**Source:** [`src/pages/app/LeaveShiftPage.jsx`](./src/pages/app/LeaveShiftPage.jsx), [`src/components/attendance/EmployeeAttendanceSlip.jsx`](./src/components/attendance/EmployeeAttendanceSlip.jsx), [`src/pages/app/MyPayslipsPage.jsx`](./src/pages/app/MyPayslipsPage.jsx), migration `20261207000100_employee_slip_access.sql`.

## 3. Quick Feature Matrix

| Module / Feature | Target Role | Main Business Benefit | Key Page / Edge Function |
|---|---|---|---|
| Company application submit/edit/status | Applicant | Controlled company onboarding | `CompanyApplicationPage` |
| Application approve/reject | Super Admin | Verified tenant provisioning | `SuperAdminApplicationsPage`, `review_company_application` RPC |
| Company creation/directory | Super Admin | New company + verified admin + trial setup | `PlatformCompaniesPage`, `create_company_as_super_admin` RPC |
| Plan/pricing configuration | Super Admin | Central fixed/per-employee tiers | `PlatformPlansPage`, `save_subscription_plan` RPC |
| Branches/departments/designations | Company Admin | Organized company hierarchy | `OrganizationPage` |
| Employee profile/access lifecycle | Company Admin | Employee provisioning/deactivation with history retained | `OrganizationPage`, `set_employee_access_status` RPC |
| Company attendance feature flags | Company Admin | Enable/disable methods per tenant | `OrganizationPage` |
| Employee mode/geofence assignment | Company Admin | Site/mode policy per employee | `OrganizationPage` |
| Per-employee GPS/geofence/enrollment and face controls | Company Admin | Audited security exceptions and controls | `TeamAttendanceManager`, `set_employee_attendance_controls` RPC |
| Company/site QR create, print, revoke, regenerate | Company Admin | Time/use/site-controlled punch token | `AttendancePage`, `create_enterprise_attendance_qr` RPC |
| Office selfie/GPS/QR attendance | Employee | Evidence-backed punch with duplicate protection | `AttendancePage`, `verify-attendance` |
| Field/on-duty note, GPS, face + approval | Employee; Admin/Manager review | Controlled outside-site work | `AttendancePage`, `TeamAttendanceManager` |
| Manual attendance/regularization | Company Admin | Traceable missed-punch/status correction | `TeamAttendanceManager`, `admin_mark_attendance` RPC |
| Shift/grace/late/half-day/overtime metrics | Company Admin; all attendance users | Timezone-consistent attendance classification | `LeaveShiftPage`, shift-rules migration |
| Leave requests and approval | Employee; Admin/Manager | Request and decision workflow | `LeaveShiftPage`, `submit_leave_request` / `decide_leave_request` RPCs |
| Offline break queue | Employee | Retry supported breaks on reconnection | `offlineAttendanceQueue.js`, `OfflineStatus` |
| Payroll, advances, unlock and attendance CSV | Company Admin | Auditable payroll review and export | `PayrollPage`, `calculate_payroll` RPC |
| Advance installment cap, balance summary and transaction history | Company Admin | Net-pay-safe recovery, carry-forward and audited ledger visibility | `PayrollPage`, `set_payroll_advance_recovery_cap`, `get_payroll_advance_balances`, `get_salary_advance_ledger` |
| Locked/archived salary slip with advance balance | Employee | Private per-employee payroll PDF with this-month deduction and outstanding balance | `MyPayslipsPage` |
| Attendance statement PDF | Employee | Monthly saved attendance statement | `EmployeeAttendanceSlip` |
| Monthly/yearly attendance & payroll report (company + employee scope) | Company Admin | Filtered summaries, daily/monthly detail, totals, CSV and print/PDF | `ReportsPage`, `attendancePayrollReport.js`, `get_salary_advance_balances_as_of_dates` |
| Monthly/yearly personal payroll report | Employee | Own finalized payroll totals and PDF only | `MyPayslipsPage` |
| Subscription checkout/payment history | Company Admin | Server-priced plan upgrade | `SubscriptionPage`, Razorpay Edge Functions |
| White-label branding | Company Admin | Company-facing brand settings | `SubscriptionPage`, `update_company_branding` RPC |

## 4. Daily Operations & Troubleshooting Checklist

### Daily admin checks

- Header mein active company ka naam confirm karein; employee, QR, payroll ya attendance action se pehle wrong tenant switch na reh gaya ho.
- Employee profile mein correct attendance mode, base branch, **Authorized sites**, selfie/GPS/geofence policy aur active access verify karein.
- Shift start/end/grace/weekly-offs, employee effective assignment aur company timezone verify karein; manual/exception entry reason ke bina save na karein.
- QR active status, valid-from/expiry, site, allowed punch type aur remaining uses check karein.
- On-duty pending approvals aur payroll-period discrepancies daily review karein.
- Payroll export/print ke baad payroll summary aur calculation boundary (half-day/paid leave/overtime monetary handling) company policy ke against manually reconcile karein.
- Monthly/yearly Reports mein selected company, period basis, employee filters aur `Data through` date verify karein; reports badalne ke baad dobara generate karein.

### Mobile camera / GPS / HTTPS

- Camera aur precise GPS browser permissions allow karein; phone Settings mein Location/Camera service bhi enabled ho.
- Camera/GPS browser permissions production HTTPS origin ya trusted localhost par kaam karti hain; HTTP/non-secure origin par browser API block ho sakti hai.
- Camera busy/black ho to doosri video-call/camera app band karein, page reload karein, permission re-allow karein aur HTTPS check karein.
- GPS timeout aaye to location services on karein, open area mein fresh fix lein, browser location permission “Allow” karein. On-duty mode ke liye **Capture fresh GPS** use karke ek minute ke andar punch karein.
- Selfie error aaye to employee mode, company face-enrollment/verification toggles, employee enrollment state, consent aur provider configuration check karein.

### Geofence aur Field / On-Duty

- Office punch reject ho to GPS coordinates, selected **Authorized sites**, active geofence radius, company/employee geofence toggle aur employee ka active site assignment confirm karein.
- QR geofence bypass nahi karta. Normal office mode mein sahi site QR aur matching active geofence/GPS chahiye.
- Client/site ke bahar work ho to **Field / On-Duty mode** select karein; note, fresh GPS, Selfie + GPS mode, required face verification/enrollment aur consent check karein. QR mode clear karein.
- On-duty option unavailable ho to employee ko GPS-only/QR-only ya face-exempt profile mila ho sakta hai; yeh mode mandatory verified selfie maangta hai. Company Admin policy check kare.
- Attendance row save hone ke baad **Team attendance** mein on-duty request approve/reject karein. Rejection attendance punch row ko automatically delete nahi karti—zaroorat par admin separately review/regularize kare.

### Offline queue / sync

- OfflineStatus par **pending sync** count dekhein; sirf supported break events queue/retry hote hain.
- Internet reconnect ke baad app ko online rakhein aur Attendance page khula/reload karein; online event pending break replay karta hai.
- Sync error bana rahe to displayed error dekhein; stale/wrong-company queue ya auth issue ke liye sahi user/company mein sign in karein.
- Check-in/out offline perform/queue nahi hote. Purana legacy offline check-in/out blocked ho to naya online attempt fresh GPS/selfie ke saath shuru karein.
- QR token decode offline ho sakta hai, par QR attendance validate/record karne ke liye internet chahiye.

### Admin manual entry / regularization

- “Employee missing” ho to correct active company, active employee, date aur employee-company relationship confirm karein.
- Manual write fail ho to Company Admin role, 5–500 character reason, valid punch type, check-in-before-check-out, aur future-date restriction check karein.
- Check-in/out time badalna ho to **Add manual attendance** use karein; **Correct** status-only hai aur timestamps nahi badalta.
- Source `Admin manual`, `marked_by`, reason aur audit trail verify karein. Employee ka self punch admin RPC se alag path hai.

### Attendance / Payroll reports

- Reports page sirf Company Admin ko dikhna chahiye; access/empty data issue par active company membership aur latest report migration apply status check karein.
- Admin report mein Draft/Unlocked/Locked/Archived payroll status aur saved calculations per employee dikhte hain; Draft/Unlocked values provisional hain. Employee payslips abhi bhi sirf finalized Locked/Archived records se aate hain.
- Yearly Employee-Wise view mein Calendar Jan–Dec ya Financial Apr–Mar basis sahi select karein; partial current period ka `Data through` date header mein hota hai.
- Missing attendance se Absent sirf Active employees ke scheduled working day par infer hota hai. Inactive employee absence ke liye explicit attendance record chahiye; system exit date infer nahi karta.
- CSV/print mein stale filters dikh rahe hon to updated filters ke baad **Generate report** dobara karein. Browser print preview mein landscape/scale option check karein.
- Admin Closing Advance Balance selected date tak ledger advances minus period-linked applications ka snapshot hai, Draft/Unlocked allocations samet; recalculation ya Draft deletion ke baad report nayi ledger state se regenerate karein. Employee self-service balance RPC sirf Locked recoveries dikhata hai.

### Razorpay test/live verification

- Frontend `VITE_RAZORPAY_KEY_ID` aur Supabase Edge secrets `RAZORPAY_KEY_ID` pair same environment (test/test ya live/live) ke hon.
- `RAZORPAY_KEY_SECRET` / `RAZORPAY_WEBHOOK_SECRET` ko frontend, Vercel `VITE_` variables, source files ya git mein kabhi na rakhein.
- Razorpay dashboard webhook URL deployed `razorpay-webhook` function ka ho; webhook secret usi URL config se match kare.
- Supabase Edge Function secrets set hon aur function deployed ho; billing origin allow-list mein exact production origin included ho.
- Payment test ke baad checkout callback ke saath payment-order history, verified `PAID` status, selected plan/subscription usage aur webhook logs check karein. Sirf checkout window success ko final activation na samjhein.
- Live rollout se pehle test credentials par complete payment + webhook flow run karein; amount server-side plan se aata hai.

### Useful source files / migrations

- Attendance + team: [`src/pages/app/AttendancePage.jsx`](./src/pages/app/AttendancePage.jsx), [`src/components/attendance/TeamAttendanceManager.jsx`](./src/components/attendance/TeamAttendanceManager.jsx)
- Shift/leave/payroll: [`src/pages/app/LeaveShiftPage.jsx`](./src/pages/app/LeaveShiftPage.jsx), [`src/pages/app/PayrollPage.jsx`](./src/pages/app/PayrollPage.jsx)
- Attendance/payroll reports: [`src/pages/app/ReportsPage.jsx`](./src/pages/app/ReportsPage.jsx), [`src/lib/attendancePayrollReport.js`](./src/lib/attendancePayrollReport.js), migration [`20261209000300_attendance_payroll_reports.sql`](./supabase/migrations/20261209000300_attendance_payroll_reports.sql)
- Offline, biometric and billing functions: [`src/lib/offlineAttendanceQueue.js`](./src/lib/offlineAttendanceQueue.js), [`supabase/functions/`](./supabase/functions/)
- Core security history: `20261126000000_multi_tenant_foundation.sql`, `20261130000000_security_hardening.sql`, `20261130000700_mandatory_face_attendance.sql`, `20261208000200_admin_manual_attendance.sql`, `20261208000000_razorpay_subscription_billing.sql`, `20261209000000_attendance_shift_rules_and_on_duty.sql`

## Feature-wise SQL aur Settings → Behavior Verification

SQL ke 7 feature domains ka ownership map [`supabase/SQL_DOMAIN_GROUPS.md`](./supabase/SQL_DOMAIN_GROUPS.md) mein hai. Migrations timestamp/order mein hi deploy hoti hain; domain grouping review aur future code ownership ke liye hai, alag se SQL replay karne ke liye nahi. Workspace mein 63 migrations hain; request mein bataya gaya `migrations.zip` yahan available nahi tha. `SQL-Master.ps1` ka default flow bhi ab pending migrations ke liye `npx supabase db push` use karta hai—poori migration directory ko raw `psql` se replay na karein.

| Setting / control | Save ke baad expected behavior | Verify kaise karein |
|---|---|---|
| Company selector / active membership | Har read/write current `company_id` tak scoped; doosri company ka employee, branch, report ya payroll visible nahi | Do test companies ke accounts se Organization, Attendance aur Reports cross-check karein |
| GPS attendance | GPS-dependent mode/policy wale punch fresh device GPS ke bina reject hon; app fix ek minute se purana na ho | Location deny karke aur phir allow karke punch retry karein; permission/error message dekhein |
| Geofencing + employee Authorized sites | Sirf active, same-company, assigned geofence/site punch authorize kare; inactive fence employee assignment se remove ho | Employee ko Site A/B assign karein, B deactivate karke assignment sync aur B punch rejection verify karein |
| QR attendance + Site QR location | Enabled QR valid site, time window, usage limit, GPS aur employee permission ke against validate ho; public page Site Name/QR GPS aur successful punch par live GPS dikhaye | Site QR generate karein, details/coords verify karein; revoked, expired aur wrong-site QR try karein |
| Face enrollment / verification | Enrollment toggle enrollment controls kare; required SELFIE + GPS attendance fresh identity/liveness verification maange | Non-enrolled, no-consent aur verified test account par expected reject/accept flow check karein |
| Remote attendance | Company switch ON aur employee mode/policy eligible ho tabhi remote GPS attempt; payroll record normal attendance RPC se finalize ho | Switch OFF/ON par remote attempt; company policy aur GPS result check karein |
| No-login Web QR + employee PIN | Company Web QR/PIN aur employee access dono ON hon; sahi employee code + PIN hi public punch start kare | Correct/incorrect PIN, employee access OFF, expired QR aur public route cases test karein |
| Supervisor Kiosk | Company kiosk switch ON aur operator ki active company Manager/Admin membership ho tabhi kiosk usable | Assigned manager login, unassigned user, aur revoked manager se verify karein |
| Shifts / half-day leave | Effective active shift, timezone/grace, approved leave duration aur half-day units attendance/payroll calculation mein consistent hon | Shift boundary, half-day leave aur no-shift employee ke payroll/report outputs compare karein |
| Advances / payroll lock, archive, unlock | Installment cap se zyada recovery na ho; locked/archive periods protected; unlock reason audit trail mein ho | Advance ledger/balance, locked payslip, archive toggle, authorized unlock aur audit log verify karein |
| Razorpay billing | Server-side plan amount, verified payment/webhook aur matching test/live secrets se hi subscription update ho | Razorpay test payment ke baad order, webhook status, plan aur company subscription state check karein |
| Google Drive Backup Now | Dynamic schema/data ka JSON snapshot private `AttendancePro_Backups` folder mein upload ho; credentials, tokens, PINs aur biometric evidence exclude hon | Connection test, Backup Now, table/row counts, warnings aur Drive file naam verify karein; automatic schedule/restore available nahi |
| Theme | Naya browser/local storage entry default Dark Mode se start ho; user toggle preference save kare | Fresh browser context mein dark UI; Light toggle karke reload par saved preference verify karein |

Employee list ka existing single **Manage** button aur `OrganizationPage.jsx` ka UI layout isi release mein change nahi kiya gaya hai. Site QR GPS/live punch GPS readout public QR screen par hi limited rakha gaya hai taaki existing employee-management UI clear rahe.
