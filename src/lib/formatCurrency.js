export function formatMinor(amount) {
  const minorAmount = Number(amount ?? 0)
  const safeAmount = Number.isFinite(minorAmount) ? minorAmount : 0
  const formattedAmount = new Intl.NumberFormat('en-IN', {
    minimumFractionDigits: 2,
    maximumFractionDigits: 2,
  }).format(safeAmount / 100)
  return `₹${formattedAmount}`
}

export function formatMinorForPdf(amount) {
  const formattedAmount = new Intl.NumberFormat('en-IN', {
    minimumFractionDigits: 2,
    maximumFractionDigits: 2,
  }).format((amount || 0) / 100)
  return `INR ${formattedAmount}`
}
