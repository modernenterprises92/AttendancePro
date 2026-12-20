import { createClient, type SupabaseClient, type User } from 'npm:@supabase/supabase-js@2'

type JsonObject = Record<string, unknown>
type BackupColumn = {
  name: string
  data_type: string
  udt_name: string
  nullable: boolean
  ordinal_position: number
}
type BackupTable = {
  name: string
  columns: BackupColumn[]
  primaryKeyColumns: string[]
}
type BackupWarning = { table: string; code: string; message: string }
type ConnectionRow = {
  id: number
  status: string
  connected_email: string | null
  folder_id: string | null
  folder_name: string | null
  refresh_token_ciphertext: string | null
  connected_at: string | null
  last_verified_at: string | null
}
type OAuthState = { user_id: string; return_origin: string }

const MAX_BACKUP_SIZE_BYTES = 20 * 1024 * 1024
const MULTIPART_UPLOAD_LIMIT_BYTES = 5 * 1024 * 1024
const BACKUP_PAGE_SIZE = 500
const backupEncoder = new TextEncoder()

class HttpError extends Error {
  status: number
  code: string

  constructor(status: number, code: string, message: string) {
    super(message)
    this.status = status
    this.code = code
  }
}

function requiredEnv(name: string): string {
  const value = Deno.env.get(name)?.trim()
  if (!value) throw new HttpError(503, 'NOT_CONFIGURED', `${name} is not configured`)
  return value
}

function allowedOrigins(): string[] {
  return (Deno.env.get('ALLOWED_APP_ORIGINS') ?? '')
    .split(',')
    .map((origin) => origin.trim())
    .filter(Boolean)
}

function cors(request: Request): { allowed: boolean; headers: HeadersInit } {
  const origins = allowedOrigins()
  const origin = request.headers.get('Origin') ?? ''
  return {
    allowed: Boolean(origin) && origins.includes(origin),
    headers: {
      'Access-Control-Allow-Origin': origins.includes(origin) ? origin : 'null',
      'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type',
      'Access-Control-Allow-Methods': 'POST, OPTIONS',
      Vary: 'Origin',
    },
  }
}

function jsonResponse(body: JsonObject, status: number, headers: HeadersInit = {}): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: {
      ...Object.fromEntries(new Headers(headers)),
      'Content-Type': 'application/json; charset=utf-8',
      'Cache-Control': 'no-store',
    },
  })
}

function asObject(value: unknown): JsonObject | null {
  return value !== null && typeof value === 'object' && !Array.isArray(value)
    ? value as JsonObject
    : null
}

async function readJsonObject(request: Request): Promise<JsonObject> {
  const rawBody = await request.text()
  if (new TextEncoder().encode(rawBody).byteLength > 8192) {
    throw new HttpError(413, 'BODY_TOO_LARGE', 'Request body is too large')
  }
  let value: unknown
  try {
    value = JSON.parse(rawBody)
  } catch {
    throw new HttpError(400, 'INVALID_JSON', 'A valid JSON object is required')
  }
  const body = asObject(value)
  if (!body) throw new HttpError(400, 'INVALID_JSON', 'A valid JSON object is required')
  return body
}

function adminClient(): SupabaseClient {
  const serviceRoleKey = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY') ?? Deno.env.get('SERVICE_ROLE_KEY')
  if (!serviceRoleKey?.trim()) {
    throw new HttpError(503, 'NOT_CONFIGURED', 'Supabase service-role access is not configured')
  }
  return createClient(requiredEnv('SUPABASE_URL'), serviceRoleKey, {
    auth: { autoRefreshToken: false, persistSession: false },
  })
}

async function requireSuperAdmin(request: Request): Promise<{ admin: SupabaseClient; user: User }> {
  const authorization = request.headers.get('Authorization')
  if (!authorization?.startsWith('Bearer ')) {
    throw new HttpError(401, 'AUTH_REQUIRED', 'Sign in as a Super Admin to continue')
  }
  const userClient = createClient(requiredEnv('SUPABASE_URL'), requiredEnv('SUPABASE_ANON_KEY'), {
    global: { headers: { Authorization: authorization } },
    auth: { autoRefreshToken: false, persistSession: false },
  })
  const { data, error } = await userClient.auth.getUser()
  if (error || !data.user) {
    throw new HttpError(401, 'INVALID_SESSION', 'Your session is invalid or expired')
  }

  const { data: role, error: roleError } = await userClient
    .from('platform_roles')
    .select('role')
    .eq('user_id', data.user.id)
    .maybeSingle()
  if (roleError) {
    console.error('Google Drive platform role lookup failed', {
      code: roleError.code,
      message: roleError.message,
      details: roleError.details,
      hint: roleError.hint,
    })
    throw new HttpError(503, 'AUTHORIZATION_UNAVAILABLE', 'Unable to verify Super Admin access')
  }
  if (role?.role !== 'SUPER_ADMIN') {
    throw new HttpError(403, 'SUPER_ADMIN_REQUIRED', 'Super Admin access is required')
  }
  const admin = adminClient()
  return { admin, user: data.user }
}

function encodeBase64Url(bytes: Uint8Array): string {
  let binary = ''
  for (const byte of bytes) binary += String.fromCharCode(byte)
  return btoa(binary).replaceAll('+', '-').replaceAll('/', '_').replace(/=+$/g, '')
}

function decodeBase64Url(value: string): Uint8Array {
  const normalized = value.replaceAll('-', '+').replaceAll('_', '/')
  const padded = normalized + '='.repeat((4 - normalized.length % 4) % 4)
  return Uint8Array.from(atob(padded), (character) => character.charCodeAt(0))
}

