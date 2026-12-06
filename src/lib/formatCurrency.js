export function formatMinor(amount) {
  return new Intl.NumberFormat('en-IN', {
    style: 'currency',
    currency: 'INR',
  }).format((amount || 0) / 100)
}

export function formatMinorForPdf(amount) {
  const formattedAmount = new Intl.NumberFormat('en-IN', {
    minimumFractionDigits: 2,
    maximumFractionDigits: 2,
  }).format((amount || 0) / 100)
  return `INR ${formattedAmount}`
}
