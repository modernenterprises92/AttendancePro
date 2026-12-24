import { useCallback, useEffect, useRef, useState } from 'react'
import { QRCodeCanvas } from 'qrcode.react'
import { supabase } from '../../lib/supabase'
import { useAuth } from '../../context/useAuth'
import { getSupabaseFunctionErrorMessage } from '../../lib/functionError'
import LocationPicker from '../LocationPicker'
import CenteredMessageDialog from '../CenteredMessageDialog'
import { isValidCoordinates } from '../../lib/locationCoordinates'
import { ManualHelpButton, useHelpManual } from '../HelpManualContext'
import { isZeroLoginQrSchemaError, ZERO_LOGIN_QR_MIGRATION_NOTICE } from '../../lib/zeroLoginQrSchema'

function dateTimePartsInZone(date, timeZone) {
  const parts = new Intl.DateTimeFormat('en-CA', {
    timeZone,
    year: 'numeric',
    month: '2-digit',
    day: '2-digit',
    hour: '2-digit',
    minute: '2-digit',
    second: '2-digit',
    hourCycle: 'h23',
  }).formatToParts(date)
  return Object.fromEntries(parts.map(({ type, value }) => [type, value]))
}

function dateTimeInputInZone(date, timeZone) {
  const parts = dateTimePartsInZone(date, timeZone)
  return `${parts.year}-${parts.month}-${parts.day}T${parts.hour}:${parts.minute}`
}

function companyDateTimeInputToIso(value, timeZone) {
  try {
    const match = /^(\d{4})-(\d{2})-(\d{2})T(\d{2}):(\d{2})$/.exec(value)
    if (!match) return null
    const [, yearText, monthText, dayText, hourText, minuteText] = match
    const wanted = {
      year: Number(yearText),
      month: Number(monthText),
      day: Number(dayText),
      hour: Number(hourText),
      minute: Number(minuteText),
      second: 0,
    }
    const wallTime = Date.UTC(wanted.year, wanted.month - 1, wanted.day, wanted.hour, wanted.minute)
    if (new Date(wallTime).toISOString().slice(0, 16) !== value) return null

    const offsets = new Set()
    for (let hour = -36; hour <= 36; hour += 6) {
      const sample = new Date(wallTime + hour * 60 * 60 * 1000)
      const parts = dateTimePartsInZone(sample, timeZone)
      const represented = Date.UTC(
        Number(parts.year),
        Number(parts.month) - 1,
        Number(parts.day),
        Number(parts.hour),
        Number(parts.minute),
        Number(parts.second),
      )
      offsets.add(represented - sample.getTime())
    }

    const candidates = Array.from(offsets, (offset) => ({ timestamp: wallTime - offset }))
      .map(({ timestamp }) => ({ timestamp, parts: dateTimePartsInZone(new Date(timestamp), timeZone) }))
    const exact = candidates.filter(({ parts }) =>
      Number(parts.year) === wanted.year &&
      Number(parts.month) === wanted.month &&
      Number(parts.day) === wanted.day &&
      Number(parts.hour) === wanted.hour &&
      Number(parts.minute) === wanted.minute)

    if (exact.length) return new Date(Math.max(...exact.map(({ timestamp }) => timestamp))).toISOString()

    const nextValid = candidates
      .map(({ timestamp, parts }) => ({
        timestamp,
        represented: Date.UTC(
          Number(parts.year),
          Number(parts.month) - 1,
          Number(parts.day),
          Number(parts.hour),
          Number(parts.minute),
          Number(parts.second),
        ),
      }))
      .filter(({ represented }) => represented > wallTime)
      .sort((left, right) => left.represented - right.represented)[0]
    return nextValid ? new Date(nextValid.timestamp).toISOString() : null
  } catch {
    return null
  }
}

function escapeHtml(value) {
  return String(value).replace(/[&<>"']/g, (character) => ({
    '&': '&amp;',
    '<': '&lt;',
    '>': '&gt;',
    '"': '&quot;',
    "'": '&#39;',
  })[character])
}

function getQrStatus(record) {
  if (record.status === 'REVOKED' || record.revoked_at) return 'REVOKED'
  if (record.status === 'EXPIRED' || new Date(record.expires_at) <= new Date()) return 'EXPIRED'
  if (record.max_uses !== null && record.use_count >= record.max_uses) return 'EXPIRED'
  return record.status
}

function getQrPunchUrl(token) {
  const url = new URL('/qr-punch', window.location.origin)
  url.searchParams.set('qr', token)
  return url.toString()
}

function getQrIdSuffix(qrId) {
  return String(qrId || '').replace(/-/g, '').slice(-8).toUpperCase()
}

function formatQrPrintDate(value, timeZone) {
  const date = new Date(value)
  if (!Number.isFinite(date.getTime())) return 'Unavailable'
  try {
    return new Intl.DateTimeFormat(undefined, {
      dateStyle: 'medium',
      timeStyle: 'short',
      timeZone,
    }).format(date)
  } catch {
    return date.toLocaleString()
  }
}

function openQrPrintPreview(printWindow, {
  record,
  qr,
  qrImage,
  siteName,
  timeZone,
  usageCount,
  rotateAllowed = false,
  onRotate,
}) {
  const hasGps = record.location_lat != null && record.location_lng != null
    && Number.isFinite(Number(record.location_lat))
    && Number.isFinite(Number(record.location_lng))
  const gps = hasGps
    ? `${Number(record.location_lat).toFixed(6)}, ${Number(record.location_lng).toFixed(6)}`
    : 'Not set'
  const usage = `${usageCount}/${record.max_uses ?? 'Unlimited'}`
  const printableUrl = qr?.token ? getQrPunchUrl(qr.token) : ''
  const isRevoked = record.status === 'REVOKED' || Boolean(record.revoked_at)
  const hashOnlyMessage = isRevoked
    ? 'This QR is revoked. Its stored hash cannot recover the old token; create a new QR instead.'
    : 'Hash-only — old printed copy cannot be recovered. The raw token is not in this session, and the stored hash cannot reconstruct the printable code.'
  const title = escapeHtml(record.name || 'Attendance QR')
  const qrId = escapeHtml(record.id)
  const location = escapeHtml(record.location_name || siteName || 'Not set')
  const createdAt = escapeHtml(formatQrPrintDate(record.created_at, timeZone))
  const validFrom = escapeHtml(formatQrPrintDate(qr?.validFrom || record.valid_from, timeZone))
  const expiresAt = escapeHtml(formatQrPrintDate(qr?.expiresAt || record.expires_at, timeZone))
  const qrContent = qrImage
    ? `<img class="qr" src="${qrImage}" alt="Attendance QR code">`
    : `<div class="qr-placeholder">${printableUrl ? 'QR image unavailable; use the printable URL below.' : escapeHtml(hashOnlyMessage)}</div>`
  const printableUrlMarkup = printableUrl
    ? `<div class="item wide"><span class="label">Printable URL / payload</span><a class="value" href="${escapeHtml(printableUrl)}">${escapeHtml(printableUrl)}</a></div>`
    : ''
  const rotateAction = !printableUrl || !qrImage
    ? `<div class="rotate-action">
        <button id="rotate-and-print" type="button" ${rotateAllowed ? '' : 'disabled'}>Rotate &amp; Print</button>
        <p>${rotateAllowed ? 'Create a new token and replacement print sheet. Old printed copies will stop working.' : 'Rotation is unavailable for this QR.'}</p>
      </div>`
    : ''

  printWindow.document.open()
  printWindow.document.write(`<!doctype html>
    <html><head><meta charset="utf-8"><title>${title} · Attendance QR</title>
    <style>
      @page { size: A4; margin: 0; }
      * { box-sizing: border-box; }
      body { margin: 0; color: #0f172a; background: #e2e8f0; font-family: Arial, sans-serif; }
      .sheet { width: 210mm; min-height: 297mm; margin: 16px auto; padding: 18mm; background: #fff; display: flex; flex-direction: column; align-items: center; }
      .brand { width: 100%; padding-bottom: 8mm; border-bottom: 2px solid #0e7490; color: #0e7490; font-size: 11pt; font-weight: 700; letter-spacing: .12em; text-transform: uppercase; }
      h1 { margin: 12mm 0 2mm; text-align: center; font-size: 26pt; }
      .site { margin: 0; text-align: center; color: #334155; font-size: 15pt; }
      .qr { width: 86mm; height: 86mm; margin: 12mm 0; object-fit: contain; }
      .qr-placeholder { width: 100%; margin: 12mm 0; padding: 8mm; border: 2px dashed #94a3b8; color: #475569; text-align: center; font-size: 12pt; }
      .details { width: 100%; display: grid; grid-template-columns: 1fr 1fr; gap: 5mm; }
      .item { min-height: 23mm; padding: 4mm; border: 1px solid #cbd5e1; border-radius: 3mm; }
      .wide { grid-column: 1 / -1; }
      .label { display: block; margin-bottom: 2mm; color: #64748b; font-size: 9pt; font-weight: 700; text-transform: uppercase; }
      .value { overflow-wrap: anywhere; font-size: 11pt; }
      .notice-box { width: 100%; margin: 4mm 0; padding: 4mm; border: 1px solid #b45309; background: #fffbeb; color: #78350f; font-size: 10pt; }
      .rotate-action { margin-top: 8mm; text-align: center; }
      .rotate-action button { padding: 4mm 8mm; border: 0; border-radius: 2mm; background: #0e7490; color: #fff; font-size: 12pt; font-weight: 700; cursor: pointer; }
      .rotate-action button:disabled { background: #94a3b8; cursor: not-allowed; }
      .rotate-action p { margin-top: 2mm; color: #475569; font-size: 9pt; }
      .print-action { margin-top: 7mm; }
      .print-action button { padding: 3mm 7mm; border: 1px solid #0e7490; border-radius: 2mm; background: #fff; color: #0e7490; font-size: 11pt; font-weight: 700; cursor: pointer; }
      .notice { margin-top: auto; padding-top: 12mm; color: #475569; font-size: 9pt; text-align: center; }
      @media print { body { background: #fff; } .sheet { width: 210mm; min-height: 297mm; margin: 0; } .print-action, .rotate-action { display: none; } }
    </style></head><body><main class="sheet">
      <div class="brand">Attendance Pro · ${record.branch_id ? 'Site QR' : 'Company QR'}</div>
      <h1>${title}</h1>
      <p class="site">${location}</p>
      ${qrContent}
      ${!printableUrl ? `<div class="notice-box"><strong>${escapeHtml(hashOnlyMessage)}</strong></div>` : ''}
      <div class="details">
        <div class="item"><span class="label">QR ID</span><span class="value">${qrId}</span></div>
        <div class="item"><span class="label">GPS</span><span class="value">${escapeHtml(gps)}</span></div>
        <div class="item"><span class="label">Created</span><span class="value">${createdAt}</span></div>
        <div class="item"><span class="label">Valid from</span><span class="value">${validFrom}</span></div>
        <div class="item"><span class="label">Valid until</span><span class="value">${expiresAt}</span></div>
        <div class="item"><span class="label">Usage</span><span class="value">${escapeHtml(usage)}</span></div>
        <div class="item"><span class="label">Attendance mode</span><span class="value">${escapeHtml(record.attendance_mode || 'BOTH')}</span></div>
        ${printableUrlMarkup}
      </div>
      ${rotateAction}
      <div class="print-action"><button id="print-qr-sheet" type="button">Print A4 sheet</button></div>
      <p class="notice">Place this QR only at its authorized site. Rotating the QR invalidates all previously printed copies.</p>
    </main></body></html>`)
  printWindow.document.close()
  const rotateButton = printWindow.document.getElementById('rotate-and-print')
  if (rotateAllowed && rotateButton && onRotate) rotateButton.addEventListener('click', onRotate)
  printWindow.document.getElementById('print-qr-sheet')?.addEventListener('click', () => printWindow.print())
  printWindow.focus()
}

