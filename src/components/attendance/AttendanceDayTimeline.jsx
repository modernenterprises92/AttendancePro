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
  const activeBreak = breaks.find((attendanceBreak) => !attendanceBreak.ended_at)
  const breakSummary = activeBreak
    ? `In progress · ${formatAttendanceTime(activeBreak.started_at, timeZone)}`
    : breaks.length
      ? `${breaks.length} recorded`
      : '—'
  const sortedSiteVisits = [...siteVisits].sort(
    (left, right) => new Date(left.check_in_at) - new Date(right.check_in_at),
  )

  return (
    <section className="attendance-day-timeline mt-4 min-w-0 rounded-lg border border-slate-800 bg-slate-950 p-3" aria-label={title}>
      <h3 className="text-sm font-semibold text-slate-200">{title}</h3>
      <dl className="attendance-day-kpis mt-3 grid min-w-0 grid-cols-2 gap-2 text-xs sm:grid-cols-5">
        {[
          ['First In', formatAttendanceTime(record?.check_in_at, timeZone)],
          ['Break', breakSummary],
          ['Last Out', formatAttendanceTime(record?.check_out_at, timeZone)],
          ['Net Hours', formatAttendanceDuration(netWorkedMinutes)],
          ['Present Day', record?.check_in_at ? '1' : '0'],
        ].map(([label, value]) => (
          <div key={label} className="attendance-day-kpi min-w-0 rounded-full border border-slate-800 px-3 py-2">
            <dt className="truncate text-slate-400">{label}</dt>
            <dd className="mt-0.5 truncate font-semibold tabular-nums-data text-slate-100">{value}</dd>
          </div>
        ))}
      </dl>

      {breaks.length > 0 && (
        <section className="mt-3 min-w-0" aria-label="Break details">
          <h4 className="text-xs font-semibold text-slate-300">Breaks</h4>
          <ul className="mt-1 space-y-1 text-xs text-slate-400">
            {breaks.map((attendanceBreak) => (
              <li key={attendanceBreak.id} className="min-w-0 break-words">
                {formatAttendanceTime(attendanceBreak.started_at, timeZone)}
                {' → '}
                {attendanceBreak.ended_at
                  ? formatAttendanceTime(attendanceBreak.ended_at, timeZone)
                  : 'In progress'}
              </li>
            ))}
          </ul>
        </section>
      )}

      {sortedSiteVisits.length > 0 && (
        <section className="mt-3 min-w-0" aria-label="Branch visits">
          <h4 className="text-xs font-semibold text-slate-300">Branch visits</h4>
          <ul className="mt-1 grid min-w-0 gap-2 sm:grid-cols-2">
            {sortedSiteVisits.map((visit) => {
              const qrCoordinates = formatCoordinates(visit.site_gps_lat, visit.site_gps_lng)
              const punchCoordinates = formatCoordinates(visit.gps_lat, visit.gps_lng)
              const duration = visit.duration_minutes
                ?? (visit.check_out_at
                  ? Math.max(0, Math.floor((new Date(visit.check_out_at) - new Date(visit.check_in_at)) / 60_000))
                  : null)

              return (
                <li key={visit.id} className="min-w-0 rounded-lg border border-slate-800 bg-slate-900 p-2 text-xs">
                  <p className="break-words font-medium text-slate-200">{visit.site_name || 'Site visit'}</p>
                  <p className="mt-1 break-words text-slate-400">
                    {formatAttendanceTime(visit.check_in_at, timeZone)}
                    {' → '}
                    {visit.check_out_at ? formatAttendanceTime(visit.check_out_at, timeZone) : 'Open'}
                    {' · '}
                    {formatAttendanceDuration(duration)}
                  </p>
                  {qrCoordinates && <p className="mt-1 break-words text-slate-500">Site GPS: {qrCoordinates}</p>}
                  {punchCoordinates && <p className="mt-1 break-words text-slate-500">Punch GPS: {punchCoordinates}</p>}
                  {visit.note && <p className="mt-1 break-words text-slate-400">Note: {visit.note}</p>}
                </li>
              )
            })}
          </ul>
        </section>
      )}

      {breaks.length === 0 && sortedSiteVisits.length === 0 && (
        <p className="mt-3 text-xs text-slate-500">No breaks or branch visits recorded.</p>
      )}
    </section>
  )
}
