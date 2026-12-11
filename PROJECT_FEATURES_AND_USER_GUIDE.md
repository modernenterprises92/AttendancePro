# Attendance Pro Enterprise — Project Features & User Guide

> **Scope:** Yeh guide repository ke React/Vite pages, attendance components, PWA helpers, Supabase Edge Functions aur SQL migrations ke code par based hai. “Available” ka matlab feature ka current source mein UI/backend support hona hai; billing keys, biometric provider, deployed migrations aur company configuration phir bhi correctly set hone chahiye.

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
**Organization** page mein branches, departments, designations, employees, geofences aur company-wide attendance feature toggles hain. Employee profile create/edit karte waqt attendance mode, department/designation/branch, assigned geofence, joining date aur verified sign-in email set kiya ja sakta hai. Profile create karne se Auth account/invitation nahi banta; employee verified email se sign in karega. Active employee access deactivate/reactivate ho sakta hai. History-linked employee hard-delete RPC se protect hota hai.

Company-wide controls: face enrollment, face verification, GPS, geofencing, QR aur remote attendance. Remote setting apne aap har employee ke liye geofence bypass nahi hai; assigned/employee-required fence aur QR/site rules phir bhi lag sakte hain.

**Iske Fayde (Benefits)**  
Branches/departments/sites ek company ke andar scoped rehte hain; employee ko intended punch mode/geofence diya ja sakta hai. Deactivation account/history ko preserve karte hue attendance access rokta hai.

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
4. GPS disable karne se pehle geofence requirement off kare aur assigned geofence hataaye; server invalid combination reject karega.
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
3. Badge same company ke active employee ka revocable token hona chahiye; branch-assigned employee sirf apni site par punch kar sakta hai. Company-wide role permission site-scoped assignment table nahi hai, isliye Company Admin/Manager apni company ke active sites par kiosk chala sakta hai.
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

Salary advance ledger pay date/reference/reason rakhta hai. Advance monthly salary se bada ho to admin ko warning aur confirmation milti hai. Payroll recovery outstanding balance, employee ka net payable, aur optional monthly installment cap mein se sabse chhoti value tak hoti hai; net pay negative nahi hota aur baaki balance future payroll ke liye carry hota hai. Blank cap ka matlab net-pay limit, `0` ka matlab us period mein recovery pause, aur positive cap ka matlab adhiktam monthly installment hai.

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
5. Selected Draft/Unlocked period ke **Employee advance balances — Month Year** section mein employee ka total taken, opening balance, period issuance, this month's deduction aur remaining due review karein. Header mein selected payroll month/year aur exact date range dikhte hain. **Monthly Installment Cap** blank chhodne par net-pay tak recovery, `0` par recovery pause, positive amount par us limit tak deduction hoti hai. Har cap save ke saath 5–500 character audit reason dein. Existing payroll row ho to eligible row/allocation turant update hoti hai; financial history ya baad ke payroll mein advance recovery ho to update blocked hota hai. **View history** se employee-wise advance aur recovery events check karein.
6. Draft payroll rows verify/correct karein. Confirmed Draft ko **Lock** karein; employee payslips sirf Locked state mein available hain.
7. Locked period edit karne ke liye **Unlock (Audited)** chunein aur 5–500 character reason dein. Payment/issued-payslip restrictions apply hote hain. Unlocked period recalculate/correct karke **Re-Lock** karein.
8. Old Locked period par **Archive** chunein aur reason dein; **Archived** filter mein jaakar slips view/export ya reason ke saath **Unarchive** karein.
9. Sirf Draft period **Delete Draft** se permanently delete hota hai; confirmation mein linked advance deductions release hone ki baat verify karein. Locked/Unlocked/Archived period hard-delete nahi hota.
10. Attendance summary/counts review karke **Export CSV** ya **Print report** use karein. Payroll PDF mein advance summary snapshot available ho to opening amount, period issuance, deduction aur remaining balance bhi dikhte hain.

**Advance eligibility rule:** advance ka `paid_on` payroll period ke end date tak hona chahiye. Har calculation outstanding ledger balance ko net pay aur configured monthly cap (agar set ho) tak recover karti hai; bacha hua balance aage carry hota hai. Recalculate karne par pehle wali advance allocations safely replace hoti hain, lekin period locked/archived ho, payment/issued payslip/adjustment history ho, ya later payroll mein recovery pehle se ho to recalculate blocked hai. Payroll periods ko chronological order mein process karein. Locked period ke case mein admin ko audited unlock try karna hoga; financial history maujood ho to unlock bhi allowed nahi ho sakta.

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

#### C4. Offline queue & reconnect sync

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
- Employee profile mein correct attendance mode, branch, assigned geofence, selfie/GPS/geofence policy aur active access verify karein.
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

- Office punch reject ho to GPS coordinates, assigned branch/site geofence, active geofence radius, company/employee geofence toggle aur employee ki assigned fence confirm karein.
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