async function hashState(state: string): Promise<string> {
  return encodeBase64Url(
    new Uint8Array(await crypto.subtle.digest('SHA-256', new TextEncoder().encode(state))),
  )
}

async function encryptionKey(): Promise<CryptoKey> {
  const encodedKey = requiredEnv('GOOGLE_TOKEN_ENCRYPTION_KEY')
  let rawKey: Uint8Array
  try {
    rawKey = decodeBase64Url(encodedKey)
  } catch {
    throw new HttpError(503, 'NOT_CONFIGURED', 'GOOGLE_TOKEN_ENCRYPTION_KEY must be valid Base64 for 32 random bytes')
  }
  if (rawKey.byteLength !== 32) {
    throw new HttpError(503, 'NOT_CONFIGURED', 'GOOGLE_TOKEN_ENCRYPTION_KEY must decode to 32 bytes')
  }
  try {
    return await crypto.subtle.importKey('raw', rawKey, { name: 'AES-GCM' }, false, ['encrypt', 'decrypt'])
  } catch {
    throw new HttpError(503, 'NOT_CONFIGURED', 'GOOGLE_TOKEN_ENCRYPTION_KEY could not be loaded')
  }
}

async function encryptToken(token: string): Promise<string> {
  const iv = crypto.getRandomValues(new Uint8Array(12))
  const encrypted = await crypto.subtle.encrypt(
    { name: 'AES-GCM', iv },
    await encryptionKey(),
    new TextEncoder().encode(token),
  )
  return `${encodeBase64Url(iv)}.${encodeBase64Url(new Uint8Array(encrypted))}`
}

async function decryptToken(ciphertext: string): Promise<string> {
  const [encodedIv, encodedData, extra] = ciphertext.split('.')
  if (!encodedIv || !encodedData || extra) {
    throw new HttpError(409, 'TOKEN_RECONNECT_REQUIRED', 'Stored Google Drive credentials are invalid; reconnect Google Drive')
  }
  let iv: Uint8Array
  let encryptedData: Uint8Array
  try {
    iv = decodeBase64Url(encodedIv)
    encryptedData = decodeBase64Url(encodedData)
  } catch {
    throw new HttpError(409, 'TOKEN_RECONNECT_REQUIRED', 'Stored Google Drive credentials are invalid; reconnect Google Drive')
  }
  if (iv.byteLength !== 12 || encryptedData.byteLength < 16) {
    throw new HttpError(409, 'TOKEN_RECONNECT_REQUIRED', 'Stored Google Drive credentials are invalid; reconnect Google Drive')
  }
  const key = await encryptionKey()
  try {
    const plaintext = await crypto.subtle.decrypt(
      { name: 'AES-GCM', iv },
      key,
      encryptedData,
    )
    return new TextDecoder().decode(plaintext)
  } catch {
    throw new HttpError(409, 'TOKEN_RECONNECT_REQUIRED', 'Stored Google Drive credentials cannot be decrypted; verify the encryption key and reconnect Google Drive')
  }
}

function callbackUrl(): string {
  const configured = new URL(requiredEnv('GOOGLE_REDIRECT_URI'))
  const supabaseOrigin = new URL(requiredEnv('SUPABASE_URL')).origin
  const expected = `${supabaseOrigin}/functions/v1/google-drive-oauth`
  if (
    configured.toString().replace(/\/$/g, '') !== expected
    || (configured.protocol !== 'https:' && configured.hostname !== 'localhost' && configured.hostname !== '127.0.0.1')
  ) {
    throw new HttpError(503, 'NOT_CONFIGURED', 'GOOGLE_REDIRECT_URI must match the deployed Google callback URL')
  }
  return configured.toString().replace(/\/$/g, '')
}

async function fetchWithTimeout(
  input: string | URL,
  init: RequestInit,
  timeoutMs = 15000,
): Promise<Response> {
  const controller = new AbortController()
  const timer = setTimeout(() => controller.abort(), timeoutMs)
  try {
    return await fetch(input, { ...init, signal: controller.signal })
  } catch {
    throw new HttpError(502, 'GOOGLE_UNAVAILABLE', 'Google could not be reached; retry the operation')
  } finally {
    clearTimeout(timer)
  }
}

async function googleApi(
  accessToken: string,
  url: string,
  init: RequestInit = {},
  timeoutMs = 15000,
): Promise<Response> {
  const response = await fetchWithTimeout(url, {
    ...init,
    headers: { ...(init.headers ?? {}), Authorization: `Bearer ${accessToken}` },
  }, timeoutMs)
  if (response.status === 401) {
    throw new HttpError(409, 'TOKEN_EXPIRED', 'Google access expired; reconnect the account')
  }
  if (!response.ok) {
    throw new HttpError(502, 'DRIVE_REQUEST_FAILED', 'Google Drive could not complete the request')
  }
  return response
}

