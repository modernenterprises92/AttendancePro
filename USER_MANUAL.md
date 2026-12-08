# Attendance Pro Enterprise - User Manual

**Application:** [https://attendance-pro-liard.vercel.app](https://attendance-pro-liard.vercel.app)

**Payroll / salary advance section ka latest code reference:** `20261209000200_salary_advance_installments.sql`

Yeh manual web app, Supabase Edge Functions, aur database migrations mein filhaal maujood controls aur behavior samjhata hai. Kuch actions ke liye active Supabase deployment aur configured trusted face-verification provider zaroori hai. Manual mein control dikhne ka matlab yeh nahi ki production database mein zaroori migrations bhi apply ho chuki hain.

## 1. System ka overview aur access

### 1.1 Web app kholen ya PWA install karein

App upar diye URL par current browser mein chalta hai. Install karna optional hai; installed PWA wahi web app ek alag window mein kholta hai.

- **iPhone ya iPad:** Site ko Safari mein kholen, **Share** tap karein, **Add to Home Screen** chunein, phir **Add** tap karein. Agar Safari **Open as Web App** dikhaye, to app-jaisi window ke liye ise enable karein.
- **Android:** Site ko Chrome mein kholen, three-dot menu tap karein, **Install app** ya **Add to Home screen** chunein, phir confirm karein. Menu ka exact naam browser version ke hisaab se alag ho sakta hai.
- **Windows ya desktop:** Chrome ya Edge jaise supported browser mein address bar ka install icon ya browser menu ka **Install this site as an app** option use karein, agar dikhe. Warna site ko normal browser tab mein use karein.

Camera aur precise location access ke liye secure HTTPS address zaroori hai. Install option na dikhe to browser update karein aur production HTTPS address seedha kholen.

App ka basic shell offline dobara khulne ke liye cache ho sakta hai, lekin isse sign-in, face verification, QR validation, ya check-in/check-out offline nahi chalte. Update prompt mein naya Attendance Pro update dikhe to use accept karke naya version reload karein.

### 1.2 Browser permissions aur internet

- **Camera:** Selfie lene aur app ke **Scan QR with camera** control ke liye zaroori hai. App microphone audio access nahi maangta. Saved QR image select karne ke liye camera access ki zaroorat nahi.
- **Location:** GPS attendance aur admin ke geofence ya QR coordinates bharne ke liye **Use current device location** mein zaroori hai. Location permission dein aur device ki location services chalu karein.
- **Internet:** Sign in, company data load karne, check-in/check-out submit karne, QR token validate karne, attendance evidence upload karne, aur face provider se contact ke liye zaroori hai. Face matching aur liveness checks server/provider par hote hain; yeh offline checks nahi hain.
- **HTTPS:** Browser camera aur location APIs ke liye zaroori hai. Messaging ya social apps ke andar ke browser agar permissions rok rahe hon to unka use na karein; production site Safari, Chrome, ya kisi aur supported browser mein kholen.

### 1.3 Attendance modes aur verification

Employee ka attendance mode **Organization > Employees** mein set hota hai:

- **Selfie + GPS:** Check-in aur check-out ke liye current GPS location chahiye. Face verification required ho to employee ka face enrollment active hona chahiye, attendance selfie processing ke liye spasht consent dena hoga, nayi selfie leni hogi, aur configured provider ke identity-match, liveness, aur confidence checks pass karne honge. Attempt shuru karna attendance record hone ke barabar nahi; record tabhi hota hai jab verification aur finalization safal ho.
- **GPS Only:** Check-in aur check-out ke liye GPS aur online server finalization phir bhi zaroori hain, lekin face enrollment ya face check nahi chahiye.
- **QR + GPS:** Check-in aur check-out ke liye valid QR token, current GPS, aur lagu QR/site/geofence policy zaroori hai. Face capture nahi chahiye.
- **Admin face-verification exemption:** Company Admin audit reason ke saath active employee ke liye face requirement hata sakta hai. Isse GPS bypass nahi hota: GPS attendance aur lagu geofence policy phir bhi laagu rehti hai. Employee dekh sakta hai ki admin ne face requirement exempt ki hai.

Company-wide controls se face enrollment, face verification, GPS attendance, geofencing, ya QR attendance band ki ja sakti hai. Company policy se band action Employee screen par block hoga. Employee-level face exemption, attendance mode ko **GPS Only** karne se alag hai.

### 1.4 Accounts, roles, aur company scope

1. Maujooda account se sign in karein, ya **Sign up** chunein aur employee attendance use karne se pehle email verify karein.
2. Company Admin **Organization > Employees** mein employee profile banata hai. Employee usi verified email address se sign in kare.
3. App account ke saath ek active employee record link karta hai aur `EMPLOYEE` company membership deta hai. Normalize hone ke baad email bilkul match hona chahiye. Ek verified email ke liye kai active employee records hon to admin ko duplicate suljhana hoga.
4. Employees form mein role selector nahi hai. Company Admin access approved company application ya authorized company creation/provisioning process se milta hai; employee apne account ko khud promote nahi kar sakta. Database mein `MANAGER` role hai, lekin Organization page par role assign karne ka control nahi hai.
5. Account ki ek se zyada active company membership ho to app header mein **Active company** selector use karein. Organization, attendance, QR, aur doosre company-scoped actions selected company par lagu hote hain. Server company membership aur record ownership ko alag se verify karta hai.

Company Admins ko **Attendance**, **Leave & shifts**, aur **My payslips** ke saath **Organization**, **Payroll**, aur **Subscription** bhi dikhte hain. Employees aur Managers ko **My payslips** dikhta hai; Company Admin ke management navigation items nahi dikhte.

### 1.5 Online aur offline behavior

Attendance screen par **Online** ya **Offline** aur pending-sync count dikhta hai.

- Check-in aur check-out baad mein sync karne ke liye kabhi queue nahi hote. Inke liye live GPS reading, internet, aur server finalization chahiye.
- QR check-in/check-out ke liye bhi internet chahiye; QR token offline validate nahi hota.
- App supported break events ko offline `PENDING_SYNC` ke roop mein queue kar sakta hai. Sync mumkin hone par server unhe dobara validate karta hai.
- QR image device par decode ho sakti hai, lekin usse attendance record karne ke liye internet phir bhi chahiye.

## 2. Company Admin ke liye user manual

### 2.1 Company workspace chunein

1. Active **COMPANY_ADMIN** membership se sign in karein.
2. Ek se zyada membership ho to header ke **Active company** selector mein sahi company chunein. Mobile par selector horizontal navigation ke upar hota hai.
3. Selected company ka setup manage karne ke liye **Organization** kholen, ya QR codes aur team attendance dekhne ke liye **Attendance** kholen.

App actions ko selected company tak seemit rakhta hai. Record correct karne ya QR banane se pehle header mein company name confirm karein. Company badalne ke baad purana QR ya attendance attempt dobara use na karein.

### 2.2 Employees aur organization records set up karein

**Organization** kholen aur tab chunein:

- **Branches:** Branch ka naam, optional code, aur address add karein.
- **Departments** aur **Designations:** Naam aur optional code add karein.
- **Employees:** Employee code aur poora naam add karein. Zaroorat ke mutabik verified sign-in email, phone, joining date, branch, department, designation, aur attendance policy bharein.
- **Geofences:** Naam wala company-wide ya branch-specific geofence add karein.
- **Feature Controls:** Company-wide attendance features manage karein.

Employees form employee profile banata hai; authentication account nahi banata aur invitation nahi bhejta. Employee ko app URL dein aur profile par likhe usi verified email se sign up ya sign in karne ko kahein. Safal sign-in ke baad employee access apne aap link ho jata hai. Login account aur attendance/payroll history rakhte hue access band karne ke liye **Deactivate** karein; **Reactivate** access wapas chalu karta hai. **Delete** alag permanent action hai aur employee ke records hone par roka ja sakta hai.

Employees form mein role dropdown nahi hai. Employee accounts `EMPLOYEE` role ke saath link hote hain. Employee ko profile mein role badalne ko na kahein; Company Admin membership sirf authorized approval/provisioning flow se di jani chahiye.

### 2.3 Attendance policy aur geofences configure karein

Employee row mein yeh set karein:

- **Attendance mode:** **Selfie + GPS**, **GPS Only**, ya **QR + GPS**.
- **Enforce geofence:** Geofencing chalu hone par employee ko allowed active geofence ke andar hona zaroori hai ya nahi.
- **Assigned geofence:** Koi khaas allowed geofence chunein, ya company/employee policy use karein.

**Geofences** tab mein:

1. Branch chunein, ya **Branch** ko **Company-wide** rehne dein.
2. Geofence ka naam, latitude, longitude, aur radius meters mein bharein. Radius 1 se 100,000 meters ke beech hona chahiye.
3. Browser location permission milne ke baad **Use current device location** latitude aur longitude bhar sakta hai. Save se pehle coordinates aur radius verify karein.
4. Geofence badalne ke liye **Edit** use karein; chalu ya band karne ke liye Active/Inactive control use karein.

Geofencing chalu aur required ho to GPS attendance ko server ki active geofence policy pass karni hogi. QR code GPS, employee/site association, ya geofence checks ko bypass nahi karta.

### 2.4 Company-wide aur employee-level controls

**Organization > Feature Controls** mein controls chunein aur **Save feature controls** click karein:

- **Face enrollment**
- **Face verification**
- **GPS attendance**
- **Geofencing**
- **QR attendance**
- **Remote attendance**

Remote attendance switch company setting hai; isse current Attendance screen par employee ke liye koi alag attendance mode nahi judta.

Filhaal employee-level par yeh controls maujood hain:

- Employee row par **Attendance mode**, **Enforce geofence**, aur **Assigned geofence**.
- **Attendance > Team attendance** mein face-verification requirement control. **Allow without face** ke liye confirmation aur 5-500 characters ka audit reason chahiye. **Require face** face-verification requirement wapas chalu karta hai aur iske liye bhi reason chahiye.

Har employee ke liye alag GPS ya face-enrollment switch nahi hai. In capabilities ko company-wide feature controls sambhalte hain; enrollment status aur face-verification requirement alag se manage hote hain.

### 2.5 Admin face enrollment

Jab company face enrollment chalu ho aur trusted provider configured ho, tab active employee ke liye admin enrollment kiya ja sakta hai.

1. **Organization > Employees** par jaakar employee dhoondhein aur **Enroll face** click karein.
2. **Admin face enrollment** mein **Open Camera**, phir **Take Photo** chunein; ya **Upload Photo** chunein. Default camera user-facing hota hai. Achhi roshni mein saaf, saamne se li gayi image use karein; chehra dhaka hua na ho.
3. Consent box check karke confirm karein ki employee ne spasht consent diya hai.
4. **Save Face Enrollment** click karein. Provider ke live enrollment confirm karne ka intezar karein, phir employee list par laut jaayein.

Processing ke baad enrollment photo JPEG aur 1.5 MB se kam honi chahiye. UI 10 MB se chhoti image file leta hai aur upload se pehle compress/resize karta hai. Provider ko liveness aur configured threshold ke barabar ya usse zyada confidence confirm karna hoga. Maujooda template badalne ke liye us employee par dobara **Enroll face** use karein. App purana provider subject identifier bhejta hai; replacement tabhi hoga jab provider usi subject ke neeche enrollment confirm kare.

**Employee ka enrollment revoke karna:** Organization list mein doosre employee ke liye direct admin **Withdraw enrollment** button nahi hai. Employee apna enrollment **Attendance > Face enrollment and attendance verification** se revoke kar sakta hai. Provider deletion pending ho to employee ko **Retry provider deletion** dikhega aur Organization mein employee row par admin ke liye **Deletion pending · Retry** dikhega. Provider deletion confirm hone se pehle enrollment ko deleted na maanein.

### 2.6 Attendance QR codes banayein aur manage karein

**Attendance** kholen aur **Company attendance QR** use karein:

1. **QR name** bharein aur **QR scope** chunein:
   - **Company QR**: company ke sab authorized sites.
   - **Site QR**: ek assigned branch; **Assigned site** chunein.
2. Chahein to attendance location ka naam aur coordinates bharein. Location permission dene ke baad **Use current latitude and longitude** current device se coordinates bhar deta hai.
3. Dikhaye gaye company timezone mein **Valid from** set karein. Validity preset ya **Custom** days/months/years chunein aur calculated expiry check karein.
4. **Attendance mode** chunein: **Check-in only**, **Check-out only**, ya **Check-in and check-out**.
5. Zaroorat ho to maximum scan/usage limit set karein. UI ka initial value 500 hai; supported range 1-1,000,000 hai. Site QR ke liye **Prevent duplicate active QR for this site** milta hai.
6. **Generate secure QR** click karein. Browser support kare to **Download PNG**, **Print**, ya **Share** use karein. QR ko sirf uski intended, controlled location par dikhayein.
7. **QR management** mein QR ka status, site, validity, usage count, aur baaki uses dekhein. Recent QR attendance events ke liye **Scan history** use karein.
8. Active code turant band karne ke liye **Revoke** karein. **Regenerate** naya code banata aur purana token revoke karta hai.

QR mein secret token hota hai; database uska hash store karta hai. Dikhaye gaye token/QR ko credential samjhein aur public post na karein. Expired, revoked, abhi valid na hua, usage limit poori kar chuka, galat scope ya galat mode wala token use nahi ho sakta.

**Phone ke native camera ki limitation:** Generated QR mein abhi token text hota hai, web URL nahi. Phone ke native camera se scan karne par Attendance Pro apne aap nahi khulta aur login par redirect nahi karta. Employees pehle web app mein sign in karein, phir **Attendance > Scan QR with camera**, **Choose QR image**, ya **QR token (optional)** mein token manually daalein. Web app ka built-in scanner use karne par alag QR-reader app nahi chahiye.

### 2.7 Team attendance, verification history, aur corrections

**Attendance** par Company Admins ko apne attendance controls ke upar **Team attendance** dikhta hai:

1. **Attendance date** chunein.
2. Active employees, status, check-in/out times, face-verification requirement, aur available face-verification history dekhein.
3. Verification history mein status, time, identity/liveness results, confidence aur minimum confidence, aur provider request ID dikh sakte hain.
4. **Add manual attendance** se active employee khojein/chunein, date, punch type (`Check-in`, `Check-out`, ya `Both punches`), status (`PRESENT`, `HALF_DAY`, `REMOTE`, `LEAVE`, ya `REGULARIZED`), aur time bharein. `LEAVE` ke liye punch times nahi lagte. Kam se kam 5 characters ka reason zaroor likhein. Maujooda employee/date record merge/update hota hai; duplicate attendance row nahi banti.
5. **Correct** action status-only correction ke liye hai: `PRESENT`, `ABSENT`, `HALF_DAY`, `LATE`, `EARLY_DEPARTURE`, ya `ON_LEAVE`. Reason bharkar save karein. Is UI mein correction ke check-in/out fields read-only hain; punch time badalne ke liye **Add manual attendance** use karein.

Manual attendance sirf selected company ke active **Company Admin** save kar sakte hain. Server employee aur company ka match dobara verify karta hai, reason aur `marked_by`/`admin_manual` metadata record karta hai, aur before/after state audit log mein rakhta hai. Employee ki self-attendance alag authenticated RPC flow se hoti hai.

#### Manual attendance deploy karna

1. Repository root se Supabase CLI ko sahi project se link karein (agar pehle se linked nahi hai): `npx supabase link --project-ref <project-ref>`. Project ref Supabase Dashboard ke project URL se lein.
2. Nayi attendance status values aur admin-only RPC/table metadata wali migration apply karein: `npx supabase db push`.
3. Migration apply hone ki pushti ke liye `npx supabase migration list` chalayein. `20261208000100` aur `20261208000200` dono remote migrations applied dikhne chahiye.
4. Frontend ko Vercel par deploy karein. Is feature ke liye nayi Edge Function nahi hai, isliye `supabase functions deploy` chalane ki zaroorat nahi.
5. Company Admin account se test karein: ek employee ko `check_in` mark karein, usi employee/date ke liye `check_out` mark karein, aur verify karein ki ek hi row merge hui aur reason/source/marked-by metadata save hua. Employee account se kisi aur employee ko mark karne ka RPC attempt denied hona chahiye.

In alag status fields ka farq samjhein:

- Face-verification results mein `PENDING`, `VERIFYING`, `VERIFIED`, `FAILED`, aur `UNAVAILABLE` jaise states hote hain.
- Admin exemption attendance event/audit data mein `ADMIN_EXEMPT` ke roop mein record hota hai aur attendance record par `EXEMPT` dikh sakta hai; employee UI ise **Exempted by a company admin** batata hai. GPS-only event ke data mein `GPS_ONLY` label hota hai.
- Attendance record ka `status` (jaise `PRESENT` ya `ABSENT`) face-verification status se alag hai.

Exempted ya GPS-only attendance event provider-verified face match nahi hota.

### 2.8 Leave types aur leave-request workflow

**Leave & shifts > Leave** kholen. Company Admins leave types add aur manage kar sakte hain; employees aur Managers apne company role ke mutabik leave request kar sakte hain.

#### Aam leave types

| Leave type | Code | Paid? | Aam istemal | Udaharan |
|---|---|---:|---|---|
| Casual Leave (chhoti personal chhutti) | `CL` | Yes | Chhote personal kaam ya rozmarra ke errands; mumkin ho to pehle request karein. | Office employee family appointment ke liye ek din maangta hai, ya field employee assigned site se planned chhutti leta hai. |
| Sick Leave (bimari ki chhutti) | `SL` | Yes | Bimari, bukhar, medical appointment, ya aaram/recovery. | Employee tabiyat kharab hone par sehatyaab hone ke liye ek ya zyada din maangta hai; medical papers ke liye company policy dekhein. |
| Earned Leave (jama hui chhutti) | `EL` | Yes | Pehle se planned lambi chhutti, travel, ya family/out-of-town trip. | Employee planned trip ke liye kai din maangta hai aur team ko coverage ka intezam karne ka waqt deta hai. |
| Unpaid / Loss of Pay Leave (bina tankhwa ki chhutti) | `LWP` | No | Paid balance khatam hone par ya company approval ke saath bina tankhwa ki chhutti. | Paid leave entitlement use karne ke baad employee ko kuch aur din chahiye. |

#### Leave types configure karein

Company Admin ke roop mein Leave tab par **Leave types** form use karein:

1. **Leave type name:** Staff ke liye samajhne layak naam bharein, jaise `Casual Leave` ya `Unpaid / Loss of Pay Leave`.
2. **Code:** Chhota code bharein, jaise `CL`, `SL`, `EL`, ya `LWP`. App ise uppercase mein store karta hai; har code selected company mein unique hona chahiye.
3. **Annual allowance:** Saal ki limit days mein bharein. Field zero ya usse zyada value ko half-day increments mein leta hai. Company policy ke hisaab se set karein; isse yeh confirm nahi hota ki employee ka balance accrue ya configure bhi hua hai.
4. **Paid:** Paid leave type ke liye checkbox chunein; unpaid leave ke liye ise unchecked rakhein.
5. **Active:** Active types nayi leave requests mein milte hain. Inactive types request form mein chhupe rehte hain, lekin history ke liye dikhte hain.
6. **Add leave type** ya **Save changes** chunein. History wale type ko delete karne ke bajaye inactive karna behtar hai; leave request ya balance se linked type permanently delete nahi ho sakta.

Optional, kaam ke additions:

- **Comp-Off / Weekly Off adjustment:** Company policy mein zaroorat ho to `Comp-Off` naam aur `COMP_OFF` code wala type banaya ja sakta hai. Is app mein yeh normal leave type aur date-range request hi hai; overtime, earned comp-off, weekly-off eligibility, ya badle ke din apne aap calculate nahi hote. Iske liye alag aur saaf approval/tracking process rakhein.
- **Half-Day (`HALF_DAY`):** `HALF_DAY` attendance status hai, aadhe din ki leave request type nahi. Leave form sirf start aur end date leta hai; half-day selector ya din ke hisse ki calculation nahi hai. Company policy ke mutabik half-day attendance correction chahiye ho to authorized admin use alag se reason ke saath record kare. Yeh leave request se apne aap link nahi hota.

#### Leave submit, review, aur reconcile karein

1. Record add, edit, approve, ya correct karne se pehle app header mein sahi **Active company** confirm karein.
2. Employee active leave type chunta hai, start aur end dates bharta hai, zaroorat ho to reason likhta hai, aur request submit karta hai. Nayi request `PENDING` hoti hai.
3. Employee apni pending request edit ya delete kar sakta hai. Company Admins aur Managers pending requests review karke, chahein to review note likhkar, approve ya reject kar sakte hain.
4. Approval decision record karta hai aur request ke start year ke liye employee ke leave balance ke `used` din badhata hai. Pending aur rejected requests approved leave balance nahi ghataati.
5. Leave requests selected `company_id` tak scoped hain; server yeh bhi verify karta hai ki employee aur leave type usi company ke hain.
6. Approval se attendance record apne aap `ON_LEAVE` nahi banta aur na hi badalta hai. Daily attendance record mein yeh status chahiye ho to authorized admin required reason ke saath attendance correction alag se kare. Approved leave dates aur attendance dates ko aapas mein milakar rakhein.

#### Paid leave aur payroll ka behavior

Leave type ka **Paid** flag save hota hai, lekin current payroll calculation salary treatment ka faisla apne aap is flag se nahi karti. Payroll present days ko attendance statuses `PRESENT`, `LATE`, aur `EARLY_DEPARTURE` se calculate karta hai; `ON_LEAVE` ya `HALF_DAY` ko present days mein nahi ginta. Isliye:

- Yeh na maanein ki paid leave approve hone se calculated payroll mein salary apne aap barqarar rahegi.
- Yeh na maanein ki `LWP` request se payroll deduction apne aap ban jayegi.
- Payroll final karne se pehle approved leave, attendance records, aur company payroll policy ka milan karein; phir calculation output verify karein.

Office teams planned personal ya travel leave pehle maangein. Site aur field teams reason mein coverage handoff ka kaam ka vivaran dein aur site supervisor se coordination karein. Bimari ya emergency mein supervisor ko jaldi batayein aur company policy ke mutabik jald se jald request submit karein.

### 2.9 Payroll period lock aur audited unlock

**Mid-month salary advance (Company Admin):**

1. **Payroll > Record salary advance** mein active employee, pehle se paid amount, payment date, optional reference, aur 5-500 character ka reason bharein. Sirf employee ko waqai diya gaya paisa record karein.
2. Advance effective monthly salary se bada ho to form warning dikhata hai aur submit confirmation maangta hai. Salary structure us date par effective na ho to comparison-unavailable confirmation dikh sakti hai. Yeh entry audit logged hai aur edit/delete nahi hoti; submit se pehle employee, amount, date, aur reference verify karein.
3. Advance us payroll calculation mein eligible hota hai jiska period end payment date ke barabar ya baad ho. Recovery outstanding balance, net payable, aur configured monthly installment cap mein se sabse chhoti value hoti hai; net pay negative nahi hota aur baaki balance future payrolls mein carry hota hai.
4. Selected Draft/Unlocked period ke **Employee advance balances** mein total advance taken, opening balance, period issuance, this month's deduction aur remaining due review karein. Monthly cap blank chhodein to net-pay tak recover hoga; `0` se period recovery pause hogi; positive cap se installment limit hogi. Cap save karne par 5–500 character reason dein. Payroll row pehle se ho to, payment/payslip/adjustment history na hone par, us employee ka net pay aur linked recovery allocation save ke saath hi update hota hai. **View history** se advance issue aur payroll recovery ledger dekhein.
5. Advance period calculate hone ke baad diya gaya ho to Draft/Unlocked period par **Edit / Recalculate** karein; naya advance existing calculation mein apne aap apply nahi hota. Recalculation advances ko dobara allocate karti hai, lekin payment ledger nahi mitati. **This Month's Deduction** aur **Remaining Due** verify karke period lock karein.

**Dhyan dein:** Cap/recalculation tab block hogi jab us period ke payroll row par payment, issued payslip ya adjustment history ho. Jis employee ke baad ke payroll period mein recovery pehle se hai, usse pehle wala period dobara calculate/cap-update nahi kar sakte; periods ko chronological order mein process karein.

**Payroll lock/unlock:**

1. **Payroll** mein sahi company aur period select karein. Status **Draft**, **Locked**, **Unlocked**, ya **Archived** verify karein. Draft mein **Edit / Recalculate**, **Lock**, aur confirmation ke baad **Delete Draft** actions hote hain.
2. Pehle figures aur advance recovery review karein. **Lock** karne ke baad direct edit/hard delete blocked hote hain; employees ko **My payslips** mein finalized slip milti hai.
3. Locked period edit karne ke liye **Unlock (Audited)** chunein aur 5–500 character ka reason dein. Unlock metadata aur before/after audit log mein record hote hain. Payment/issued-payslip restrictions apply hote hain; unlock ke baad employee payslip hidden ho jati hai.
4. Unlocked period mein **Edit / Recalculate** ya allowed payroll corrections karein, phir **Re-Lock** use karein. Old Locked period ko reason ke saath **Archive** karein; Archived filter se **Unarchive** kar sakte hain. Archived payroll history/payslip delete nahi hoti.
5. Sirf Draft period **Delete Draft** se permanently delete hota hai. Isse linked advance recovery allocations release hoti hain; original issued-advance entries ledger mein rehti hain. Locked/Unlocked/Archived period hard-delete na karein.

#### Salary advance installment recovery deploy

Repository root ke PowerShell terminal mein:

```powershell
npx supabase db push
npx supabase migration list
npm run build
```

Migration list mein `20261209000200_salary_advance_installments.sql` applied confirm karein; frontend build successful hone ke baad Vercel par deploy karein. Is installment/balance feature ke liye nayi Edge Function nahi hai, isliye `supabase functions deploy` ki zaroorat nahi. Production mein admin se ek Draft test period par advance summary, cap save, recalculation, ledger history aur locked employee payslip verify karwayein.

### 2.10 Biometric privacy, storage, aur retention

- Enrollment aur attendance ke liye sambandhit UI mein dikhaya gaya spasht consent zaroori hai. Admin enrollment mein admin ko confirm karna hota hai ki employee ne consent diya hai.
- Provider ek subject identifier deta hai, jisse aage ki verification requests match hoti hain. App identifier aur verification metadata store karta hai, provider ka biometric template nahi. Template storage aur deletion provider sambhalta hai.
- Enrollment images provider ko dene ke liye kuch samay ke liye private `attendance-verifications` bucket mein upload hoti hain. Provider ko signed image URL milta hai jo 60 seconds mein expire hota hai. Processing ke baad Edge Function temporary enrollment image delete karne ki koshish karta hai; cleanup fail ho to UI warning dikhata hai aur admin ko jaanch karni chahiye.
- Attendance selfies bhi private bucket mein evidence ke saath link hokar store hoti hain. Unka storage mein na hona **guaranteed nahi** hai: database company ke `biometric_retention_days` ko apply karta hai, jiska default 30 din hai aur value 1-365 din ke beech rakhi jati hai. Current Organization page mein retention setting ka control nahi hai.
- Attendance verification ke liye provider ko 60-second signed image URL bhi milta hai; yeh permanent public URL nahi hai. Failed/incomplete uploads ko mumkin ho to cleanup kiya jata hai.
- `cleanup-attendance-verifications` Edge Function expire ho chuke objects aur metadata delete karta hai, lekin automatic deletion ke liye project owner ko scheduled invocation configure karna hoga. Supabase project mein schedule verify karein.
- Employee aaj ke attendance record ke liye **Delete stored selfie data** use kar sakta hai. Isse stored image delete hoti hai, lekin verification decision/audit metadata rehta hai. Provider template delete karna **Withdraw enrollment** ke alag action se hota hai.
- Provider secret ya Supabase service-role key kabhi browser ya `VITE_` variable mein na rakhein. Deployment details ke liye [BIOMETRIC_PROVIDER_SETUP.md](./BIOMETRIC_PROVIDER_SETUP.md) dekhein.

## 3. Employee ke liye manual

### 3.1 Pehli baar sign-in aur device setup

1. Company Admin se apne sign-in email ke saath active employee profile banane ko kahein.
2. Production URL kholen aur account na ho to **Sign up** chunein. Employee profile wala wahi email use karke verify karein.
3. Sign in karein. App verified email ko active employee profile se link karta hai. Profile aapke sign-in ke baad add hui ho to sign out karke dobara sign in karein.
4. Kai companies se jude hon to app header mein **Active company** se sahi company chunein.
5. Home screen par install karne ke liye [Section 1.1](#11-web-app-kholen-ya-pwa-install-karein) ke device wale steps follow karein.
6. Browser site settings mein selfie aur in-app QR scanner ke liye **Camera**, aur check-in/check-out ke liye **Location** allow karein. Phone ki location services chalu karein aur website HTTPS par use karein.

**Employee profile not linked** ya **Your account is not linked to an employee record** dikhe to check karein ki email verified hai aur active employee profile se bilkul match karti hai. Match na ho to Company Admin se sampark karein.

### 3.2 Face enroll karein aur consent dein

Jab company **Selfie + GPS** attendance ke liye face verification maangti hai:

1. **Attendance** kholen aur **Face enrollment and attendance verification** tak neeche jaayein.
2. **I explicitly consent to secure face enrollment for identity verification. I can withdraw this consent and request template deletion.** checkbox chunein.
3. **Capture enrollment selfie** click karein. Camera access allow karein, front camera use karein, achhi aur barabar roshni mein chehra saaf rakhein, preview ready hone par **Take photo** click karein. Kai cameras hon to **Camera** se ek chunein.
4. Preview dekhkar **Enroll face** click karein. Pehle se enrolled hon to button **Re-enroll face** kehta hai.
5. Configured provider ke enrollment confirm karne ka intezar karein. Sirf local photo preview ka matlab enrollment safal hona nahi hai.

Provider unavailable ho ya company ne face enrollment band kiya ho to Company Admin se provider configuration aur **Feature Controls** check karne ko kahein.

### 3.3 Rozana check-in aur check-out

Face verification zaroori wale **Selfie + GPS** employee ke liye:

1. **Attendance** kholen aur selected company confirm karein.
2. **Face enrollment and attendance verification** mein **I explicitly consent to processing this selfie for attendance verification. It may be deleted according to the company retention policy.** checkbox chunein.
3. **Record attendance** mein **Capture GPS** click karke location allow karein. **GPS captured** dikhne ka intezar karein.
4. Shift shuru hone par **Check in** click karein. Face verification zaroori ho to pending attempt banta hai aur camera khulta hai. Attempt verification ka intezar kar raha hai, is message ka matlab hai **attendance abhi record nahi hui**.
5. Camera mein chehra beech mein rakhein, roshni barabar rakhein, chehre ko dhakne wali cheez hataayein, aur **Take photo** click karein. Preview dekhein; zaroorat ho to dobara photo lein.
6. **Verify face & finalize attendance** click karein. Face identity aur liveness verify hone ke baad app ke check-in record hone ki pushti ka intezar karein.
7. Shift ke end par **Check out** ke liye nayi GPS reading aur nayi selfie ke saath yahi process dohrayein. Check-out ke liye alag verified attempt chahiye.

Provider ko identity match aur liveness dono confirm karke configured confidence threshold poora karna hoga. Verification fail ya unavailable ho to attempt record nahi hota. Dikhayi gayi error suljhane ke baad naye attempt aur selfie ke saath dobara koshish karein.

**GPS Only**, **QR + GPS**, ya admin-approved face exemption mein GPS capture karke **Check in** ya **Check out** click karein. Face capture nahi hota, lekin GPS, internet, active company membership, aur lagu geofence rules phir bhi apply hote hain. **QR + GPS** ke liye valid QR token bhi chahiye. Admin exemption aapka attendance mode nahi badalta.

### 3.4 QR attendance ka istemal

1. Mobile browser/PWA mein Attendance Pro par sign in karein.
2. Company Admin se apni company ya site ke liye active QR lein. Site QR sirf uski assigned branch ke liye hota hai.
3. **Attendance** par GPS capture karein. **QR token (optional)** mein token daalne ke liye **Scan QR with camera**, **Choose QR image**, ya token manually enter karein.
4. **Check in** ya **Check out** poora karein aur apni employee policy ke mutabik face/GPS checks karein. QR code face verification, GPS, branch, ya geofence policy ko bypass nahi karta.

App ke QR mein filhaal login link nahi hota. Phone ke native camera se scan karne par app apne aap nahi khulta aur sign-in par redirect nahi karta. Sign in karne ke baad built-in scanner use karein. Image offline decode ho sakti hai, lekin QR attendance ke liye internet zaroori hai.

### 3.5 Pushti, breaks, aur consent wapas lena

- Check-in aur check-out cards par record hua waqt dikhta hai. **Recent events** mein event type, waqt, aur sync status hota hai. Event record hua maanane se pehle server confirmation ka intezar karein.
- Break events ke liye **Break start** aur **Break end** use karein. Supported break events offline `PENDING_SYNC` ke roop mein save hokar baad mein sync ho sakte hain. Check-in/check-out offline queue nahi hote.
- Face enrollment consent wapas lene ke liye **Face enrollment and attendance verification** par jaakar **Withdraw enrollment** click karein. Request confirm karein. Local consent turant revoke hota hai; provider template sirf provider confirmation ke baad delete hota hai.
- Provider deletion confirm na kar sake to enrollment revoked/deletion pending mark hota hai aur future face-required check-ins block hote hain. **Retry provider deletion** available ho to click karein, ya Company Admin se **Organization > Employees** se retry karne ko kahein.
- **Delete stored selfie data**, enrollment wapas lene se alag hai. Isse aaj ke attendance record ki stored image delete hoti hai, lekin verification decision/audit record rehta hai. Provider ka enrolled template delete nahi hota.

### 3.6 Attendance statement aur salary slip download karein

- **Attendance statement:** **Attendance** kholen, **Monthly attendance statement** mein month chunein, phir **Download attendance PDF** dabayein. PDF mein selected month ke saved attendance records, status, check-in, aur check-out hote hain. Jis date ka record nahi hai, use PDF apne aap absence nahi maanta.
- **Salary slip:** App navigation mein **My payslips** kholen. Company Admin payroll period calculate karke **Lock** kare tab us period ka **Download PDF** button available hota hai. Screen/PDF mein pay details ke saath snapshot mein available advance deduction is month aur remaining advance balance dikhte hain; purani payslips mein yeh fields available na hon to UI yeh batata hai.
- Agar employee profile linked nahi, active company galat hai, ya payroll abhi lock nahi hua, to slip nahi dikhegi. Company Admin se employee profile, active company, aur payroll period status check karwayein.

### 3.6 Chhutti ki request

1. **Leave & shifts > Leave** kholen aur sahi active company selected hai, yeh confirm karein.
2. Active leave type chunein, start aur end date bharein, zaroorat ho to reason likhein, aur **Submit request** chunein.
3. Company Admin ya Manager ke approve/reject karne tak request pending rahegi. Pending request ko aap edit ya delete kar sakte hain.
4. Planned absence ke liye supervisor ko office, shift, site, ya field coverage arrange karne ka waqt dein. Bimari ya emergency mein supervisor ko jald batayein aur company policy follow karein.
5. Approved request attendance record ko apne aap `ON_LEAVE` nahi karti; alag attendance correction chahiye ho to authorized admin se sampark karein.

## 4. Samasya suljhana aur aam errors

| Message ya dikkat | Iska matlab | Kya karein |
|---|---|---|
| **Employee profile not linked** / **Your account is not linked to an employee record** | Is signed-in account se match karta active employee profile nahi mila. | Email verify karein. Company Admin se active employee profile ka email aur status check karne ko kahein. Profile abhi add hui ho to sign out karke dobara sign in karein. |
| **Multiple active employee records use this email** | Wahi email ek se zyada active employee profile se match karti hai. | Company Admin se duplicate employee records theek karne ko kahein; doosra login account na banayein. |
| **Attendance record must belong to the same company** | Database ne evidence link reject kiya; purani validation ko attendance record/company match chahiye. | Supabase project admin se forward migration `20261206000200_fix_attempt_scoped_evidence_tenant.sql` apply karne ko kahein. Phir app refresh karke active company confirm karein aur naya check-in/out attempt shuru karein. Purani attendance-attempt table-creation migration dobara na chalayein. |
| **Camera permission was denied** / camera preview nahi chalta | Browser ya operating system ne camera rok diya hai, ya camera busy hai. | Embedded in-app browser ke bajaye site Safari/Chrome mein seedha kholen. Browser/site settings mein Camera allow karein, camera use kar rahi doosri apps band karein, Attendance page par lautkar dobara koshish karein. Camera ke liye HTTPS zaroori hai. |
| **Location permission was denied** / **Unable to access your current location** | Browser/device ne location access roka hai ya current location nahi mil rahi. | Site ke liye Location allow karein, device location services aur precise location chalu karein, behtar GPS signal wali jagah jaayein, phir **Capture GPS** dobara click karein. |
| Low confidence, liveness failure, ya face verification `FAILED` | Provider ne configured threshold se upar live match confirm nahi kiya. | Barabar roshni use karein, tez backlight se bachein, camera ko aankhon ke level par rakhein, chehra bina rukawat beech mein rakhein, aur nayi selfie lein. Dikkat jaari rahe to Company Admin se enrollment/provider configuration check karne ko kahein. |
| **Face verification is not configured** / provider unavailable | Trusted provider configured nahi hai ya us tak pahunch nahi ho rahi. | Face enrollment aur verification ke liye configured online provider chahiye. Company Admin/project operator se provider configuration aur service health check karne ko kahein. GPS Only ya approved exemption sirf company policy ijazat de tabhi use karein. |
| **is awaiting face verification** / **No attendance has been recorded yet** | Attendance attempt shuru hua hai, lekin finalize nahi hua. | Attempt wali selfie capture karke **Verify face & finalize attendance** click karein. Attempt expire ya verification fail ho to naya check-in/out attempt shuru karein. |
| **Attendance attempt has expired** | Verification/finalization se pehle temporary server-side attempt expire ho gaya. | Naya attempt shuru karein, nayi GPS reading aur selfie lein, aur verification jald poori karein. |
| Company badalne ke baad **Attendance record must belong to the same company** | Alag company scope ka purana attempt/record use hua ho sakta hai, ya latest trigger migration apply nahi hai. | Active company verify karein, page reload karein, aur naya attempt karein. Error rahe to project admin se upar wali forward migration apply aur deployment confirm karne ko kahein. |
| QR **EXPIRED**, **REVOKED**, invalid, abhi valid nahi, ya exhausted dikhe | Token validity ke bahar hai, revoke/replace hua, usage limit poori ho gayi, ya is company/site/action ke liye nahi hai. | Company Admin se **QR management** check karke valid QR generate/regenerate karne ko kahein. Naya QR use karke sahi site aur check-in/check-out mode confirm karein. |
| Native camera token text dikhata hai lekin Attendance Pro nahi kholta | Attendance Pro ke QR mein token hota hai, login/deep-link URL nahi. | Web app mein sign in karke **Scan QR with camera**, **Choose QR image**, ya **QR token (optional)** use karein. Filhaal yahi supported QR workflow hai. |
| **QR attendance requires an internet connection and was not queued** | QR validation aur check-in/check-out sirf online hote hain. | Internet wapas jodein, Attendance Pro kholen, GPS capture karein, aur valid QR ke saath naya check-in/out attempt karein. |
| App **Offline** dikhata hai ya check-in/check-out submit nahi hote | Browser ke paas kaam ka network connection nahi hai. | Internet connection theek karke dobara koshish karein. Check-in/check-out baad mein sync hone ki ummeed na karein; sirf supported break events offline queue ho sakte hain. |
| PWA minimize/background karne ke baad dark spinner ya purani screen | Background mein app hone par browser ne network kaam dheema kar diya ho sakta hai. | Internet wapas laakar background refresh ka intezar karein. Account-refresh banner aaye to **Retry refresh** click karein. Screen theek na ho to app reload karein; maange to dobara sign in karein. Pending attempt valid ho to recover ho sakta hai; warna naya attempt shuru karein. |
| **Provider deletion pending** / **Deletion pending · Retry** | Local consent revoke hua, lekin provider ne template deletion confirm nahi ki. | Deletion confirm hone tak dobara enroll na karein. Provider available ho to **Retry provider deletion** karein, ya Company Admin/project operator se sampark karein. |
| **Attendance QR could not be created** ya migration/function error | Target Supabase database mein zaroori current migrations ya permissions missing ho sakti hain. | Supabase project admin se migration status aur Edge Function/database logs check karne ko kahein. Service-role keys ya provider secrets chat, browser, ya GitHub par paste na karein. |

### Privacy aur security ke zaroori reminders

- Apna password, QR token, signed image URL, provider secret, ya service-role key kabhi share na karein.
- QR ko sirf uske intended office/site par use karein; expose ho gaya ho sakta hai to use replace karein.
- Selfie upload safal hone ka matlab attendance event safal hona nahi hai; verification aur finalization ka intezar karein.
- Account, employee profile, company policy, geofence, aur QR problems ke liye Company Admin se sampark karein. Migrations, provider secrets, scheduled retention cleanup, aur Supabase infrastructure ke liye project operator se sampark karein.
