# Biometric Provider Adapter ki Setup

## Zaroori baat

Attendance Pro khud face matching ya liveness simulate nahi karta. Selfie + GPS mode mein check-in/check-out ke liye active face enrollment, explicit consent, aur provider-verified identity/liveness zaroori hain. Sirf GPS Only mode ya audit kiye gaye admin exemption se face verification bypass ho sakti hai. Provider unavailable ho ya verification fail ho to attendance record nahi banega.

Provider ko waqti private image URLs aur employee/company identifiers milte hain. Provider enable karne se pehle privacy, data processing, retention, data residency aur security ka jaiza zaroor lein.

## Supabase ke zaroori secrets

In secrets ko sirf Supabase Edge Function secrets mein configure karein:

| Secret | Zaroorat |
|---|---|
| `FACE_VERIFICATION_URL` | HTTPS endpoint jo `enroll`, `verify`, aur `delete` actions implement karta ho. |
| `FACE_VERIFICATION_SECRET` | Lamba aur mushkil se guess hone wala shared secret; request bearer authentication aur response HMAC verification ke liye. |
| `FACE_VERIFICATION_MIN_CONFIDENCE` | Ikhtiyari decimal value `0` se `1` tak; default `0.8` hai (missing ya non-numeric value par bhi `0.8` fallback hota hai; finite out-of-range value config ko reject karti hai). Provider ke `confidence` scores `0`–`1` ya `0`–`100` ho sakte hain; application unhein `0`–`1` scale par normalize karti hai. `face_count: null` ke liye `normalized_confidence` dena lazmi hai. |
| `ALLOWED_APP_ORIGINS` | Comma se alag kiye gaye exact, trusted browser origins. |
| `SUPABASE_SERVICE_ROLE_KEY` | Supabase Edge Functions ka server-side key; function `SERVICE_ROLE_KEY` ko fallback ke taur par bhi padh sakta hai. |

In values ko `VITE_` variables mein na rakhein. Supabase service-role key ya provider secret ko browser code, logs, source control, ya support tickets mein kabhi expose na karein.

### Har secret kahan se milega?

| Secret | Kahan se milega / kaise banega | Example value |
|---|---|---|
| `FACE_VERIFICATION_URL` | Yeh Supabase se nahi milta. Aapko ek face-provider bridge/API banana ya provider se lena hoga, phir usay Vercel, Render, Railway, ya apne HTTPS server par host karna hoga. Is project ko ek endpoint chahiye jo request ke `action` ke mutabiq `enroll`, `verify`, aur `delete` teenon kaam sambhale. | `https://face-api.example.com/adapter` |
| `FACE_VERIFICATION_SECRET` | Yeh aap khud randomly generate karein. Wahi secret Supabase Edge Function aur apne bridge/API ke server-side secret settings dono mein set karein. Isay password ki tarah private rakhein. | PowerShell se banayi hui 64-character hexadecimal value; har environment ke liye alag value banana behtar hai. |
| `FACE_VERIFICATION_MIN_CONFIDENCE` | Yeh aapki verification policy ka threshold hai. `0` se `1` ke darmiyan decimal dein; missing/non-numeric value par `0.8` secure fallback use hota hai aur finite out-of-range value configuration reject karti hai. Provider ke `confidence` score `0`–`1` ya `0`–`100` mein ho sakte hain; `face_count: null` ke saath `normalized_confidence` bhi dena hoga. | `0.8` |
| `ALLOWED_APP_ORIGINS` | Apni deployed Attendance Pro website ka exact origin browser ke address bar se copy karein. Local Vite development ke liye `http://localhost:5173` shamil kar sakte hain. Multiple origins ko comma se alag karein; URL ke aakhir mein path, `/`, ya spaces na dein. | `https://attendance-pro-liard.vercel.app,http://localhost:5173` |

`FACE_VERIFICATION_URL` ke liye `example.com` sirf misaal hai, chalne wala provider nahi. Agar aapke paas bridge/API nahi hai to yeh URL abhi maujood nahi hoga aur face verification configure nahi ho sakti. Sirf kisi provider ka aam `/verify` endpoint dena kaafi nahi hoga jab tak woh isi endpoint par `enroll`, `verify`, aur `delete` actions ka contract poora na kare.

