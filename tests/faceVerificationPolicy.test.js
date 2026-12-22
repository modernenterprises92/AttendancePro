import test from 'node:test'
import assert from 'node:assert/strict'
import { evaluateFaceVerification } from '../supabase/functions/verify-attendance/verificationPolicy.js'
import { evaluateFaceVerification as evaluateWebQrFaceVerification } from '../supabase/functions/web-qr-punch/verificationPolicy.js'
import { parseConfidenceThreshold } from '../supabase/functions/manage-biometric-enrollment/confidenceThreshold.js'

const expectedSubjectId = 'enrolled-subject-123'
const validPayload = {
  verified: true,
  face_match_verified: true,
  identity_verified: true,
  subject_id: expectedSubjectId,
  liveness_verified: true,
  confidence: 0.9,
  face_count: 1,
  provider_http_status: 200,
  enrolled: true,
}

test('accepts a live face that matches the enrolled subject above threshold', () => {
  const result = evaluateFaceVerification(validPayload, expectedSubjectId, 0.8)
  assert.equal(result.verified, true)
  assert.equal(result.failureReason, undefined)
})

test('rejects a face without explicit enrolled-template match', () => {
  const result = evaluateFaceVerification({ ...validPayload, face_match_verified: false }, expectedSubjectId, 0.8)
  assert.equal(result.verified, false)
  assert.match(result.failureReason, /enrolled face template/)
})

test('rejects an explicit no-match and photo or replay presentation', () => {
  const explicitNoMatch = evaluateFaceVerification({ ...validPayload, matched: false }, expectedSubjectId, 0.8)
  const spoof = evaluateFaceVerification({ ...validPayload, wall_photo_detected: true }, expectedSubjectId, 0.8)
  assert.equal(explicitNoMatch.verified, false)
  assert.equal(explicitNoMatch.failureCode, 'FACE_MATCH_FAILED')
  assert.equal(spoof.verified, false)
  assert.equal(spoof.failureCode, 'FACE_SPOOF_DETECTED')
})

test('rejects a match for a different subject', () => {
  const result = evaluateFaceVerification({ ...validPayload, subject_id: 'different-subject' }, expectedSubjectId, 0.8)
  assert.equal(result.verified, false)
  assert.match(result.failureReason, /different enrolled face template/)
})

test('rejects subject identifiers longer than the enrollment limit', () => {
  const result = evaluateFaceVerification({ ...validPayload, subject_id: 'x'.repeat(256) }, expectedSubjectId, 0.8)
  assert.equal(result.verified, false)
  assert.equal(result.subjectId, null)
})

test('rejects missing liveness and confidence below threshold', () => {
  const noLiveness = evaluateFaceVerification({ ...validPayload, liveness_verified: false }, expectedSubjectId, 0.8)
  const missingLiveness = evaluateFaceVerification({ ...validPayload, liveness_verified: undefined }, expectedSubjectId, 0.8)
  const lowConfidence = evaluateFaceVerification({ ...validPayload, confidence: 0.79 }, expectedSubjectId, 0.8)
  assert.equal(noLiveness.verified, false)
  assert.equal(missingLiveness.verified, false)
  assert.match(noLiveness.failureReason, /Liveness/)
  assert.equal(lowConfidence.verified, false)
  assert.match(lowConfidence.failureReason, /below the required threshold/)
})

test('rejects zero or multiple detected faces', () => {
  const noFace = evaluateFaceVerification({ ...validPayload, face_count: 0 }, expectedSubjectId, 0.8)
  const negativeFaceCount = evaluateFaceVerification({ ...validPayload, face_count: -1 }, expectedSubjectId, 0.8)
  const multipleFaces = evaluateFaceVerification({ ...validPayload, face_count: 2 }, expectedSubjectId, 0.8)
  assert.equal(noFace.verified, false)
  assert.equal(noFace.failureReason, 'NO_FACE_DETECTED')
  assert.equal(negativeFaceCount.verified, false)
  assert.equal(multipleFaces.verified, false)
  assert.match(multipleFaces.failureReason, /exactly one face/)
})