export default function CompanyAttendanceQrManager() {
  const { activeMembership, activeCompanyId, isSuperAdmin, memberships, selectCompany } = useAuth()
  const { setActiveContext } = useHelpManual()
  const companyId = activeCompanyId
  const isCompanyAdmin = isSuperAdmin || ['COMPANY_ADMIN', 'OWNER', 'ADMIN'].includes(activeMembership?.role)
  const [qrRecords, setQrRecords] = useState([])
  const [qrBranches, setQrBranches] = useState([])
  const [generatedQr, setGeneratedQr] = useState(null)
  const [selectedQrId, setSelectedQrId] = useState('NEW')
  const [toast, setToast] = useState('')
  const [qrName, setQrName] = useState('Company QR')
  const [qrScope, setQrScope] = useState('COMPANY')
  const [selectedQrBranch, setSelectedQrBranch] = useState('')
  const [qrLocationName, setQrLocationName] = useState('')
  const [qrLocationLat, setQrLocationLat] = useState('')
  const [qrLocationLng, setQrLocationLng] = useState('')
  const [qrLocationAccuracy, setQrLocationAccuracy] = useState(null)
  const [companyTimezone, setCompanyTimezone] = useState('Asia/Kolkata')
  const [qrValidFrom, setQrValidFrom] = useState(() => dateTimeInputInZone(new Date(), 'Asia/Kolkata'))
  const [qrExpiryPreview, setQrExpiryPreview] = useState(null)
  const [qrExpiryPreviewError, setQrExpiryPreviewError] = useState('')
  const [qrValidityPreset, setQrValidityPreset] = useState('1_DAY')
  const [customQrDays, setCustomQrDays] = useState('')
  const [customQrMonths, setCustomQrMonths] = useState('')
  const [customQrYears, setCustomQrYears] = useState('')
  const [qrAttendanceMode, setQrAttendanceMode] = useState('BOTH')
  const [preventDuplicateQr, setPreventDuplicateQr] = useState(true)
  const [qrSearch, setQrSearch] = useState('')
  const [qrStatusFilter, setQrStatusFilter] = useState('ALL')
  const [qrMonthFilter, setQrMonthFilter] = useState('')
  const [qrYearFilter, setQrYearFilter] = useState('')
  const [qrScopeFilter, setQrScopeFilter] = useState('ALL')
  const [qrSiteFilter, setQrSiteFilter] = useState('ALL')
  const [qrValidityFilter, setQrValidityFilter] = useState('ALL')
  const [qrMaxUses, setQrMaxUses] = useState(500)
  const [limitQrUses, setLimitQrUses] = useState(true)
  const [qrHistory, setQrHistory] = useState(null)
  const [busy, setBusy] = useState('')
  const [error, setError] = useState('')
  const [success, setSuccess] = useState('')
  const [schemaNotice, setSchemaNotice] = useState('')
  const [qrValidFromTouched, setQrValidFromTouched] = useState(false)
  const [editingGpsQr, setEditingGpsQr] = useState(null)
  const [editGpsName, setEditGpsName] = useState('')
  const [editGpsLat, setEditGpsLat] = useState('')
  const [editGpsLng, setEditGpsLng] = useState('')
  const [editGpsAccuracy, setEditGpsAccuracy] = useState(null)
  const [editGpsSyncGeofence, setEditGpsSyncGeofence] = useState(false)
  const [editGpsBusy, setEditGpsBusy] = useState(false)
  const qrCanvasRef = useRef(null)
  const qrPreviewRef = useRef(null)
  const pendingQrPrintRef = useRef(null)
  const qrActionLockRef = useRef(new Set())
  const toastTimeoutRef = useRef(null)
  const requestSequenceRef = useRef(0)

  useEffect(() => () => {
    window.clearTimeout(toastTimeoutRef.current)
    if (pendingQrPrintRef.current && !pendingQrPrintRef.current.printWindow.closed) {
      pendingQrPrintRef.current.printWindow.close()
    }
  }, [])

  useEffect(() => {
    const pending = pendingQrPrintRef.current
    if (!pending || generatedQr?.id !== pending.qr.id || !qrCanvasRef.current) return undefined

    const frame = window.requestAnimationFrame(() => {
      if (pendingQrPrintRef.current !== pending) return
      const canvas = qrCanvasRef.current
      pendingQrPrintRef.current = null
      if (!canvas || pending.printWindow.closed) return
      const siteName = pending.record.branch_id
        ? qrBranches.find((branch) => branch.id === pending.record.branch_id)?.name || 'Assigned site'
        : 'All authorized company sites'
      openQrPrintPreview(pending.printWindow, {
        record: pending.record,
        qr: pending.qr,
        qrImage: canvas.toDataURL('image/png'),
        siteName,
        timeZone: pending.qr.timezone || companyTimezone,
        usageCount: 0,
      })
    })
    return () => window.cancelAnimationFrame(frame)
  }, [companyTimezone, generatedQr, qrBranches])

  function showToast(message) {
    setToast(message)
    window.clearTimeout(toastTimeoutRef.current)
    toastTimeoutRef.current = window.setTimeout(() => setToast(''), 3500)
  }

  function lockQrAction(qrId) {
    if (qrActionLockRef.current.size > 0) return false
    qrActionLockRef.current.add(qrId)
    return true
  }

  function unlockQrAction(qrId) {
    qrActionLockRef.current.delete(qrId)
  }

  const reportSchemaError = useCallback((errorValue) => {
    if (!isZeroLoginQrSchemaError(errorValue)) return false
    setSchemaNotice(ZERO_LOGIN_QR_MIGRATION_NOTICE)
    return true
  }, [])

  const loadQrManagement = useCallback(async () => {
    if (!isCompanyAdmin || !companyId || !supabase) return
    const sequence = ++requestSequenceRef.current
    const [branchesResult, qrResult, settingsResult] = await Promise.all([
      supabase
        .from('company_branches')
        .select('id,name,code,is_active')
        .eq('company_id', companyId)
        .eq('is_active', true)
        .order('name'),
      supabase
        .from('qr_tokens')
        .select('id,name,branch_id,valid_from,expires_at,max_uses,use_count,status,attendance_mode,location_name,location_lat,location_lng,revoked_at,created_at,validity_days,validity_months,validity_years,qr_metadata')
        .eq('company_id', companyId)
        .order('created_at', { ascending: false })
        .limit(200),
      supabase
        .from('company_settings')
        .select('timezone,allow_web_qr_pin_punch,allow_supervisor_kiosk_mode')
        .eq('company_id', companyId)
        .maybeSingle(),
    ])
    if (sequence !== requestSequenceRef.current) return
    if (branchesResult.error) setError(branchesResult.error.message)
    else setQrBranches(branchesResult.data ?? [])
    if (qrResult.error) setError(qrResult.error.message)
    else setQrRecords(qrResult.data ?? [])
    if (settingsResult.error) {
      reportSchemaError(settingsResult.error)
      setError(settingsResult.error.message)
    } else if (
      !settingsResult.data
      || typeof settingsResult.data.allow_web_qr_pin_punch !== 'boolean'
      || typeof settingsResult.data.allow_supervisor_kiosk_mode !== 'boolean'
    ) {
      setSchemaNotice(ZERO_LOGIN_QR_MIGRATION_NOTICE)
    } else {
      setSchemaNotice('')
      const nextTimezone = settingsResult.data.timezone || 'UTC'
      setCompanyTimezone(nextTimezone)
      if (!qrValidFromTouched) setQrValidFrom(dateTimeInputInZone(new Date(), nextTimezone))
    }
  }, [companyId, isCompanyAdmin, qrValidFromTouched, reportSchemaError])

  useEffect(() => {
    const pending = pendingQrPrintRef.current
    if (pending && pending.companyId !== companyId) {
      pendingQrPrintRef.current = null
      if (!pending.printWindow.closed) pending.printWindow.close()
      setError('The active company changed before the QR print preview opened. Reload the selected company before retrying.')
    }
    setQrScope('COMPANY')
    setSelectedQrBranch('')
    setQrLocationLat('')
    setQrLocationLng('')
    setQrLocationAccuracy(null)
    setQrHistory(null)
    setGeneratedQr(null)
    setSelectedQrId('NEW')
    setQrValidFromTouched(false)
    void loadQrManagement()
    return () => { requestSequenceRef.current += 1 }
  }, [companyId, loadQrManagement])

  function resolveQrValidity() {
    if (qrValidityPreset === 'CUSTOM') {
      const days = customQrDays.trim() ? Number(customQrDays) : 0
      const months = customQrMonths.trim() ? Number(customQrMonths) : 0
      const years = customQrYears.trim() ? Number(customQrYears) : 0
      if (![days, months, years].every((value) => Number.isInteger(value) && value >= 0)) return null
      return days + months + years > 0 ? { days, months, years } : null
    }
    const presets = {
      '1_DAY': { days: 1, months: 0, years: 0 },
      '7_DAYS': { days: 7, months: 0, years: 0 },
      '15_DAYS': { days: 15, months: 0, years: 0 },
      '30_DAYS': { days: 30, months: 0, years: 0 },
      '1_MONTH': { days: 0, months: 1, years: 0 },
      '2_MONTHS': { days: 0, months: 2, years: 0 },
      '3_MONTHS': { days: 0, months: 3, years: 0 },
      '6_MONTHS': { days: 0, months: 6, years: 0 },
      '9_MONTHS': { days: 0, months: 9, years: 0 },
      '12_MONTHS': { days: 0, months: 12, years: 0 },
      '2_YEARS': { days: 0, months: 0, years: 2 },
    }
    return presets[qrValidityPreset] ?? null
  }

  useEffect(() => {
    const validity = resolveQrValidity()
    const validFrom = companyDateTimeInputToIso(qrValidFrom, companyTimezone)
    if (!companyId || !isCompanyAdmin) return undefined
    if (!validity || !validFrom) {
      setQrExpiryPreview(null)
      setQrExpiryPreviewError(validFrom ? 'Enter a positive validity duration.' : 'Enter a valid company-local start date and time.')
      return undefined
    }
    let active = true
    supabase.rpc('calculate_qr_expiry', {
      p_valid_from: validFrom,
      p_valid_days: validity.days,
      p_valid_months: validity.months,
      p_valid_years: validity.years,
      p_timezone: companyTimezone,
    }).then(({ data, error: previewError }) => {
      if (!active) return
      if (previewError) {
        setQrExpiryPreview(null)
        setQrExpiryPreviewError(previewError.message)
      } else {
        setQrExpiryPreview(data)
        setQrExpiryPreviewError('')
      }
    })
    return () => { active = false }
  }, [companyId, companyTimezone, customQrDays, customQrMonths, customQrYears, isCompanyAdmin, qrValidFrom, qrValidityPreset])

  async function createQrToken() {
    const validity = resolveQrValidity()
    if (!validity) return setError('Configure at least one positive custom validity value.')
    if (!qrName.trim()) return setError('QR name is required.')
    if (!qrValidFrom) return setError('Valid-from date and time are required.')
    const validFrom = companyDateTimeInputToIso(qrValidFrom, companyTimezone)
    if (!validFrom) return setError('Valid-from date and time are invalid for the selected company timezone.')
    if (qrScope === 'SITE' && !selectedQrBranch) return setError('Select a site for a Site QR.')
    if (limitQrUses && (!Number.isInteger(qrMaxUses) || qrMaxUses < 1 || qrMaxUses > 1_000_000)) {
      return setError('Usage limit must be between 1 and 1,000,000.')
    }
    const lat = qrLocationLat.trim() ? Number(qrLocationLat) : null
    const lng = qrLocationLng.trim() ? Number(qrLocationLng) : null
    if ((lat === null) !== (lng === null)) return setError('Provide both latitude and longitude for a location.')
    if (lat !== null && !isValidCoordinates(lat, lng)) {
      return setError('Latitude must be between -90 and 90, and longitude between -180 and 180.')
    }

    setBusy('CREATE_QR')
    setError('')
    setSuccess('')
    const { data, error: createError } = await supabase.rpc('create_enterprise_attendance_qr', {
      p_company_id: companyId,
      p_name: qrName.trim(),
      p_branch_id: qrScope === 'SITE' ? selectedQrBranch : null,
      p_location_name: qrLocationName.trim() || null,
      p_location_lat: lat,
      p_location_lng: lng,
      p_valid_from: validFrom,
      p_valid_days: validity.days,
      p_valid_months: validity.months,
      p_valid_years: validity.years,
      p_max_uses: limitQrUses ? qrMaxUses : null,
      p_attendance_mode: qrAttendanceMode,
      p_prevent_duplicate: preventDuplicateQr,
    })
    const tokenRecord = Array.isArray(data) ? data[0] : data
    if (createError) {
      reportSchemaError(createError)
      setError(createError.message)
    } else if (!tokenRecord?.token || !tokenRecord?.expires_at) {
      setError('The QR token could not be created. Apply the latest Supabase migration and try again.')
    } else {
      setGeneratedQr({
        id: tokenRecord.qr_id,
        token: tokenRecord.token,
        expiresAt: tokenRecord.expires_at,
        validFrom: tokenRecord.valid_from,
        maxUses: limitQrUses ? qrMaxUses : null,
        name: qrName.trim(),
        scope: qrScope,
        branchId: qrScope === 'SITE' ? selectedQrBranch : null,
        timezone: companyTimezone,
      })
      setSelectedQrId(tokenRecord.qr_id)
      showToast('New QR generated and selected.')
      await loadQrManagement()
      window.setTimeout(() => qrPreviewRef.current?.scrollIntoView({ behavior: 'smooth', block: 'center' }), 50)
    }

    setBusy('')
  }

  function openDownloadPrintQr(record) {
    if (generatedQr?.id === record.id && generatedQr?.token) {
      setSelectedQrId(record.id)
      window.setTimeout(() => qrPreviewRef.current?.scrollIntoView({ behavior: 'smooth', block: 'center' }), 50)
      return
    }
    setError('The raw QR token is not recoverable from its stored hash. Use Rotate token to generate a replacement QR, then download or print it.')
  }

  function openEditGps(record) {
    setEditingGpsQr(record)
    setEditGpsName(record.location_name || '')
    setEditGpsLat(record.location_lat == null ? '' : String(record.location_lat))
    setEditGpsLng(record.location_lng == null ? '' : String(record.location_lng))
    setEditGpsAccuracy(null)
    setEditGpsSyncGeofence(false)
    setError('')
  }

  function closeEditGps() {
    if (editGpsBusy) return
    setEditingGpsQr(null)
  }

  async function saveEditGps() {
    if (!editingGpsQr) return
    const locationName = editGpsName.trim()
    const latText = editGpsLat.trim()
    const lngText = editGpsLng.trim()
    if (!latText || !lngText) {
      setError('Latitude and longitude are required. Blank coordinates cannot be saved.')
      return
    }
    const numericPattern = /^[+-]?(?:\d+(?:\.\d*)?|\.\d+)$/ 
    if (!numericPattern.test(latText) || !numericPattern.test(lngText)) {
      setError('Enter valid numeric latitude and longitude values.')
      return
    }
    const lat = Number(latText)
    const lng = Number(lngText)
    if (!Number.isFinite(lat) || !Number.isFinite(lng)
      || lat < -90 || lat > 90 || lng < -180 || lng > 180) {
      setError('Latitude must be between -90 and 90, and longitude between -180 and 180.')
      return
    }

    setEditGpsBusy(true)
    setError('')
    setSuccess('')
    const { error: updateError } = await supabase.rpc('update_attendance_qr_gps', {
      p_company_id: companyId,
      p_qr_id: editingGpsQr.id,
      p_location_name: locationName || null,
      p_location_lat: lat,
      p_location_lng: lng,
      p_sync_branch_geofence: editGpsSyncGeofence,
    })
    if (updateError) {
      reportSchemaError(updateError)
      setError(updateError.message)
    } else {
      setEditingGpsQr(null)
      setSuccess('QR GPS updated in place. The existing printed QR sticker and token remain unchanged.')
      await loadQrManagement()
    }
    setEditGpsBusy(false)
  }

  async function revokeQr(qrId) {
    if (!window.confirm('Revoke this attendance QR? Existing scans will stop working immediately.')) return
    setBusy(`REVOKE_${qrId}`)
    setError('')
    const { error: revokeError } = await supabase.rpc('revoke_attendance_qr', { p_qr_id: qrId })
    if (revokeError) {
      reportSchemaError(revokeError)
      setError(revokeError.message)
    } else {
      if (selectedQrId === qrId) {
        setSelectedQrId('NEW')
        setGeneratedQr(null)
      }
      setSuccess('Attendance QR revoked.')
      await loadQrManagement()
    }
    setBusy('')
  }

  async function renewQr(record) {
    if (!window.confirm(`Renew "${record.name}" in place? The existing printed QR and token will remain usable.`)) return
    setBusy(`RENEW_${record.id}`)
    setError('')
    const { error: renewError } = await supabase.rpc('renew_enterprise_attendance_qr', {
      p_qr_id: record.id,
      p_reset_use_count: true,
    })
    if (renewError) {
      reportSchemaError(renewError)
      setError(renewError.message)
    } else {
      setGeneratedQr(null)
      setSuccess('QR renewed in place. The existing printed QR remains usable.')
      await loadQrManagement()
    }
    setBusy('')
  }

  async function rotateQr(record) {
    if (!lockQrAction(record.id)) return
    if (!window.confirm(`Rotate "${record.name}"? Printed QR codes will stop working and a new token will be shown.`)) {
      unlockQrAction(record.id)
      return
    }
    setBusy(`ROTATE_${record.id}`)
    setError('')
    try {
      const { data, error: rotateError } = await supabase.rpc('rotate_enterprise_attendance_qr', {
        p_qr_id: record.id,
        p_reset_use_count: true,
      })
      const rotated = Array.isArray(data) ? data[0] : data
      if (rotateError) {
        reportSchemaError(rotateError)
        setError(rotateError.message)
      } else if (!rotated?.token || !rotated?.expires_at) {
        setError('The QR could not be rotated. The server did not return a new secure token.')
      } else {
        setGeneratedQr({
          id: rotated.qr_id,
          token: rotated.token,
          expiresAt: rotated.expires_at,
          validFrom: rotated.valid_from,
          maxUses: record.max_uses,
          name: record.name,
          scope: record.branch_id ? 'SITE' : 'COMPANY',
          branchId: record.branch_id,
          timezone: companyTimezone,
        })
        setSelectedQrId(rotated.qr_id)
        setSuccess('QR rotated successfully. Print or share the replacement QR.')
        await loadQrManagement()
      }
    } catch (rotateError) {
      setError(rotateError?.message || 'Unable to rotate the QR token.')
    } finally {
      setBusy('')
      unlockQrAction(record.id)
    }
  }

  async function archiveQr(record) {
    if (!window.confirm(`Archive "${record.name}"? It will stop working, while attendance history will be preserved.`)) return
    setBusy(`ARCHIVE_${record.id}`)
    setError('')
    const { error: archiveError } = await supabase.rpc('archive_attendance_qr', {
      p_qr_id: record.id,
    })
    if (archiveError) {
      reportSchemaError(archiveError)
      setError(archiveError.message)
    } else {
      setSelectedQrId('NEW')
      setGeneratedQr(null)
      setSuccess('QR archived. Attendance audit history was preserved.')
      await loadQrManagement()
    }
    setBusy('')
  }

  async function viewQrHistory(record) {
    setQrHistory({ qrId: record.id, loading: true, events: [], employees: [] })
    const { data: history, error: historyError } = await supabase
      .from('attendance_events')
      .select('id,employee_id,event_type,occurred_at,sync_status')
      .eq('company_id', companyId)
      .contains('payload', { qr_id: record.id })
      .order('occurred_at', { ascending: false })
      .limit(100)
    if (historyError) {
      setError(historyError.message)
      setQrHistory(null)
      return
    }
    const employeeIds = [...new Set((history ?? []).map((event) => event.employee_id))]
    const employeeResult = employeeIds.length
      ? await supabase.from('employees').select('id,employee_code,full_name').eq('company_id', companyId).in('id', employeeIds)
      : { data: [], error: null }
    if (employeeResult.error) {
      setError(employeeResult.error.message)
      setQrHistory(null)
      return
    }
    setQrHistory({
      qrId: record.id,
      loading: false,
      events: history ?? [],
      employees: employeeResult.data ?? [],
    })
  }

  function downloadGeneratedQr() {
    if (!qrCanvasRef.current) return
    const link = document.createElement('a')
    link.download = `${(generatedQr?.name || 'attendance-qr').replace(/[^a-z0-9]+/gi, '-').toLowerCase()}-${getQrIdSuffix(generatedQr?.id)}.png`
    link.href = qrCanvasRef.current.toDataURL('image/png')
    link.click()
  }

  async function copyGeneratedQrLink() {
    if (!generatedQr?.token) return
    try {
      await navigator.clipboard.writeText(getQrPunchUrl(generatedQr.token))
      showToast('QR punch link copied.')
    } catch (copyError) {
      setError(copyError.message || 'Unable to copy the QR punch link.')
    }
  }

  function printGeneratedQr() {
    if (!qrCanvasRef.current) return
    const popup = window.open('', '_blank')
    if (!popup) {
      setError('Allow pop-ups to print the QR code.')
      return
    }
    const title = escapeHtml(generatedQr?.name || 'Attendance QR')
    const qrIdSuffix = getQrIdSuffix(generatedQr?.id)
    const siteName = generatedQr?.scope === 'SITE'
      ? (qrBranches.find((branch) => branch.id === generatedQr?.branchId)?.name || 'Assigned site')
      : 'All authorized company sites'
    const punchUrl = getQrPunchUrl(generatedQr?.token || '')
    popup.document.write(`
      <!doctype html><html><head><title>${title}</title></head>
      <body style="font-family:Arial;text-align:center;padding:32px">
        <h1>${title}</h1>
        <p><strong>QR ID: ${escapeHtml(qrIdSuffix)}</strong></p>
        <p><strong>${escapeHtml(generatedQr?.scope === 'SITE' ? 'Site QR' : 'Company QR')}</strong> · ${escapeHtml(siteName)}</p>
        <img src="${qrCanvasRef.current.toDataURL('image/png')}" style="width:320px;height:320px" />
        <p>Valid: ${generatedQr?.validFrom ? new Date(generatedQr.validFrom).toLocaleString() : ''}</p>
        <p>Expires: ${generatedQr?.expiresAt ? new Date(generatedQr.expiresAt).toLocaleString() : ''}</p>
        <p style="color:#92400e"><strong>After Rotate token: discard all old printed cards and use this replacement only.</strong></p>
        <p>${escapeHtml(punchUrl)}</p>
      </body></html>
    `)
    popup.document.close()
    popup.focus()
    popup.print()
  }

  function reprintQr(record) {
    if (!lockQrAction(record.id)) return
    const isRevoked = record.status === 'REVOKED' || Boolean(record.revoked_at)
    const sessionQr = !isRevoked && generatedQr?.id === record.id && generatedQr?.token
      ? generatedQr
      : null
    const canvas = sessionQr ? qrCanvasRef.current : null
    const printWindow = window.open('', '_blank')
    if (!printWindow) {
      unlockQrAction(record.id)
      setError('Allow pop-ups to open the QR print preview.')
      return
    }
    printWindow.document.write('<!doctype html><title>Preparing QR print sheet</title><p style="font-family:Arial;padding:24px">Preparing A4 QR sheet…</p>')
    printWindow.document.close()
    setBusy(`REPRINT_${record.id}`)
    setError('')

    window.requestAnimationFrame(() => {
      try {
        if (printWindow.closed) throw new Error('The QR print sheet was closed before it finished loading.')
        const siteName = record.branch_id
          ? qrBranches.find((branch) => branch.id === record.branch_id)?.name || 'Assigned site'
          : 'All authorized company sites'
        openQrPrintPreview(printWindow, {
          record,
          qr: sessionQr,
          qrImage: canvas?.toDataURL('image/png') || null,
          siteName,
          timeZone: sessionQr?.timezone || record.qr_metadata?.timezone || companyTimezone,
          usageCount: record.use_count,
          rotateAllowed: record.status === 'ACTIVE' && !record.revoked_at,
          onRotate: () => { void rotateAndPrintQr(record, printWindow) },
        })
      } catch (previewError) {
        if (!printWindow.closed) printWindow.close()
        setError(previewError?.message || 'Unable to prepare the QR print sheet.')
      } finally {
        setBusy('')
        unlockQrAction(record.id)
      }
    })
  }

  async function rotateAndPrintQr(record, existingPrintWindow = null) {
    if (!lockQrAction(record.id)) return
    if (record.status === 'REVOKED' || record.revoked_at) {
      unlockQrAction(record.id)
      setError('This QR is revoked and cannot be reprinted. Generate a new QR instead.')
      return
    }
    if (!window.confirm(`Rotate "${record.name}" and print a replacement? All previously printed copies will stop working and usage will reset.`)) {
      unlockQrAction(record.id)
      return
    }

    const printWindow = existingPrintWindow || window.open('', '_blank')
    if (!printWindow || printWindow.closed) {
      unlockQrAction(record.id)
      setError('Allow pop-ups to open the QR print preview.')
      return
    }

    setBusy(`ROTATE_PRINT_${record.id}`)
    setError('')
    setSuccess('')
    try {
      printWindow.document.open()
      printWindow.document.write('<!doctype html><title>Preparing QR print preview</title><p style="font-family:Arial;padding:24px">Rotating QR and preparing the A4 print sheet…</p>')
      printWindow.document.close()
      const { data, error: rotateError } = await supabase.functions.invoke('manage-qr-credentials', {
        body: {
          company_id: companyId,
          qr_id: record.id,
          action: 'rotate_attendance_qr',
        },
      })
      if (rotateError) {
        setError(await getSupabaseFunctionErrorMessage(rotateError))
        printWindow.close()
        return
      }

      const rotated = Array.isArray(data) ? data[0] : data
      if (
        !rotated?.qr_id
        || rotated.qr_id !== record.id
        || typeof rotated.token !== 'string'
        || !/^[a-f0-9]{64}$/i.test(rotated.token)
        || !rotated.valid_from
        || !rotated.expires_at
      ) {
        setError('QR rotation completed without a printable token and validity period. Check the QR before retrying.')
        printWindow.close()
        return
      }

      const nextQr = {
        id: rotated.qr_id,
        token: rotated.token,
        expiresAt: rotated.expires_at,
        validFrom: rotated.valid_from,
        maxUses: record.max_uses,
        name: record.name,
        scope: record.branch_id ? 'SITE' : 'COMPANY',
        branchId: record.branch_id,
        timezone: record.qr_metadata?.timezone || companyTimezone,
      }
      pendingQrPrintRef.current = { companyId, printWindow, qr: nextQr, record }
      setGeneratedQr(nextQr)
      setSelectedQrId(rotated.qr_id)
      setSuccess('QR rotated. The A4 print preview is ready.')
      void loadQrManagement()
    } catch (rotatePrintError) {
      printWindow.close()
      setError(rotatePrintError?.message || 'Unable to rotate the QR and prepare its print preview.')
    } finally {
      setBusy('')
      unlockQrAction(record.id)
    }
  }

  async function shareGeneratedQr() {
    if (!navigator.share || !qrCanvasRef.current) return
    const blob = await new Promise((resolve) => qrCanvasRef.current.toBlob(resolve, 'image/png'))
    if (!blob) return
    const file = new File([blob], 'attendance-qr.png', { type: 'image/png' })
    try {
      await navigator.share({
        title: generatedQr?.name || 'Attendance QR',
        text: `${getQrPunchUrl(generatedQr.token)} · Attendance QR valid until ${generatedQr?.expiresAt ? new Date(generatedQr.expiresAt).toLocaleString() : ''}`,
        files: [file],
      })
    } catch (shareError) {
      if (shareError.name !== 'AbortError') setError(shareError.message || 'Unable to share the QR code.')
    }
  }

  function selectQr(value) {
    setSelectedQrId(value)
    if (value === 'NEW') {
      setActiveContext('qr-policies')
      window.setTimeout(() => document.getElementById('qr-generator-form')?.scrollIntoView({ behavior: 'smooth', block: 'start' }), 50)
      return
    }
    const selectedRecord = qrRecords.find((record) => record.id === value)
    setActiveContext('qr-card', selectedRecord ? {
      qrName: selectedRecord.name,
      qrId: getQrIdSuffix(selectedRecord.id),
      status: getQrStatus(selectedRecord),
      scope: selectedRecord.branch_id ? 'Site' : 'Company',
      location: `${selectedRecord.location_name || 'No location name'} · ${selectedRecord.attendance_mode}`,
      gps: selectedRecord.location_lat != null && selectedRecord.location_lng != null
        ? `${Number(selectedRecord.location_lat).toFixed(6)}, ${Number(selectedRecord.location_lng).toFixed(6)}`
        : 'Not set',
      validFrom: selectedRecord.valid_from ? new Date(selectedRecord.valid_from).toLocaleString() : '—',
      validUntil: selectedRecord.expires_at ? new Date(selectedRecord.expires_at).toLocaleString() : '—',
      usage: `${selectedRecord.use_count}/${selectedRecord.max_uses ?? 'Unlimited'} · ${selectedRecord.max_uses === null ? 'Unlimited remaining' : `${Math.max(0, selectedRecord.max_uses - selectedRecord.use_count)} remaining`}`,
    } : null)
    const hasToken = generatedQr?.id === value
    showToast(hasToken
      ? `${selectedRecord?.name || generatedQr.name} selected.`
      : 'Raw token unavailable for this saved card. Use Rotate token to issue a new printable QR.')
    window.setTimeout(() => qrPreviewRef.current?.scrollIntoView({ behavior: 'smooth', block: 'center' }), 50)
  }

  if (!isCompanyAdmin || !companyId) return null

  const selectedQrRecord = qrRecords.find((record) => record.id === selectedQrId)
  const selectedQrPreview = generatedQr?.id === selectedQrId ? generatedQr : null
  const selectedQrActionLoading = Boolean(selectedQrRecord && [
    `REPRINT_${selectedQrRecord.id}`,
    `ROTATE_${selectedQrRecord.id}`,
    `ROTATE_PRINT_${selectedQrRecord.id}`,
  ].includes(busy))
  const chooserRecords = qrRecords

  return (
    <section className="mt-4 rounded-xl border border-slate-700 bg-slate-900 p-4 sm:p-5">
      <div className="flex flex-wrap items-end justify-between gap-3">
        <div className="flex min-w-0 items-start justify-between gap-3">
          <div>
            <h2 className="text-xl font-semibold">Company attendance QR</h2>
            <p className="mt-1 text-sm text-slate-400">Create, download, print, revoke and regenerate authorized Company/Site QR codes.</p>
          </div>
          <ManualHelpButton contextKey="qr-policies" />
        </div>
        {!isSuperAdmin && memberships.filter((membership) => membership.role === 'COMPANY_ADMIN').length > 1 && (
          <label className="text-sm">Company
            <select value={companyId} onChange={(event) => selectCompany(event.target.value)} className="mt-1 block min-w-48 rounded-lg border border-slate-700 bg-slate-950 px-3 py-2.5">
              {memberships.filter((membership) => membership.role === 'COMPANY_ADMIN').map((membership) => (
                <option key={membership.company_id} value={membership.company_id}>{membership.companies?.name || membership.company_id}</option>
              ))}
            </select>
          </label>
        )}
      </div>

      {schemaNotice && <p role="alert" className="mt-4 rounded-lg border border-amber-800 bg-amber-950/30 p-3 text-sm text-amber-200">{schemaNotice}</p>}

      {toast && <div role="status" className="fixed right-4 top-4 z-50 rounded-lg border border-cyan-700 bg-slate-950 px-4 py-3 text-sm text-cyan-100 shadow-xl">{toast}</div>}

      <label className="mt-5 block max-w-2xl text-sm font-medium">QR Chooser
        <select value={selectedQrId} onChange={(event) => selectQr(event.target.value)} className="mt-1 min-h-11 w-full rounded-lg border border-slate-700 bg-slate-950 px-3 py-2.5">
          <option value="NEW">+ Generate New QR</option>
          {chooserRecords.map((record) => {
            const branchName = qrBranches.find((branch) => branch.id === record.branch_id)?.name
            const remainingUses = record.max_uses === null ? 'Unlimited uses' : `${Math.max(0, record.max_uses - record.use_count)} uses left`
            return (
              <option key={record.id} value={record.id}>
                {record.name} · {record.branch_id ? `Site: ${branchName || 'Branch'}` : 'Company'} · {getQrStatus(record)} · Expires {new Date(record.expires_at).toLocaleString()} · {remainingUses}
              </option>
            )
          })}
        </select>
      </label>

      {selectedQrRecord && !selectedQrPreview && (
        <div ref={qrPreviewRef} className="mt-5 rounded-xl border border-amber-800 bg-slate-950 p-4 ring-2 ring-cyan-400">
          <div className="flex flex-wrap items-start justify-between gap-3">
            <div>
              <h3 className="font-semibold">{selectedQrRecord.name}</h3>
              <p className="mt-1 font-mono text-xs text-slate-400">QR ID · {getQrIdSuffix(selectedQrRecord.id)}</p>
              <p className="mt-1 text-sm text-slate-300">{selectedQrRecord.branch_id ? `SITE QR · ${qrBranches.find((branch) => branch.id === selectedQrRecord.branch_id)?.name || 'Branch'}` : 'COMPANY QR · All authorized sites'}</p>
              <p className="mt-1 text-sm text-slate-400">Status: {getQrStatus(selectedQrRecord)} · Expires: {new Date(selectedQrRecord.expires_at).toLocaleString()}</p>
              <p className="mt-1 text-sm text-slate-400">Uses: {selectedQrRecord.use_count}/{selectedQrRecord.max_uses ?? 'Unlimited'} · Remaining: {selectedQrRecord.max_uses === null ? 'Unlimited' : Math.max(0, selectedQrRecord.max_uses - selectedQrRecord.use_count)}</p>
              <p className="mt-3 rounded-lg border border-slate-700 bg-slate-950/60 p-3 text-sm text-slate-300">
                Only the secure token hash is stored. Download / Print is available only while the raw token is still shown in this generated or rotated QR preview; otherwise use Rotate token to create a printable replacement.
              </p>
            </div>
            <div className="flex flex-col gap-2">
              <div role="group" aria-label="Non-destructive QR actions" className="flex flex-wrap gap-2">
                <button type="button" disabled={selectedQrActionLoading} aria-busy={busy === `REPRINT_${selectedQrRecord.id}`} onClick={() => reprintQr(selectedQrRecord)} className="rounded-lg border border-cyan-800 px-3 py-2 text-sm text-cyan-300 disabled:opacity-50">{busy === `REPRINT_${selectedQrRecord.id}` ? 'Opening...' : 'Reprint'}</button>
                <button type="button" disabled={busy === `RENEW_${selectedQrRecord.id}`} onClick={() => renewQr(selectedQrRecord)} className="rounded-lg border border-cyan-800 px-3 py-2 text-sm text-cyan-300 disabled:opacity-50">{busy === `RENEW_${selectedQrRecord.id}` ? 'Renewing...' : 'Renew in place'}</button>
                <button type="button" disabled={selectedQrActionLoading} aria-busy={busy === `ROTATE_${selectedQrRecord.id}` || busy === `ROTATE_PRINT_${selectedQrRecord.id}`} onClick={() => rotateQr(selectedQrRecord)} className="rounded-lg border border-amber-800 px-3 py-2 text-sm text-amber-300 disabled:opacity-50">{busy === `ROTATE_${selectedQrRecord.id}` || busy === `ROTATE_PRINT_${selectedQrRecord.id}` ? 'Rotating...' : 'Rotate token'}</button>
                {selectedQrRecord.status === 'ACTIVE' && !selectedQrRecord.revoked_at && (
                  <button type="button" disabled={selectedQrActionLoading} onClick={() => rotateAndPrintQr(selectedQrRecord)} className="rounded-lg border border-amber-700 px-3 py-2 text-sm font-semibold text-amber-200 disabled:opacity-50">
                    {busy === `ROTATE_PRINT_${selectedQrRecord.id}` ? 'Rotating & preparing...' : 'Rotate & Print'}
                  </button>
                )}
              </div>
              <div role="group" aria-label="Destructive QR actions" className="flex flex-wrap gap-2 rounded-lg border border-red-950 bg-red-950/20 p-2">
                <button type="button" disabled={busy === `ARCHIVE_${selectedQrRecord.id}`} onClick={() => archiveQr(selectedQrRecord)} className="rounded-lg border border-red-800 px-3 py-2 text-sm text-red-300 disabled:opacity-50">{busy === `ARCHIVE_${selectedQrRecord.id}` ? 'Archiving...' : 'Delete / Archive'}</button>
                {getQrStatus(selectedQrRecord) === 'ACTIVE' && <button type="button" disabled={busy === `REVOKE_${selectedQrRecord.id}`} onClick={() => revokeQr(selectedQrRecord.id)} className="rounded-lg border border-red-800 px-3 py-2 text-sm text-red-300 disabled:opacity-50">Revoke</button>}
              </div>
            </div>
          </div>
          <p className="mt-4 rounded-lg border border-amber-900 bg-amber-950/30 p-3 text-sm text-amber-200">
            <strong>Hash-only — Rotate &amp; Print:</strong> the stored token cannot be recovered. Rotating invalidates old printed copies and creates a replacement print sheet. <strong>Renew in place</strong> preserves the existing ID and token for printed QR codes.
          </p>
        </div>
      )}

      {selectedQrId === 'NEW' && <div id="qr-generator-form">
      <div className="mt-5 grid gap-3 sm:grid-cols-2 lg:grid-cols-3">
        <label className="text-sm">QR name
          <input value={qrName} onChange={(event) => setQrName(event.target.value)} className="mt-1 w-full rounded-lg border border-slate-700 bg-slate-950 px-3 py-2.5" />
        </label>
        <label className="text-sm">QR scope
          <select value={qrScope} onChange={(event) => {
            setQrScope(event.target.value)
            if (event.target.value === 'COMPANY') setSelectedQrBranch('')
          }} className="mt-1 w-full rounded-lg border border-slate-700 bg-slate-950 px-3 py-2.5">
            <option value="COMPANY">Company QR — all authorized sites</option>
            <option value="SITE">Site QR — one assigned branch</option>
          </select>
        </label>
        {qrScope === 'SITE' && (
          <label className="text-sm">Assigned site
            <select required value={selectedQrBranch} onChange={(event) => setSelectedQrBranch(event.target.value)} className="mt-1 w-full rounded-lg border border-slate-700 bg-slate-950 px-3 py-2.5">
              <option value="">Select a site</option>
              {qrBranches.map((branch) => <option key={branch.id} value={branch.id}>{branch.name}</option>)}
            </select>
          </label>
        )}
        <label className="text-sm">Attendance location
          <input value={qrLocationName} onChange={(event) => setQrLocationName(event.target.value)} placeholder="Office / gate / site" className="mt-1 w-full rounded-lg border border-slate-700 bg-slate-950 px-3 py-2.5" />
        </label>
        <div className="min-w-0 sm:col-span-2 lg:col-span-3">
          <LocationPicker
            latitude={qrLocationLat}
            longitude={qrLocationLng}
            accuracy={qrLocationAccuracy}
            onLocationChange={({ latitude, longitude, accuracy }) => {
              setQrLocationLat(latitude)
              setQrLocationLng(longitude)
              setQrLocationAccuracy(accuracy)
              setError('')
              setSuccess('')
            }}
          />
        </div>
        <label className="text-sm">Latitude
          <input type="number" step="any" min="-90" max="90" value={qrLocationLat} onChange={(event) => {
            setQrLocationLat(event.target.value)
            setQrLocationAccuracy(null)
          }} className="mt-1 w-full rounded-lg border border-slate-700 bg-slate-950 px-3 py-2.5" />
        </label>
        <label className="text-sm">Longitude
          <input type="number" step="any" min="-180" max="180" value={qrLocationLng} onChange={(event) => {
            setQrLocationLng(event.target.value)
            setQrLocationAccuracy(null)
          }} className="mt-1 w-full rounded-lg border border-slate-700 bg-slate-950 px-3 py-2.5" />
        </label>
        <label className="text-sm">Valid from
          <input type="datetime-local" value={qrValidFrom} onChange={(event) => {
            setQrValidFromTouched(true)
            setQrValidFrom(event.target.value)
          }} className="mt-1 w-full rounded-lg border border-slate-700 bg-slate-950 px-3 py-2.5" />
          <span className="mt-1 block text-xs text-slate-500">Company timezone: {companyTimezone}</span>
        </label>
        <label className="text-sm">Validity period
          <select value={qrValidityPreset} onChange={(event) => setQrValidityPreset(event.target.value)} className="mt-1 w-full rounded-lg border border-slate-700 bg-slate-950 px-3 py-2.5">
            <option value="1_DAY">1 day</option><option value="7_DAYS">7 days</option><option value="15_DAYS">15 days</option><option value="30_DAYS">30 days</option>
            <option value="1_MONTH">1 month</option><option value="2_MONTHS">2 months</option><option value="3_MONTHS">3 months</option><option value="6_MONTHS">6 months</option>
            <option value="9_MONTHS">9 months</option><option value="12_MONTHS">12 months</option><option value="2_YEARS">2 years</option><option value="CUSTOM">Custom</option>
          </select>
        </label>
        {qrValidityPreset === 'CUSTOM' && (
          <div className="grid grid-cols-3 gap-2">
            <label className="text-sm">Days<input type="number" min="0" value={customQrDays} onChange={(event) => setCustomQrDays(event.target.value)} className="mt-1 w-full rounded-lg border border-slate-700 bg-slate-950 px-2 py-2.5" /></label>
            <label className="text-sm">Months<input type="number" min="0" value={customQrMonths} onChange={(event) => setCustomQrMonths(event.target.value)} className="mt-1 w-full rounded-lg border border-slate-700 bg-slate-950 px-2 py-2.5" /></label>
            <label className="text-sm">Years<input type="number" min="0" value={customQrYears} onChange={(event) => setCustomQrYears(event.target.value)} className="mt-1 w-full rounded-lg border border-slate-700 bg-slate-950 px-2 py-2.5" /></label>
          </div>
        )}
        <div>
          <label className="flex items-center gap-2 text-sm"><input type="checkbox" checked={limitQrUses} onChange={(event) => setLimitQrUses(event.target.checked)} />Set maximum scan/usage limit</label>
          {limitQrUses && <input type="number" min="1" max="1000000" value={qrMaxUses} onChange={(event) => setQrMaxUses(Number(event.target.value) || 1)} className="mt-2 w-full rounded-lg border border-slate-700 bg-slate-950 px-3 py-2.5" />}
        </div>
        <label className="text-sm">Attendance mode
          <select value={qrAttendanceMode} onChange={(event) => setQrAttendanceMode(event.target.value)} className="mt-1 w-full rounded-lg border border-slate-700 bg-slate-950 px-3 py-2.5">
            <option value="CHECK_IN">Check-in only</option><option value="CHECK_OUT">Check-out only</option><option value="BOTH">Check-in and check-out</option>
          </select>
        </label>
        <label className="flex items-center gap-2 self-end py-2 text-sm"><input type="checkbox" checked={preventDuplicateQr} onChange={(event) => setPreventDuplicateQr(event.target.checked)} />Prevent duplicate active QR for this site</label>
      </div>

      <div className="mt-3 rounded-lg border border-slate-800 bg-slate-950 p-3 text-sm">
        <span className="text-slate-400">Calculated expiry ({companyTimezone}): </span>
        {qrExpiryPreview ? new Intl.DateTimeFormat(undefined, { dateStyle: 'medium', timeStyle: 'short', timeZone: companyTimezone }).format(new Date(qrExpiryPreview)) : qrExpiryPreviewError}
      </div>
      <button type="button" disabled={Boolean(busy)} aria-busy={busy === 'CREATE_QR'} onClick={createQrToken} className="mt-4 w-full rounded-lg bg-cyan-500 px-4 py-2.5 text-sm font-semibold text-slate-950 disabled:opacity-50 sm:w-auto">
        {busy === 'CREATE_QR' ? 'Creating...' : 'Generate New QR'}
      </button>
      </div>}

      {selectedQrPreview && (
        <div ref={qrPreviewRef} className="mt-5 flex flex-wrap items-start gap-5 rounded-xl p-3 ring-2 ring-cyan-400">
          <div className="rounded-xl bg-white p-3"><QRCodeCanvas ref={qrCanvasRef} value={getQrPunchUrl(selectedQrPreview.token)} size={220} level="M" includeMargin /></div>
          <div className="min-w-0 max-w-md">
            <p className="font-semibold">{selectedQrPreview.name}</p>
            <p className="mt-1 text-sm text-cyan-300">{selectedQrPreview.scope === 'SITE' ? 'SITE QR' : 'COMPANY QR'} · {selectedQrPreview.scope === 'SITE' ? qrBranches.find((branch) => branch.id === selectedQrPreview.branchId)?.name : 'All authorized company sites'}</p>
            <p className="mt-2 text-sm text-slate-400">Valid from: {new Intl.DateTimeFormat(undefined, { dateStyle: 'medium', timeStyle: 'short', timeZone: selectedQrPreview.timezone }).format(new Date(selectedQrPreview.validFrom))}</p>
            <p className="mt-1 text-sm text-amber-300">Expires: {new Intl.DateTimeFormat(undefined, { dateStyle: 'medium', timeStyle: 'short', timeZone: selectedQrPreview.timezone }).format(new Date(selectedQrPreview.expiresAt))}</p>
            <p className="mt-1 text-sm text-slate-400">Maximum uses: {selectedQrPreview.maxUses ?? 'Unlimited'}</p>
            <div className="mt-3 flex flex-wrap gap-2">
              <button type="button" onClick={downloadGeneratedQr} className="rounded-lg border border-slate-700 px-3 py-2 text-sm">Download PNG</button>
              <button type="button" onClick={printGeneratedQr} className="rounded-lg border border-slate-700 px-3 py-2 text-sm">Print</button>
              <button type="button" onClick={copyGeneratedQrLink} className="rounded-lg border border-slate-700 px-3 py-2 text-sm">Copy Link</button>
              {navigator.share && <button type="button" onClick={shareGeneratedQr} className="rounded-lg border border-slate-700 px-3 py-2 text-sm">Share</button>}
              {selectedQrRecord && <button type="button" onClick={() => renewQr(selectedQrRecord)} className="rounded-lg border border-cyan-800 px-3 py-2 text-sm text-cyan-300">Renew in place</button>}
              {selectedQrRecord && <button type="button" disabled={selectedQrActionLoading} aria-busy={busy === `ROTATE_${selectedQrRecord.id}` || busy === `ROTATE_PRINT_${selectedQrRecord.id}`} onClick={() => rotateQr(selectedQrRecord)} className="rounded-lg border border-amber-800 px-3 py-2 text-sm text-amber-300 disabled:opacity-50">{busy === `ROTATE_${selectedQrRecord.id}` || busy === `ROTATE_PRINT_${selectedQrRecord.id}` ? 'Rotating...' : 'Rotate token'}</button>}
              {selectedQrRecord && <button type="button" onClick={() => archiveQr(selectedQrRecord)} className="rounded-lg border border-red-800 px-3 py-2 text-sm text-red-300">Delete / Archive</button>}
              {selectedQrRecord && getQrStatus(selectedQrRecord) === 'ACTIVE' && <button type="button" onClick={() => revokeQr(selectedQrRecord.id)} className="rounded-lg border border-red-800 px-3 py-2 text-sm text-red-300">Revoke</button>}
            </div>
            <p className="mt-3 text-xs text-slate-400">QR punch URL</p>
            <a href={getQrPunchUrl(selectedQrPreview.token)} className="block break-all rounded bg-slate-950 p-2 text-xs text-cyan-300 underline">{getQrPunchUrl(selectedQrPreview.token)}</a>
            <p className="mt-3 text-xs text-slate-400">Raw QR token</p>
            <code className="block break-all rounded bg-slate-950 p-2 text-xs text-slate-300">{selectedQrPreview.token}</code>
          </div>
        </div>
      )}
      {!selectedQrPreview && generatedQr?.token && (
        <div aria-hidden="true" style={{ position: 'fixed', left: '-10000px', top: 0 }}>
          <QRCodeCanvas
            ref={qrCanvasRef}
            value={getQrPunchUrl(generatedQr.token)}
            size={220}
            level="M"
            includeMargin
          />
        </div>
      )}

      <div className="mt-7 border-t border-slate-800 pt-5">
        <h3 className="text-lg font-semibold">QR management</h3>
        <div className="mt-3 grid gap-3 sm:grid-cols-2 lg:grid-cols-4">
          <input value={qrSearch} onChange={(event) => setQrSearch(event.target.value)} placeholder="Search QR name or location" className="rounded-lg border border-slate-700 bg-slate-950 px-3 py-2.5 text-sm" />
          <select value={qrScopeFilter} onChange={(event) => setQrScopeFilter(event.target.value)} className="rounded-lg border border-slate-700 bg-slate-950 px-3 py-2.5 text-sm">
            <option value="ALL">All QR scopes</option><option value="COMPANY">Company QR</option><option value="SITE">Site QR</option>
          </select>
          <select value={qrSiteFilter} onChange={(event) => setQrSiteFilter(event.target.value)} className="rounded-lg border border-slate-700 bg-slate-950 px-3 py-2.5 text-sm">
            <option value="ALL">All sites</option><option value="COMPANY">Company-wide</option>
            {qrBranches.map((branch) => <option key={branch.id} value={branch.id}>{branch.name}</option>)}
          </select>
          <select value={qrStatusFilter} onChange={(event) => setQrStatusFilter(event.target.value)} className="rounded-lg border border-slate-700 bg-slate-950 px-3 py-2.5 text-sm">
            <option value="ALL">All statuses</option><option value="ACTIVE">Active</option><option value="EXPIRED">Expired</option><option value="REVOKED">Revoked</option>
          </select>
          <select value={qrValidityFilter} onChange={(event) => setQrValidityFilter(event.target.value)} className="rounded-lg border border-slate-700 bg-slate-950 px-3 py-2.5 text-sm">
            <option value="ALL">All validity periods</option><option value="DAYS">Day-based</option><option value="MONTHS">Calendar months</option><option value="YEARS">Calendar years</option>
          </select>
          <input type="month" value={qrMonthFilter} onChange={(event) => setQrMonthFilter(event.target.value)} className="rounded-lg border border-slate-700 bg-slate-950 px-3 py-2.5 text-sm" />
          <input type="number" value={qrYearFilter} onChange={(event) => setQrYearFilter(event.target.value)} placeholder="Year" className="rounded-lg border border-slate-700 bg-slate-950 px-3 py-2.5 text-sm" />
        </div>
        <div className="mt-4 space-y-3">
          {qrRecords.filter((record) => {
            const search = qrSearch.toLowerCase()
            const matchesSearch = !search || `${record.name} ${record.location_name || ''}`.toLowerCase().includes(search)
            const effectiveStatus = record.status === 'ACTIVE' && new Date(record.expires_at) <= new Date() ? 'EXPIRED' : record.status
            const matchesStatus = qrStatusFilter === 'ALL' || effectiveStatus === qrStatusFilter
            const matchesScope = qrScopeFilter === 'ALL' || (record.branch_id ? qrScopeFilter === 'SITE' : qrScopeFilter === 'COMPANY')
            const matchesSite = qrSiteFilter === 'ALL' || (qrSiteFilter === 'COMPANY' ? !record.branch_id : record.branch_id === qrSiteFilter)
            const matchesValidity = qrValidityFilter === 'ALL'
              || (qrValidityFilter === 'DAYS' && record.validity_days > 0 && record.validity_months === 0 && record.validity_years === 0)
              || (qrValidityFilter === 'MONTHS' && record.validity_months > 0 && record.validity_years === 0)
              || (qrValidityFilter === 'YEARS' && record.validity_years > 0)
            const created = record.created_at ? new Date(record.created_at) : null
            const matchesMonth = !qrMonthFilter || (created && `${created.getFullYear()}-${String(created.getMonth() + 1).padStart(2, '0')}` === qrMonthFilter)
            const matchesYear = !qrYearFilter || (created && created.getFullYear() === Number(qrYearFilter))
            return matchesSearch && matchesStatus && matchesScope && matchesSite && matchesValidity && matchesMonth && matchesYear
          }).map((record) => {
            const branch = qrBranches.find((item) => item.id === record.branch_id)
            const status = record.status === 'ACTIVE' && new Date(record.expires_at) <= new Date() ? 'EXPIRED' : record.status
            const qrIdSuffix = getQrIdSuffix(record.id)
            const hasPrintableQr = generatedQr?.id === record.id && Boolean(generatedQr?.token)
            const canRotateAndPrint = record.status === 'ACTIVE' && !record.revoked_at
            const qrActionLoading = [
              `REPRINT_${record.id}`,
              `ROTATE_${record.id}`,
              `ROTATE_PRINT_${record.id}`,
            ].includes(busy)
            return (
              <article key={record.id} className="grid gap-3 rounded-lg border border-slate-800 p-4 lg:grid-cols-[1fr_auto]">
                <div>
                  <div className="flex flex-wrap items-center gap-2">
                    <p className="font-semibold">{record.name}</p>
                    <span className={`rounded-full px-2 py-1 text-xs ${status === 'ACTIVE' ? 'bg-emerald-950 text-emerald-300' : status === 'REVOKED' ? 'bg-red-950 text-red-300' : 'bg-slate-800 text-slate-300'}`}>{status}</span>
                    <span className="rounded border border-slate-700 px-2 py-1 font-mono text-[11px] text-slate-300">QR ID · {qrIdSuffix}</span>
                    <ManualHelpButton
                      contextKey="qr-card"
                      metadata={{
                        qrName: record.name,
                        qrId: qrIdSuffix,
                        status,
                        scope: record.branch_id ? `Site · ${branch?.name || 'Site'}` : 'Company',
                        location: `${record.location_name || 'No location name'} · ${record.attendance_mode}`,
                        gps: record.location_lat != null && record.location_lng != null
                          ? `${Number(record.location_lat).toFixed(6)}, ${Number(record.location_lng).toFixed(6)}`
                          : 'Not set',
                        validFrom: record.valid_from ? new Date(record.valid_from).toLocaleString() : '—',
                        validUntil: record.expires_at ? new Date(record.expires_at).toLocaleString() : '—',
                        usage: `${record.use_count}/${record.max_uses ?? 'Unlimited'} · ${record.max_uses === null ? 'Unlimited remaining' : `${Math.max(0, record.max_uses - record.use_count)} remaining`}`,
                      }}
                    />
                  </div>
                  <p className="mt-1 text-xs text-cyan-300">{record.branch_id ? `SITE QR · ${branch?.name || 'Site'}` : 'COMPANY QR · All authorized sites'}</p>
                  <p className="mt-1 text-xs text-slate-400">Location: {record.location_name || 'No location name'} · {record.attendance_mode}</p>
                  {record.location_lat != null && record.location_lng != null && (
                    <p className="mt-1 text-xs text-slate-400">GPS: {Number(record.location_lat).toFixed(6)}, {Number(record.location_lng).toFixed(6)}</p>
                  )}
                  <p className="mt-1 text-xs text-slate-400">Created by: {record.qr_metadata?.created_by || 'Unknown'}</p>
                  <p className="mt-1 text-xs text-slate-400">Created: {record.created_at ? new Date(record.created_at).toLocaleString() : '-'}</p>
                  <p className="mt-1 text-xs text-slate-400">Valid: {new Intl.DateTimeFormat(undefined, { dateStyle: 'medium', timeStyle: 'short', timeZone: record.qr_metadata?.timezone || companyTimezone }).format(new Date(record.valid_from))} → {new Intl.DateTimeFormat(undefined, { dateStyle: 'medium', timeStyle: 'short', timeZone: record.qr_metadata?.timezone || companyTimezone }).format(new Date(record.expires_at))}</p>
                  <p className="mt-1 text-xs text-slate-400">Duration: {record.validity_years ? `${record.validity_years} year(s) ` : ''}{record.validity_months ? `${record.validity_months} month(s) ` : ''}{record.validity_days ? `${record.validity_days} day(s)` : ''}</p>
                  <p className="mt-1 text-xs text-slate-400">Uses: {record.use_count}/{record.max_uses ?? 'Unlimited'} · Remaining: {record.max_uses === null ? 'Unlimited' : Math.max(0, record.max_uses - record.use_count)}</p>
                  {!hasPrintableQr ? (
                    <p className="mt-2 rounded border border-slate-800 bg-slate-950 px-2 py-1.5 text-xs text-slate-400">
                      {canRotateAndPrint
                        ? 'Hash-only — Rotate & Print. The stored token cannot be recovered; rotating invalidates old printed copies.'
                        : 'This QR is revoked. Generate a new QR to print a replacement.'}
                    </p>
                  ) : null}
                </div>
                <div className="flex flex-col items-start gap-2 lg:items-end">
                  <div role="group" aria-label="Non-destructive QR actions" className="flex flex-wrap items-start gap-2 lg:justify-end">
                    <button type="button" onClick={() => openEditGps(record)} className="min-h-[40px] rounded-lg border border-cyan-700 px-3 py-2 text-xs font-semibold text-cyan-300 sm:text-sm">Edit GPS</button>
                    {status === 'ACTIVE' && hasPrintableQr && (
                      <button type="button" onClick={() => openDownloadPrintQr(record)} className="min-h-[40px] rounded-lg border border-cyan-800 px-3 py-2 text-xs font-semibold text-cyan-300 sm:text-sm">
                        Download / Print QR
                      </button>
                    )}
                    <button
                      type="button"
                      disabled={qrActionLoading}
                      aria-busy={busy === `REPRINT_${record.id}`}
                      onClick={() => reprintQr(record)}
                      className="min-h-[40px] rounded-lg border border-cyan-800 px-3 py-2 text-xs font-semibold text-cyan-300 disabled:opacity-50 sm:text-sm"
                    >
                      {busy === `REPRINT_${record.id}` ? 'Opening...' : 'Reprint'}
                    </button>
                    <button type="button" disabled={busy === `RENEW_${record.id}`} onClick={() => renewQr(record)} className="min-h-[40px] rounded-lg border border-cyan-800 px-3 py-2 text-xs text-cyan-300 disabled:opacity-50 sm:text-sm">{busy === `RENEW_${record.id}` ? 'Renewing...' : 'Renew in place'}</button>
                    <button type="button" disabled={qrActionLoading} aria-busy={busy === `ROTATE_${record.id}` || busy === `ROTATE_PRINT_${record.id}`} onClick={() => rotateQr(record)} className="min-h-[40px] rounded-lg border border-amber-800 px-3 py-2 text-xs text-amber-300 disabled:opacity-50 sm:text-sm">{busy === `ROTATE_${record.id}` || busy === `ROTATE_PRINT_${record.id}` ? 'Rotating...' : 'Rotate token'}</button>
                    <button type="button" disabled={busy === `HISTORY_${record.id}`} onClick={() => viewQrHistory(record)} className="min-h-[40px] rounded-lg border border-slate-700 px-3 py-2 text-xs sm:text-sm">Scan history</button>
                  </div>
                  <div role="group" aria-label="Destructive QR actions" className="flex flex-wrap items-start gap-2 rounded-lg border border-red-950 bg-red-950/20 p-2 lg:justify-end">
                    <button type="button" disabled={busy === `ARCHIVE_${record.id}`} onClick={() => archiveQr(record)} className="min-h-[40px] rounded-lg border border-red-800 px-3 py-2 text-xs text-red-300 disabled:opacity-50 sm:text-sm">{busy === `ARCHIVE_${record.id}` ? 'Archiving...' : 'Delete / Archive'}</button>
                    {status === 'ACTIVE' && <button type="button" disabled={busy === `REVOKE_${record.id}`} onClick={() => revokeQr(record.id)} className="min-h-[40px] rounded-lg border border-red-800 px-3 py-2 text-xs text-red-300 disabled:opacity-50 sm:text-sm">{busy === `REVOKE_${record.id}` ? 'Revoking...' : 'Revoke'}</button>}
                  </div>
                </div>
                {qrHistory?.qrId === record.id && (
                  <div className="rounded-lg border border-slate-800 bg-slate-950 p-3 lg:col-span-2">
                    <div className="flex items-center justify-between">
                      <h4 className="font-semibold">Recent QR attendance history</h4>
                      <button type="button" onClick={() => setQrHistory(null)} className="text-xs text-slate-400">Close</button>
                    </div>
                    {qrHistory.loading ? <p className="mt-3 text-sm text-slate-400">Loading history...</p> : qrHistory.events.length === 0 ? (
                      <p className="mt-3 text-sm text-slate-400">No attendance events were recorded with this QR.</p>
                    ) : (
                      <ul className="mt-3 divide-y divide-slate-800">
                        {qrHistory.events.map((event) => {
                          const employee = qrHistory.employees.find((item) => item.id === event.employee_id)
                          return <li key={event.id} className="flex flex-wrap justify-between gap-2 py-2 text-sm"><span>{employee?.full_name || 'Employee'} ({employee?.employee_code || event.employee_id}) · {event.event_type}</span><span className="text-slate-400">{new Date(event.occurred_at).toLocaleString()} · {event.sync_status}</span></li>
                        })}
                      </ul>
                    )}
                  </div>
                )}
              </article>
            )
          })}
          {qrRecords.length === 0 && <p className="text-sm text-slate-400">No attendance QR codes created yet.</p>}
        </div>
      </div>

      {editingGpsQr && (
        <div className="fixed inset-0 z-[80] flex items-end justify-center bg-slate-950/80 p-0 sm:items-center sm:p-4" role="dialog" aria-modal="true" aria-labelledby="edit-gps-title">
          <div className="max-h-[90vh] w-full max-w-lg overflow-y-auto rounded-t-2xl border border-slate-700 bg-slate-900 p-4 text-slate-100 shadow-2xl sm:rounded-xl sm:p-6">
            <div className="flex items-start justify-between gap-3">
              <div>
                <h3 id="edit-gps-title" className="text-lg font-semibold">Edit GPS</h3>
                <p className="mt-1 text-xs text-slate-400">{editingGpsQr.name} · The QR token and printed sticker remain unchanged.</p>
              </div>
              <button type="button" onClick={closeEditGps} disabled={editGpsBusy} className="min-h-[40px] rounded-lg border border-slate-700 px-3 text-sm text-slate-300">Close</button>
            </div>

            <div className="mt-4 grid grid-cols-1 gap-3 sm:grid-cols-2">
              <label className="text-sm sm:col-span-2">
                Location name
                <input
                  value={editGpsName}
                  onChange={(event) => setEditGpsName(event.target.value)}
                  placeholder="Office / gate / site"
                  className="mt-1 min-h-[44px] w-full rounded-lg border border-slate-700 bg-slate-950 px-3 py-2.5"
                />
              </label>

              <div className="sm:col-span-2">
                <LocationPicker
                  latitude={editGpsLat}
                  longitude={editGpsLng}
                  accuracy={editGpsAccuracy}
                  onLocationChange={({ latitude, longitude, accuracy }) => {
                    setEditGpsLat(latitude)
                    setEditGpsLng(longitude)
                    setEditGpsAccuracy(accuracy)
                    setError('')
                  }}
                />
              </div>

              <label className="text-sm">
                Latitude
                <input
                  type="number"
                  step="any"
                  min="-90"
                  max="90"
                  required
                  value={editGpsLat}
                  onChange={(event) => {
                    setEditGpsLat(event.target.value)
                    setEditGpsAccuracy(null)
                  }}
                  className="mt-1 min-h-[44px] w-full rounded-lg border border-slate-700 bg-slate-950 px-3 py-2.5"
                />
              </label>
              <label className="text-sm">
                Longitude
                <input
                  type="number"
                  step="any"
                  min="-180"
                  max="180"
                  required
                  value={editGpsLng}
                  onChange={(event) => {
                    setEditGpsLng(event.target.value)
                    setEditGpsAccuracy(null)
                  }}
                  className="mt-1 min-h-[44px] w-full rounded-lg border border-slate-700 bg-slate-950 px-3 py-2.5"
                />
              </label>

              {editingGpsQr.branch_id && (
                <label className="flex items-center gap-2 text-sm sm:col-span-2">
                  <input
                    type="checkbox"
                    checked={editGpsSyncGeofence}
                    onChange={(event) => setEditGpsSyncGeofence(event.target.checked)}
                  />
                  Also update branch geofence coordinates
                </label>
              )}
            </div>

            {error && <p role="alert" className="mt-3 rounded-lg border border-red-800 bg-red-950/40 px-3 py-2 text-xs text-red-200">{error}</p>}

            <div className="sticky bottom-0 -mx-4 mt-4 grid grid-cols-1 gap-2 border-t border-slate-800 bg-slate-900 px-4 py-3 sm:static sm:mx-0 sm:grid-cols-2 sm:px-0 sm:pb-0">
              <button type="button" onClick={closeEditGps} disabled={editGpsBusy} className="min-h-[44px] rounded-lg border border-slate-700 px-4 py-2.5 text-sm font-semibold text-slate-200 disabled:opacity-50 sm:order-1">Cancel</button>
              <button type="button" onClick={saveEditGps} disabled={editGpsBusy} className="min-h-[44px] rounded-lg bg-cyan-500 px-4 py-2.5 text-sm font-semibold text-slate-950 disabled:opacity-50 sm:order-2">
                {editGpsBusy ? 'Saving...' : 'Save GPS'}
              </button>
            </div>
          </div>
        </div>
      )}

      {!editingGpsQr && (error || success) && <CenteredMessageDialog message={error || success} title={error ? 'QR management error' : 'QR management update'} variant={error ? 'error' : 'success'} onClose={() => { setError(''); setSuccess('') }} />}
    </section>
  )
}
