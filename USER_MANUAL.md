# Attendance Pro Enterprise – User Guide

Yeh guide current project ke available screens aur actions ke mutabiq hai. Jis feature ke liye external provider ya additional admin setup chahiye, uski limitation clearly mention ki gayi hai.

## 1. Login aur account setup

1. Website kholein aur **Continue with Google** ya email/password se sign in karein.
2. Google sign-in tabhi chalega jab Supabase Authentication mein Google provider configure ho.
3. Google se account banane par password apne aap nahi banta. Password login chahiye to login page par **Forgot password or set one for Google sign-in?** dabayein, Google wala email dalein, email link kholein aur naya password set karein.
4. Email confirmation enabled hai to email verify karein. Email na aaye to spam folder check karke signup ya login page ka **Resend confirmation email** button use karein; admin email delivery/SMTP configuration verify kare.
5. Dashboard par aapka access level aur active company dikhai degi.
6. `No company role` ka matlab account ko abhi company membership assign nahi hui.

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
- **Employees:** employee code, full name, verified sign-in email, phone, branch, department, designation, joining date, attendance mode, geofence requirement aur optional assigned geofence set karein. List mein in attendance policies ko inline bhi badla ja sakta hai.
- Attendance mode **Selfie + GPS** provider-verified face flow use karta hai; **GPS Only** active GPS policy follow karta hai aur face verification nahi maangta. Assigned geofence set ho to location usi active fence ke andar honi chahiye.
- **Feature Controls:** company-wide face enrollment, face verification, GPS, geofencing, QR aur remote attendance switches save karein. Sirf Company Admin ye controls badal sakta hai.
- Employee row ka **Enroll face** action admin enrollment modal kholta hai. Camera ya photo upload use karein aur save se pehle employee consent confirm karein; configured biometric provider ki zaroorat hoti hai.

Employee ka work email usi verified email se match hona chahiye jisse woh application mein sign in karega. Current UI employee invitation email ya bulk Excel import support nahi karti.

Employee ka access rokne ke liye **Employees** list mein **Deactivate** action use karein. Isse employee status inactive aur us company ki employee membership band hoti hai; Auth login identity, attendance, payroll aur audit history delete nahi hoti. Wapas access dene ke liye **Reactivate** use karein. Historical records refer karte hon to Supabase Dashboard se Auth user permanently delete karne ki koshish na karein; database us deletion ko jaan-boojhkar block kar sakta hai.

## 4. Employee – attendance record karna

### Company Admin / project setup

1. Supabase project configured ho aur is repository ki migrations target database par apply hon. App ke environment mein `VITE_SUPABASE_URL` aur `VITE_SUPABASE_ANON_KEY` sahi set hon.
2. Company active ho aur employee record **Organization → Employees** mein `ACTIVE` status ke saath maujood ho.
3. Employee record ka email us employee ke verified sign-in email se match kare. Ek hi email ko multiple active employee records mein use na karein.
4. Company Admin **Organization → Geofences** mein company-wide ya branch-specific geofence manage kar sakta hai. QR attendance ke liye QR ke saath GPS bhi chahiye; QR geofence ko bypass nahi karta.

### Pehli baar account access

1. Company Admin se confirm karein ke aapka employee record active hai aur usmein aapka sahi work email diya gaya hai.
2. Agar aapka account nahi hai, **Sign up** karke wahi email use karein. Password khud set karein, ya configured hone par **Continue with Google** use karein.
3. Email confirmation aaye to pehle email verify karein, phir sign in karein. Account pehle se hai to naya account banane ke bajaye usi se sign in karein.
4. Sign in ke baad verified email ke zariye employee record link hota hai. Agar Admin ne record aapke sign in hone ke baad add kiya tha, to sign out karke dobara sign in karein.

**Confirmation ya password setup email nahi milta:** inbox ke saath spam/junk folder check karein. Confirmation ke liye signup/login screen par **Resend confirmation email** dabayein. Admin Supabase Dashboard mein **Authentication → SMTP Settings** par custom SMTP configure kare, sender email/domain verify kare, aur **Authentication → URL Configuration** mein production Site URL ke saath `/login` aur `/reset-password` redirect URLs allow kare. Supabase ka default email sender testing/low-volume ke liye hai aur recipients/rate limits restricted ho sakte hain. SMTP password ya API key source code/repository mein na rakhein.

### Rozana attendance

