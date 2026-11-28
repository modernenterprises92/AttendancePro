# Attendance Pro Enterprise – User Guide

Yeh guide current project ke available screens aur actions ke mutabiq hai. Jis feature ke liye external provider ya additional admin setup chahiye, uski limitation clearly mention ki gayi hai.

## 1. Login aur account setup

1. Website kholein aur **Continue with Google** ya email/password se sign in karein.
2. Google sign-in tabhi chalega jab Supabase Authentication mein Google provider configure ho.
3. Email confirmation enabled hai to email verify karein.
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
- **Employees:** employee code, full name, email, phone, branch, department, designation aur joining date enter karein.

Employee ka email usi verified sign-in email se match hona chahiye jisse employee login karega. Employee invitation email aur bulk Excel import current UI mein available nahi hain.

## 4. Employee – attendance kaise mark karein

1. Sidebar se **Attendance** open karein.
2. **Capture GPS** dabayein aur browser location permission allow karein (agar company policy ke mutabiq zaroori ho).
3. **Check in** duty start karte waqt dabayein.
4. Break ke liye **Break start** aur **Break end** use karein.
5. Duty khatam hone par **Check out** dabayein.
6. Recent events mein apne attendance events dekhein.

Aapka verified login account employees table ke active record se match hona chahiye. Match na hone par Company Admin se email aur employee active status check karwayein.

### Offline attendance

- Internet na ho to non-QR attendance event device ke IndexedDB queue mein `PENDING_SYNC` ke roop mein save ho sakta hai.
- Internet wapas aane par event sync hota hai.
- Offline record ko server validation se pehle verified attendance na samjhein.
- QR attendance ke liye internet aur valid token zaroori hai.

### QR aur selfie

Current attendance screen QR token input support karti hai; admin QR token generator screen abhi nahi hai.

Selfie capture ke liye explicit consent chahiye. Actual face matching/liveness provider configure aur validate na ho to verification `UNAVAILABLE` rahegi. Selfie capture ko successful face verification na samjhein.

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

1. **Company Approvals** open karein.
2. Pending applications review karein.
3. Company information check karke Approve ya Reject karein.
4. Review notes add karein agar screen par available hon.

Current Super Admin UI primarily company application review ke liye hai. Full platform analytics, subscription operations aur audit-log viewer abhi available nahi hain.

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
