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
}

test('accepts a live face only when it matches the enrolled subject above threshold', () => {
  const result = evaluateFaceVerification(validPayload, expectedSubjectId, 0.8)

  assert.equal(result.verified, true)
  assert.equal(result.failureReason, undefined)
})

test('rejects a face when the provider does not explicitly confirm an enrolled-template match', () => {
  const result = evaluateFaceVerification(
    { ...validPayload, face_match_verified: false },
    expectedSubjectId,
    0.8,
  )

  assert.equal(result.verified, false)
  assert.match(result.failureReason, /enrolled face template/)
})

test('rejects a provider match for a different subject', () => {
  const result = evaluateFaceVerification(
    { ...validPayload, subject_id: 'different-subject' },
    expectedSubjectId,
    0.8,
  )

  assert.equal(result.verified, false)
  assert.match(result.failureReason, /different enrolled face template/)
})

test('rejects provider subject identifiers longer than the enrollment limit', () => {
  const result = evaluateFaceVerification(
    { ...validPayload, subject_id: 'x'.repeat(256) },
    expectedSubjectId,
    0.8,
  )

  assert.equal(result.verified, false)
  assert.equal(result.subjectId, null)
})

test('rejects missing liveness and confidence below threshold', () => {
  const noLiveness = evaluateFaceVerification(
    { ...validPayload, liveness_verified: false },
    expectedSubjectId,
    0.8,
  )
  const lowConfidence = evaluateFaceVerification(
    { ...validPayload, confidence: 0.79 },
    expectedSubjectId,
    0.8,
  )

  assert.equal(noLiveness.verified, false)
  assert.match(noLiveness.failureReason, /Liveness/)
  assert.equal(lowConfidence.verified, false)
  assert.match(lowConfidence.failureReason, /below the required threshold/)
})
