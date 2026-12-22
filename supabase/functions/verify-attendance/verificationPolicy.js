export function evaluateFaceVerification(payload, expectedSubjectId, minimumConfidence) {
  const faceMatchVerified = payload?.face_match_verified === true
  const identityVerified = payload?.identity_verified === true && faceMatchVerified
  const matched = payload?.matched === true
    || payload?.match === true
    || faceMatchVerified
  const dataPayload = payload?.data && typeof payload.data === 'object' && !Array.isArray(payload.data) ? payload.data : {}
  const resultPayload = payload?.result && typeof payload.result === 'object' && !Array.isArray(payload.result) ? payload.result : {}
  const detections = [payload?.detections, dataPayload.detections, resultPayload.detections].find((value) => Array.isArray(value))
  const faceCountValue = payload?.face_count
    ?? payload?.faceCount
    ?? payload?.detected_faces
    ?? payload?.faces_detected
    ?? payload?.faces_count
    ?? (Array.isArray(payload?.faces) ? payload.faces.length : undefined)
    ?? dataPayload.face_count
    ?? dataPayload.faceCount
    ?? dataPayload.faces_detected
    ?? resultPayload.face_count
    ?? resultPayload.faceCount
    ?? resultPayload.faces_detected
    ?? (Array.isArray(detections) ? detections.length : undefined)
  const faceCount = typeof faceCountValue === 'number'
    && Number.isInteger(faceCountValue)
    && faceCountValue >= 0
      ? faceCountValue
      : typeof faceCountValue === 'string' && /^\d+$/.test(faceCountValue.trim())
        ? Number(faceCountValue)
        : null
  const oneFacePresent = faceCount === 1
  const subjectId = typeof payload?.subject_id === 'string'
    && payload.subject_id.trim().length > 0
    && payload.subject_id.trim().length <= 255
      ? payload.subject_id.trim()
      : null
  const livenessVerified = payload?.liveness_verified === true
  const normalizeMetric = (value) => {
    if (typeof value !== 'number' || !Number.isFinite(value) || value < 0) return null
    if (value <= 1) return value
    if (value <= 100) return value / 100
    return null
  }
  const confidence = normalizeMetric(
    payload?.normalized_confidence
    ?? payload?.confidence
    ?? dataPayload.normalized_confidence
    ?? dataPayload.confidence
  )
  const rawScore = typeof payload?.score === 'number' && Number.isFinite(payload.score)
    ? payload.score
    : typeof payload?.similarity === 'number' && Number.isFinite(payload.similarity)
      ? payload.similarity
      : null
  const score = normalizeMetric(rawScore)
  const effectiveScore = score ?? confidence
  const distance = typeof payload?.distance === 'number'
    && Number.isFinite(payload.distance)
    && payload.distance >= 0
      ? payload.distance
      : null
  const providerStatus = typeof payload?.provider_http_status === 'number'
    && Number.isInteger(payload.provider_http_status)
    ? payload.provider_http_status
    : null
  const providerStatusOk = providerStatus !== null
    && providerStatus >= 200
    && providerStatus <= 299
  const providerStatusAcceptable = providerStatus === null || providerStatusOk
  const scoreValid = effectiveScore !== null
  const thresholdValid = typeof minimumConfidence === 'number'
    && Number.isFinite(minimumConfidence)
    && minimumConfidence >= 0
    && minimumConfidence <= 1
  const normalizedExpectedSubjectId = typeof expectedSubjectId === 'string'
    ? expectedSubjectId.trim()
    : ''
  const enrolledTemplatePresent = normalizedExpectedSubjectId.length > 0
    && normalizedExpectedSubjectId.length <= 255
  const verified = thresholdValid
    && enrolledTemplatePresent
    && providerStatusAcceptable
    && payload?.verified === true
    && matched
    && faceMatchVerified
    && identityVerified
    && (faceCount === null || oneFacePresent)
    && subjectId === normalizedExpectedSubjectId
    && livenessVerified
    && confidence !== null
    && scoreValid
    && effectiveScore >= minimumConfidence
    && confidence >= minimumConfidence

  let failureReason
  if (!verified) {
    if (!enrolledTemplatePresent) failureReason = 'Active enrolled face template is required'
    else if (!providerStatusAcceptable) failureReason = 'Face provider did not return a successful HTTP 2xx response'
    else if (faceCount === 0) failureReason = 'NO_FACE_DETECTED'
    else if (faceCount !== null && faceCount !== 1) failureReason = 'Ambiguous image: exactly one face is required'
    else if (!faceMatchVerified) failureReason = 'Provider did not confirm a match against the enrolled face template'
    else if (!matched) failureReason = 'Provider returned a missing or ambiguous face match'
    else if (!identityVerified) failureReason = 'Provider did not verify the enrolled identity'
    else if (subjectId !== normalizedExpectedSubjectId) failureReason = 'Provider returned a different enrolled face template'
    else if (!livenessVerified) failureReason = 'Liveness check failed'
    else if (confidence === null) failureReason = 'Provider returned an invalid confidence score'
    else if (!thresholdValid) failureReason = 'Face verification threshold is invalid'
    else if (!scoreValid) failureReason = 'Provider returned an invalid match score'
    else if (confidence < minimumConfidence || effectiveScore < minimumConfidence) failureReason = 'Face match score was below the required threshold'
    else failureReason = 'Provider did not confirm the face match'
  }

  return {
    faceMatchVerified,
    matched,
    faceCount,
    score: effectiveScore,
    rawScore,
    distance,
    identityVerified,
    subjectId,
    livenessVerified,
    confidence,
    verified,
    failureReason,
  }
}