async function refreshAccessToken(refreshToken: string): Promise<string> {
  const response = await fetchWithTimeout('https://oauth2.googleapis.com/token', {
    method: 'POST',
    headers: { 'Content-Type': 'application/x-www-form-urlencoded' },
    body: new URLSearchParams({
      client_id: requiredEnv('GOOGLE_CLIENT_ID'),
      client_secret: requiredEnv('GOOGLE_CLIENT_SECRET'),
      refresh_token: refreshToken,
      grant_type: 'refresh_token',
    }),
  })
  let tokenBody: JsonObject | null = null
  try {
    tokenBody = asObject(await response.json())
  } catch {
    tokenBody = null
  }
  if (!response.ok) {
    if (tokenBody?.error === 'invalid_grant') {
      throw new HttpError(409, 'TOKEN_EXPIRED', 'Google access expired; reconnect the account')
    }
    throw new HttpError(502, 'TOKEN_REFRESH_FAILED', 'Google could not refresh access; retry or reconnect')
  }
  if (typeof tokenBody?.access_token !== 'string') {
    throw new HttpError(502, 'TOKEN_REFRESH_FAILED', 'Google returned an invalid token response')
  }
  return tokenBody.access_token
}

async function ensureBackupFolder(accessToken: string): Promise<{ id: string; name: string }> {
  const query = new URLSearchParams({
    q: "(appProperties has { key='attendance_pro_purpose' and value='backup_folder' } or name='AttendancePro_Backups') and mimeType='application/vnd.google-apps.folder' and trashed=false",
    fields: 'files(id,name,appProperties)',
    pageSize: '10',
  })
  const listResponse = await googleApi(
    accessToken,
    `https://www.googleapis.com/drive/v3/files?${query.toString()}`,
  )
  const listBody = asObject(await listResponse.json())
  const files = Array.isArray(listBody?.files) ? listBody.files : []
  const folders = files
    .map(asObject)
    .filter((file) => typeof file?.id === 'string' && typeof file.name === 'string')
  const folder = folders.find((file) => {
    const properties = asObject(file.appProperties)
    return properties?.attendance_pro_purpose === 'backup_folder'
  }) ?? folders.find((file) => file.name === 'AttendancePro_Backups')
  if (typeof folder?.id === 'string' && typeof folder.name === 'string') {
    return { id: folder.id, name: folder.name }
  }

  const createResponse = await googleApi(
    accessToken,
    'https://www.googleapis.com/drive/v3/files?fields=id,name',
    {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({
        name: 'AttendancePro_Backups',
        mimeType: 'application/vnd.google-apps.folder',
        appProperties: { attendance_pro_purpose: 'backup_folder' },
      }),
    },
  )
  const created = asObject(await createResponse.json())
  if (typeof created?.id !== 'string' || typeof created.name !== 'string') {
    throw new HttpError(502, 'DRIVE_FOLDER_FAILED', 'Google Drive did not return a valid backup folder')
  }
  return { id: created.id, name: created.name }
}

async function loadConnection(admin: SupabaseClient): Promise<ConnectionRow | null> {
  const { data, error } = await admin
    .from('google_drive_connections')
    .select('id,status,connected_email,folder_id,folder_name,refresh_token_ciphertext,connected_at,last_verified_at')
    .eq('id', 1)
    .maybeSingle()
  if (error) {
    console.error('Google Drive connection lookup failed')
    throw new HttpError(503, 'CONNECTION_LOOKUP_FAILED', 'Unable to load Google Drive connection details')
  }
  return data as ConnectionRow | null
}

function publicStatus(row: ConnectionRow | null) {
  if (!row) {
    return {
      status: 'NOT_CONNECTED',
      connected_email: null,
      folder_name: null,
      connected_at: null,
      last_verified_at: null,
    }
  }
  return {
    status: row.status,
    connected_email: row.status === 'CONNECTED' ? row.connected_email : null,
    folder_name: row.status === 'CONNECTED' ? row.folder_name : null,
    connected_at: row.connected_at,
    last_verified_at: row.last_verified_at,
  }
}

async function startConnection(admin: SupabaseClient, userId: string, origin: string) {
  const clientId = requiredEnv('GOOGLE_CLIENT_ID')
  const redirectUri = callbackUrl()
  const now = new Date().toISOString()
  const { error: expiredError } = await admin
    .from('google_drive_oauth_states')
    .delete()
    .lt('expires_at', now)
  if (expiredError) {
    console.error('Expired Google Drive OAuth state cleanup failed')
    throw new HttpError(503, 'OAUTH_STATE_FAILED', 'Unable to start Google Drive connection')
  }
  const { error: userStatesError } = await admin
    .from('google_drive_oauth_states')
    .delete()
    .eq('user_id', userId)
  if (userStatesError) {
    console.error('Previous Google Drive OAuth state cleanup failed')
    throw new HttpError(503, 'OAUTH_STATE_FAILED', 'Unable to start Google Drive connection')
  }

  const state = encodeBase64Url(crypto.getRandomValues(new Uint8Array(32)))
  const { error: insertError } = await admin.from('google_drive_oauth_states').insert({
    state_hash: await hashState(state),
    user_id: userId,
    return_origin: origin,
    expires_at: new Date(Date.now() + 10 * 60 * 1000).toISOString(),
  })
  if (insertError) {
    console.error('Google Drive OAuth state creation failed')
    throw new HttpError(503, 'OAUTH_STATE_FAILED', 'Unable to start Google Drive connection')
  }

  const authorizationUrl = new URL('https://accounts.google.com/o/oauth2/v2/auth')
  authorizationUrl.search = new URLSearchParams({
    client_id: clientId,
    redirect_uri: redirectUri,
    response_type: 'code',
    scope: 'https://www.googleapis.com/auth/drive.file',
    access_type: 'offline',
    prompt: 'consent',
    include_granted_scopes: 'true',
    state,
  }).toString()
  return { authorization_url: authorizationUrl.toString() }
}

