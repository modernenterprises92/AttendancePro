import { createClient, type SupabaseClient, type User } from 'npm:@supabase/supabase-js@2'

type JsonObject = Record<string, unknown>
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
  const rawKey = decodeBase64Url(requiredEnv('GOOGLE_TOKEN_ENCRYPTION_KEY'))
  if (rawKey.byteLength !== 32) {
    throw new HttpError(503, 'NOT_CONFIGURED', 'GOOGLE_TOKEN_ENCRYPTION_KEY must decode to 32 bytes')
  }
  return crypto.subtle.importKey('raw', rawKey, { name: 'AES-GCM' }, false, ['encrypt', 'decrypt'])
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
    throw new HttpError(500, 'TOKEN_DATA_INVALID', 'Stored Google connection data is invalid')
  }
  try {
    const plaintext = await crypto.subtle.decrypt(
      { name: 'AES-GCM', iv: decodeBase64Url(encodedIv) },
      await encryptionKey(),
      decodeBase64Url(encodedData),
    )
    return new TextDecoder().decode(plaintext)
  } catch {
    throw new HttpError(500, 'TOKEN_DECRYPTION_FAILED', 'Unable to decrypt the stored Google connection')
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

async function googleApi(accessToken: string, url: string, init: RequestInit = {}): Promise<Response> {
  const response = await fetchWithTimeout(url, {
    ...init,
    headers: { ...(init.headers ?? {}), Authorization: `Bearer ${accessToken}` },
  })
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
    q: "appProperties has { key='attendance_pro_purpose' and value='backup_folder' } and mimeType='application/vnd.google-apps.folder' and trashed=false",
    fields: 'files(id,name)',
    pageSize: '10',
  })
  const listResponse = await googleApi(
    accessToken,
    `https://www.googleapis.com/drive/v3/files?${query.toString()}`,
  )
  const listBody = asObject(await listResponse.json())
  const files = Array.isArray(listBody?.files) ? listBody.files : []
  const folder = files
    .map(asObject)
    .find((file) => typeof file?.id === 'string' && typeof file.name === 'string')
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
    if (error instanceof HttpError && error.code === 'TOKEN_EXPIRED') {
      const { error: updateError } = await admin
        .from('google_drive_connections')
        .update({ status: 'TOKEN_EXPIRED', updated_at: new Date().toISOString() })
        .eq('id', 1)
      if (updateError) console.error('Google Drive expired-token status update failed')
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