test('allows an unavailable face count only with signed 2xx enrollment, liveness, quality, and normalized confidence evidence', () => {
  const fallbackPayload = {
    ...validPayload,
    face_count: null,
    provider_http_status: 200,
    enrollment_confirmed: true,
    normalized_confidence: 0.9,
  }
  assert.equal(evaluateFaceVerification(fallbackPayload, expectedSubjectId, 0.8).verified, true)
  assert.equal(evaluateFaceVerification({
    ...fallbackPayload,
    provider_http_status: 500,
  }, expectedSubjectId, 0.8).verified, false)
  assert.equal(evaluateFaceVerification({
    ...fallbackPayload,
    enrollment_confirmed: false,
    enrolled: false,
  }, expectedSubjectId, 0.8).verified, false)
  assert.equal(evaluateFaceVerification({
    ...fallbackPayload,
    low_quality: true,
  }, expectedSubjectId, 0.8).failureCode, 'FACE_LOW_QUALITY')
  assert.equal(evaluateFaceVerification({
    ...fallbackPayload,
    normalized_confidence: 0.79,
  }, expectedSubjectId, 0.8).failureCode, 'FACE_LOW_CONFIDENCE')
  assert.equal(evaluateFaceVerification({
    ...fallbackPayload,
    normalized_confidence: 96,
  }, expectedSubjectId, 0.8).verified, true)
  assert.equal(evaluateFaceVerification({
    ...fallbackPayload,
    normalized_confidence: undefined,
  }, expectedSubjectId, 0.8).verified, false)
  assert.equal(evaluateFaceVerification({
    ...fallbackPayload,
    face_count: undefined,
  }, expectedSubjectId, 0.8).verified, false)
})

test('requires enrollment and successful provider status even when exactly one face is counted', () => {
  assert.equal(evaluateFaceVerification({
    ...validPayload,
    enrolled: false,
    enrollment_confirmed: false,
  }, expectedSubjectId, 0.8).failureCode, 'FACE_ENROLLMENT_UNCONFIRMED')
  assert.equal(evaluateFaceVerification({
    ...validPayload,
    provider_http_status: undefined,
  }, expectedSubjectId, 0.8).failureCode, 'FACE_PROVIDER_STATUS_INVALID')
})

test('rejects low similarity even when confidence is above threshold', () => {
  const result = evaluateFaceVerification({
    ...validPayload,
    confidence: 95,
    similarity: 40,
  }, expectedSubjectId, 0.8)
  assert.equal(result.verified, false)
  assert.match(result.failureReason, /below the required threshold/)
})

test('normalizes 0-to-100 confidence values to the configured 0-to-1 scale', () => {
  const explicitCount = evaluateFaceVerification({
    ...validPayload,
    confidence: 96,
  }, expectedSubjectId, 0.8)
  const missingCount = evaluateFaceVerification({
    ...validPayload,
    face_count: null,
    normalized_confidence: 96,
    enrollment_confirmed: true,
  }, expectedSubjectId, 0.8)
  assert.equal(explicitCount.verified, true)
  assert.equal(explicitCount.confidence, 0.96)
  assert.equal(missingCount.verified, true)
  assert.equal(missingCount.normalizedConfidence, 0.96)
})

test('uses the fail-closed default confidence threshold for missing or NaN configuration', () => {
  assert.equal(parseConfidenceThreshold(undefined), 0.8)
  assert.equal(parseConfidenceThreshold(''), 0.8)
  assert.equal(parseConfidenceThreshold('NaN'), 0.8)
  assert.equal(parseConfidenceThreshold('0.75'), 0.75)
})

test('rejects invalid provider status and threshold', () => {
  const badStatus = evaluateFaceVerification({ ...validPayload, provider_http_status: 500 }, expectedSubjectId, 0.8)
  const badThreshold = evaluateFaceVerification(validPayload, expectedSubjectId, 1.1)
  assert.equal(badStatus.verified, false)
  assert.match(badStatus.failureReason, /HTTP 2xx/)
  assert.equal(badThreshold.verified, false)
  assert.match(badThreshold.failureReason, /threshold is invalid/)
})

test('keeps zero-login and authenticated face verification policies aligned', () => {
  const payloads = [
    validPayload,
    { ...validPayload, face_count: 0 },
    { ...validPayload, face_count: null, normalized_confidence: 0.9, enrollment_confirmed: true },
    { ...validPayload, face_count: null, normalized_confidence: 0.9, enrollment_confirmed: true, data: { face_count: 0 } },
    { ...validPayload, provider_http_status: 503 },
  ]
  for (const payload of payloads) {
    assert.deepEqual(
      evaluateWebQrFaceVerification(payload, expectedSubjectId, 0.8),
      evaluateFaceVerification(payload, expectedSubjectId, 0.8),
    )
  }
})
