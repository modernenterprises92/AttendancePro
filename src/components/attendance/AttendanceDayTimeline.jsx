import {
  formatAttendanceDuration,
  formatAttendanceTime,
  getNetWorkedMinutes,
} from '../../lib/attendanceTimeline'

function formatCoordinates(latitude, longitude) {
  return latitude == null || longitude == null
    ? null
    : `${Number(latitude).toFixed(5)}, ${Number(longitude).toFixed(5)}`
}

export default function AttendanceDayTimeline({
  record,
  breaks = [],
  siteVisits = [],
  timeZone = 'Asia/Kolkata',
  title = "Today's attendance timeline",
}) {
  const netWorkedMinutes = getNetWorkedMinutes(record, breaks)
  const items = [
    ...breaks.map((attendanceBreak) => ({
      id: `break-${attendanceBreak.id}`,
      kind: 'Break',
      startedAt: attendanceBreak.started_at,
      endedAt: attendanceBreak.ended_at,
      detail: `${formatAttendanceTime(attendanceBreak.started_at, timeZone)} – ${formatAttendanceTime(attendanceBreak.ended_at, timeZone)}`,
    })),
    ...siteVisits.map((visit) => ({
      id: `site-${visit.id}`,
      kind: 'Site visit',
      startedAt: visit.check_in_at,
      endedAt: visit.check_out_at,
      visit,
      detail: `${formatAttendanceTime(visit.check_in_at, timeZone)} – ${formatAttendanceTime(visit.check_out_at, timeZone)}`,
    })),
  ].sort((left, right) => new Date(left.startedAt) - new Date(right.startedAt))

  return (
    <section className="mt-4 rounded-lg border border-slate-800 bg-slate-950 p-3" aria-label={title}>
      <h3 className="text-sm font-semibold text-slate-200">{title}</h3>
      <dl className="mt-3 grid grid-cols-2 gap-2 text-xs sm:grid-cols-4">
        <div>
          <dt className="text-slate-400">First check-in</dt>
          <dd className="mt-1 font-medium">{formatAttendanceTime(record?.check_in_at, timeZone)}</dd>
        </div>
        <div>
          <dt className="text-slate-400">Last check-out</dt>
          <dd className="mt-1 font-medium">{formatAttendanceTime(record?.check_out_at, timeZone)}</dd>
        </div>
        <div>
          <dt className="text-slate-400">Net worked</dt>
          <dd className="mt-1 font-medium">{formatAttendanceDuration(netWorkedMinutes)}</dd>
        </div>
        <div>
          <dt className="text-slate-400">Breaks</dt>
          <dd className="mt-1 font-medium">{breaks.length}</dd>
        </div>
      </dl>

      {items.length ? (
        <ol className="mt-3 space-y-2 border-l border-slate-700 pl-3 text-xs">
          {items.map((item) => {
            const visit = item.visit
            const qrCoordinates = visit && formatCoordinates(visit.site_gps_lat, visit.site_gps_lng)
            const punchCoordinates = visit && formatCoordinates(visit.gps_lat, visit.gps_lng)
            const duration = visit?.duration_minutes
              ?? (visit?.check_in_at && visit?.check_out_at
                ? Math.max(0, Math.floor((new Date(visit.check_out_at) - new Date(visit.check_in_at)) / 60_000))
                : null)

            return (
              <li key={item.id} className="relative min-w-0">
                <span className="absolute -left-[1.05rem] top-1 h-2 w-2 rounded-full bg-cyan-400" />
                <p className="font-medium text-slate-200">
                  {item.kind}{visit?.site_name ? ` · ${visit.site_name}` : ''} · {item.detail}
                  {visit && !visit.check_out_at ? ' · Open' : ''}
                </p>
                {visit && (
                  <div className="mt-1 space-y-0.5 break-words text-slate-400">
                    <p>Duration: {formatAttendanceDuration(duration)} · Verification: {visit.verification_method || '—'}</p>
                    {qrCoordinates && <p>Site QR GPS: {qrCoordinates}</p>}
                    {punchCoordinates && <p>Punch GPS: {punchCoordinates}</p>}
                    {visit.note && <p>Note: {visit.note}</p>}
                  </div>
                )}
              </li>
            )
          })}
        </ol>
      ) : (
        <p className="mt-3 text-xs text-slate-500">No breaks or site visits recorded.</p>
      )}
    </section>
  )
}
