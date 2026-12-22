export function evaluateFaceVerification(payload, expectedSubjectId, minimumConfidence) {
  const faceMatchVerified = payload?.face_match_verified === true
  const identityVerified = payload?.identity_verified === true && faceMatchVerified
  const explicitNoMatch = payload?.matched === false || payload?.match === false
  const matched = !explicitNoMatch && (
    payload?.matched === true
    || payload?.match === true
    || faceMatchVerified
  )
  const spoofDetected = payload?.spoof_detected === true
    || payload?.presentation_attack_detected === true
    || payload?.wall_photo_detected === true
    || payload?.printed_photo_detected === true
    || payload?.screen_replay_detected === true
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
      ? faceCountValue
      : typeof faceCountValue === 'string' && /^\d+$/.test(faceCountValue.trim())
        ? Number(faceCountValue)
        : null
  const faceCountMissing = faceCountValue === undefined || faceCountValue === null
  const faceCountInvalid = !faceCountMissing && faceCount === null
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
  const normalizedConfidence = normalizeMetric(
    payload?.normalized_confidence
    ?? dataPayload.normalized_confidence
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
  const enrollmentConfirmed = payload?.enrolled === true || payload?.enrollment_confirmed === true
  const faceCountFallbackAllowed = faceCountMissing
    && providerStatusOk
    && enrollmentConfirmed
    && livenessVerified
    && !spoofDetected
    && payload?.low_quality !== true
    && normalizedConfidence !== null
    && thresholdValid
    && normalizedConfidence >= minimumConfidence
  const verified = thresholdValid
    && enrolledTemplatePresent
    && providerStatusAcceptable
    && !spoofDetected
    && payload?.low_quality !== true
    && payload?.verified === true
    && matched
    && faceMatchVerified
    && identityVerified
    && !faceCountInvalid
    && (faceCountMissing ? faceCountFallbackAllowed : faceCount === 1)
    && subjectId === normalizedExpectedSubjectId
    && livenessVerified
    && confidence !== null
    && scoreValid
    && effectiveScore >= minimumConfidence
    && confidence >= minimumConfidence

  let failureReason
  let failureCode
  if (!verified) {
    if (!enrolledTemplatePresent) {
      failureCode = 'FACE_ENROLLMENT_REQUIRED'
      failureReason = 'Active enrolled face template is required'
    } else if (faceCount === 0 || (faceCount !== null && faceCount < 0)) {
      failureCode = 'FACE_NO_FACE'
      failureReason = 'NO_FACE_DETECTED'
    } else if (faceCountInvalid) {
      failureCode = 'FACE_INVALID_EVIDENCE'
      failureReason = 'Provider returned an invalid face count'
    } else if (faceCount !== null && faceCount !== 1) {
      failureCode = 'FACE_MULTIPLE_FACES'
      failureReason = 'Ambiguous image: exactly one face is required'
    } else if (spoofDetected) {
      failureCode = 'FACE_SPOOF_DETECTED'
      failureReason = 'Provider detected a photo or replay presentation'
    } else if (payload?.low_quality === true) {
      failureCode = 'FACE_LOW_QUALITY'
      failureReason = 'Provider rejected the image quality'
    } else if (!thresholdValid) {
      failureCode = 'FACE_INVALID_THRESHOLD'
      failureReason = 'Face verification threshold is invalid'
    } else if (faceCountMissing && !providerStatusOk) {
      failureCode = 'FACE_PROVIDER_STATUS_INVALID'
      failureReason = 'Face provider did not return a successful HTTP 2xx response'
    } else if (faceCountMissing && !enrollmentConfirmed) {
      failureCode = 'FACE_ENROLLMENT_UNCONFIRMED'
      failureReason = 'Provider did not confirm the enrolled face template'
    } else if (!faceMatchVerified || !matched) {
      failureCode = 'FACE_MATCH_FAILED'
      failureReason = 'Provider did not confirm a match against the enrolled face template'
    } else if (!identityVerified) {
      failureCode = 'FACE_IDENTITY_FAILED'
      failureReason = 'Provider did not verify the enrolled identity'
    } else if (subjectId !== normalizedExpectedSubjectId) {
      failureCode = 'FACE_WRONG_SUBJECT'
      failureReason = 'Provider returned a different enrolled face template'
    } else if (!livenessVerified) {
      failureCode = 'FACE_LIVENESS_FAILED'
      failureReason = 'Liveness check failed'
    } else if (confidence === null) {
      failureCode = 'FACE_INVALID_CONFIDENCE'
      failureReason = 'Provider returned an invalid confidence score'
    } else if (faceCountMissing && (
      normalizedConfidence === null || normalizedConfidence < minimumConfidence
    )) {
      failureCode = 'FACE_LOW_CONFIDENCE'
      failureReason = 'Face match score was below the required threshold'
    } else if (!providerStatusAcceptable) {
      failureCode = 'FACE_PROVIDER_STATUS_INVALID'
      failureReason = 'Face provider did not return a successful HTTP 2xx response'
    } else if (!scoreValid) {
      failureCode = 'FACE_INVALID_SCORE'
      failureReason = 'Provider returned an invalid match score'
    } else if (confidence < minimumConfidence || effectiveScore < minimumConfidence) {
      failureCode = 'FACE_LOW_CONFIDENCE'
      failureReason = 'Face match score was below the required threshold'
    } else {
      failureCode = 'FACE_MATCH_FAILED'
      failureReason = 'Provider did not confirm the face match'
    }
  }

  return {
    faceMatchVerified,
    matched,
    faceCount,
    normalizedConfidence,
    score: effectiveScore,
    rawScore,
    distance,
    identityVerified,
    subjectId,
    livenessVerified,
    confidence,
    verified,
    failureReason,
    failureCode,
  }
}