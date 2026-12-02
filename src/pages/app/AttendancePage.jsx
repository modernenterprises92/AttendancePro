<section className="mt-6 rounded-xl border border-slate-800 bg-slate-900 p-5">
  <div className="flex flex-wrap items-center justify-between gap-2">
    <h2 className="text-xl font-semibold">Face enrollment &amp; selfie capture</h2>
    <span className="text-xs text-slate-400">
      Status: {faceEnrolled ? 'ENROLLED' : 'NOT_ENROLLED'}
      {biometricDeletionPending ? ' · DELETION_PENDING' : ''}
    </span>
  </div>

  {selfieProviderError && (
    <div
      role="alert"
      className="mt-3 rounded-lg border border-amber-700 bg-amber-950/40 p-3 text-xs text-amber-200"
    >
      {selfieProviderError}
    </div>
  )}

  {selfieCameraError && (
    <div
      role="alert"
      className="mt-3 rounded-lg border border-red-800 bg-red-950/40 p-3 text-xs text-red-200"
    >
      {selfieCameraError}
    </div>
  )}

  <div className="mt-4 space-y-2.5 text-sm text-slate-300">
    <label className="flex items-start gap-3">
      <input
        type="checkbox"
        checked={enrollmentConsent}
        onChange={(event) => setEnrollmentConsent(event.target.checked)}
        className="mt-1 rounded border-slate-700 bg-slate-950"
      />
      <span>
        I explicitly consent to face enrollment and biometric template handling with the configured provider.
      </span>
    </label>

    <label className="flex items-start gap-3">
      <input
        type="checkbox"
        checked={consent}
        onChange={(event) => setConsent(event.target.checked)}
        className="mt-1 rounded border-slate-700 bg-slate-950"
      />
      <span>
        I explicitly consent to capturing and verifying a fresh selfie for attendance check-in/check-out.
      </span>
    </label>
  </div>

  {selfieCameras.length > 1 && (
    <label className="mt-4 block text-sm">
      Camera device
      <select
        value={selectedSelfieCameraId}
        onChange={(event) => setSelectedSelfieCameraId(event.target.value)}
        className="mt-1 block w-full rounded-lg border border-slate-700 bg-slate-950 px-3 py-2.5 text-sm"
      >
        <option value="">Front camera (default)</option>
        {selfieCameras.map((cam, index) => (
          <option key={cam.deviceId || index} value={cam.deviceId}>
            {cam.label || `Camera ${index + 1}`}
          </option>
        ))}
      </select>
    </label>
  )}

  {selfieCameraOpen && (
    <div className="mt-4 space-y-3 rounded-xl border border-slate-800 bg-slate-950 p-3">
      <video
        ref={selfieVideoRef}
        autoPlay
        muted
        playsInline
        className="max-h-80 w-full rounded-lg bg-black object-contain"
      />
      <div className="flex flex-wrap gap-2.5">
        <button
          type="button"
          disabled={!selfieCameraReady || Boolean(busy)}
          onClick={takeSelfiePhoto}
          className="rounded-lg bg-cyan-500 px-4 py-2 text-sm font-semibold text-slate-950 disabled:cursor-not-allowed disabled:opacity-50"
        >
          {selfieCameraReady ? 'Take photo' : 'Starting camera...'}
        </button>
        <button
          type="button"
          disabled={Boolean(busy)}
          onClick={stopSelfieCamera}
          className="rounded-lg border border-slate-700 px-4 py-2 text-sm text-slate-200 hover:bg-slate-800 disabled:opacity-50"
        >
          Cancel camera
        </button>
      </div>
    </div>
  )}

  {selfiePreview && (
    <div className="mt-4 space-y-2">
      <img
        src={selfiePreview}
        alt="Captured selfie preview"
        className="h-48 w-full rounded-lg border border-slate-800 bg-slate-950 object-contain"
      />
      <div className="flex flex-wrap gap-2.5">
        <button
          type="button"
          disabled={Boolean(busy)}
          onClick={retakeSelfie}
          className="rounded-lg border border-slate-700 px-3 py-1.5 text-xs text-slate-200 hover:bg-slate-800 disabled:opacity-50"
        >
          Retake selfie
        </button>
      </div>
    </div>
  )}

  <div className="mt-4 flex flex-wrap gap-3">
    <button
      type="button"
      disabled={Boolean(busy)}
      onClick={() => {
        setSelfiePurpose('ENROLLMENT')
        captureSelfie('ENROLLMENT', false)
      }}
      className="rounded-lg border border-slate-700 px-4 py-2.5 text-sm font-medium text-slate-200 hover:bg-slate-800 disabled:cursor-not-allowed disabled:opacity-50"
    >
      Capture enrollment selfie
    </button>

    <button
      type="button"
      disabled={Boolean(busy)}
      onClick={() => {
        setSelfiePurpose('ATTENDANCE')
        captureSelfie('ATTENDANCE', false)
      }}
      className="rounded-lg bg-cyan-500 px-4 py-2.5 text-sm font-semibold text-slate-950 hover:bg-cyan-400 disabled:cursor-not-allowed disabled:opacity-50"
    >
      Capture attendance selfie
    </button>
  </div>

  <p className="mt-3 text-xs text-slate-500">
    Camera preview works on HTTPS or localhost with browser camera permission. Final face enrollment and attendance verification require a configured provider and active consent on the server[span_1](start_span)[span_1](end_span).
  </p>
</section>
