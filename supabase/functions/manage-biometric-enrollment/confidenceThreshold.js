export function parseConfidenceThreshold(value) {
  const trimmed = typeof value === 'string' ? value.trim() : ''
  if (!trimmed) return 0.8

  const parsed = Number(trimmed)
  return Number.isFinite(parsed) ? parsed : 0.8
}