async function testConnection(admin: SupabaseClient, row: ConnectionRow | null) {
  if (!row?.refresh_token_ciphertext || !row.folder_id) {
    throw new HttpError(409, 'NOT_CONNECTED', 'Connect Google Drive before testing the connection')
  }

  let accessToken: string
  try {
    accessToken = await refreshAccessToken(await decryptToken(row.refresh_token_ciphertext))
  } catch (error) {
    if (error instanceof HttpError && ['TOKEN_EXPIRED', 'TOKEN_RECONNECT_REQUIRED'].includes(error.code)) {
      const { error: updateError } = await admin
        .from('google_drive_connections')
        .update({
          status: error.code === 'TOKEN_EXPIRED' ? 'TOKEN_EXPIRED' : 'CONNECTION_FAILED',
          updated_at: new Date().toISOString(),
        })
        .eq('id', 1)
      if (updateError) console.error('Google Drive invalid-token status update failed')
    }
    throw error
  }

  const folderResponse = await googleApi(
    accessToken,
    `https://www.googleapis.com/drive/v3/files/${encodeURIComponent(row.folder_id)}?fields=id,name,mimeType,trashed`,
  )
  const folder = asObject(await folderResponse.json())
  if (
    folder?.id !== row.folder_id
    || folder.mimeType !== 'application/vnd.google-apps.folder'
    || folder.trashed === true
  ) {
    throw new HttpError(502, 'DRIVE_FOLDER_UNAVAILABLE', 'The configured Google Drive folder is unavailable')
  }

  const boundary = `attendancepro-${crypto.randomUUID()}`
  const metadata = {
    name: `AttendancePro connection test ${crypto.randomUUID()}.txt`,
    mimeType: 'text/plain',
    parents: [row.folder_id],
    appProperties: { attendance_pro_purpose: 'connection_test' },
  }
  const content = `Attendance Pro Google Drive connection verification ${new Date().toISOString()}`
  const multipartBody = [
    `--${boundary}`,
    'Content-Type: application/json; charset=UTF-8',
    '',
    JSON.stringify(metadata),
    `--${boundary}`,
    'Content-Type: text/plain; charset=UTF-8',
    '',
    content,
    `--${boundary}--`,
    '',
  ].join('\r\n')
  const createResponse = await googleApi(
    accessToken,
    'https://www.googleapis.com/upload/drive/v3/files?uploadType=multipart&fields=id',
    {
      method: 'POST',
      headers: { 'Content-Type': `multipart/related; boundary=${boundary}` },
      body: multipartBody,
    },
  )
  const testFile = asObject(await createResponse.json())
  if (typeof testFile?.id !== 'string') {
    throw new HttpError(502, 'DRIVE_TEST_FAILED', 'Google Drive did not create the connection test file')
  }

  try {
    await googleApi(
      accessToken,
      `https://www.googleapis.com/drive/v3/files/${encodeURIComponent(testFile.id)}`,
      { method: 'DELETE' },
    )
  } catch {
    console.error('Google Drive connection-test file cleanup failed')
    throw new HttpError(502, 'DRIVE_TEST_CLEANUP_FAILED', 'Connection test could not remove its temporary file; remove it from the backup folder')
  }

  const verifiedAt = new Date().toISOString()
  const { error: updateError } = await admin
    .from('google_drive_connections')
    .update({ status: 'CONNECTED', last_verified_at: verifiedAt, updated_at: verifiedAt })
    .eq('id', 1)
  if (updateError) {
    console.error('Google Drive verification timestamp update failed')
    throw new HttpError(503, 'VERIFICATION_SAVE_FAILED', 'Connection was tested, but verification time could not be saved')
  }
  return { status: 'CONNECTED', last_verified_at: verifiedAt }
}

async function disconnectConnection(admin: SupabaseClient, row: ConnectionRow | null) {
  let revocationConfirmed = true
  if (row?.refresh_token_ciphertext) {
    try {
      const refreshToken = await decryptToken(row.refresh_token_ciphertext)
      const revokeResponse = await fetchWithTimeout('https://oauth2.googleapis.com/revoke', {
        method: 'POST',
        headers: { 'Content-Type': 'application/x-www-form-urlencoded' },
        body: new URLSearchParams({ token: refreshToken }),
      })
      revocationConfirmed = revokeResponse.ok
    } catch {
      revocationConfirmed = false
    }
  }

  const timestamp = new Date().toISOString()
  const { error } = await admin.from('google_drive_connections').upsert({
    id: 1,
    status: 'DISCONNECTED',
    connected_email: null,
    folder_id: null,
    folder_name: null,
    refresh_token_ciphertext: null,
    connected_by: null,
    connected_at: row?.connected_at ?? null,
    last_verified_at: row?.last_verified_at ?? null,
    updated_at: timestamp,
  }, { onConflict: 'id' })
  if (error) {
    console.error('Google Drive local disconnect failed')
    throw new HttpError(503, 'DISCONNECT_FAILED', 'Unable to remove the stored Google Drive connection')
  }
  return {
    status: 'DISCONNECTED',
    revocation_confirmed: revocationConfirmed,
    warning: revocationConfirmed
      ? null
      : 'Local credentials were removed, but Google did not confirm token revocation.',
  }
}

function callbackRedirect(origin: string, result: string, reason?: string): Response {
  const target = new URL('/app/platform/backup', origin)
  target.searchParams.set('google_drive', result)
  if (reason) target.searchParams.set('reason', reason)
  return Response.redirect(target.toString(), 303)
}

