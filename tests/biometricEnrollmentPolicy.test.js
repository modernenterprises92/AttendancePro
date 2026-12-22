import test from 'node:test'
import assert from 'node:assert/strict'
import { evaluateEnrollmentEvidence } from '../supabase/functions/manage-biometric-enrollment/enrollmentPolicy.js'

const minimumConfidence = 0.8
const validPayload = {
  provider_http_status: 200,
  enrolled: true,
  subject_id: 'employee-subject-123',
  liveness_verified: true,
  confidence: 0.96,
}

test('accepts the previous provider contract when face_count is omitted', () => {
  const result = evaluateEnrollmentEvidence(validPayload, minimumConfidence)
  assert.equal(result.valid, true)
  assert.equal(result.subjectId, validPayload.subject_id)
})

test('keeps liveness and confidence requirements for normal selfie enrollment', () => {
  const noLiveness = evaluateEnrollmentEvidence({
    ...validPayload,
    liveness_verified: false,
  }, minimumConfidence)
  const lowConfidence = evaluateEnrollmentEvidence({
    ...validPayload,
    confidence: 0.79,
  }, minimumConfidence)

  assert.equal(noLiveness.rejectionCode, 'FACE_LIVENESS_FAILED')
  assert.equal(lowConfidence.rejectionCode, 'FACE_LOW_CONFIDENCE')
})

test('rejects reported no-face, multiple-face, or malformed face counts', () => {
  assert.equal(evaluateEnrollmentEvidence({
    ...validPayload,
    face_count: 0,
  }, minimumConfidence).rejectionCode, 'FACE_NO_FACE')
  assert.equal(evaluateEnrollmentEvidence({
    ...validPayload,
    face_count: 2,
  }, minimumConfidence).rejectionCode, 'FACE_MULTIPLE_FACES')
  assert.equal(evaluateEnrollmentEvidence({
    ...validPayload,
    face_count: '1',
  }, minimumConfidence).rejectionCode, 'FACE_INVALID_EVIDENCE')
})
