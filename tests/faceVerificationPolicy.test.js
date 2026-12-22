import test from 'node:test'
import assert from 'node:assert/strict'
import { evaluateFaceVerification } from '../supabase/functions/verify-attendance/verificationPolicy.js'

const expectedSubjectId = 'enrolled-subject-123'
const validPayload = {
  verified: true,
  face_match_verified: true,
  identity_verified: true,
  subject_id: expectedSubjectId,
  liveness_verified: true,
  confidence: 0.9,
  face_count: 1,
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
  const lowConfidence = evaluateFaceVerification({ ...validPayload, confidence: 0.79 }, expectedSubjectId, 0.8)
  assert.equal(noLiveness.verified, false)
  assert.match(noLiveness.failureReason, /Liveness/)
  assert.equal(lowConfidence.verified, false)
  assert.match(lowConfidence.failureReason, /below the required threshold/)
})

test('rejects zero or multiple detected faces', () => {
  const noFace = evaluateFaceVerification({ ...validPayload, face_count: 0 }, expectedSubjectId, 0.8)
  const multipleFaces = evaluateFaceVerification({ ...validPayload, face_count: 2 }, expectedSubjectId, 0.8)
  assert.equal(noFace.verified, false)
  assert.equal(noFace.failureReason, 'NO_FACE_DETECTED')
  assert.equal(multipleFaces.verified, false)
  assert.match(multipleFaces.failureReason, /exactly one face/)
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

test('rejects invalid provider status and threshold', () => {
  const badStatus = evaluateFaceVerification({ ...validPayload, provider_http_status: 500 }, expectedSubjectId, 0.8)
  const badThreshold = evaluateFaceVerification(validPayload, expectedSubjectId, 1.1)
  assert.equal(badStatus.verified, false)
  assert.match(badStatus.failureReason, /HTTP 2xx/)
  assert.equal(badThreshold.verified, false)
  assert.match(badThreshold.failureReason, /threshold is invalid/)
})