**Current `modern-face-adapter.vercel.app` endpoint ko production face verification ke liye use na karein.** Iska deployed adapter real face matching/liveness provider call nahi karta: enrollment aur verification success ko hard-code karta hai, `face_count` evidence return nahi karta, aur deletion ko confirm kar deta hai bina template delete kiye. `face_count` ko response mein bas `1` jodna is security issue ko fix nahi karta; isse unverified selfies ko enrolled/verified dikhaya ja sakta hai. Pehle real biometric provider integrate karein aur upar ka complete contract implement/test karein. Tab tak face verification fail-closed rehni chahiye.

256-bit random secret banane ke liye PowerShell mein yeh command chala sakte hain:

```powershell
$bytes = New-Object byte[] 32
$rng = [System.Security.Cryptography.RandomNumberGenerator]::Create()
$rng.GetBytes($bytes)
$rng.Dispose()
$secret = ([System.BitConverter]::ToString($bytes) -replace '-', '').ToLowerInvariant()
$secret
```

Is command se nikli value ko sirf apne password manager ya private server settings mein save karein. Isay chat, GitHub, frontend `.env`, `VITE_` variable, ya screenshot mein share na karein.

Values Supabase Dashboard ke **Project Settings → Edge Functions → Secrets** mein add karein. `ALLOWED_APP_ORIGINS` mein production domain bilkul wahi hona chahiye jo employee browser mein kholte hain; Vercel preview ka alag domain ho to use bhi alag se add karein.

Production mein `FACE_VERIFICATION_URL` ko sirf apne audited, real biometric provider adapter par set karein. Local development ya preview origins sirf tab add karein jab un par bharosa ho.

Deploy karne ke commands:

```powershell
npx supabase functions deploy manage-biometric-enrollment
npx supabase functions deploy verify-attendance
npx supabase functions deploy delete-attendance-verification
npx supabase functions deploy cleanup-attendance-verifications
```

## Request contract

Tamam actions `FACE_VERIFICATION_URL` par POST JSON requests bhejte hain. Edge Function ye headers shamil karta hai:

```http
Authorization: Bearer <FACE_VERIFICATION_SECRET>
Content-Type: application/json
```

Har request ke liye naya `challenge_id` UUID hota hai. Agar request mein image ho, provider ko 60-second ka signed URL diya jata hai. Is URL ko foran fetch karein; isay log, save, share, ya dobara istemal na karein.

### Face enrollment

```json
{
  "action": "enroll",
  "challenge_id": "request-specific-uuid",
  "image_url": "short-lived-private-signed-url",
  "employee_id": "employee-uuid",
  "company_id": "company-uuid",
  "existing_subject_id": null
}
```

Kamyaab response body:

```json
{
  "challenge_id": "request-specific-uuid",
  "issued_at": "2026-11-29T08:54:00Z",
  "request_id": "provider-unique-request-id",
  "enrolled": true,
  "subject_id": "opaque-provider-subject",
  "liveness_verified": true,
  "confidence": 0.96,
  "model": "provider-model-version"
}
```

Dobara enrollment ke waqt pehle se maujood subject ID bhi bheji jati hai. Provider ko purana template atomically replace karna ya provider ke paas se mehfooz tareeqe se delete karna chahiye. Application sirf opaque subject ID aur enrollment/consent status store karti hai.

### Attendance face verification

```json
{
  "action": "verify",
  "challenge_id": "request-specific-uuid",
  "image_url": "short-lived-private-signed-url",
  "employee_id": "employee-uuid",
  "expected_subject_id": "same-opaque-provider-subject-as-enrollment",
  "company_id": "company-uuid",
  "attendance_attempt_id": "attendance-attempt-uuid",
  "event_type": "CHECK_IN",
  "idempotency_key": "attempt-specific-key"
}
```

Match kamyaab ho to response body:

```json
{
  "challenge_id": "request-specific-uuid",
  "issued_at": "2026-11-29T08:54:00Z",
  "request_id": "provider-unique-request-id",
  "verified": true,
  "face_match_verified": true,
  "identity_verified": true,
  "subject_id": "same-opaque-provider-subject-as-enrollment",
  "liveness_verified": true,
  "confidence": 0.96,
  "model": "provider-model-version"
}
```