async function consumeState(state: string): Promise<OAuthState | null> {
  const admin = adminClient()
  const { data, error } = await admin
    .from('google_drive_oauth_states')
    .delete()
    .eq('state_hash', await hashState(state))
    .gt('expires_at', new Date().toISOString())
    .select('user_id,return_origin')
    .maybeSingle()
  if (error) {
    console.error('Google Drive OAuth state validation failed')
    throw new HttpError(503, 'OAUTH_STATE_UNAVAILABLE', 'Unable to validate Google authorization')
  }
  if (!data || !allowedOrigins().includes(data.return_origin)) return null
  return data as OAuthState
}

async function exchangeCode(code: string): Promise<{ accessToken: string; refreshToken: string }> {
  const response = await fetchWithTimeout('https://oauth2.googleapis.com/token', {
    method: 'POST',
    headers: { 'Content-Type': 'application/x-www-form-urlencoded' },
    body: new URLSearchParams({
      client_id: requiredEnv('GOOGLE_CLIENT_ID'),
      client_secret: requiredEnv('GOOGLE_CLIENT_SECRET'),
      code,
      grant_type: 'authorization_code',
      redirect_uri: callbackUrl(),
    }),
  })
  let tokenBody: JsonObject | null = null
  try {
    tokenBody = asObject(await response.json())
  } catch {
    tokenBody = null
  }
  if (!response.ok) {
    console.error('Google OAuth code exchange failed', response.status)
    throw new HttpError(502, 'TOKEN_EXCHANGE_FAILED', 'Google could not complete authorization')
  }
  if (typeof tokenBody?.access_token !== 'string' || typeof tokenBody.refresh_token !== 'string') {
    throw new HttpError(502, 'REFRESH_TOKEN_MISSING', 'Google did not provide offline access; reconnect and approve access')
  }
  return { accessToken: tokenBody.access_token, refreshToken: tokenBody.refresh_token }
}

async function verifyGoogleAccount(accessToken: string): Promise<string> {
  const response = await fetchWithTimeout(
    'https://www.googleapis.com/drive/v3/about?fields=user(emailAddress)',
    { headers: { Authorization: `Bearer ${accessToken}` } },
  )
  if (!response.ok) {
    console.error('Google Drive account verification failed', response.status)
    throw new HttpError(502, 'DRIVE_ACCESS_FAILED', 'Google Drive access could not be verified')
  }
  const body = asObject(await response.json())
  const account = asObject(body?.user)
  if (typeof account?.emailAddress !== 'string') {
    throw new HttpError(502, 'DRIVE_ACCOUNT_INVALID', 'Google did not return a valid Drive account')
  }
  return account.emailAddress
}

async function markFailedConnection(admin: SupabaseClient) {
  const { data, error } = await admin
    .from('google_drive_connections')
    .select('status')
    .eq('id', 1)
    .maybeSingle()
  if (error) {
    console.error('Google Drive failure status lookup failed')
    return
  }
  if (data?.status === 'CONNECTED') return

  const { error: updateError } = await admin.from('google_drive_connections').upsert({
    id: 1,
    status: 'CONNECTION_FAILED',
    updated_at: new Date().toISOString(),
  }, { onConflict: 'id' })
  if (updateError) console.error('Google Drive failure status update failed')
}

function dateInTimeZone(value: Date, timeZone: string): string {
  const parts = new Intl.DateTimeFormat('en-CA', {
    timeZone,
    year: 'numeric',
    month: '2-digit',
    day: '2-digit',
    hour: '2-digit',
    minute: '2-digit',
    second: '2-digit',
    hourCycle: 'h23',
  }).formatToParts(value)
  const getPart = (type: string) => parts.find((part) => part.type === type)?.value ?? ''
  return `${getPart('year')}-${getPart('month')}-${getPart('day')}T${getPart('hour')}:${getPart('minute')}:${getPart('second')}+05:30`
}

function parseBackupTables(value: unknown): BackupTable[] {
  if (!Array.isArray(value)) return []
  return value.flatMap((entry) => {
    const table = asObject(entry)
    if (typeof table?.name !== 'string' || !table.name.trim() || table.name.length > 63) return []

    const columns = Array.isArray(table.columns)
      ? table.columns.flatMap((columnValue) => {
        const column = asObject(columnValue)
        if (
          typeof column?.name !== 'string'
          || typeof column.data_type !== 'string'
          || typeof column.udt_name !== 'string'
          || typeof column.nullable !== 'boolean'
          || typeof column.ordinal_position !== 'number'
        ) return []
        return [{
          name: column.name,
          data_type: column.data_type,
          udt_name: column.udt_name,
          nullable: column.nullable,
          ordinal_position: column.ordinal_position,
        }]
      })
      : []
    const primaryKeyColumns = Array.isArray(table.primary_key_columns)
      ? table.primary_key_columns.filter((column): column is string => typeof column === 'string')
      : []

    return [{ name: table.name, columns, primaryKeyColumns }]
  })
}

function makeBackupWarning(table: string, code: string, message: string): BackupWarning {
  return { table, code, message }
}

async function readUploadedFile(response: Response): Promise<JsonObject> {
  try {
    const uploadedFile = asObject(await response.json())
    if (uploadedFile) return uploadedFile
  } catch {
    throw new HttpError(502, 'DRIVE_UPLOAD_FAILED', 'Google Drive returned an invalid upload response.')
  }
  throw new HttpError(502, 'DRIVE_UPLOAD_FAILED', 'Google Drive returned an invalid upload response.')
}

