# Attendance Pro Enterprise – User Guide

Yeh guide current project ke available screens aur actions ke mutabiq hai. Jis feature ke liye external provider ya additional admin setup chahiye, uski limitation clearly mention ki gayi hai.

## 1. Login aur account setup

1. Website kholein aur **Continue with Google** ya email/password se sign in karein.
2. Google sign-in tabhi chalega jab Supabase Authentication mein Google provider configure ho.
3. Email confirmation enabled hai to email verify karein. Email na aaye to spam folder check karke signup ya login page ka **Resend confirmation email** button use karein; admin email delivery/SMTP configuration verify kare.
4. Dashboard par aapka access level aur active company dikhai degi.
5. `No company role` ka matlab account ko abhi company membership assign nahi hui.

## 2. Company register karna

1. Login ke baad dashboard se **Company Application** open karein.
2. Company details bhar kar application submit karein.
3. Status `PENDING` hoga.
4. Super Admin **Company Approvals** open karke application review karega.
5. Approve hone par applicant ko Company Admin membership milti hai.

First Super Admin ko project owner trusted account ke liye one-time SQL setup se assign karta hai. Public signup se Super Admin role assign nahi hota.

## 3. Company Admin – organization setup

Sidebar mein **Organization** open karein. Is page mein tabs hain:

- **Branches:** branch ka name, optional code aur address add karein.
- **Departments:** department ka name aur optional code add karein.
- **Designations:** designation ka name aur optional code add karein.
- **Employees:** employee code, full name, verified sign-in email, phone, branch, department, designation aur joining date enter karein.

Employee ka work email usi verified email se match hona chahiye jisse woh application mein sign in karega. Current UI employee invitation email ya bulk Excel import support nahi karti.

Employee ka access rokne ke liye **Employees** list mein **Deactivate** action use karein. Isse employee status inactive aur us company ki employee membership band hoti hai; Auth login identity, attendance, payroll aur audit history delete nahi hoti. Wapas access dene ke liye **Reactivate** use karein. Historical records refer karte hon to Supabase Dashboard se Auth user permanently delete karne ki koshish na karein; database us deletion ko jaan-boojhkar block kar sakta hai.

## 4. Employee – attendance record karna

### Company Admin / project setup

1. Supabase project configured ho aur is repository ki migrations target database par apply hon. App ke environment mein `VITE_SUPABASE_URL` aur `VITE_SUPABASE_ANON_KEY` sahi set hon.
2. Company active ho aur employee record **Organization → Employees** mein `ACTIVE` status ke saath maujood ho.
3. Employee record ka email us employee ke verified sign-in email se match kare. Ek hi email ko multiple active employee records mein use na karein.
4. GPS geofence/remote-attendance policy database configuration se manage hoti hai; current app UI mein geofence setup screen nahi hai. Active geofence ho aur remote attendance disabled ho to check-in/check-out geofence ke andar GPS ya valid QR token se hi accept hoga.

### Pehli baar account access

1. Company Admin se confirm karein ke aapka employee record active hai aur usmein aapka sahi work email diya gaya hai.
2. Agar aapka account nahi hai, **Sign up** karke wahi email use karein. Password khud set karein, ya configured hone par **Continue with Google** use karein.
3. Email confirmation aaye to pehle email verify karein, phir sign in karein. Account pehle se hai to naya account banane ke bajaye usi se sign in karein.
4. Sign in ke baad verified email ke zariye employee record link hota hai. Agar Admin ne record aapke sign in hone ke baad add kiya tha, to sign out karke dobara sign in karein.

**Confirmation email nahi milta:** inbox ke saath spam/junk folder check karein aur signup/login screen par **Resend confirmation email** dabayein. Admin Supabase Dashboard mein **Authentication → SMTP Settings** par custom SMTP configure kare, sender email/domain verify kare, aur **Authentication → URL Configuration** mein production Site URL aur `/login` redirect allowlist kare. Supabase ka default email sender testing/low-volume ke liye hai aur recipients/rate limits restricted ho sakte hain. SMTP password ya API key source code/repository mein na rakhein.

### Rozana attendance

1. Sidebar se **Attendance** page kholein.
2. Company ki location policy ke mutabiq **Capture GPS** dabayein aur browser location permission allow karein.
3. Duty shuru karte waqt **Check in** dabayein.
4. Break shuru aur khatam karte waqt **Break start** aur **Break end** dabayein.
5. Duty khatam hone par **Check out** dabayein.
6. **Recent events** section mein apne attendance events aur unka sync status check karein.

GPS capture ke liye browser/device location permission aur secure HTTPS connection zaroori hai. Company mein active geofence ho aur remote attendance allowed na ho, to check-in/check-out ke liye geofence ke andar GPS location ya valid QR token zaroori hai. GPS location capture na ho sake to Company Admin se attendance policy ke mutabiq madad lein.

**Profile link na hone par:** apne account ka verified email employee record se bilkul match karwayein aur Company Admin se employee ka active status check karne ko kahein.

### Offline attendance

- Internet na ho to non-QR attendance event device ke IndexedDB queue mein `PENDING_SYNC` ke roop mein save ho sakta hai.
- Internet wapas aane par event sync hota hai.
- Offline record ko server validation se pehle verified attendance na samjhein.
- QR attendance ke liye internet aur valid token zaroori hai.

### QR aur selfie

