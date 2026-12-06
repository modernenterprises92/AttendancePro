const DB_NAME = 'attendance-pro-offline'
const STORE_NAME = 'attendance_events'
const DB_VERSION = 4
const BLOCKED_FACE_MESSAGE = 'Check-in and check-out cannot be synchronized from offline records. Retry online with a fresh face verification.'

function openDatabase() {
  return new Promise((resolve, reject) => {
    if (!globalThis.indexedDB) {
      reject(new Error('IndexedDB is unavailable'))
      return
    }
    const request = indexedDB.open(DB_NAME, DB_VERSION)
    request.onupgradeneeded = (event) => {
      const db = request.result
      let store
      if (!db.objectStoreNames.contains(STORE_NAME)) {
        store = db.createObjectStore(STORE_NAME, { keyPath: 'idempotencyKey' })
        store.createIndex('createdAt', 'createdAt')
        store.createIndex('syncStatus', 'syncStatus')
      } else {
        store = request.transaction.objectStore(STORE_NAME)
      }
      if (!store.indexNames.contains('userId')) store.createIndex('userId', 'userId')
      if (!store.indexNames.contains('companyId')) store.createIndex('companyId', 'companyId')
      if (!store.indexNames.contains('occurredAt')) store.createIndex('occurredAt', 'occurredAt')

      if (event.oldVersion < 2) {
        const cursorRequest = store.openCursor()
        cursorRequest.onsuccess = () => {
          const cursor = cursorRequest.result
          if (!cursor) return
          if (!cursor.value.userId || !cursor.value.companyId) cursor.delete()
          cursor.continue()
        }
      }
      if (event.oldVersion < 3) {
        const cursorRequest = store.openCursor()
        cursorRequest.onsuccess = () => {
          const cursor = cursorRequest.result
          if (!cursor) return
          if (!cursor.value.occurredAt) {
            cursor.update({
              ...cursor.value,
              occurredAt: cursor.value.createdAt || new Date().toISOString(),
            })
          }
          cursor.continue()
        }
      }
      if (event.oldVersion < 4) {
        const cursorRequest = store.openCursor()
        cursorRequest.onsuccess = () => {
          const cursor = cursorRequest.result
          if (!cursor) return
          if (['CHECK_IN', 'CHECK_OUT'].includes(cursor.value.eventType)) {
            cursor.update({
              ...cursor.value,
              syncStatus: 'BLOCKED_FACE_REQUIRED',
              lastSyncAttemptAt: new Date().toISOString(),
              syncError: BLOCKED_FACE_MESSAGE,
            })
          }
          cursor.continue()
        }
      }
    }
    request.onsuccess = () => resolve(request.result)
    request.onerror = () => reject(request.error)
  })
}

export async function queueOfflineAttendance(event, userId) {
  if (!userId || !event.companyId) {
    throw new Error('An authenticated user and company are required to queue attendance.')
  }
  if (!['BREAK_START', 'BREAK_END'].includes(event.eventType)) {
    throw new Error(BLOCKED_FACE_MESSAGE)
  }
  if (event.qrToken) {
    throw new Error('QR attendance cannot be queued offline. Retry this event while online.')
  }
  const db = await openDatabase()
  return new Promise((resolve, reject) => {
    const transaction = db.transaction(STORE_NAME, 'readwrite')
    transaction.objectStore(STORE_NAME).put({
      ...event,
      userId,
      syncStatus: 'PENDING_SYNC',
      occurredAt: event.occurredAt || new Date().toISOString(),
      createdAt: event.createdAt || new Date().toISOString(),
      lastSyncAttemptAt: event.lastSyncAttemptAt || null,
      syncError: null,
    })
    transaction.oncomplete = () => resolve(event.idempotencyKey)
    transaction.onerror = () => reject(transaction.error)
  })
}

export async function getPendingAttendanceEvents(userId, companyId) {
  if (!userId || !companyId) return []
  const db = await openDatabase()
  return new Promise((resolve, reject) => {
    const request = db.transaction(STORE_NAME, 'readonly')
      .objectStore(STORE_NAME)
      .index('userId')
      .getAll(IDBKeyRange.only(userId))
    request.onsuccess = () => {
      resolve((request.result ?? [])
        .filter((event) =>
          event.syncStatus === 'PENDING_SYNC' &&
          event.companyId === companyId
        )
        .sort((a, b) => {
          const first = new Date(a.occurredAt || a.createdAt).getTime()
          const second = new Date(b.occurredAt || b.createdAt).getTime()
          return first - second
        }))
    }
    request.onerror = () => reject(request.error)
  })
}

