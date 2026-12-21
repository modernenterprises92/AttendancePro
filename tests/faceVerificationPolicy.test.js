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
  face_count: 1,
  matched: true,
  score: 0.96,
  confidence: 0.96,
  provider_http_status: 200,
}

test('accepts exactly one live face matching the enrolled subject', () => {
  const result = evaluateFaceVerification(validPayload, expectedSubjectId, 0.8)
  assert.equal(result.verified, true)
  assert.equal(result.failureReason, undefined)
})

test('rejects wall, chai, objects, and blank images with NO_FACE_DETECTED', () => {
  for (const faceCount of [null, 0]) {
    const result = evaluateFaceVerification(
      { ...validPayload, face_count: faceCount },
      expectedSubjectId,
      0.8,
    )
    assert.equal(result.verified, false)
    assert.equal(result.failureReason, 'NO_FACE_DETECTED')
  }
})

test('rejects multiple faces', () => {
  const result = evaluateFaceVerification(
    { ...validPayload, face_count: 2 },
    expectedSubjectId,
    0.8,
  )
  assert.equal(result.verified, false)
  assert.match(result.failureReason, /exactly one face/)
})

test('accepts one face from supported face-count aliases', () => {
  for (const patch of [
    { face_count: undefined, detected_faces: 1 },
    { face_count: undefined, faces_count: '1' },
    { face_count: undefined, faces: [{ box: [1, 2, 3, 4] }] },
    { face_count: undefined, faceCount: 1 },
    { face_count: undefined, faces_detected: 1 },
    { face_count: undefined, detections: [{}] },
    { face_count: undefined, data: { face_count: 1 } },
    { face_count: undefined, result: { face_count: '1' } },
  ]) {
    const result = evaluateFaceVerification(
      { ...validPayload, ...patch },
      expectedSubjectId,
      0.8,
    )
    assert.equal(result.verified, true)
  }
})

test('rejects a missing face-count field instead of inferring success', () => {
  const result = evaluateFaceVerification(
    { ...validPayload, face_count: undefined, detected_faces: undefined, faces_count: undefined, faces: undefined },
    expectedSubjectId,
    0.8,
  )
  assert.equal(result.verified, false)
  assert.match(result.failureReason, /NO_FACE_DETECTED|Ambiguous/)
})

test('rejects missing or ambiguous match fields', () => {
  for (const patch of [
    { matched: null, face_match_verified: false },
    { face_match_verified: false },
    { identity_verified: false },
  ]) {
    const result = evaluateFaceVerification(
      { ...validPayload, ...patch },
      expectedSubjectId,
      0.8,
    )
    assert.equal(result.verified, false)
  }
})

test('rejects wrong enrolled subjects', () => {
  const result = evaluateFaceVerification(
    { ...validPayload, subject_id: 'different-subject' },
    expectedSubjectId,
    0.8,
  )
  assert.equal(result.verified, false)
  assert.match(result.failureReason, /different enrolled face template/)
})

test('rejects unenrolled employees', () => {
  for (const expectedSubjectId of [null, '', '   ']) {
    const result = evaluateFaceVerification(validPayload, expectedSubjectId, 0.8)
    assert.equal(result.verified, false)
    assert.match(result.failureReason, /enrolled face template/)
  }
})

test('rejects liveness failures and low confidence or score', () => {
  const noLiveness = evaluateFaceVerification(
    { ...validPayload, liveness_verified: false },
    expectedSubjectId,
    0.8,
  )
  assert.equal(noLiveness.verified, false)
  assert.match(noLiveness.failureReason, /Liveness/)

  const lowConfidence = evaluateFaceVerification(
    { ...validPayload, confidence: 0.79, score: 0.79 },
    expectedSubjectId,
    0.8,
  )
  assert.equal(lowConfidence.verified, false)
  assert.match(lowConfidence.failureReason, /below the required threshold/)
})

test('rejects non-2xx provider status', () => {
  const result = evaluateFaceVerification(
    { ...validPayload, provider_http_status: 503 },
    expectedSubjectId,
    0.8,
  )
  assert.equal(result.verified, false)
  assert.match(result.failureReason, /2xx/)
})

test('normalizes percentage scores and accepts similarity aliases', () => {
  const percent = evaluateFaceVerification(
    { ...validPayload, confidence: 96, score: 96, similarity: 96 },
    expectedSubjectId,
    0.8,
  )
  assert.equal(percent.verified, true)
  assert.equal(percent.confidence, 0.96)
  assert.equal(percent.score, 0.96)

  const matchAlias = evaluateFaceVerification(
    { ...validPayload, matched: undefined, match: true, face_match_verified: true },
    expectedSubjectId,
    0.8,
  )
  assert.equal(matchAlias.verified, true)
})

test('does not invent a score from distance alone', () => {
  const result = evaluateFaceVerification(
    { ...validPayload, confidence: undefined, score: undefined, similarity: undefined, distance: 0.12 },
    expectedSubjectId,
    0.8,
  )
  assert.equal(result.verified, false)
  assert.match(result.failureReason, /invalid confidence|invalid match score/)
})
