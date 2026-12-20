import test from 'node:test'
import assert from 'node:assert/strict'
import {
  coordinatesFromMapPoint,
  isValidCoordinates,
  mapPointFromCoordinates,
} from '../src/lib/locationCoordinates.js'

test('location coordinates enforce latitude and longitude bounds', () => {
  assert.equal(isValidCoordinates(-90, -180), true)
  assert.equal(isValidCoordinates(90, 180), true)
  assert.equal(isValidCoordinates(90.0001, 0), false)
  assert.equal(isValidCoordinates(0, -180.0001), false)
  assert.equal(isValidCoordinates(Number.NaN, 0), false)
})

test('map picker converts coordinate edges and center consistently', () => {
  assert.deepEqual(coordinatesFromMapPoint(0, 0), { latitude: 90, longitude: -180 })
  assert.deepEqual(coordinatesFromMapPoint(0.5, 0.5), { latitude: 0, longitude: 0 })
  assert.deepEqual(coordinatesFromMapPoint(1, 1), { latitude: -90, longitude: 180 })
  assert.deepEqual(mapPointFromCoordinates(0, 0), { x: 50, y: 50 })
  assert.equal(mapPointFromCoordinates(91, 0), null)
})