async function exportBackupTable(
  admin: SupabaseClient,
  table: BackupTable,
  priorRowBytes: number,
  warnings: BackupWarning[],
): Promise<{ rows: JsonObject[]; rowBytes: number } | null> {
  const rows: JsonObject[] = []
  let rowBytes = 0
  let offset = 0

  if (!table.primaryKeyColumns.length) {
    warnings.push(makeBackupWarning(
      table.name,
      'NO_PRIMARY_KEY',
      'Table has no primary key; row pagination may be inconsistent during concurrent changes.',
    ))
  }

  try {
    while (true) {
      let query = admin.from(table.name).select('*')
      for (const column of table.primaryKeyColumns) {
        query = query.order(column, { ascending: true })
      }
      const { data, error } = await query.range(offset, offset + BACKUP_PAGE_SIZE - 1)
      if (error) {
        console.error('Application backup table read failed', { table: table.name, code: error.code })
        warnings.push(makeBackupWarning(
          table.name,
          error.code || 'TABLE_READ_FAILED',
          'This table could not be read and was omitted from the snapshot.',
        ))
        return null
      }

      const page = data ?? []
      for (const row of page) {
        const serializedRow = JSON.stringify(row)
        if (typeof serializedRow !== 'string') {
          warnings.push(makeBackupWarning(
            table.name,
            'ROW_SERIALIZATION_FAILED',
            'A row could not be serialized; this table was omitted from the snapshot.',
          ))
          return null
        }
        rowBytes += backupEncoder.encode(serializedRow).byteLength + (rows.length ? 1 : 0)
        if (priorRowBytes + rowBytes > MAX_BACKUP_SIZE_BYTES) {
          throw new HttpError(
            413,
            'BACKUP_TOO_LARGE',
            'The full snapshot exceeds the 20 MiB limit. Reduce the exported data size and try again.',
          )
        }
        rows.push(row as JsonObject)
      }

      if (page.length < BACKUP_PAGE_SIZE) break
      offset += page.length
    }
  } catch (error) {
    if (error instanceof HttpError) throw error
    console.error('Application backup table export failed', { table: table.name })
    warnings.push(makeBackupWarning(
      table.name,
      'TABLE_EXPORT_FAILED',
      'This table could not be exported and was omitted from the snapshot.',
    ))
    return null
  }

  return { rows, rowBytes }
}

async function uploadApplicationBackup(
  accessToken: string,
  folderId: string,
  fileName: string,
  schemaVersion: string,
  fileContents: string,
  fileSizeBytes: number,
): Promise<JsonObject> {
  const metadata = {
    name: fileName,
    mimeType: 'application/json',
    parents: [folderId],
    appProperties: {
      attendance_pro_purpose: 'full_application_backup',
      schema_version: schemaVersion,
    },
  }

  if (fileSizeBytes <= MULTIPART_UPLOAD_LIMIT_BYTES) {
    const boundary = `attendancepro-${crypto.randomUUID()}`
    const multipartBody = [
      `--${boundary}`,
      'Content-Type: application/json; charset=UTF-8',
      '',
      JSON.stringify(metadata),
      `--${boundary}`,
      'Content-Type: application/json; charset=UTF-8',
      '',
      fileContents,
      `--${boundary}--`,
      '',
    ].join('\r\n')
    const response = await googleApi(
      accessToken,
      'https://www.googleapis.com/upload/drive/v3/files?uploadType=multipart&fields=id,name,size',
      {
        method: 'POST',
        headers: { 'Content-Type': `multipart/related; boundary=${boundary}` },
        body: multipartBody,
      },
      120000,
    )
    return await readUploadedFile(response)
  }

  const initiateResponse = await googleApi(
    accessToken,
    'https://www.googleapis.com/upload/drive/v3/files?uploadType=resumable&fields=id,name,size',
    {
      method: 'POST',
      headers: {
        'Content-Type': 'application/json; charset=UTF-8',
        'X-Upload-Content-Type': 'application/json',
        'X-Upload-Content-Length': String(fileSizeBytes),
      },
      body: JSON.stringify(metadata),
    },
    120000,
  )
  const sessionUrl = initiateResponse.headers.get('Location')
  let sessionHostname = ''
  try {
    sessionHostname = sessionUrl ? new URL(sessionUrl).hostname : ''
  } catch {
    sessionHostname = ''
  }
  if (sessionHostname !== 'www.googleapis.com') {
    throw new HttpError(502, 'DRIVE_UPLOAD_FAILED', 'Google Drive did not return a valid upload session.')
  }

  const uploadResponse = await fetchWithTimeout(sessionUrl, {
    method: 'PUT',
    headers: {
      Authorization: `Bearer ${accessToken}`,
      'Content-Type': 'application/json',
      'Content-Range': `bytes 0-${fileSizeBytes - 1}/${fileSizeBytes}`,
    },
    body: fileContents,
  }, 120000)
  if (uploadResponse.status === 401) {
    throw new HttpError(409, 'TOKEN_EXPIRED', 'Google access expired; reconnect the account')
  }
  if (!uploadResponse.ok) {
    throw new HttpError(502, 'DRIVE_UPLOAD_FAILED', 'Google Drive could not complete the backup upload.')
  }
  return await readUploadedFile(uploadResponse)
}

