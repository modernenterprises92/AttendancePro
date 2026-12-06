export default function CenteredMessageDialog({ message, title, variant = 'error', onClose }) {
  if (!message) return null

  const isError = variant === 'error'
  return (
    <div className="fixed inset-0 z-[70] flex items-center justify-center bg-black/70 p-4">
      <section
        role={isError ? 'alertdialog' : 'dialog'}
        aria-modal="true"
        aria-labelledby="centered-message-title"
        aria-describedby="centered-message-content"
        aria-live={isError ? 'assertive' : 'polite'}
        className={`w-full max-w-md rounded-xl border bg-slate-900 p-5 shadow-2xl ${isError ? 'border-red-800' : 'border-emerald-800'}`}
      >
        <h2 id="centered-message-title" className={`text-lg font-semibold ${isError ? 'text-red-300' : 'text-emerald-300'}`}>
          {title || (isError ? 'Error' : 'Notice')}
        </h2>
        <p id="centered-message-content" className="mt-3 break-words text-sm text-slate-200">{message}</p>
        <button
          type="button"
          autoFocus
          onClick={onClose}
          className={`mt-5 rounded-lg px-4 py-2 text-sm font-semibold text-white ${isError ? 'bg-red-700 hover:bg-red-600' : 'bg-emerald-700 hover:bg-emerald-600'}`}
        >
          OK
        </button>
      </section>
    </div>
  )
}