export async function getBlockedAttendanceEvents(userId, companyId) {
  if (!userId || !companyId) return []
  const db = await openDatabase()
  return new Promise((resolve, reject) => {
    const request = db.transaction(STORE_NAME, 'readonly')
      .objectStore(STORE_NAME)
      .index('userId')
      .getAll(IDBKeyRange.only(userId))
    request.onsuccess = () => {
      resolve((request.result ?? [])
        .filter((event) =>
          event.syncStatus === 'BLOCKED_FACE_REQUIRED' &&
          event.companyId === companyId
        )
        .sort((a, b) => new Date(a.occurredAt || a.createdAt) - new Date(b.occurredAt || b.createdAt)))
    }
    request.onerror = () => reject(request.error)
  })
}

export async function markAttendanceEventBlocked(idempotencyKey, userId, companyId) {
  const db = await openDatabase()
  return new Promise((resolve, reject) => {
    const transaction = db.transaction(STORE_NAME, 'readwrite')
    const store = transaction.objectStore(STORE_NAME)
    const lookup = store.get(idempotencyKey)
    let ownershipError
    lookup.onsuccess = () => {
      const event = lookup.result
      if (!event) return
      if (event.userId !== userId || event.companyId !== companyId) {
        ownershipError = new Error('Cannot update an attendance event belonging to another account.')
        transaction.abort()
        return
      }
      store.put({
        ...event,
        syncStatus: 'BLOCKED_FACE_REQUIRED',
        lastSyncAttemptAt: new Date().toISOString(),
        syncError: BLOCKED_FACE_MESSAGE,
      })
    }
    transaction.oncomplete = () => resolve()
    transaction.onerror = () => reject(ownershipError || transaction.error)
    transaction.onabort = () => reject(ownershipError || transaction.error)
  })
}

export async function markAttendanceEventSynced(idempotencyKey, userId, companyId) {
  const db = await openDatabase()
  return new Promise((resolve, reject) => {
    const transaction = db.transaction(STORE_NAME, 'readwrite')
    const store = transaction.objectStore(STORE_NAME)
    const lookup = store.get(idempotencyKey)
    let ownershipError
    lookup.onsuccess = () => {
      const event = lookup.result
      if (!event) return
      if (event.userId !== userId || event.companyId !== companyId) {
        ownershipError = new Error('Cannot remove an attendance event belonging to another account.')
        transaction.abort()
        return
      }
      store.delete(idempotencyKey)
    }
    transaction.oncomplete = () => resolve()
    transaction.onerror = () => reject(ownershipError || transaction.error || new Error('Unable to remove the synced attendance event.'))
    transaction.onabort = () => reject(ownershipError || transaction.error || new Error('Unable to remove the synced attendance event.'))
  })
}

export async function markAttendanceEventSyncFailed(idempotencyKey, userId, companyId, syncError) {
  const db = await openDatabase()
  return new Promise((resolve, reject) => {
    const transaction = db.transaction(STORE_NAME, 'readwrite')
    const store = transaction.objectStore(STORE_NAME)
    const lookup = store.get(idempotencyKey)
    let ownershipError
    lookup.onsuccess = () => {
      const event = lookup.result
      if (!event) return
      if (event.userId !== userId || event.companyId !== companyId) {
        ownershipError = new Error('Cannot update an attendance event belonging to another account.')
        transaction.abort()
        return
      }
      store.put({
        ...event,
        syncStatus: 'PENDING_SYNC',
        lastSyncAttemptAt: new Date().toISOString(),
        syncError: typeof syncError === 'string'
          ? syncError
          : syncError?.message || 'Unable to synchronize attendance.',
      })
    }
    transaction.oncomplete = () => resolve()
    transaction.onerror = () => reject(ownershipError || transaction.error)
    transaction.onabort = () => reject(ownershipError || transaction.error)
  })
}

export async function clearAttendanceEvents(userId) {
  if (!userId) return
  const db = await openDatabase()
  return new Promise((resolve, reject) => {
    const transaction = db.transaction(STORE_NAME, 'readwrite')
    const request = transaction.objectStore(STORE_NAME)
      .index('userId')
      .openCursor(IDBKeyRange.only(userId))
    request.onsuccess = () => {
      const cursor = request.result
      if (!cursor) return
      if (cursor.value.syncStatus !== 'BLOCKED_FACE_REQUIRED') cursor.delete()
      cursor.continue()
    }
    transaction.oncomplete = () => resolve()
    transaction.onerror = () => reject(transaction.error)
  })
}