Provider ko selfie ko sirf `expected_subject_id` ke enrolled template ke khilaf verify karna chahiye. `face_match_verified: true` sirf tab bhejein jab us exact template se face match ho; template na ho ya face match na kare to `verified`, `face_match_verified`, aur `identity_verified` tino `false` hon. Verify action mein naya template enroll ya match ko bypass na kare. Edge Function in teeno flags, response subject ID, liveness, aur confidence threshold ko enforce karta hai. Client bheji hui values se trusted verification fields set nahi kiye ja sakte.

### Template delete karna

```json
{
  "action": "delete",
  "challenge_id": "request-specific-uuid",
  "employee_id": "employee-uuid",
  "company_id": "company-uuid",
  "subject_id": "opaque-provider-subject"
}
```

Kamyaab deletion response body:

```json
{
  "challenge_id": "request-specific-uuid",
  "issued_at": "2026-11-29T08:54:00Z",
  "request_id": "provider-unique-request-id",
  "deleted": true
}
```

App template ko tabhi deleted samajhti hai jab `deleted` ki value bilkul `true` ho. Agar provider unavailable ho ya deletion confirm na kare, consent app mein foran revoke ho jata hai aur deletion status retry ke liye pending nazar aata hai.

## Response authentication aur freshness ki sharaait

Har successful response ke liye, JSON parse karne se pehle, exact UTF-8 response body bytes par signature banayein:

```text
signature = lowercase_hex(HMAC-SHA256(FACE_VERIFICATION_SECRET, raw_response_body))
```

Response mein yeh signature header bhejein:

```http
X-Face-Provider-Signature: sha256=<64 lowercase hexadecimal characters>
```

Har response mein yeh cheezein lazmi hain:

- Usi request ka bilkul wahi `challenge_id`.
- Parse hone wala RFC 3339/ISO timestamp `issued_at`. App mustaqbil mein 30 seconds se zyada aane wale timestamps aur 120 seconds se purane responses reject karti hai.
- Ghair-khaali provider `request_id`, jo 200 characters se zyada na ho. Provider operations ke liye yeh unique hona chahiye.
- Upar diye gaye action ke mutabiq tamam fields.

Adapter ko bheje jane wale request aur provider response body dono ki maximum size 32 KiB hai. Enrollment selfie Edge Function ko alag se compressed image ke taur par bheji jati hai aur 1.5 MB tak limit hai. Provider requests 15 seconds ke baad timeout ho jati hain. Timeout, invalid signature, purana challenge, missing request ID, ghalat subject, failed liveness, ya kam confidence ko kamyaab verification nahi maana jayega.

## Provider aur privacy ki sharaait

- Biometric templates provider ke paas protected aur tenant-safe storage mein rakhein.
- Subject IDs ko server se milne wale employee aur company identifiers ke saath bind karein.
- Verify action mein selfie ko `expected_subject_id` ke exact enrolled template ke saath compare karein; face detection, liveness alone, ya client ke employee ID ko identity match na samjhein.
- `face_match_verified` ko sirf successful 1:1 enrolled-template comparison ke baad `true` karein; is flag ko face detection, liveness, ya confidence score se infer na karein.
- Client se bheji gayi confidence, identity, liveness, ya verified values par bharosa na karein.
- Processing ke baad temporary selfies ko mehfooz tareeqe se delete karein, siwaye is surat ke ke alag se manzoor-shuda retention policy laagu ho.
- Signed URLs, image data, secrets, ya templates ko logs mein na likhein.
- Idempotent deletion/retry support karein; agar network timeout ke baad deletion ka natija wazeh na ho to dobara koshish mumkin honi chahiye.
- Production se pehle ghalat employee, ghalat subject, liveness failure, threshold boundary, replay/purana challenge, ghalat HMAC, timeout, provider outage, re-enrollment aur deletion test karein.
- Provider request IDs aur biometric ke baghair audit metadata ko sirf utni muddat rakhein jitni organization ki audit policy ke liye zaroori ho.

## Status aur deployment

Repository mein application-side adapter diya gaya hai, provider implementation nahi. Provider credentials shamil nahi hain aur kisi live provider ko call nahi ki gayi. Asal employees ke liye feature enable karne se pehle staging environment mein provider contract validate karein.