async function createFullApplicationBackup(
  admin: SupabaseClient,
  userId: string,
): Promise<JsonObject> {
  const connection = await loadConnection(admin)
  if (!connection?.refresh_token_ciphertext || connection.status !== 'CONNECTED') {
    throw new HttpError(409, 'DRIVE_NOT_CONNECTED', 'Connect Google Drive before creating a backup.')
  }

  let accessToken: string
  try {
    accessToken = await refreshAccessToken(await decryptToken(connection.refresh_token_ciphertext))
  } catch (error) {
    if (error instanceof HttpError && ['TOKEN_EXPIRED', 'TOKEN_RECONNECT_REQUIRED'].includes(error.code)) {
      const { error: updateError } = await admin
        .from('google_drive_connections')
        .update({
          status: error.code === 'TOKEN_EXPIRED' ? 'TOKEN_EXPIRED' : 'CONNECTION_FAILED',
          updated_at: new Date().toISOString(),
        })
        .eq('id', 1)
      if (updateError) console.error('Google Drive backup connection status update failed')
    }
    throw error
  }

  const folder = await ensureBackupFolder(accessToken)
  const folderTimestamp = new Date().toISOString()
  const { error: folderUpdateError } = await admin
    .from('google_drive_connections')
    .update({
      folder_id: folder.id,
      folder_name: folder.name,
      last_verified_at: folderTimestamp,
      updated_at: folderTimestamp,
    })
    .eq('id', 1)
  if (folderUpdateError) {
    console.error('Google Drive backup folder metadata update failed', folderUpdateError.code)
    throw new HttpError(503, 'DRIVE_FOLDER_SAVE_FAILED', 'The backup folder was found, but its connection details could not be saved.')
  }

  const { data: catalogData, error: catalogError } = await admin.rpc('get_application_backup_catalog')
  if (catalogError) {
    console.error('Application backup catalog lookup failed', catalogError.code)
    throw new HttpError(
      503,
      'BACKUP_SCHEMA_NOT_READY',
      'Dynamic backup is not configured. Apply the latest Supabase database migration, then retry.',
    )
  }
  const catalog = asObject(catalogData)
  const tables = parseBackupTables(catalog?.tables)
  if (!catalog || !Array.isArray(catalog.tables)) {
    throw new HttpError(503, 'BACKUP_CATALOG_INVALID', 'The database returned an invalid backup catalog.')
  }

  const generatedAt = new Date()
  const warnings: BackupWarning[] = []
  const exportedTables: Record<string, JsonObject[]> = {}
  const tableRowCounts: Record<string, number> = {}
  let totalRows = 0
  let totalRowBytes = 0

  for (const table of tables) {
    const result = await exportBackupTable(admin, table, totalRowBytes, warnings)
    if (!result) continue
    exportedTables[table.name] = result.rows
    tableRowCounts[table.name] = result.rows.length
    totalRows += result.rows.length
    totalRowBytes += result.rowBytes
  }

  const appliedMigrations = Array.isArray(catalog.applied_migrations)
    ? catalog.applied_migrations.filter((migration): migration is string => typeof migration === 'string')
    : []
  const schemaVersion = typeof catalog.schema_version === 'string'
    ? catalog.schema_version
    : appliedMigrations[appliedMigrations.length - 1] ?? 'unknown'
  if (catalog.migration_metadata_available !== true) {
    warnings.push(makeBackupWarning(
      'supabase_migrations.schema_migrations',
      'MIGRATION_METADATA_UNAVAILABLE',
      'Applied migration versions could not be read; schema metadata is still included.',
    ))
  }
  const snapshot = {
    format: 'attendancepro-full-application-snapshot',
    format_version: 1,
    generated_at: {
      utc: generatedAt.toISOString(),
      asia_kolkata: dateInTimeZone(generatedAt, 'Asia/Kolkata'),
    },
    schema_version: schemaVersion,
    database_version: typeof catalog.database_version === 'string' ? catalog.database_version : 'unknown',
    migration_metadata_available: catalog.migration_metadata_available === true,
    applied_migrations: appliedMigrations,
    schema: {
      tables: tables.map((table) => ({
        name: table.name,
        columns: table.columns,
        primary_key_columns: table.primaryKeyColumns,
      })),
      excluded_tables: Array.isArray(catalog.excluded_tables) ? catalog.excluded_tables : [],
    },
    table_row_counts: tableRowCounts,
    tables: exportedTables,
    summary: {
      discovered_table_count: tables.length,
      exported_table_count: Object.keys(exportedTables).length,
      exported_row_count: totalRows,
    },
    warnings,
  }
  const fileContents = JSON.stringify(snapshot)
  const fileSizeBytes = backupEncoder.encode(fileContents).byteLength
  if (fileSizeBytes > MAX_BACKUP_SIZE_BYTES) {
    throw new HttpError(
      413,
      'BACKUP_TOO_LARGE',
      'The full snapshot exceeds the 20 MiB limit. Reduce the exported data size and try again.',
    )
  }

  const fileName = `attendancepro-full-backup-${generatedAt.toISOString().replace(/\.\d{3}Z$/, 'Z').replace(/:/g, '-')}.json`
  const uploadedFile = await uploadApplicationBackup(
    accessToken,
    folder.id,
    fileName,
    schemaVersion,
    fileContents,
    fileSizeBytes,
  )
  if (typeof uploadedFile?.id !== 'string') {
    throw new HttpError(502, 'DRIVE_UPLOAD_FAILED', 'Google Drive did not return a valid backup file ID.')
  }

  const backupRecord = {
    created_by: userId,
    drive_file_id: uploadedFile.id,
    file_name: fileName,
    file_size_bytes: fileSizeBytes,
    schema_version: schemaVersion,
    exported_table_count: Object.keys(exportedTables).length,
    exported_row_count: totalRows,
    warnings,
  }
  const { error: historyError } = await admin
    .from('platform_google_drive_backups')
    .insert(backupRecord)
  if (historyError) {
    console.error('Google Drive backup history insert failed', historyError.code)
    warnings.push(makeBackupWarning(
      'platform_google_drive_backups',
      'BACKUP_HISTORY_SAVE_FAILED',
      'The Drive backup succeeded, but its database history entry could not be saved.',
    ))
  }

  return {
    file_name: fileName,
    drive_file_id: uploadedFile.id,
    file_size_bytes: fileSizeBytes,
    exported_table_count: Object.keys(exportedTables).length,
    discovered_table_count: tables.length,
    exported_row_count: totalRows,
    schema_version: schemaVersion,
    warnings,
  }
}