QR attendance ke liye Supabase par dono migrations apply honi chahiye:
`supabase/migrations/20261129000500_qr_attendance_and_leave_permissions.sql` aur
`supabase/migrations/20261129000600_qr_token_crypto_search_path.sql`.

1. Company Admin **Attendance** page par **Generate QR** select kare, expiry aur maximum scans choose kare.
2. QR ko employees ke liye screen par dikhayein. QR expiry ya selected scan limit tak kaam karta hai; scan limit har check-in/check-out submission ko count karti hai.
3. Employee apne device par **Scan QR with camera** select kare, camera permission de, aur QR ko scan kare. Dusre device ka camera na ho to QR ke neeche dikhne wala token manually enter kiya ja sakta hai.
4. QR attendance ke liye internet aur secure HTTPS connection zaroori hai. Break start/end ke liye QR istemal nahi hota. Scan limit khatam ho ya QR expire ho jaye to admin naya QR generate kare.

Selfie verification tabhi enable hoti hai jab `verify-attendance` Edge Function ke liye HTTPS `FACE_VERIFICATION_URL`, `FACE_VERIFICATION_SECRET` aur `ALLOWED_APP_ORIGINS` Supabase secrets mein configure hon aur updated `verify-attendance`/`delete-attendance-verification` functions deploy hon. Provider ko submitted image aur employee/record identifiers milenge. Employee ke enrolled subject ko `employees.biometric_subject_id` mein set karna mandatory hai. Provider ko identity match aur liveness check karke `identity_verified=true`, enrolled subject ke barabar `subject_id`, aur `liveness_verified=true` return karna hoga; optional `confidence`, `request_id` aur `model` fields bhi support hain. Subject match bina selfie ko verified nahi maana jayega. Provider configure na ho ya employee enrolled na ho to image capture/upload disabled ya rejected rahega. Explicit consent ke baad hi selfie bhejein; **Delete stored selfie data** se stored image aur verification details delete ki ja sakti hain.

## 5. Company Admin – team attendance

1. **Attendance** open karein.
2. **Team Attendance** section mein date select karein.
3. Employee record ke saamne **Correct** action available ho to select karein.
4. Status/time update karein aur correction reason enter karein.
5. Save karein. Correction audit record create karti hai; corrected record ki GPS verification clear ho sakti hai.

## 6. Leave aur shifts

**Shifts & Leave** page par tabs use karein:

- **Leave:** leave type, start date, end date aur reason enter karke request submit karein.
- **Shifts:** configured shift records dekhne/available shift setup actions ke liye.
- **Holidays:** company holidays dekhne/available holiday actions ke liye.

Shift/leave/holiday screens par `permission denied` aaye to latest Supabase migration deploy karein; app-side button ya browser refresh se database permission fix nahi hogi.

Current UI mein full shift roster/employee assignment aur comprehensive leave balance administration complete nahi hai. Har organization ke rules ko production use se pehle verify karein.

## 7. Payroll – Company Admin

1. **Payroll** open karein.
2. Employee ke liye salary configuration available ho to base salary aur effective date set karein.
3. Payroll period create/select karein.
4. Calculate action chalayein.
5. Generated records review karein aur payslip PDF action available ho to download karein.
6. Period lock karne se pehle amounts verify karein.

Current payroll module basic implementation hai. Detailed allowance/deduction components, statutory calculations, salary disbursement aur full approval workflow ko complete production payroll na samjhein. PF/ESI/tax rates hardcode nahi kiye gaye.

## 8. Subscription aur company branding – Company Admin

1. **Subscription** open karein.
2. Available plans aur usage data dekhein.
3. **Request plan change** se change request record karein.
4. White-label settings mein brand name, brand color, logo URL aur login tagline set karein.
5. **Save branding** dabayein.

Payment provider configured aur server-side verified hone tak plan request ko paid/activated payment na samjhein. White-label branding har screen par fully apply hona abhi complete nahi hai.

## 9. Super Admin

1. Dashboard par **Companies** se current company directory dekhein ya **Create company** form kholein.
2. Company Admin ke liye Supabase Auth ka pehle se maujood, verified email enter karein. Yeh form user account ya email invitation create nahi karta.
3. Company create karne par admin membership, company settings aur active trial subscription transaction ke andar create hote hain.
4. **Applications** se pending registrations review karein; approved application ka applicant Company Admin ban jata hai.
5. **Subscription plans** se platform plans manage karein.

Direct company creation ke liye migration `20261129000800_super_admin_company_creation.sql` bhi apply honi chahiye. Naye admin ko sign in karke verified account banana hoga; agar woh already signed in ho, to access list refresh karne ke liye dobara sign in kare.

## 10. Navigation aur account controls

- Desktop par left sidebar se modules open karein.
- Mobile par top-left menu button dabakar navigation kholein.
- Ek se zyada company memberships hon to top bar ke company selector se active company switch karein.
- Sidebar ke neeche **Sign out** se logout karein.
- Menu visibility convenience hai; actual permissions database/RLS aur protected routes se enforce honi chahiye.

## 11. Production readiness notes

- Supabase migrations aur RLS policies apply/test karna zaroori hai.
- Production environment mein sirf Supabase URL aur public anon/publishable key frontend variables mein rakhein.
- Service-role key kabhi browser, GitHub repository ya `VITE_` variable mein na rakhein.
- Real face verification ke liye trusted provider, consent aur retention/deletion controls required hain.
- Real payroll ke liye local compliance rules aur calculations qualified review se validate karein.
- Backup, restore aur tenant isolation tests kiye bina real customer data migrate na karein.
