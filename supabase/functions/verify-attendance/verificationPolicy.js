export function evaluateFaceVerification(payload, expectedSubjectId, minimumConfidence) {
  const faceMatchVerified = payload.face_match_verified === true
  const identityVerified = payload.identity_verified === true && faceMatchVerified
  const subjectId = typeof payload.subject_id === 'string'
    && payload.subject_id.trim()
    && payload.subject_id.trim().length <= 255
    ? payload.subject_id.trim()
    : null
  const livenessVerified = payload.liveness_verified === true
  const confidence = typeof payload.confidence === 'number'
    && Number.isFinite(payload.confidence)
    && payload.confidence >= 0
    && payload.confidence <= 1
    ? payload.confidence
    : null
  const verified = payload.verified === true
    && faceMatchVerified
    && identityVerified
    && subjectId === expectedSubjectId
    && livenessVerified
    && confidence !== null
    && confidence >= minimumConfidence
  const failureReason = verified
    ? undefined
    : !faceMatchVerified
      ? 'Provider did not confirm a match against the enrolled face template'
      : !identityVerified
        ? 'Provider did not verify the enrolled identity'
        : subjectId !== expectedSubjectId
          ? 'Provider returned a different enrolled face template'
          : !livenessVerified
            ? 'Liveness check failed'
            : confidence === null
              ? 'Provider returned an invalid confidence score'
              : confidence < minimumConfidence
                ? 'Face match score was below the required threshold'
                : 'Provider did not confirm the face match'

  return {
    faceMatchVerified,
    identityVerified,
    subjectId,
    livenessVerified,
    confidence,
    verified,
    failureReason,
  }
}
