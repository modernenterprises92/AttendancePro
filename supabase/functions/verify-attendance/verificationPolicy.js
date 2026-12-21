export function evaluateFaceVerification(payload, expectedSubjectId, minimumConfidence) {
  const faceMatchVerified = payload?.face_match_verified === true
  const identityVerified = payload?.identity_verified === true && faceMatchVerified
  const matched = typeof payload?.matched === 'boolean'
    ? payload.matched
    : faceMatchVerified
  const subjectId = typeof payload?.subject_id === 'string'
    && payload.subject_id.trim().length > 0
    && payload.subject_id.trim().length <= 255
      ? payload.subject_id.trim()
      : null
  const livenessVerified = payload?.liveness_verified === true
  const confidence = typeof payload?.confidence === 'number'
    && Number.isFinite(payload.confidence)
    && payload.confidence >= 0
    && payload.confidence <= 1
      ? payload.confidence
      : null
  const score = typeof payload?.score === 'number'
    && Number.isFinite(payload.score)
      ? payload.score
      : confidence
  const thresholdValid = typeof minimumConfidence === 'number'
    && Number.isFinite(minimumConfidence)
    && minimumConfidence >= 0
    && minimumConfidence <= 1
  const verified = thresholdValid
    && payload?.verified === true
    && faceMatchVerified
    && identityVerified
    && subjectId === expectedSubjectId
    && livenessVerified
    && confidence !== null
    && confidence >= minimumConfidence

  let failureReason
  if (!verified) {
    if (!faceMatchVerified) failureReason = 'Provider did not confirm a match against the enrolled face template'
    else if (!identityVerified) failureReason = 'Provider did not verify the enrolled identity'
    else if (subjectId !== expectedSubjectId) failureReason = 'Provider returned a different enrolled face template'
    else if (!livenessVerified) failureReason = 'Liveness check failed'
    else if (confidence === null) failureReason = 'Provider returned an invalid confidence score'
    else if (!thresholdValid) failureReason = 'Face verification threshold is invalid'
    else if (confidence < minimumConfidence) failureReason = 'Face match score was below the required threshold'
    else failureReason = 'Provider did not confirm the face match'
  }

  return {
    faceMatchVerified,
    matched,
    score,
    identityVerified,
    subjectId,
    livenessVerified,
    confidence,
    verified,
    failureReason,
  }
}
