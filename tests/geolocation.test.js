import assert from 'node:assert/strict'
import test from 'node:test'
import { getFreshGpsPosition } from '../src/lib/geolocation.js'

test('fresh GPS capture retries a temporary timeout and never accepts cached positions', async () => {
  const options = []
  let calls = 0
  const geolocation = {
    getCurrentPosition(success, failure, requestOptions) {
      options.push(requestOptions)
      calls += 1
      if (calls === 1) failure({ code: 3 })
      else success({ coords: { latitude: 19.1, longitude: 72.9, accuracy: 18 } })
    },
  }

  const position = await getFreshGpsPosition(geolocation)

  assert.equal(calls, 2)
  assert.deepEqual(options.map((request) => request.maximumAge), [0, 0])
  assert.equal(options[0].enableHighAccuracy, true)
  assert.equal(position.latitude, 19.1)
  assert.equal(position.longitude, 72.9)
  assert.ok(Number.isFinite(position.capturedAt))
})

test('fresh GPS capture does not retry when permission is denied', async () => {
  let calls = 0
  const geolocation = {
    getCurrentPosition(_success, failure) {
      calls += 1
      failure({ code: 1 })
    },
  }

  await assert.rejects(
    getFreshGpsPosition(geolocation),
    /Location permission was denied/,
  )
  assert.equal(calls, 1)
})