async function handleCallback(request: Request): Promise<Response> {
  const url = new URL(request.url)
  const state = url.searchParams.get('state') ?? ''
  if (state.length < 40 || state.length > 128) {
    return new Response('Invalid or expired Google authorization state', { status: 400 })
  }

  let oauthState: OAuthState | null
  try {
    oauthState = await consumeState(state)
  } catch {
    return new Response('Google authorization could not be validated. Please retry.', { status: 503 })
  }
  if (!oauthState) {
    return new Response('Invalid, expired, or already-used Google authorization state', { status: 400 })
  }

  const admin = adminClient()
  const { data: role, error: roleError } = await admin
    .from('platform_roles')
    .select('role')
    .eq('user_id', oauthState.user_id)
    .maybeSingle()
  if (roleError) {
    console.error('Google Drive callback role validation failed')
    return callbackRedirect(oauthState.return_origin, 'failed', 'authorization_failed')
  }
  if (role?.role !== 'SUPER_ADMIN') {
    return callbackRedirect(oauthState.return_origin, 'failed', 'authorization_failed')
  }

  if (url.searchParams.has('error')) {
    await markFailedConnection(admin)
    return callbackRedirect(
      oauthState.return_origin,
      url.searchParams.get('error') === 'access_denied' ? 'denied' : 'failed',
    )
  }

  const code = url.searchParams.get('code') ?? ''
  if (!code || code.length > 4096) {
    await markFailedConnection(admin)
    return callbackRedirect(oauthState.return_origin, 'failed', 'invalid_callback')
  }

  try {
    const { accessToken, refreshToken } = await exchangeCode(code)
    const connectedEmail = await verifyGoogleAccount(accessToken)
    const folder = await ensureBackupFolder(accessToken)
    const timestamp = new Date().toISOString()
    const { error } = await admin.from('google_drive_connections').upsert({
      id: 1,
      status: 'CONNECTED',
      connected_email: connectedEmail,
      folder_id: folder.id,
      folder_name: folder.name,
      refresh_token_ciphertext: await encryptToken(refreshToken),
      connected_by: oauthState.user_id,
      connected_at: timestamp,
      last_verified_at: timestamp,
      updated_at: timestamp,
    }, { onConflict: 'id' })
    if (error) {
      console.error('Google Drive connection save failed')
      throw new HttpError(503, 'CONNECTION_SAVE_FAILED', 'Unable to save Google Drive connection')
    }
    return callbackRedirect(oauthState.return_origin, 'connected')
  } catch (error) {
    await markFailedConnection(admin)
    const reason = error instanceof HttpError ? error.code.toLowerCase() : 'connection_failed'
    console.error('Google Drive OAuth callback failed', reason)
    return callbackRedirect(oauthState.return_origin, 'failed', 'connection_failed')
  }
}

async function handleAdminRequest(request: Request): Promise<Response> {
  const headers = cors(request).headers
  try {
    const { admin, user } = await requireSuperAdmin(request)
    const body = await readJsonObject(request)
    if (typeof body.action !== 'string') {
      throw new HttpError(400, 'ACTION_REQUIRED', 'A valid action is required')
    }

    if (body.action === 'start') {
      const origin = request.headers.get('Origin')
      if (!origin) throw new HttpError(403, 'ORIGIN_REQUIRED', 'A trusted application origin is required')
      return jsonResponse(await startConnection(admin, user.id, origin), 200, headers)
    }
    if (body.action === 'status') {
      return jsonResponse({ connection: publicStatus(await loadConnection(admin)) }, 200, headers)
    }
    if (body.action === 'test') {
      return jsonResponse(await testConnection(admin, await loadConnection(admin)), 200, headers)
    }
    if (body.action === 'backup') {
      return jsonResponse({ backup: await createFullApplicationBackup(admin, user.id) }, 200, headers)
    }
    if (body.action === 'disconnect') {
      return jsonResponse(await disconnectConnection(admin, await loadConnection(admin)), 200, headers)
    }
    throw new HttpError(400, 'INVALID_ACTION', 'Unsupported Google Drive action')
  } catch (error) {
    if (error instanceof HttpError) {
      return jsonResponse({ error: error.message, code: error.code }, error.status, headers)
    }
    console.error('Google Drive administration request failed')
    return jsonResponse({ error: 'Unable to complete the Google Drive request' }, 500, headers)
  }
}

Deno.serve(async (request) => {
  if (request.method === 'GET') return await handleCallback(request)

  const corsResult = cors(request)
  if (request.method === 'OPTIONS') {
    if (!corsResult.allowed) return jsonResponse({ error: 'Origin not allowed' }, 403, corsResult.headers)
    return new Response('ok', { headers: corsResult.headers })
  }
  if (request.method !== 'POST') {
    return jsonResponse({ error: 'Method not allowed' }, 405, corsResult.headers)
  }
  if (!corsResult.allowed) {
    return jsonResponse({ error: 'Origin not allowed' }, 403, corsResult.headers)
  }
  return await handleAdminRequest(request)
})