1. Sidebar se **Attendance** page kholein.
2. Company ki location policy ke mutabiq **Capture GPS** dabayein aur browser location permission allow karein.
3. Duty shuru karte waqt **Check in** dabayein. **GPS Only** mode mein current GPS ke saath attempt server par finalize hota hai. **Selfie + GPS** mode mein fresh selfie capture karke **Verify face & finalize attendance** dabayein, jab tak Company Admin ne existing face exemption na di ho. Final server confirmation se pehle attendance recorded nahi hoti.
4. Break shuru aur khatam karte waqt **Break start** aur **Break end** dabayein.
5. Duty khatam hone par **Check out** dabayein; face verification required ho to ek alag fresh selfie verify/finalize karein.
6. **Recent events** section mein apne attendance events aur unka sync status check karein.

GPS capture ke liye browser/device location permission aur secure HTTPS connection zaroori hai. Company aur employee policy ke mutabiq assigned/required geofence ke andar GPS hona zaroori ho sakta hai. QR diya ho to QR valid hona aur geofencing enabled hone par GPS allowed geofence ke andar hona dono zaroori hain. Site QR ke liye employee ko usi branch se linked hona chahiye aur us site ka geofence match hona chahiye.

**Profile link na hone par:** apne account ka verified email employee record se bilkul match karwayein aur Company Admin se employee ka active status check karne ko kahein.

### Offline attendance

- PWA shell aur gallery se QR image decoding first online load ke baad offline available hain. Agar app khulne par offline fallback message dikhe, internet par ek baar app reload karein taaki service worker app files cache kar sake.
- Offline CHECK_IN/CHECK_OUT queue ya replay nahi hote; online wapas aane par naya server attempt required hai (fresh selfie sirf jab face verification required ho).
- Purane offline CHECK_IN/CHECK_OUT queue items blocked rehte hain, unka reason dikhaya jata hai, aur unhe attendance mein convert nahi kiya jata.
- Sirf compatible BREAK_START/BREAK_END events offline queue ho sakte hain; replay par server active session aur event sequence dobara validate karta hai.
- QR attendance ke liye internet aur valid token zaroori hai.

### QR aur selfie

1. Company Admin **Attendance → Company attendance QR** mein `Company QR` ya `Site QR` choose kare. Site QR ke liye branch select kare. Company timezone, valid-from aur expiry preview verify kare.
2. Preset ya custom calendar duration choose kare; maximum scan limit optional hai. Server-generated QR ka token database mein hash hota hai. Naya code replace karne par purana code atomically revoke hota hai.
3. Admin QR download/print/share kar sakta hai. Management list mein scope, site, owner ID, expiry, usage aur status dekhein; scan history se attendance events inspect karein.
4. Employee **Scan QR with camera** use kare ya token manually enter kare, phir GPS capture karke check-in/check-out attempt start kare. QR attendance online-only hai; QR token kabhi geofence ko bypass nahi karta. Server QR, employee/company/site, active branch, usage, idempotency, sequence aur matching active geofence enforce karta hai.
5. Face verification-required employee ko pehle active face enrollment chahiye. Har CHECK_IN aur CHECK_OUT ke liye nayi selfie, provider identity match, liveness aur configured confidence threshold pass hona zaroori hai. Provider unavailable/fail, missing enrollment/consent, upload failure ya invalid result par attendance record/event nahi banta. Selfie upload apne aap verification nahi hai.
6. Consent withdraw karne par local enrollment turant revoke hoti hai aur provider template deletion request hoti hai. Provider unavailable ho to deletion `pending` dikhegi; employee ya Company Admin retry kar sakta hai.
7. Company Admin **Attendance → Team attendance** mein per-employee **Allow without face / Require face** control use kar sakta hai. Har change ke liye reason dena hota hai; exemption audit logged hoti hai. Admin event-specific face verification status, confidence, liveness aur provider request ID bhi dekh sakta hai. Status correction allowed hai, lekin admin manually check-in/out time create ya change nahi kar sakta.

Provider ko implement/configure karne ke liye [BIOMETRIC_PROVIDER_SETUP.md](./BIOMETRIC_PROVIDER_SETUP.md) dekhein. Frontend mein provider secret ya service-role key kabhi na rakhein. Face matching internet ke bina nahi hoti.

## 5. Company Admin – team attendance

1. **Attendance** open karein.
2. **Team Attendance** section mein date select karein.
3. Employee record ke saamne **Correct** action available ho to select karein.
4. Attendance status update karein aur correction reason enter karein. Check-in/out timestamps read-only hain; unhe badalne ke liye verified attendance attempt chahiye.
5. Save karein. Status correction audit log mein record hoti hai; timestamp ya face-verification evidence ko change nahi karti.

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
