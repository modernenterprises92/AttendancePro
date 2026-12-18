function toTimestamp(value) {
  const timestamp = new Date(value).getTime()
  return Number.isFinite(timestamp) ? timestamp : null
}

function getBreakIntervals(breaks, start, end) {
  return breaks
    .map((attendanceBreak) => {
      const breakStart = toTimestamp(attendanceBreak.started_at)
      const breakEnd = attendanceBreak.ended_at
        ? toTimestamp(attendanceBreak.ended_at)
        : end
      if (breakStart === null || breakEnd === null || breakEnd <= breakStart) return null

      const clippedStart = Math.max(start, breakStart)
      const clippedEnd = Math.min(end, breakEnd)
      return clippedEnd > clippedStart ? [clippedStart, clippedEnd] : null
    })
    .filter(Boolean)
    .sort((left, right) => left[0] - right[0])
}

export function getNetWorkedMinutes(record, breaks = [], now = Date.now()) {
  if (record?.working_minutes != null && Number.isFinite(Number(record.working_minutes))) {
    return Math.max(0, Math.floor(Number(record.working_minutes)))
  }

  const start = toTimestamp(record?.check_in_at)
  const end = record?.check_out_at ? toTimestamp(record.check_out_at) : Number(now)
  if (start === null || !Number.isFinite(end) || end <= start) return null

  let breakMinutes = 0
  let intervalStart = null
  let intervalEnd = null
  for (const [nextStart, nextEnd] of getBreakIntervals(breaks, start, end)) {
    if (intervalEnd === null || nextStart > intervalEnd) {
      if (intervalStart !== null) breakMinutes += intervalEnd - intervalStart
      intervalStart = nextStart
      intervalEnd = nextEnd
    } else {
      intervalEnd = Math.max(intervalEnd, nextEnd)
    }
  }
  if (intervalStart !== null) breakMinutes += intervalEnd - intervalStart

  return Math.max(0, Math.floor((end - start - breakMinutes) / 60_000))
}

export function formatAttendanceDuration(minutes) {
  if (minutes == null || !Number.isFinite(Number(minutes))) return '—'
  const totalMinutes = Math.max(0, Math.floor(Number(minutes)))
  const hours = Math.floor(totalMinutes / 60)
  const remainder = totalMinutes % 60
  return hours ? `${hours}h ${remainder}m` : `${remainder}m`
}

export function formatAttendanceTime(value, timeZone = 'Asia/Kolkata') {
  if (!value) return '—'
  return new Intl.DateTimeFormat('en-IN', {
    timeZone,
    hour: '2-digit',
    minute: '2-digit',
  }).format(new Date(value))
}

export async function loadAttendanceTimeline(
  supabase,
  companyId,
  attendanceRecordIds = [],
  { employeeIds = [], startDate, endDate } = {},
) {
  const recordIds = [...new Set(attendanceRecordIds.filter(Boolean))]
  const scopedEmployeeIds = [...new Set(employeeIds.filter(Boolean))]
  if (!companyId || (!recordIds.length && !scopedEmployeeIds.length)) {
    return { breaks: [], siteVisits: [] }
  }

  async function loadTable(table, select, foreignKey, orderColumn) {
    const results = []
    for (let offset = 0; offset < recordIds.length; offset += 100) {
      const batch = recordIds.slice(offset, offset + 100)
      for (let rangeStart = 0; ; rangeStart += 1000) {
        const { data, error } = await supabase
          .from(table)
          .select(select)
          .eq('company_id', companyId)
          .in(foreignKey, batch)
          .order(orderColumn, { ascending: true })
          .range(rangeStart, rangeStart + 999)
        if (error) throw new Error(`Could not load ${table.replace(/_/g, ' ')}: ${error.message}`)
        const page = data ?? []
        results.push(...page)
        if (page.length < 1000) break
      }
    }
    return results
  }

  const breaks = recordIds.length
    ? await loadTable(
      'attendance_breaks',
      'id,attendance_record_id,started_at,ended_at',
      'attendance_record_id',
      'started_at',
    )
    : []
  let siteVisits
  if (scopedEmployeeIds.length && startDate && endDate) {
    siteVisits = []
    for (let offset = 0; offset < scopedEmployeeIds.length; offset += 100) {
      const batch = scopedEmployeeIds.slice(offset, offset + 100)
      for (let rangeStart = 0; ; rangeStart += 1000) {
        const { data, error } = await supabase
          .from('attendance_site_visits')
          .select('id,attendance_record_id,employee_id,attendance_date,site_name,site_gps_lat,site_gps_lng,gps_lat,gps_lng,check_in_at,check_out_at,duration_minutes,verification_method,note')
          .eq('company_id', companyId)
          .in('employee_id', batch)
          .gte('attendance_date', startDate)
          .lte('attendance_date', endDate)
          .order('check_in_at', { ascending: true })
          .range(rangeStart, rangeStart + 999)
        if (error) throw new Error(`Could not load attendance site visits: ${error.message}`)
        const page = data ?? []
        siteVisits.push(...page)
        if (page.length < 1000) break
      }
    }
  } else {
    siteVisits = recordIds.length
      ? await loadTable(
        'attendance_site_visits',
        'id,attendance_record_id,employee_id,attendance_date,site_name,site_gps_lat,site_gps_lng,gps_lat,gps_lng,check_in_at,check_out_at,duration_minutes,verification_method,note',
        'attendance_record_id',
        'check_in_at',
      )
      : []
  }
  return { breaks, siteVisits }
}
